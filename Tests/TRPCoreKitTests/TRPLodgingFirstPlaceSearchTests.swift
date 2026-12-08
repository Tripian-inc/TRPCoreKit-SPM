import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private struct Item: Equatable {
    let id: String
}

private func items(_ ids: String...) -> [Item] { ids.map(Item.init) }

private final class StubRequests {
    struct Call {
        let text: String
        let types: [String]
        let southWest: TRPLocation?
        let northEast: TRPLocation?
        let completion: (Any?, NSError?) -> Void
    }
    var calls: [Call] = []

    var request: TRPLodgingFirstPlaceSearch.AutocompleteRequest {
        return { [self] _, text, sw, ne, types, completion in
            calls.append(Call(text: text, types: types, southWest: sw, northEast: ne, completion: completion))
        }
    }

    func answerAll(error: NSError? = nil, from index: Int = 0) {
        for call in calls[index...] { call.completion(nil, error) }
    }
}

private func drainMain() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.main.async { continuation.resume() }
    }
}

private let failure = NSError(domain: "t", code: 7)

@Suite("Lodging First Place Search Tests", .serialized)
struct TRPLodgingFirstPlaceSearchTests {

    @Test func combineListsLodgingFirstThenNewUnfiltered() throws {
        let result = TRPLodgingFirstPlaceSearch.combine(
            lodging: .success(items("l1", "l2")), unfiltered: .success(items("u1", "l2", "u2")), id: \.id)
        #expect(try result.get() == items("l1", "l2", "u1", "u2"))
    }

    @Test func combineDoesNotCapResults() throws {
        let many = (0..<60).map { Item(id: "u\($0)") }
        let result = TRPLodgingFirstPlaceSearch.combine(lodging: .success(items("l")), unfiltered: .success(many), id: \.id)
        #expect(try result.get().count == 61)
    }

    @Test func combineUsesUnfilteredWhenLodgingFails() throws {
        let result = TRPLodgingFirstPlaceSearch.combine(lodging: .failure(failure), unfiltered: .success(items("u")), id: \.id)
        #expect(try result.get() == items("u"))
    }

    @Test func combineUsesLodgingWhenUnfilteredFails() throws {
        let result = TRPLodgingFirstPlaceSearch.combine(lodging: .success(items("l")), unfiltered: .failure(failure), id: \.id)
        #expect(try result.get() == items("l"))
    }

    @Test func combineFailsOnlyWhenBothFail() {
        let result: Result<[Item], Error> = TRPLodgingFirstPlaceSearch.combine(
            lodging: .failure(failure), unfiltered: .failure(failure), id: \.id)
        if case .success = result { Issue.record("expected failure") }
    }

    @Test func mergeDeduplicatesWithinAndAcrossLists() {
        let merged = TRPLodgingFirstPlaceSearch.merge(items("a", "a"), items("a", "b", "b"), id: \.id)
        #expect(merged.map(\.id) == ["a", "a", "b"])
    }

    @Test func searchFiresLodgingAndUnfilteredRequestsWithSameTextAndBox() {
        let stub = StubRequests()
        let search = TRPLodgingFirstPlaceSearch(request: stub.request)
        let sw = TRPLocation(lat: 1, lon: 2)
        let ne = TRPLocation(lat: 3, lon: 4)
        search.search(key: "k", text: "hotel", southWest: sw, northEast: ne) { _ in }
        #expect(stub.calls.count == 2)
        #expect(stub.calls.map(\.types) == [["lodging"], []])
        #expect(stub.calls.allSatisfy { $0.text == "hotel" && $0.southWest?.lat == 1 && $0.northEast?.lon == 4 })
        #expect(search.isSearching)
    }

    @Test func completionRunsOnceOnMainAfterBothAnswered() async {
        let stub = StubRequests()
        let search = TRPLodgingFirstPlaceSearch(request: stub.request)
        var deliveries: [Bool] = []
        search.search(key: "k", text: "x", southWest: nil, northEast: nil) { result in
            if case .success = result { deliveries.append(Thread.isMainThread) }
        }
        stub.calls[0].completion(nil, nil)
        await drainMain()
        #expect(deliveries.isEmpty)
        #expect(search.isSearching)
        stub.calls[1].completion(nil, nil)
        await drainMain()
        #expect(deliveries == [true])
        #expect(!search.isSearching)
    }

    @Test func completionFailsWhenBothRequestsFail() async {
        let stub = StubRequests()
        let search = TRPLodgingFirstPlaceSearch(request: stub.request)
        var failed = false
        search.search(key: "k", text: "x", southWest: nil, northEast: nil) { result in
            if case .failure = result { failed = true }
        }
        stub.answerAll(error: failure)
        await drainMain()
        #expect(failed)
    }

    @Test func completionSucceedsWhenOnlyOneRequestFails() async {
        let stub = StubRequests()
        let search = TRPLodgingFirstPlaceSearch(request: stub.request)
        var succeeded = false
        search.search(key: "k", text: "x", southWest: nil, northEast: nil) { result in
            if case .success = result { succeeded = true }
        }
        stub.calls[0].completion(nil, failure)
        stub.calls[1].completion(nil, nil)
        await drainMain()
        #expect(succeeded)
    }

    @Test func newSearchDropsTheSupersededSearchCompletion() async {
        let stub = StubRequests()
        let search = TRPLodgingFirstPlaceSearch(request: stub.request)
        var first = 0
        var second = 0
        search.search(key: "k", text: "a", southWest: nil, northEast: nil) { _ in first += 1 }
        search.search(key: "k", text: "ab", southWest: nil, northEast: nil) { _ in second += 1 }
        stub.answerAll()
        await drainMain()
        #expect(first == 0)
        #expect(second == 1)
        #expect(!search.isSearching)
    }

    @Test func cancelDropsTheInFlightSearch() async {
        let stub = StubRequests()
        let search = TRPLodgingFirstPlaceSearch(request: stub.request)
        var delivered = 0
        search.search(key: "k", text: "a", southWest: nil, northEast: nil) { _ in delivered += 1 }
        search.cancel()
        #expect(!search.isSearching)
        stub.answerAll()
        await drainMain()
        #expect(delivered == 0)
    }
}
