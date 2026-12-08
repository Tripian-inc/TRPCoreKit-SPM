import Foundation
import Testing
@testable import TRPCoreKit

private let base = Date(timeIntervalSince1970: 1_800_000_000)

private func at(_ minutes: Int) -> Date { base.addingTimeInterval(TimeInterval(minutes * 60)) }

private func slot(_ id: String, _ startMin: Int, _ endMin: Int) -> PlannedTimeSlot {
    PlannedTimeSlot(id: id, title: id, start: at(startMin), end: at(endMin), coordinate: nil)
}

@Suite("Add Plan Added Time Slots Tests")
struct AddPlanAddedTimeSlotsTests {

    @Test func mergedAppendsRecordedSlotToEmptyBase() {
        let store = AddPlanAddedTimeSlots()
        store.record(slot("a", 0, 60), dayKey: "2026-12-01")
        let merged = store.merged(into: [:])
        #expect(merged["2026-12-01"]?.map(\.id) == ["a"])
    }

    @Test func mergedKeepsBaseSlotsAndAppendsRecordedAfterThem() {
        let store = AddPlanAddedTimeSlots()
        store.record(slot("new", 120, 180), dayKey: "d1")
        let merged = store.merged(into: ["d1": [slot("old", 0, 60)], "d2": [slot("other", 0, 30)]])
        #expect(merged["d1"]?.map(\.id) == ["old", "new"])
        #expect(merged["d2"]?.map(\.id) == ["other"])
    }

    @Test func mergedSkipsRecordedSlotWithSameStartAndEnd() {
        let store = AddPlanAddedTimeSlots()
        store.record(slot("recorded", 0, 60), dayKey: "d1")
        let merged = store.merged(into: ["d1": [slot("fromTimeline", 0, 60)]])
        #expect(merged["d1"]?.map(\.id) == ["fromTimeline"])
    }

    @Test func mergedKeepsRecordedSlotWhenOnlyStartMatches() {
        let store = AddPlanAddedTimeSlots()
        store.record(slot("recorded", 0, 90), dayKey: "d1")
        let merged = store.merged(into: ["d1": [slot("fromTimeline", 0, 60)]])
        #expect(merged["d1"]?.count == 2)
    }

    @Test func mergedKeepsRecordedSlotWhenSameTimesAreOnAnotherDay() {
        let store = AddPlanAddedTimeSlots()
        store.record(slot("recorded", 0, 60), dayKey: "d2")
        let merged = store.merged(into: ["d1": [slot("fromTimeline", 0, 60)]])
        #expect(merged["d2"]?.map(\.id) == ["recorded"])
        #expect(merged["d1"]?.map(\.id) == ["fromTimeline"])
    }

    @Test func mergedDoesNotCreateEmptyDayWhenAllSlotsAreDuplicates() {
        let store = AddPlanAddedTimeSlots()
        store.record(slot("recorded", 0, 60), dayKey: "d9")
        let merged = store.merged(into: ["d9": [slot("x", 0, 60)]])
        #expect(merged["d9"]?.count == 1)
    }

    @Test func settleClearsWhenStatusIsNil() {
        let store = AddPlanAddedTimeSlots()
        store.record(slot("a", 0, 60), dayKey: "d1")
        store.settle(after: nil)
        #expect(store.merged(into: [:]).isEmpty)
    }

    @Test func settleClearsForIdleCompletedAndFailed() {
        let statuses: [TRPTimelineRefreshStatus] = [.idle, .completed, .failed(NSError(domain: "t", code: 1))]
        for status in statuses {
            let store = AddPlanAddedTimeSlots()
            store.record(slot("a", 0, 60), dayKey: "d1")
            store.settle(after: status)
            #expect(store.merged(into: [:]).isEmpty)
        }
    }

    @Test func settleKeepsSlotsWhileRefreshing() {
        let store = AddPlanAddedTimeSlots()
        store.record(slot("a", 0, 60), dayKey: "d1")
        store.settle(after: .refreshing)
        #expect(store.merged(into: [:])["d1"]?.map(\.id) == ["a"])
    }
}
