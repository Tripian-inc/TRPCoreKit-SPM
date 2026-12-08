import Foundation
import Testing
import TRPRestKit
@testable import TRPCoreKit

/// `TRPUserTimelineRemoteApi.fetchTimeline(from:)` completes at most once and maps responses through the injected request.
@Suite("User Timeline Remote Api Fetch Tests")
struct TRPUserTimelineRemoteApiFetchTests {

    private final class Outcomes: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [UserTimelineResultsValue] = []
        func add(_ result: UserTimelineResultsValue) {
            lock.lock(); results.append(result); lock.unlock()
        }
        var all: [UserTimelineResultsValue] { lock.lock(); defer { lock.unlock() }; return results }
    }

    private func makeModel() throws -> TRPTimelineModel {
        let json = #"{"id":5,"tripHash":"hash-5","city":{"id":7,"name":"City7"},"plans":[]}"#
        return try JSONDecoder().decode(TRPTimelineModel.self, from: Data(json.utf8))
    }

    private func makeApi(_ emit: @escaping (TRPRestKit.CompletionHandlerWithPagination) -> Void) -> TRPUserTimelineRemoteApi {
        let api = TRPUserTimelineRemoteApi()
        api.getUpcomingTimelines = { _, handler in emit(handler) }
        return api
    }

    private func fetch(_ emit: @escaping (TRPRestKit.CompletionHandlerWithPagination) -> Void) async -> [UserTimelineResultsValue] {
        let api = makeApi(emit)
        let outcomes = Outcomes()
        api.fetchTimeline(from: "2026-01-01") { outcomes.add($0) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        return outcomes.all
    }

    @Test("Success followed by an error completes once with the timeline")
    func testSuccessThenErrorCompletesOnceWithSuccess() async throws {
        let model = try makeModel()
        let results = await fetch { handler in
            handler([model], nil, nil)
            handler(nil, NSError(domain: "test", code: 1), nil)
        }
        #expect(results.count == 1)
        guard case .success(let timelines)? = results.first else {
            Issue.record("expected success")
            return
        }
        #expect(timelines.count == 1)
        #expect(timelines.first?.tripHash == "hash-5")
    }

    @Test("Error followed by a success completes once with the failure")
    func testErrorThenSuccessCompletesOnceWithFailure() async throws {
        let model = try makeModel()
        let results = await fetch { handler in
            handler(nil, NSError(domain: "test", code: 1), nil)
            handler([model], nil, nil)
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
        let results = await fetch { handler in handler(nil, nil, nil) }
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
        let results = await fetch { handler in handler("not a timeline", nil, nil) }
        #expect(results.count == 1)
        guard case .failure(let error)? = results.first else {
            Issue.record("expected failure")
            return
        }
        #expect((error as NSError).domain == (TRPErrors.emptyDataOrParserError as NSError).domain)
        #expect((error as NSError).code == (TRPErrors.emptyDataOrParserError as NSError).code)
    }

    @Test("An empty list succeeds with no timelines")
    func testEmptyListSucceedsWithNoTimelines() async {
        let results = await fetch { handler in handler([TRPTimelineModel](), nil, nil) }
        #expect(results.count == 1)
        guard case .success(let timelines)? = results.first else {
            Issue.record("expected success")
            return
        }
        #expect(timelines.isEmpty)
    }

    @Test("The upcoming-timeline use case delivers once when a success is followed by an error",
          .enabled(if: ReachabilityUseCases.shared.isOnline))
    func testUseCaseDeliversOnceWhenOnline() async throws {
        let model = try makeModel()
        let api = makeApi { handler in
            handler([model], nil, nil)
            handler(nil, NSError(domain: "test", code: 1), nil)
        }
        let useCases = TRPUserTimelineUseCases(repository: TRPUserTimelineRepository(remoteApi: api))
        let outcomes = Outcomes()
        useCases.executeUpcomingTimeline { outcomes.add($0) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(outcomes.all.count == 1)
    }
}
