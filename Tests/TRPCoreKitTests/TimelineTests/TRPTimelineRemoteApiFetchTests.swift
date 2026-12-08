import Foundation
import Testing
import TRPRestKit
@testable import TRPCoreKit

/// `TRPTimelineRemoteApi.fetchTimeline` completes exactly once and maps responses through the injected request.
@Suite("Timeline Remote Api Fetch Tests")
struct TRPTimelineRemoteApiFetchTests {

    private final class Outcomes: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [TimelineResultValue] = []
        func add(_ result: TimelineResultValue) {
            lock.lock(); results.append(result); lock.unlock()
        }
        var all: [TimelineResultValue] { lock.lock(); defer { lock.unlock() }; return results }
    }

    private func makeModel() throws -> TRPTimelineModel {
        let json = #"{"id":5,"tripHash":"hash-5","city":{"id":7,"name":"City7"},"plans":[]}"#
        return try JSONDecoder().decode(TRPTimelineModel.self, from: Data(json.utf8))
    }

    private func fetch(_ emit: @escaping (TRPRestKit.CompletionHandler) -> Void) async -> [TimelineResultValue] {
        let api = TRPTimelineRemoteApi()
        api.getTimeline = { _, handler in emit(handler) }
        let outcomes = Outcomes()
        api.fetchTimeline(tripHash: "hash-5") { outcomes.add($0) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        return outcomes.all
    }

    @Test("Success followed by an error completes once with the timeline")
    func testSuccessThenErrorCompletesOnceWithSuccess() async throws {
        let model = try makeModel()
        let results = await fetch { handler in
            handler(model, nil)
            handler(nil, NSError(domain: "test", code: 1))
        }
        #expect(results.count == 1)
        guard case .success(let timeline)? = results.first else {
            Issue.record("expected success")
            return
        }
        #expect(timeline.id == 5)
        #expect(timeline.tripHash == "hash-5")
        #expect(timeline.city.id == 7)
    }

    @Test("Error followed by a success completes once with the failure")
    func testErrorThenSuccessCompletesOnceWithFailure() async throws {
        let model = try makeModel()
        let results = await fetch { handler in
            handler(nil, NSError(domain: "test", code: 1))
            handler(model, nil)
        }
        #expect(results.count == 1)
        guard case .failure(let error)? = results.first else {
            Issue.record("expected failure")
            return
        }
        #expect((error as NSError).domain == "test")
    }

    @Test("A response without result or error fails with the parser error")
    func testNilResultFailsWithParserError() async {
        let results = await fetch { handler in handler(nil, nil) }
        #expect(results.count == 1)
        guard case .failure(let error)? = results.first else {
            Issue.record("expected failure")
            return
        }
        #expect((error as NSError).domain == (TRPErrors.emptyDataOrParserError as NSError).domain)
        #expect((error as NSError).code == (TRPErrors.emptyDataOrParserError as NSError).code)
    }

    @Test("A result of another type fails with the parser error")
    func testForeignResultFailsWithParserError() async {
        let results = await fetch { handler in handler("not a timeline", nil) }
        #expect(results.count == 1)
        guard case .failure(let error)? = results.first else {
            Issue.record("expected failure")
            return
        }
        #expect((error as NSError).code == (TRPErrors.emptyDataOrParserError as NSError).code)
    }
}
