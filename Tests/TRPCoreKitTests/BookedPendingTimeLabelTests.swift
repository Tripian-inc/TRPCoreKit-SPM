import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

/// A booked activity whose host time is still pending is labelled as flexible on the timeline and map cards.
@MainActor
@Suite("Booked Pending Time Label Tests", .serialized)
struct BookedPendingTimeLabelTests {

    private let flexibleLabel = TimelineLocalizationKeys.localized(TimelineLocalizationKeys.flexibleShort)

    private func segment(type: TRPTimelineSegmentType, start: String, end: String?, duration: Double?) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = type
        segment.startDate = start
        segment.endDate = end
        segment.additionalData = TRPSegmentActivityItem(activityId: "a1", bookingId: nil, title: "Tour", imageUrl: nil,
                                                        description: nil, startDatetime: start, endDatetime: end,
                                                        coordinate: TRPLocation(lat: 28.1, lon: -16.6), cancellation: nil,
                                                        adultCount: 2, childCount: 0, duration: duration)
        return segment
    }

    private func merged(_ segment: TRPTimelineSegment) -> TRPMergedTimelineItem {
        TRPMergedTimelineItem(segment: segment, plan: nil, originalSegmentIndex: 0)
    }

    private func bookedCellData(_ item: TRPMergedTimelineItem) -> BookedActivityCellData? {
        if case .bookedActivity(let data) = TimelineCellType.from(item, order: 1) { return data }
        return nil
    }

    @Test func bookedPlaceholderFullDayHasNoRangeString() {
        let item = merged(segment(type: .bookedActivity, start: "2026-03-10 00:00:00", end: "2026-03-10 23:59:00", duration: -1))
        #expect(item.isBookedTimePending)
        #expect(item.timeRangeString == nil)
    }

    @Test func bookedPlaceholderZeroRangeHasNoRangeString() {
        let item = merged(segment(type: .bookedActivity, start: "2026-03-10 00:00:00", end: "2026-03-10 00:00:00", duration: -1))
        #expect(item.isBookedTimePending)
        #expect(item.timeRangeString == nil)
    }

    @Test func bookedPendingCardShowsTheFlexibleLabel() {
        for end in ["2026-03-10 23:59:00", "2026-03-10 00:00:00"] {
            let item = merged(segment(type: .bookedActivity, start: "2026-03-10 00:00:00", end: end, duration: -1))
            let data = BookedActivityCellData(from: item, order: 1)
            #expect(data.timeRange == flexibleLabel)
            #expect(data.timeRange != "--:--")
            #expect(!data.timeRange.isEmpty)
        }
    }

    @Test func bookedPendingStaysABookedCellType() {
        let item = merged(segment(type: .bookedActivity, start: "2026-03-10 00:00:00", end: "2026-03-10 23:59:00", duration: -1))
        #expect(bookedCellData(item)?.timeRange == flexibleLabel)
        if case .flexibleActivity = TimelineCellType.from(item, order: 1) {
            Issue.record("booked pending item mapped to flexibleActivity")
        }
    }

    @Test func bookedPendingMapCardUsesTheSameLabelAsTheTimelineCard() {
        let pending = segment(type: .bookedActivity, start: "2026-03-10 00:00:00", end: "2026-03-10 23:59:00", duration: -1)
        let display = TRPMapDisplayItem.activity(pending)
        #expect(display.isFlexibleActivity)
        let cardLabel = BookedActivityCellData(from: merged(pending), order: 1).timeRange
        #expect(cardLabel == flexibleLabel)
    }

    @Test func bookedWithAKnownRangeKeepsItsRange() {
        let item = merged(segment(type: .bookedActivity, start: "2026-03-10 10:00:00", end: "2026-03-10 12:00:00", duration: 120))
        #expect(!item.isBookedTimePending)
        #expect(item.timeRangeString == "10:00 - 12:00")
        #expect(BookedActivityCellData(from: item, order: 1).timeRange == "10:00 - 12:00")
        #expect(!TRPMapDisplayItem.activity(item.segment).isFlexibleActivity)
    }

    @Test func bookedWithOnlyAStartKeepsItsStart() {
        let item = merged(segment(type: .bookedActivity, start: "2026-03-10 09:30:00", end: nil, duration: nil))
        #expect(!item.isBookedTimePending)
        #expect(item.timeRangeString == "09:30")
        #expect(BookedActivityCellData(from: item, order: 1).timeRange == "09:30")
    }

    @Test func bookedFullDayWithAKnownDurationIsNotPending() {
        let item = merged(segment(type: .bookedActivity, start: "2026-03-10 00:00:00", end: "2026-03-10 23:59:00", duration: 600))
        #expect(!item.isBookedTimePending)
        #expect(item.timeRangeString == "00:00 - 23:59")
        #expect(BookedActivityCellData(from: item, order: 1).timeRange == "00:00 - 23:59")
        #expect(!TRPMapDisplayItem.activity(item.segment).isFlexibleActivity)
    }

    @Test func reservedPlaceholderStillMapsToFlexibleActivity() {
        let item = merged(segment(type: .reservedActivity, start: "2026-03-10 00:00:00", end: "2026-03-10 23:59:00", duration: -1))
        #expect(!item.isBookedTimePending)
        guard case .flexibleActivity = TimelineCellType.from(item, order: 1) else {
            Issue.record("reserved placeholder did not map to flexibleActivity")
            return
        }
    }
}
