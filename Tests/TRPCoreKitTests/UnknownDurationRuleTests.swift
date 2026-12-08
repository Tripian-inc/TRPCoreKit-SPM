import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

/// `TRPUnknownDurationRule` and the places that apply it: a timed item without a known duration is sent with end equal
/// to start, shows its start alone and is a point in time in every schedule calculation.
@MainActor
@Suite("Unknown Duration Rule Tests")
struct UnknownDurationRuleTests {

    private func at(_ value: String) -> Date {
        TRPDateHelper.parseDateTime(value)!
    }

    // MARK: - Display

    @Test func displayShowsTheStartAloneWithoutAnEnd() {
        #expect(TRPUnknownDurationRule.displayText(startTime: "08:00", endTime: nil) == "08:00")
        #expect(TRPUnknownDurationRule.displayText(startTime: "08:00", endTime: "") == "08:00")
    }

    @Test func displayShowsTheStartAloneWhenTheEndEqualsTheStart() {
        #expect(TRPUnknownDurationRule.displayText(startTime: "08:00", endTime: "08:00") == "08:00")
    }

    @Test func displayShowsTheRangeForAKnownDuration() {
        #expect(TRPUnknownDurationRule.displayText(startTime: "08:00", endTime: "09:30") == "08:00 - 09:30")
    }

    @Test func formatTimeRangeFollowsTheRule() {
        #expect(TRPDateHelper.formatTimeRange(fromString: "2025-12-08 08:00", toString: "2025-12-08 08:00") == "08:00")
        #expect(TRPDateHelper.formatTimeRange(fromString: "2025-12-08 08:00", toString: "2025-12-08 09:00") == "08:00 - 09:00")
    }

    private func segment(start: String?, end: String?, type: TRPTimelineSegmentType = .manualPoi) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = type
        segment.startDate = start
        segment.endDate = end
        return segment
    }

    private func item(start: String?, end: String?, type: TRPTimelineSegmentType = .manualPoi) -> TRPMergedTimelineItem {
        TRPMergedTimelineItem(segment: segment(start: start, end: end, type: type), plan: nil, originalSegmentIndex: 0)
    }

    @Test func timeRangeStringShowsTheStartAloneWhenTheEndEqualsTheStart() {
        #expect(item(start: "2025-12-08 08:00", end: "2025-12-08 08:00").timeRangeString == "08:00")
    }

    @Test func timeRangeStringShowsTheStartAloneWithoutAnEnd() {
        #expect(item(start: "2025-12-08 08:00", end: nil).timeRangeString == "08:00")
    }

    @Test func timeRangeStringShowsAKnownRange() {
        #expect(item(start: "2025-12-08 08:00", end: "2025-12-08 09:30").timeRangeString == "08:00 - 09:30")
    }

    @Test func timeRangeStringIsNilWithoutAStart() {
        #expect(item(start: nil, end: nil).timeRangeString == nil)
    }

    @Test func zeroLengthItemHasNoDurationToShow() {
        #expect(item(start: "2025-12-08 08:00", end: "2025-12-08 08:00").duration == nil)
    }

    // MARK: - Submission

    @Test func submittedEndIsTheStartWhenTheEndIsMissing() {
        let start = at("2025-12-08 08:00")
        #expect(TRPUnknownDurationRule.submittedEnd(start: start, end: nil) == start)
        #expect(TRPUnknownDurationRule.submittedEnd(start: "08:00", end: nil) == "08:00")
        #expect(TRPUnknownDurationRule.submittedEnd(start: "08:00", end: "") == "08:00")
        #expect(TRPUnknownDurationRule.submittedEnd(start: "2025-12-08 08:00", end: nil) == "2025-12-08 08:00")
    }

    @Test func submittedEndKeepsAKnownEnd() {
        let start = at("2025-12-08 08:00")
        let end = at("2025-12-08 09:00")
        #expect(TRPUnknownDurationRule.submittedEnd(start: start, end: end) == end)
        #expect(TRPUnknownDurationRule.submittedEnd(start: "08:00", end: "09:00") == "09:00")
    }

    @Test func unknownDurationMeansNoEndOrTheSameMinute() {
        let start = at("2025-12-08 08:00")
        #expect(TRPUnknownDurationRule.isUnknownDuration(start: start, end: nil))
        #expect(TRPUnknownDurationRule.isUnknownDuration(start: start, end: start))
        #expect(TRPUnknownDurationRule.isUnknownDuration(start: start, end: start.addingTimeInterval(30)))
        #expect(!TRPUnknownDurationRule.isUnknownDuration(start: start, end: start.addingTimeInterval(60)))
    }

    @Test func aFullDayIsNotAPointEvenThoughItsClockTimesMatch() {
        let start = at("2025-12-08 08:00")
        #expect(!TRPUnknownDurationRule.isUnknownDuration(start: start, end: at("2025-12-09 08:00")))
    }

    @Test func knownDurationIsKeptWhenOnlyTheStartChanges() {
        let rule = TRPUnknownDurationRule.endKeepingDuration
        #expect(rule("11:00", "2025-12-08 10:00", "2025-12-08 11:30") == "12:30")
    }

    @Test func keptDurationStopsAtTheEndOfTheDay() {
        let rule = TRPUnknownDurationRule.endKeepingDuration
        #expect(rule("23:00", "2025-12-08 10:00", "2025-12-08 11:30") == "23:59")
        #expect(rule("22:00", "2025-12-08 10:00", "2025-12-08 11:59") == "23:59")
        #expect(rule("08:00", "2025-12-08 08:00", "2025-12-09 08:00") == "23:59")
    }

    @Test func pointStaysAPointWhenOnlyTheStartChanges() {
        let rule = TRPUnknownDurationRule.endKeepingDuration
        #expect(rule("11:00", "2025-12-08 10:00", nil) == "11:00")
        #expect(rule("11:00", "2025-12-08 10:00", "2025-12-08 10:00") == "11:00")
        #expect(rule("11:00", nil, "2025-12-08 10:00") == "11:00")
        #expect(rule("11:00", "2025-12-08 10:00", "2025-12-08 09:00") == "11:00")
    }

    // MARK: - Overlap

    @Test func pointOverlapsTheRangeItFallsIn() {
        let point = at("2025-12-08 10:00")
        #expect(TRPUnknownDurationRule.overlaps(start: point, end: point, otherStart: at("2025-12-08 09:00"), otherEnd: at("2025-12-08 11:00")))
        #expect(TRPUnknownDurationRule.overlaps(start: at("2025-12-08 09:00"), end: at("2025-12-08 11:00"), otherStart: point, otherEnd: point))
    }

    @Test func pointAtTheStartOfARangeOverlapsIt() {
        let point = at("2025-12-08 09:00")
        #expect(TRPUnknownDurationRule.overlaps(start: point, end: point, otherStart: point, otherEnd: at("2025-12-08 11:00")))
    }

    @Test func pointAtTheEndOfARangeDoesNotOverlapIt() {
        let point = at("2025-12-08 11:00")
        #expect(!TRPUnknownDurationRule.overlaps(start: point, end: point, otherStart: at("2025-12-08 09:00"), otherEnd: point))
    }

    @Test func pointOutsideARangeDoesNotOverlapIt() {
        let point = at("2025-12-08 12:00")
        #expect(!TRPUnknownDurationRule.overlaps(start: point, end: point, otherStart: at("2025-12-08 09:00"), otherEnd: at("2025-12-08 11:00")))
    }

    @Test func pointsOverlapOnlyInTheSameMinute() {
        let point = at("2025-12-08 10:00")
        let other = at("2025-12-08 10:01")
        #expect(TRPUnknownDurationRule.overlaps(start: point, end: point, otherStart: point, otherEnd: point))
        #expect(!TRPUnknownDurationRule.overlaps(start: point, end: point, otherStart: other, otherEnd: other))
    }

    @Test func rangesThatOnlyTouchDoNotOverlap() {
        #expect(!TRPUnknownDurationRule.overlaps(start: at("2025-12-08 09:00"), end: at("2025-12-08 10:00"),
                                                otherStart: at("2025-12-08 10:00"), otherEnd: at("2025-12-08 11:00")))
        #expect(TRPUnknownDurationRule.overlaps(start: at("2025-12-08 09:00"), end: at("2025-12-08 10:30"),
                                               otherStart: at("2025-12-08 10:00"), otherEnd: at("2025-12-08 11:00")))
    }

    @Test func pointAtMidnightDoesNotWrapToTheNextDay() {
        let midnight = at("2025-12-08 00:00")
        let nextDay = at("2025-12-09 00:00")
        #expect(!TRPUnknownDurationRule.overlaps(start: midnight, end: midnight, otherStart: nextDay, otherEnd: nextDay))
        #expect(!TRPUnknownDurationRule.overlaps(start: nextDay, end: nextDay,
                                                otherStart: at("2025-12-08 22:00"), otherEnd: at("2025-12-08 23:59")))
    }

    // MARK: - Add plan schedule check

    private func slot(_ id: String, _ start: String, _ end: String) -> PlannedTimeSlot {
        PlannedTimeSlot(id: id, title: id, start: at(start), end: at(end), coordinate: nil)
    }

    @Test func pointIsCheckable() {
        let point = at("2025-12-08 10:00")
        #expect(AddPlanScheduleChecker.isCheckable(start: point, end: point))
        #expect(!AddPlanScheduleChecker.isCheckable(start: point, end: point.addingTimeInterval(-60)))
        #expect(!AddPlanScheduleChecker.isCheckable(start: point, end: point.addingTimeInterval(24 * 3600)))
    }

    @Test func overlappingSlotsTreatAPointCandidateAsAPoint() {
        let slots = [slot("range", "2025-12-08 09:00", "2025-12-08 11:00"),
                     slot("point", "2025-12-08 13:00", "2025-12-08 13:00")]
        func ids(_ time: String) -> [String] {
            AddPlanScheduleChecker.overlappingSlots(start: at(time), end: at(time), in: slots).map { $0.id }
        }
        #expect(ids("2025-12-08 09:00") == ["range"])
        #expect(ids("2025-12-08 10:00") == ["range"])
        #expect(ids("2025-12-08 11:00").isEmpty)
        #expect(ids("2025-12-08 13:00") == ["point"])
        #expect(ids("2025-12-08 13:01").isEmpty)
    }

    @Test func overlappingSlotsFindAPointSlotInsideARangeCandidate() {
        let slots = [slot("point", "2025-12-08 10:00", "2025-12-08 10:00")]
        let inside = AddPlanScheduleChecker.overlappingSlots(start: at("2025-12-08 09:00"), end: at("2025-12-08 11:00"), in: slots)
        let after = AddPlanScheduleChecker.overlappingSlots(start: at("2025-12-08 10:00"), end: at("2025-12-08 10:00"), in: [slot("range", "2025-12-08 08:00", "2025-12-08 10:00")])
        #expect(inside.map { $0.id } == ["point"])
        #expect(after.isEmpty)
    }

    // MARK: - Timeline conflicts

    private func makeTimelineViewModel() -> TRPTimelineItineraryViewModel {
        TRPTimelineItineraryViewModel(timeline: TRPTimelineMockData.getMockTimeline())
    }

    @Test func pointWithoutAnEndConflictsWithTheRangeItFallsIn() {
        let point = item(start: "2025-12-08 10:00", end: nil)
        let range = item(start: "2025-12-08 09:00", end: "2025-12-08 11:00")
        makeTimelineViewModel().detectTimeConflicts(items: [point, range])
        #expect(point.hasConflict)
        #expect(range.hasConflict)
    }

    @Test func pointWithEndEqualToStartConflictsWithTheRangeItFallsIn() {
        let point = item(start: "2025-12-08 10:00", end: "2025-12-08 10:00")
        let range = item(start: "2025-12-08 09:00", end: "2025-12-08 11:00")
        makeTimelineViewModel().detectTimeConflicts(items: [point, range])
        #expect(point.hasConflict)
        #expect(range.hasConflict)
    }

    @Test func pointAtTheEndOfARangeDoesNotConflict() {
        let point = item(start: "2025-12-08 11:00", end: "2025-12-08 11:00")
        let range = item(start: "2025-12-08 09:00", end: "2025-12-08 11:00")
        makeTimelineViewModel().detectTimeConflicts(items: [point, range])
        #expect(!point.hasConflict)
        #expect(!range.hasConflict)
    }

    @Test func pointsInTheSameMinuteConflictAndOthersDoNot() {
        let first = item(start: "2025-12-08 10:00", end: nil)
        let second = item(start: "2025-12-08 10:00", end: "2025-12-08 10:00")
        let later = item(start: "2025-12-08 10:30", end: nil)
        makeTimelineViewModel().detectTimeConflicts(items: [first, second, later])
        #expect(first.hasConflict)
        #expect(second.hasConflict)
        #expect(!later.hasConflict)
    }

    @Test func fullDayTicketStaysOutOfConflicts() {
        let ticket = item(start: "2025-12-08 08:00", end: "2025-12-09 08:00")
        let point = item(start: "2025-12-08 10:00", end: nil)
        makeTimelineViewModel().detectTimeConflicts(items: [ticket, point])
        #expect(!ticket.hasConflict)
        #expect(!point.hasConflict)
    }

    // MARK: - Booked activities

    private func tripItem(start: String?, end: String?) -> TRPSegmentActivityItem {
        TRPSegmentActivityItem(activityId: "a1", bookingId: "b1", title: "Tour", imageUrl: nil, description: nil,
                               startDatetime: start, endDatetime: end, coordinate: TRPLocation(lat: 41.38, lon: 2.17),
                               cancellation: nil, adultCount: 1, childCount: 0)
    }

    @Test func bookedProfileWithoutAnEndSendsTheEndEqualToTheStart() {
        let profile = makeTimelineViewModel().createSegmentProfileFromTripItem(tripItem(start: "2025-12-08 10:00", end: nil), tripHash: "hash")
        #expect(profile.startDate == "2025-12-08 10:00")
        #expect(profile.endDate == "2025-12-08 10:00")
        #expect(profile.additionalData?.endDatetime == "2025-12-08 10:00")
    }

    @Test func bookedProfileKeepsAKnownEnd() {
        let profile = makeTimelineViewModel().createSegmentProfileFromTripItem(tripItem(start: "2025-12-08 10:00", end: "2025-12-08 12:00"), tripHash: "hash")
        #expect(profile.endDate == "2025-12-08 12:00")
        #expect(profile.additionalData?.endDatetime == "2025-12-08 12:00")
    }

    @Test func bookedProfileWithoutAStartIsLeftUntouched() {
        let profile = makeTimelineViewModel().createSegmentProfileFromTripItem(tripItem(start: nil, end: nil), tripHash: "hash")
        #expect(profile.startDate == nil)
        #expect(profile.endDate == nil)
    }

    private func itinerary(items: [TRPSegmentActivityItem]) -> TRPItineraryWithActivities {
        TRPItineraryWithActivities(tripName: "Trip", startDatetime: "2025-12-07 00:00", endDatetime: "2025-12-10 23:59",
                                   uniqueId: "u1", tripianHash: nil, destinationItems: [], favouriteItems: nil, tripItems: items)
    }

    @Test func bookingTimelineSegmentWithoutAnEndEndsAtItsStart() throws {
        let profile = itinerary(items: [tripItem(start: "2025-12-08 10:00", end: nil)]).createTimelineProfileFromBookings()
        let booked = try #require(profile.segments.first { $0.segmentType == .bookedActivity })
        #expect(booked.startDate == "2025-12-08 10:00")
        #expect(booked.endDate == "2025-12-08 10:00")
        #expect(booked.additionalData?.endDatetime == "2025-12-08 10:00")
    }

    @Test func bookingTimelineSegmentKeepsAKnownEnd() throws {
        let profile = itinerary(items: [tripItem(start: "2025-12-08 10:00", end: "2025-12-08 12:00")]).createTimelineProfileFromBookings()
        let booked = try #require(profile.segments.first { $0.segmentType == .bookedActivity })
        #expect(booked.endDate == "2025-12-08 12:00")
    }
}
