import Foundation
import Testing
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// `TRPSDKCoordinater.storedPlanIsReachable` completion contract.
@Suite("Nexus Pending Only Entry Tests")
struct NexusPendingOnlyEntryTests {

    private func makeTimeline() -> TRPTimeline {
        let city = TRPCity(id: 1, name: "City1", coordinate: TRPLocation(lat: 1, lon: 2))
        return TRPTimeline(id: 1, tripHash: "hash-1", tripProfile: TRPTimelineProfile(), city: city, plans: [], segments: nil)
    }

    private final class Probe: @unchecked Sendable {
        var hashes: [String] = []
    }

    private func check(_ result: Result<TRPTimeline, Error>, hash: String = "hash-1") async -> (Bool, Bool, [String]) {
        let probe = Probe()
        return await withCheckedContinuation { continuation in
            TRPSDKCoordinater.storedPlanIsReachable(
                tripHash: hash,
                fetchTimeline: { requested, completion in
                    probe.hashes.append(requested)
                    DispatchQueue.global().async { completion(result) }
                },
                completion: { reachable in
                    continuation.resume(returning: (reachable, Thread.isMainThread, probe.hashes))
                })
        }
    }

    @Test("A successful fetch is reachable, completes on main and fetches the given hash once")
    func testSuccessIsReachable() async {
        let (reachable, onMain, hashes) = await check(.success(makeTimeline()), hash: "hash-1")
        #expect(reachable)
        #expect(onMain)
        #expect(hashes == ["hash-1"])
    }

    @Test("A failed fetch is not reachable and completes on main",
          arguments: [URLError(.notConnectedToInternet) as Error,
                      NSError(domain: TRPErrors.errorDomain, code: 404) as Error])
    func testFailureIsNotReachable(error: Error) async {
        let (reachable, onMain, hashes) = await check(.failure(error))
        #expect(!reachable)
        #expect(onMain)
        #expect(hashes == ["hash-1"])
    }

    private final class Deliveries: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [(Bool, Bool)] = []
        func add(_ reachable: Bool) {
            lock.lock(); values.append((reachable, Thread.isMainThread)); lock.unlock()
        }
        var all: [(Bool, Bool)] { lock.lock(); defer { lock.unlock() }; return values }
    }

    @Test("A success followed by a failure completes once with true on main")
    func testSuccessThenFailureCompletesOnce() async {
        let deliveries = Deliveries()
        let timeline = makeTimeline()
        TRPSDKCoordinater.storedPlanIsReachable(
            tripHash: "hash-1",
            fetchTimeline: { _, completion in
                completion(.success(timeline))
                completion(.failure(URLError(.notConnectedToInternet)))
            },
            completion: { deliveries.add($0) })
        try? await Task.sleep(nanoseconds: 500_000_000)
        let all = deliveries.all
        #expect(all.count == 1)
        #expect(all.first?.0 == true)
        #expect(all.first?.1 == true)
    }

    @Test("A fetcher that never answers completes once with false on main after the timeout")
    func testTimeoutCompletesOnceWithFalse() async {
        let deliveries = Deliveries()
        TRPSDKCoordinater.storedPlanIsReachable(
            tripHash: "hash-1",
            timeout: 0.1,
            fetchTimeline: { _, _ in },
            completion: { deliveries.add($0) })
        try? await Task.sleep(nanoseconds: 700_000_000)
        let all = deliveries.all
        #expect(all.count == 1)
        #expect(all.first?.0 == false)
        #expect(all.first?.1 == true)
    }
}
