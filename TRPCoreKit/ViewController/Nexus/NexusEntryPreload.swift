//
//  NexusEntryPreload.swift
//  TRPCoreKit
//
//  Runs a Nexus open's independent requests concurrently and hands each result over once.
//

import Foundation
import TRPRestKit

/// One-way gate: work queued with `whenOpen` waits until `open()`, later work runs immediately.
final class NexusLatch {
    private let lock = NSLock()
    private var isOpen = false
    private var pending: [() -> Void] = []

    var opened: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isOpen
    }

    func open() {
        lock.lock()
        guard !isOpen else {
            lock.unlock()
            return
        }
        isOpen = true
        let queued = pending
        pending = []
        lock.unlock()
        queued.forEach { $0() }
    }

    func whenOpen(_ work: @escaping () -> Void) {
        lock.lock()
        guard isOpen else {
            pending.append(work)
            lock.unlock()
            return
        }
        lock.unlock()
        work()
    }
}

/// A value that arrives once; every waiter gets it, immediately when it is already there. Later values are ignored.
final class NexusPendingValue<Value> {
    private let lock = NSLock()
    private var stored: Value?
    private var waiters: [(Value) -> Void] = []

    var value: Value? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func fulfill(_ value: Value) {
        lock.lock()
        guard stored == nil else {
            lock.unlock()
            return
        }
        stored = value
        let pending = waiters
        waiters = []
        lock.unlock()
        pending.forEach { $0(value) }
    }

    func whenAvailable(_ completion: @escaping (Value) -> Void) {
        lock.lock()
        guard let stored else {
            waiters.append(completion)
            lock.unlock()
            return
        }
        lock.unlock()
        completion(stored)
    }
}

/// Fetches the stored timeline once for the resume gate and shares the result with every waiter.
/// With `retriesAfterBackgroundLogin`, a failed fetch is retried once after the background login has finished
/// and the retried result is final.
final class NexusResumeGateFetch {
    typealias Fetch = (String, @escaping (Result<TRPTimeline, Error>) -> Void) -> Void

    let tripHash: String
    private let retriesAfterBackgroundLogin: Bool
    private let fetch: Fetch
    private let lock = NSLock()
    private var started = false
    private var loginFinished = false
    private var retryWaitsForLogin = false
    private var retried = false
    private let result = NexusPendingValue<Result<TRPTimeline, Error>>()

    init(tripHash: String, retriesAfterBackgroundLogin: Bool, fetch: @escaping Fetch) {
        self.tripHash = tripHash
        self.retriesAfterBackgroundLogin = retriesAfterBackgroundLogin
        self.fetch = fetch
    }

    /// The fetched timeline once the final result is a success.
    var timeline: TRPTimeline? {
        guard case .success(let timeline)? = result.value else { return nil }
        return timeline
    }

    var isFinished: Bool { result.value != nil }

    /// Sends the fetch; later calls do nothing.
    func start() {
        lock.lock()
        guard !started else {
            lock.unlock()
            return
        }
        started = true
        lock.unlock()
        send()
    }

    func backgroundLoginFinished() {
        lock.lock()
        loginFinished = true
        let retryNow = retryWaitsForLogin
        retryWaitsForLogin = false
        lock.unlock()
        if retryNow { send() }
    }

    func whenFinished(_ completion: @escaping (Result<TRPTimeline, Error>) -> Void) {
        result.whenAvailable(completion)
    }

    private func send() {
        fetch(tripHash) { [self] fetched in
            handle(fetched)
        }
    }

    private func handle(_ fetched: Result<TRPTimeline, Error>) {
        if case .failure = fetched, retriesAfterBackgroundLogin {
            lock.lock()
            if !retried {
                retried = true
                if loginFinished {
                    lock.unlock()
                    send()
                } else {
                    retryWaitsForLogin = true
                    lock.unlock()
                }
                return
            }
            lock.unlock()
        }
        result.fulfill(fetched)
    }
}

/// Starts a Nexus open's requests as early as each is allowed: the reservations build at once, since its zone,
/// city and product requests carry no user token, and the resume-gate fetch of the stored timeline as soon as
/// authorized requests may go out. Each result is produced once.
final class NexusEntryPreload {
    typealias Build = (_ completion: @escaping (NexusItineraryBuilder.Outcome) -> Void) -> Void

    let storedTripHash: String?
    let gateFetch: NexusResumeGateFetch?
    private let authorizedRequests = NexusLatch()
    private let outcome = NexusPendingValue<NexusItineraryBuilder.Outcome>()
    private let fetchTimeline: NexusResumeGateFetch.Fetch
    private let loginLock = NSLock()
    private var backgroundLoginSucceeded: Bool?

    init(storedTripHash: String?,
         hasReservations: Bool,
         reusesSession: Bool,
         build: Build,
         fetchTimeline: @escaping NexusResumeGateFetch.Fetch) {
        self.storedTripHash = storedTripHash
        self.fetchTimeline = fetchTimeline
        if let storedTripHash, hasReservations {
            gateFetch = NexusResumeGateFetch(tripHash: storedTripHash,
                                             retriesAfterBackgroundLogin: reusesSession,
                                             fetch: fetchTimeline)
        } else {
            gateFetch = nil
        }
        let outcome = self.outcome
        build { outcome.fulfill($0) }
        if let gateFetch {
            gateFetch.whenFinished { _ in NexusPerfTrace.mark("gate fetch done") }
            authorizedRequests.whenOpen { gateFetch.start() }
        }
        if reusesSession {
            authorizedRequests.open()
        }
    }

    /// Live preload: builds through `NexusItineraryBuilder` with its live dependencies and fetches through
    /// `TRPTimelineRepository`.
    static func live(reservationsJson: String?, storedTripHash: String?, reusesSession: Bool) -> NexusEntryPreload {
        return NexusEntryPreload(
            storedTripHash: storedTripHash,
            hasReservations: hasReservations(reservationsJson),
            reusesSession: reusesSession,
            build: { completion in
                NexusItineraryBuilder.buildOutcome(reservationsJson: reservationsJson,
                                                   dependencies: .live) { outcome in
                    NexusPerfTrace.mark("builder done")
                    completion(outcome)
                }
            },
            fetchTimeline: { tripHash, completion in
                TRPTimelineRepository().fetchTimeline(tripHash: tripHash, completion: completion)
            }
        )
    }

    /// True when the host sent at least one decodable reservation.
    static func hasReservations(_ reservationsJson: String?) -> Bool {
        guard let data = reservationsJson?.data(using: .utf8),
              let reservations = try? JSONDecoder().decode([NexusReservationDTO].self, from: data) else {
            return false
        }
        return !reservations.isEmpty
    }

    var authorizedRequestsOpened: Bool { authorizedRequests.opened }

    /// The stored timeline when the gate fetch has finished successfully.
    var storedTimeline: TRPTimeline? { gateFetch?.timeline }

    func authorizedRequestsAllowed() {
        authorizedRequests.open()
    }

    /// True once the background login of a reused session has finished without success.
    var backgroundLoginFailed: Bool {
        loginLock.lock()
        defer { loginLock.unlock() }
        return backgroundLoginSucceeded == false
    }

    func backgroundLoginFinished(succeeded: Bool) {
        loginLock.lock()
        backgroundLoginSucceeded = succeeded
        loginLock.unlock()
        gateFetch?.backgroundLoginFinished()
    }

    func whenOutcomeReady(_ completion: @escaping (NexusItineraryBuilder.Outcome) -> Void) {
        outcome.whenAvailable(completion)
    }

    /// The gate's result for the stored timeline; without a gate fetch, one fetch sent once authorized requests are allowed.
    func fetchStoredTimeline(_ completion: @escaping (Result<TRPTimeline, Error>) -> Void) {
        if let gateFetch {
            gateFetch.whenFinished(completion)
            return
        }
        guard let storedTripHash else {
            completion(.failure(TRPErrors.undefined))
            return
        }
        let fetchTimeline = self.fetchTimeline
        authorizedRequests.whenOpen { fetchTimeline(storedTripHash, completion) }
    }
}
