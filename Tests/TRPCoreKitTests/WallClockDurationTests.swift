import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

/// Item duration and the schedule-check range limit are measured in wall-clock minutes parsed from the item's text.
@MainActor
@Suite("Wall Clock Duration Tests")
struct WallClockDurationTests {

    private func item(start: String?, end: String?) -> TRPMergedTimelineItem {
        let segment = TRPTimelineSegment()
        segment.segmentType = .manualPoi
        segment.startDate = start
        segment.endDate = end
        return TRPMergedTimelineItem(segment: segment, plan: nil, originalSegmentIndex: 0)
    }

    private func date(_ text: String) throws -> Date {
        try #require(TRPDateHelper.parseDateTime(text))
    }

    @Test func aNinetyMinuteItemHasADurationOf90() {
        #expect(item(start: "2026-06-15 10:00:00", end: "2026-06-15 11:30:00").duration == 90)
    }

    @Test func secondsAreDroppedFromTheDuration() {
        #expect(item(start: "2026-06-15 10:00:30", end: "2026-06-15 11:30:00").duration == 90)
    }

    @Test func aTwentyFourHourItemHasADurationOf1440() {
        #expect(item(start: "2026-06-15 08:00:00", end: "2026-06-16 08:00:00").duration == 1440)
    }

    @Test func aPointItemHasNoDuration() {
        #expect(item(start: "2026-06-15 08:00:00", end: "2026-06-15 08:00:00").duration == nil)
    }

    @Test func anItemWithoutAnEndHasNoDuration() {
        #expect(item(start: "2026-06-15 08:00:00", end: nil).duration == nil)
    }

    @Test func aRangeOf23Hours59MinutesIsCheckable() throws {
        #expect(AddPlanScheduleChecker.isCheckable(start: try date("2026-06-15 00:00:00"), end: try date("2026-06-15 23:59:00")))
    }

    @Test func aRangeOfExactly24HoursIsNotCheckable() throws {
        #expect(AddPlanScheduleChecker.isCheckable(start: try date("2026-06-15 08:00:00"), end: try date("2026-06-16 08:00:00")) == false)
    }

    @Test func aPointInTimeIsCheckable() throws {
        let point = try date("2026-06-15 08:00:00")
        #expect(AddPlanScheduleChecker.isCheckable(start: point, end: point))
    }

    @Test func anEndBeforeTheStartIsNotCheckable() throws {
        #expect(AddPlanScheduleChecker.isCheckable(start: try date("2026-06-15 09:00:00"), end: try date("2026-06-15 08:00:00")) == false)
    }

    @Test func theMaximumCheckableMinutesIsOneDay() {
        #expect(AddPlanScheduleChecker.maximumCheckableMinutes == 1440)
    }
}
