import Foundation
import Testing
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

private func makeTimeline(_ hash: String = "hash-1") -> TRPTimeline {
    let city = TRPCity(id: 1, name: "City1", coordinate: TRPLocation(lat: 1, lon: 2))
    return TRPTimeline(id: 1, tripHash: hash, tripProfile: TRPTimelineProfile(), city: city, plans: [], segments: nil)
}

/// Counts fetches and lets a test complete them synchronously or by hand.
private final class FetchProbe: @unchecked Sendable {
    var calls = 0
    var results: [Result<TRPTimeline, Error>] = []
    var held: [(Result<TRPTimeline, Error>) -> Void] = []
    var holds = false

    var fetch: NexusResumeGateFetch.Fetch {
        return { [self] _, completion in
            let index = calls
            calls += 1
            if holds {
                held.append(completion)
            } else {
                completion(index < results.count ? results[index] : results.last ?? .success(makeTimeline()))
            }
        }
    }
}

/// `NexusLatch` and `NexusPendingValue` hand-over semantics.
@Suite("Nexus Latch And Pending Value Tests")
struct NexusLatchTests {

    @Test("Queued work runs once when the latch opens")
    func testQueuedWorkRunsOnceOnOpen() {
        let latch = NexusLatch()
        var runs = 0
        latch.whenOpen { runs += 1 }
        #expect(runs == 0)
        #expect(!latch.opened)
        latch.open()
        #expect(runs == 1)
        #expect(latch.opened)
    }

    @Test("Work queued after open runs immediately")
    func testWorkAfterOpenRunsImmediately() {
        let latch = NexusLatch()
        latch.open()
        var runs = 0
        latch.whenOpen { runs += 1 }
        #expect(runs == 1)
    }

    @Test("Opening twice does not rerun queued work")
    func testOpenIsIdempotent() {
        let latch = NexusLatch()
        var runs = 0
        latch.whenOpen { runs += 1 }
        latch.open()
        latch.open()
        #expect(runs == 1)
    }

    @Test("Every waiter gets the first value and later values are ignored")
    func testAllWaitersGetFirstValue() {
        let pending = NexusPendingValue<Int>()
        var received: [Int] = []
        pending.whenAvailable { received.append($0) }
        pending.whenAvailable { received.append($0) }
        pending.fulfill(1)
        pending.fulfill(2)
        #expect(received == [1, 1])
        #expect(pending.value == 1)
    }

    @Test("A late waiter gets the value immediately")
    func testLateWaiterGetsValue() {
        let pending = NexusPendingValue<Int>()
        pending.fulfill(7)
        var received: Int?
        pending.whenAvailable { received = $0 }
        #expect(received == 7)
    }
}

/// `NexusResumeGateFetch` retry-after-background-login contract.
@Suite("Nexus Resume Gate Fetch Tests")
struct NexusResumeGateFetchTests {

    private func gate(_ probe: FetchProbe, retries: Bool) -> NexusResumeGateFetch {
        NexusResumeGateFetch(tripHash: "hash-1", retriesAfterBackgroundLogin: retries, fetch: probe.fetch)
    }

    @Test("A successful fetch is final after one call")
    func testSuccessNoRetry() {
        let probe = FetchProbe()
        probe.results = [.success(makeTimeline())]
        let gate = gate(probe, retries: true)
        gate.start()
        #expect(probe.calls == 1)
        #expect(gate.isFinished)
        #expect(gate.timeline?.tripHash == "hash-1")
    }

    @Test("A failure after the login finished is retried once and the second result is final")
    func testFailureAfterLoginRetriesOnce() {
        let probe = FetchProbe()
        probe.results = [.failure(TRPErrors.undefined), .success(makeTimeline())]
        let gate = gate(probe, retries: true)
        gate.backgroundLoginFinished()
        gate.start()
        #expect(probe.calls == 2)
        #expect(gate.isFinished)
        #expect(gate.timeline != nil)
    }

    @Test("A failure before the login finished waits for it, then retries and finishes")
    func testFailureBeforeLoginWaits() {
        let probe = FetchProbe()
        probe.results = [.failure(TRPErrors.undefined), .success(makeTimeline())]
        let gate = gate(probe, retries: true)
        gate.start()
        #expect(probe.calls == 1)
        #expect(!gate.isFinished)
        gate.backgroundLoginFinished()
        #expect(probe.calls == 2)
        #expect(gate.isFinished)
        #expect(gate.timeline != nil)
    }

    @Test("Two failures end as a final failure after two fetches")
    func testTwoFailuresAreFinal() {
        let probe = FetchProbe()
        probe.results = [.failure(TRPErrors.undefined)]
        let gate = gate(probe, retries: true)
        gate.backgroundLoginFinished()
        gate.start()
        #expect(probe.calls == 2)
        #expect(gate.isFinished)
        #expect(gate.timeline == nil)
    }

    @Test("Without retry a failure is final after one fetch")
    func testNoRetryFailureIsFinal() {
        let probe = FetchProbe()
        probe.results = [.failure(TRPErrors.undefined)]
        let gate = gate(probe, retries: false)
        gate.backgroundLoginFinished()
        gate.start()
        #expect(probe.calls == 1)
        #expect(gate.isFinished)
        #expect(gate.timeline == nil)
    }

    @Test("Starting twice fetches once")
    func testStartTwiceFetchesOnce() {
        let probe = FetchProbe()
        let gate = gate(probe, retries: false)
        gate.start()
        gate.start()
        #expect(probe.calls == 1)
    }
}

/// `NexusEntryPreload` ordering of the build, the gate fetch and the authorized-request latch.
@Suite("Nexus Entry Preload Tests")
struct NexusEntryPreloadTests {

    private final class BuildProbe {
        var calls = 0
        var completion: ((NexusItineraryBuilder.Outcome) -> Void)?
    }

    private func preload(hash: String?, reservations: Bool, reuses: Bool, fetch: FetchProbe,
                         build: BuildProbe = BuildProbe(), outcome: NexusItineraryBuilder.Outcome? = nil) -> NexusEntryPreload {
        NexusEntryPreload(storedTripHash: hash, hasReservations: reservations, reusesSession: reuses,
                          build: { completion in
                              build.calls += 1
                              if let outcome { completion(outcome) } else { build.completion = completion }
                          },
                          fetchTimeline: fetch.fetch)
    }

    @Test("Build runs once in init whatever reusesSession is, and its outcome is delivered")
    func testBuildRunsOnceInInitRegardlessOfReuse() {
        for reuses in [true, false] {
            let build = BuildProbe()
            let preload = preload(hash: nil, reservations: false, reuses: reuses, fetch: FetchProbe(), build: build)
            #expect(build.calls == 1)
            var received = 0
            preload.whenOutcomeReady { if case .empty = $0 { received += 1 } }
            build.completion?(.empty)
            #expect(received == 1)
            #expect(build.calls == 1)
        }
    }

    @Test("Without a reused session the build completes and is delivered while the gate fetch has not been sent")
    func testBuildDeliversBeforeAuthorizedRequestsAllowed() {
        let fetch = FetchProbe()
        let preload = preload(hash: "hash-1", reservations: true, reuses: false, fetch: fetch, outcome: .empty)
        var received = 0
        preload.whenOutcomeReady { if case .empty = $0 { received += 1 } }
        #expect(received == 1)
        #expect(fetch.calls == 0)
        #expect(!preload.authorizedRequestsOpened)
        preload.authorizedRequestsAllowed()
        #expect(fetch.calls == 1)
    }

    @Test("With a reused session the gate fetch is sent immediately")
    func testReusedSessionFetchesImmediately() {
        let fetch = FetchProbe()
        let preload = preload(hash: "hash-1", reservations: true, reuses: true, fetch: fetch)
        #expect(fetch.calls == 1)
        #expect(preload.gateFetch != nil)
        #expect(preload.storedTimeline?.tripHash == "hash-1")
    }

    @Test("Without a reused session the gate fetch waits for authorized requests and is sent once")
    func testFreshLoginFetchesAfterAllowed() {
        let fetch = FetchProbe()
        let preload = preload(hash: "hash-1", reservations: true, reuses: false, fetch: fetch)
        #expect(fetch.calls == 0)
        preload.authorizedRequestsAllowed()
        #expect(fetch.calls == 1)
        preload.authorizedRequestsAllowed()
        #expect(fetch.calls == 1)
    }

    @Test("No stored hash or no reservations means no gate fetch")
    func testNoGateWithoutHashOrReservations() {
        let fetch = FetchProbe()
        #expect(preload(hash: nil, reservations: true, reuses: true, fetch: fetch).gateFetch == nil)
        #expect(preload(hash: "hash-1", reservations: false, reuses: true, fetch: fetch).gateFetch == nil)
        #expect(fetch.calls == 0)
    }

    @Test("fetchStoredTimeline without a stored hash fails without fetching")
    func testFetchStoredWithoutHashFails() {
        let fetch = FetchProbe()
        let preload = preload(hash: nil, reservations: false, reuses: true, fetch: fetch)
        var failed = false
        preload.fetchStoredTimeline { if case .failure = $0 { failed = true } }
        #expect(failed)
        #expect(fetch.calls == 0)
    }

    @Test("fetchStoredTimeline with a hash but no reservations waits for authorized requests then fetches once")
    func testFetchStoredWithoutReservationsWaits() {
        let fetch = FetchProbe()
        let preload = preload(hash: "hash-1", reservations: false, reuses: false, fetch: fetch)
        var delivered: TRPTimeline?
        preload.fetchStoredTimeline { if case .success(let tl) = $0 { delivered = tl } }
        #expect(fetch.calls == 0)
        #expect(delivered == nil)
        preload.authorizedRequestsAllowed()
        #expect(fetch.calls == 1)
        #expect(delivered?.tripHash == "hash-1")
    }

    @Test("fetchStoredTimeline with a gate returns the gate result without another fetch")
    func testFetchStoredUsesGate() {
        let fetch = FetchProbe()
        let preload = preload(hash: "hash-1", reservations: true, reuses: true, fetch: fetch)
        var delivered: TRPTimeline?
        preload.fetchStoredTimeline { if case .success(let tl) = $0 { delivered = tl } }
        #expect(fetch.calls == 1)
        #expect(delivered?.tripHash == "hash-1")
    }

    @Test("whenOutcomeReady delivers what build completed with, before or after it completes")
    func testOutcomeDelivered() {
        let build = BuildProbe()
        let preload = preload(hash: nil, reservations: false, reuses: true, fetch: FetchProbe(), build: build)
        var received = 0
        preload.whenOutcomeReady { if case .empty = $0 { received += 1 } }
        #expect(received == 0)
        build.completion?(.empty)
        #expect(received == 1)
        preload.whenOutcomeReady { if case .empty = $0 { received += 1 } }
        #expect(received == 2)
    }

    @Test("hasReservations is false for nil, empty, empty array and invalid JSON")
    func testHasReservationsFalse() {
        #expect(!NexusEntryPreload.hasReservations(nil))
        #expect(!NexusEntryPreload.hasReservations(""))
        #expect(!NexusEntryPreload.hasReservations("[]"))
        #expect(!NexusEntryPreload.hasReservations("not json"))
    }

    @Test("hasReservations is true for one decodable reservation")
    func testHasReservationsTrue() {
        #expect(NexusEntryPreload.hasReservations(#"[{"productId":1,"bookingId":"b-1"}]"#))
    }

    @Test("storedTimelineFetch with the matching hash reuses the preload and prefetched returns the gate timeline")
    func testCoordinatorReusesPreloadForMatchingHash() {
        let fetch = FetchProbe()
        let preload = preload(hash: "hash-1", reservations: true, reuses: true, fetch: fetch)
        var delivered: TRPTimeline?
        TRPSDKCoordinater.storedTimelineFetch(preload, storedHash: "hash-1")("hash-1") {
            if case .success(let tl) = $0 { delivered = tl }
        }
        #expect(delivered?.tripHash == "hash-1")
        #expect(fetch.calls == 1)
        #expect(TRPSDKCoordinater.prefetched(preload, storedHash: "hash-1")?.tripHash == "hash-1")
    }

    @Test("prefetched returns nil for a different hash")
    func testPrefetchedNilForDifferentHash() {
        let preload = preload(hash: "hash-1", reservations: true, reuses: true, fetch: FetchProbe())
        #expect(TRPSDKCoordinater.prefetched(preload, storedHash: "hash-2") == nil)
    }

    private func itinerary() -> TRPItineraryWithActivities {
        TRPItineraryWithActivities(tripName: "Trip", startDatetime: "2026-10-21 00:00", endDatetime: "2026-10-25 00:00",
                                   uniqueId: "u1", tripianHash: "hash", destinationItems: [], favouriteItems: nil, tripItems: nil)
    }

    @Test("backgroundLoginFailed is false initially and after a successful login, true after a failed one")
    func testBackgroundLoginFailedFlag() {
        let preload = preload(hash: nil, reservations: false, reuses: true, fetch: FetchProbe())
        #expect(!preload.backgroundLoginFailed)
        preload.backgroundLoginFinished(succeeded: true)
        #expect(!preload.backgroundLoginFailed)
        let failing = self.preload(hash: nil, reservations: false, reuses: true, fetch: FetchProbe())
        failing.backgroundLoginFinished(succeeded: false)
        #expect(failing.backgroundLoginFailed)
    }

    @Test("A retry that fails after a failed background login already sees the flag and decides loginFailed")
    func testRetryFailureAfterFailedLoginIsLoginFailed() {
        let fetch = FetchProbe()
        fetch.results = [.failure(TRPErrors.undefined)]
        let preload = preload(hash: "hash-1", reservations: true, reuses: true, fetch: fetch)
        var flagInCompletion: Bool?
        var decision: NexusResumePolicy.Decision?
        preload.fetchStoredTimeline { result in
            flagInCompletion = preload.backgroundLoginFailed
            decision = NexusResumePolicy.decide(fetchResult: result, itinerary: self.itinerary(),
                                                backgroundLoginFailed: preload.backgroundLoginFailed)
        }
        #expect(fetch.calls == 1)
        #expect(decision == nil)
        preload.backgroundLoginFinished(succeeded: false)
        #expect(fetch.calls == 2)
        #expect(flagInCompletion == true)
        #expect(decision == .loginFailed)
    }

    @Test("A retry that fails after a successful background login decides create")
    func testRetryFailureAfterSuccessfulLoginIsCreate() {
        let fetch = FetchProbe()
        fetch.results = [.failure(TRPErrors.undefined)]
        let preload = preload(hash: "hash-1", reservations: true, reuses: true, fetch: fetch)
        var flagInCompletion: Bool?
        var decision: NexusResumePolicy.Decision?
        preload.fetchStoredTimeline { result in
            flagInCompletion = preload.backgroundLoginFailed
            decision = NexusResumePolicy.decide(fetchResult: result, itinerary: self.itinerary(),
                                                backgroundLoginFailed: preload.backgroundLoginFailed)
        }
        preload.backgroundLoginFinished(succeeded: true)
        #expect(flagInCompletion == false)
        #expect(decision == .create)
    }

    @Test("A failed background login whose retry succeeds is not loginFailed")
    func testFailedLoginWithSuccessfulRetryIsNotLoginFailed() {
        let fetch = FetchProbe()
        fetch.results = [.failure(TRPErrors.undefined), .success(makeTimeline())]
        let preload = preload(hash: "hash-1", reservations: true, reuses: true, fetch: fetch)
        var decision: NexusResumePolicy.Decision?
        preload.fetchStoredTimeline { result in
            decision = NexusResumePolicy.decide(fetchResult: result, itinerary: self.itinerary(),
                                                backgroundLoginFailed: preload.backgroundLoginFailed)
        }
        preload.backgroundLoginFinished(succeeded: false)
        #expect(decision != nil)
        #expect(decision != .loginFailed)
    }
}
