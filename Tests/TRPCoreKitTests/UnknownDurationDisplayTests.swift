import Foundation
import Testing
import UIKit
import TRPFoundationKit
@testable import TRPCoreKit

/// Start-only time text on the timeline badge, the cell data and the midnight edge of the segment times.
@MainActor
@Suite("Unknown Duration Display Tests")
struct UnknownDurationDisplayTests {

    private func labelTexts(in view: UIView) -> [String] {
        var texts: [String] = []
        if let label = view as? UILabel, let text = label.text { texts.append(text) }
        for subview in view.subviews { texts += labelTexts(in: subview) }
        return texts
    }

    private func badgeTexts(timeText: String) -> [String] {
        let badge = TRPTimelineTimeBadgeView()
        badge.configure(order: 1, timeText: timeText)
        return labelTexts(in: badge)
    }

    private func badgeTexts(start: String?, end: String?) -> [String] {
        guard let timeText = mergedItem(start: start, end: end).timeRangeString else { return [] }
        return badgeTexts(timeText: timeText)
    }

    private func manualPoiCellTexts(start: String?, end: String?) -> [String] {
        let data = ManualPoiCellData(from: mergedItem(start: start, end: end), order: 1)
        let cell = TRPTimelineManualPoiCell(style: .default, reuseIdentifier: nil)
        cell.configure(with: data)
        return labelTexts(in: cell.contentView)
    }

    private func mergedItem(start: String?, end: String?) -> TRPMergedTimelineItem {
        let segment = TRPTimelineSegment()
        segment.segmentType = .manualPoi
        segment.startDate = start
        segment.endDate = end
        return TRPMergedTimelineItem(segment: segment, plan: nil, originalSegmentIndex: 0)
    }

    @Test func badgeShowsTheStartAloneWithAnEmptyEnd() {
        let texts = badgeTexts(start: "2026-06-15 08:00:00", end: nil)
        #expect(texts.contains("08:00"))
        #expect(!texts.contains { $0.contains("-") })
    }

    @Test func badgeShowsTheStartAloneWhenTheEndEqualsTheStart() {
        let texts = badgeTexts(start: "2026-06-15 08:00:00", end: "2026-06-15 08:00:00")
        #expect(texts.contains("08:00"))
        #expect(!texts.contains { $0.contains("08:00 - 08:00") })
    }

    @Test func badgeShowsAKnownRangeUnchanged() {
        #expect(badgeTexts(start: "2026-06-15 08:00:00", end: "2026-06-15 09:30:00").contains("08:00 - 09:30"))
    }

    @Test func badgeShowsTheGivenTextAsIs() {
        #expect(badgeTexts(timeText: "08:00 - 08:00").contains("08:00 - 08:00"))
    }

    @Test func badgeShowsA24HourItemAsAFullRange() {
        let texts = badgeTexts(start: "2026-06-15 08:00:00", end: "2026-06-16 08:00:00")
        #expect(texts.contains("08:00 - 08:00"))
    }

    @Test func badgeShowsAMultiDayItemAsAFullRange() {
        let texts = badgeTexts(start: "2026-06-15 08:00:00", end: "2026-06-18 08:00:00")
        #expect(texts.contains("08:00 - 08:00"))
    }

    @Test func mergedItemOf24HoursReadsAsARange() {
        let item = mergedItem(start: "2026-06-15 08:00:00", end: "2026-06-16 08:00:00")
        #expect(item.timeRangeString == "08:00 - 08:00")
    }

    @Test func manualPoiCellShowsA24HourSegmentAsAFullRange() {
        let texts = manualPoiCellTexts(start: "2026-06-15 08:00:00", end: "2026-06-16 08:00:00")
        #expect(texts.contains("08:00 - 08:00"))
    }

    @Test func manualPoiCellShowsTheStartAloneWhenTheEndEqualsTheStart() {
        let texts = manualPoiCellTexts(start: "2026-06-15 08:00:00", end: "2026-06-15 08:00:00")
        #expect(texts.contains("08:00"))
        #expect(!texts.contains { $0.contains(" - ") })
    }

    @Test func manualPoiCellShowsTheStartAloneWithoutAnEnd() {
        let texts = manualPoiCellTexts(start: "2026-06-15 08:00:00", end: nil)
        #expect(texts.contains("08:00"))
        #expect(!texts.contains { $0.contains(" - ") })
    }

    @Test func manualPoiCellLeavesTheBadgeUnconfiguredWithoutAStart() {
        let texts = manualPoiCellTexts(start: nil, end: nil)
        #expect(!texts.contains { $0.contains(":") })
    }

    @Test func manualPoiCellDataShowsTheStartAloneWithoutAnEnd() {
        let data = ManualPoiCellData(from: mergedItem(start: "2025-12-08 08:00", end: nil), order: 1)
        #expect(data.timeRange == "08:00")
    }

    @Test func manualPoiCellDataShowsTheStartAloneWhenTheEndEqualsTheStart() {
        let data = ManualPoiCellData(from: mergedItem(start: "2025-12-08 08:00", end: "2025-12-08 08:00"), order: 1)
        #expect(data.timeRange == "08:00")
    }

    @Test func manualPoiCellDataKeepsAKnownRange() {
        let data = ManualPoiCellData(from: mergedItem(start: "2025-12-08 08:00", end: "2025-12-08 09:30"), order: 1)
        #expect(data.timeRange == "08:00 - 09:30")
    }

    @Test func manualPoiCellDataIsEmptyWithoutAStart() {
        let data = ManualPoiCellData(from: mergedItem(start: nil, end: nil), order: 1)
        #expect(data.timeRange.isEmpty)
    }

    @Test func rangeEndingAtMidnightIsARangeNotAPoint() {
        let start = Date(timeIntervalSince1970: 1_773_100_800 - 3600)
        let midnight = Date(timeIntervalSince1970: 1_773_100_800)
        #expect(!TRPUnknownDurationRule.isUnknownDuration(start: start, end: midnight))
        #expect(TRPUnknownDurationRule.overlaps(start: start, end: midnight, otherStart: start, otherEnd: midnight))
    }

    @Test func pointAtMidnightDoesNotOverlapARangeEndingThere() {
        let midnight = Date(timeIntervalSince1970: 1_773_100_800)
        let before = midnight.addingTimeInterval(-3600)
        #expect(!TRPUnknownDurationRule.overlaps(start: midnight, end: midnight, otherStart: before, otherEnd: midnight))
    }

    @Test func displayOfAnEndAtMidnightKeepsTheRange() {
        #expect(TRPUnknownDurationRule.displayText(startTime: "23:00", endTime: "00:00") == "23:00 - 00:00")
    }
}
