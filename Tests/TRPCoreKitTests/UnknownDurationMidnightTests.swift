import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

/// End-of-day clamping, date-aware display text and wall-clock minute arithmetic of the unknown-duration rule.
@MainActor
@Suite("Unknown Duration Midnight Tests", .serialized)
struct UnknownDurationMidnightTests {

    private func mergedItem(start: String?, end: String?) -> TRPMergedTimelineItem {
        let segment = TRPTimelineSegment()
        segment.segmentType = .manualPoi
        segment.startDate = start
        segment.endDate = end
        return TRPMergedTimelineItem(segment: segment, plan: nil, originalSegmentIndex: 0)
    }

    private func date(_ zone: String, _ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func addMinutesWithinTheDayIsExact() {
        #expect(TRPDateHelper.addMinutes(toTime: "10:00", minutes: 90) == "11:30")
    }

    @Test func addMinutesPastMidnightStopsAtTheLastMinute() {
        #expect(TRPDateHelper.addMinutes(toTime: "10:00", minutes: 1500) == "23:59")
        #expect(TRPDateHelper.addMinutes(toTime: "23:30", minutes: 90) == "23:59")
    }

    @Test func addMinutesAtTheLastMinuteStaysThere() {
        #expect(TRPDateHelper.addMinutes(toTime: "23:59", minutes: 30) == "23:59")
    }

    @Test func addMinutesBeforeMidnightStopsAtTheFirstMinute() {
        #expect(TRPDateHelper.addMinutes(toTime: "10:00", minutes: -700) == "00:00")
    }

    @Test func addMinutesRejectsUnparseableInput() {
        #expect(TRPDateHelper.addMinutes(toTime: "25:00", minutes: 10) == nil)
        #expect(TRPDateHelper.addMinutes(toTime: "ab", minutes: 10) == nil)
        #expect(TRPDateHelper.addMinutes(toTime: "", minutes: 10) == nil)
    }

    @Test func endKeepingDurationClampsALongItemToTheLastMinute() {
        let end = TRPUnknownDurationRule.endKeepingDuration(newStart: "11:00",
                                                            currentStart: "2025-12-08 10:00",
                                                            currentEnd: "2025-12-09 11:00")
        #expect(end == "23:59")
    }

    @Test func endKeepingDurationMovedToTheLastMinuteStaysThere() {
        let end = TRPUnknownDurationRule.endKeepingDuration(newStart: "23:59",
                                                            currentStart: "2025-12-08 10:00",
                                                            currentEnd: "2025-12-08 11:30")
        #expect(end == "23:59")
    }

    @Test func endKeepingDurationKeepsTheLengthWithinTheDay() {
        let end = TRPUnknownDurationRule.endKeepingDuration(newStart: "11:00",
                                                            currentStart: "2025-12-08 10:00",
                                                            currentEnd: "2025-12-08 11:30")
        #expect(end == "12:30")
    }

    @Test func endKeepingDurationFallsBackToTheStartForAnUnknownLength() {
        #expect(TRPUnknownDurationRule.endKeepingDuration(newStart: "11:00", currentStart: "2025-12-08 10:00", currentEnd: nil) == "11:00")
        #expect(TRPUnknownDurationRule.endKeepingDuration(newStart: "11:00", currentStart: "2025-12-08 10:00", currentEnd: "2025-12-08 10:00") == "11:00")
    }

    @Test func aFullDayItemShowsItsRangeEvenWithTheSameClockTime() {
        #expect(TRPDateHelper.formatTimeRange(fromString: "2025-12-08 08:00", toString: "2025-12-09 08:00") == "08:00 - 08:00")
        #expect(mergedItem(start: "2025-12-08 08:00", end: "2025-12-09 08:00").timeRangeString == "08:00 - 08:00")
    }

    @Test func aMultiDayItemShowsItsRangeEvenWithTheSameClockTime() {
        #expect(TRPDateHelper.formatTimeRange(fromString: "2025-12-08 08:00", toString: "2025-12-11 08:00") == "08:00 - 08:00")
        #expect(mergedItem(start: "2025-12-08 08:00", end: "2025-12-11 08:00").timeRangeString == "08:00 - 08:00")
    }

    @Test func aSameDaySameMinuteItemShowsItsStartAlone() {
        #expect(TRPDateHelper.formatTimeRange(fromString: "2025-12-08 08:00", toString: "2025-12-08 08:00") == "08:00")
        #expect(mergedItem(start: "2025-12-08 08:00", end: "2025-12-08 08:00").timeRangeString == "08:00")
    }

    @Test func secondsDoNotSeparateTheSameMinute() {
        #expect(TRPDateHelper.formatTimeRange(fromString: "2025-12-08 08:00:00", toString: "2025-12-08 08:00:30") == "08:00")
        #expect(mergedItem(start: "2025-12-08 08:00:00", end: "2025-12-08 08:00:30").timeRangeString == "08:00")
    }

    @Test func aMissingEndShowsTheStartAlone() {
        #expect(mergedItem(start: "2025-12-08 08:00", end: nil).timeRangeString == "08:00")
        #expect(TRPUnknownDurationRule.displayText(startDateTime: "2025-12-08 08:00", endDateTime: nil) == "08:00")
    }

    @Test func displayTextByDateTimeCoversTheRuleDirectly() {
        #expect(TRPUnknownDurationRule.displayText(startDateTime: "2025-12-08 08:00", endDateTime: "2025-12-08 09:30") == "08:00 - 09:30")
        #expect(TRPUnknownDurationRule.displayText(startDateTime: "2025-12-08 08:00", endDateTime: "2025-12-09 08:00") == "08:00 - 08:00")
        #expect(TRPUnknownDurationRule.displayText(startDateTime: "2025-12-08 08:00", endDateTime: "2025-12-08 08:00") == "08:00")
        #expect(TRPUnknownDurationRule.displayText(startDateTime: nil, endDateTime: "2025-12-08 08:00") == nil)
    }

    @Test func wallClockMinutesOfTextAreTheSameAcrossDaylightSavingDates() {
        for (from, to) in [("2025-03-30 01:00", "2025-03-30 04:00"),
                           ("2025-10-26 01:00", "2025-10-26 04:00"),
                           ("2025-03-09 01:00", "2025-03-09 04:00")] {
            #expect(TRPDateHelper.wallClockMinutes(of: to)! - TRPDateHelper.wallClockMinutes(of: from)! == 180)
        }
    }

    @Test(arguments: [
        ("America/New_York", 2026, 3, 8),
        ("Europe/Berlin", 2026, 3, 29),
        ("Europe/Berlin", 2026, 10, 25),
        ("America/Mexico_City", 2026, 6, 15),
        ("Europe/Istanbul", 2026, 6, 15)
    ])
    func aTwentyFourHourRangeIs1440WallClockMinutesInItsOwnZone(zone: String, year: Int, month: Int, day: Int) {
        let timeZone = TimeZone(identifier: zone)!
        let start = date(zone, year, month, day, 0, 0)
        let nextDay = Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day + 1))!
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: nextDay)
        let end = date(zone, parts.year!, parts.month!, parts.day!, 0, 0)
        #expect(TRPDateHelper.wallClockMinutes(from: start, to: end, in: timeZone) == 1440, "\(zone)")
    }

    @Test(arguments: [
        ("America/New_York", 2026, 3, 8),
        ("Europe/Berlin", 2026, 3, 29),
        ("Europe/Berlin", 2026, 10, 25),
        ("Europe/Istanbul", 2026, 6, 15)
    ])
    func aOneHourRangeIs60WallClockMinutesInItsOwnZone(zone: String, year: Int, month: Int, day: Int) {
        let timeZone = TimeZone(identifier: zone)!
        let start = date(zone, year, month, day, 5, 0)
        let end = date(zone, year, month, day, 6, 0)
        #expect(TRPDateHelper.wallClockMinutes(from: start, to: end, in: timeZone) == 60, "\(zone)")
    }

    @Test func secondsAreIgnoredByWallClockMinutes() {
        let start = date("Europe/Istanbul", 2026, 6, 15, 10, 0).addingTimeInterval(30)
        let end = date("Europe/Istanbul", 2026, 6, 15, 11, 30).addingTimeInterval(59)
        #expect(TRPDateHelper.wallClockMinutes(from: start, to: end, in: TimeZone(identifier: "Europe/Istanbul")!) == 90)
    }

    @Test func wallClockMinutesCrossMonthYearAndLeapDayBoundaries() {
        func difference(_ from: String, _ to: String) -> Int {
            TRPDateHelper.wallClockMinutes(of: to)! - TRPDateHelper.wallClockMinutes(of: from)!
        }
        #expect(difference("2025-12-31 23:00", "2026-01-01 01:00") == 120)
        #expect(difference("2024-02-28 12:00", "2024-03-01 12:00") == 2880)
        #expect(difference("2025-02-28 12:00", "2025-03-01 12:00") == 1440)
        #expect(difference("2025-12-08 10:00", "2025-12-09 11:00") == 1500)
    }

    @Test func wallClockMinutesAcceptSecondsAndEpochAnchor() {
        #expect(TRPDateHelper.wallClockMinutes(of: "1970-01-01 00:00") == 0)
        #expect(TRPDateHelper.wallClockMinutes(of: "1970-01-02 00:01:59") == 1441)
    }

    @Test func endKeepingDurationAcrossADaylightSavingDateKeepsTheClockLength() {
        let end = TRPUnknownDurationRule.endKeepingDuration(newStart: "05:00",
                                                            currentStart: "2025-03-30 01:00",
                                                            currentEnd: "2025-03-30 04:00")
        #expect(end == "08:00")
    }

    @Test func wallClockMinutesRejectInvalidInput() {
        #expect(TRPDateHelper.wallClockMinutes(of: "2025-13-01 10:00") == nil)
        #expect(TRPDateHelper.wallClockMinutes(of: "2025-12-01 24:00") == nil)
        #expect(TRPDateHelper.wallClockMinutes(of: nil) == nil)
        #expect(TRPDateHelper.wallClockMinutes(of: "") == nil)
    }

    @Test func minuteOfDayParsesAndValidatesClockTimes() {
        #expect(TRPDateHelper.minuteOfDay("00:00") == 0)
        #expect(TRPDateHelper.minuteOfDay("23:59") == 1439)
        #expect(TRPDateHelper.minuteOfDay("10:30:45") == 630)
        #expect(TRPDateHelper.minuteOfDay("24:00") == nil)
        #expect(TRPDateHelper.minuteOfDay("10:60") == nil)
        #expect(TRPDateHelper.minuteOfDay("10") == nil)
    }
}
