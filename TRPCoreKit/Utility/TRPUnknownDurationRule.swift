//
//  TRPUnknownDurationRule.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// The single rule for a timed item whose duration is unknown: it is sent with its end equal to its start,
/// shows its start time alone, and counts as a point in time in every schedule calculation.
/// An item with no time at all stays a flexible item and is not covered here.
enum TRPUnknownDurationRule {

    /// True when `end` is missing or falls in the same minute as `start`.
    static func isUnknownDuration(start: Date, end: Date?) -> Bool {
        guard let end = end else { return true }
        return minuteIndex(of: start) == minuteIndex(of: end)
    }

    /// The end to send to the backend: `end` itself, or `start` when there is none.
    static func submittedEnd(start: Date, end: Date?) -> Date {
        return end ?? start
    }

    /// The end to send to the backend for datetime or "HH:mm" strings: `end` itself, or `start` when it is missing or empty.
    static func submittedEnd(start: String, end: String?) -> String {
        guard let end = end, !end.isEmpty else { return start }
        return end
    }

    /// The end ("HH:mm") to send when only the start of a saved item changes to `newStart`: min(new start + the item's
    /// current length, 23:59), or the new start itself when that length is unknown. The length is taken from the
    /// wall-clock digits of `currentStart` and `currentEnd` ("yyyy-MM-dd HH:mm[:ss]"), so no time zone or DST applies.
    static func endKeepingDuration(newStart: String, currentStart: String?, currentEnd: String?) -> String {
        guard let start = TRPDateHelper.wallClockMinutes(of: currentStart),
              let end = TRPDateHelper.wallClockMinutes(of: currentEnd),
              end > start,
              let newEnd = TRPDateHelper.addMinutes(toTime: newStart, minutes: end - start) else { return newStart }
        return newEnd
    }

    /// The time text when only clock times are known: "start - end", or the start alone when the end is
    /// missing, empty or shows the same clock time as the start. Callers holding full datetimes use
    /// `displayText(startDateTime:endDateTime:)` or `displayText(start:end:clockTime:)` instead.
    static func displayText(startTime: String, endTime: String?) -> String {
        guard let endTime = endTime, !endTime.isEmpty, endTime != startTime else { return startTime }
        return rangeText(startTime, endTime)
    }

    /// The time text for "yyyy-MM-dd HH:mm[:ss]" values: the start alone when the end is missing or falls on the same
    /// day and minute, otherwise "start - end", so an item lasting a whole day or more keeps its range.
    /// Nil without a readable start time.
    static func displayText(startDateTime: String?, endDateTime: String?) -> String? {
        guard let startTime = TRPDateHelper.extractTimeString(startDateTime) else { return nil }
        guard let endTime = TRPDateHelper.extractTimeString(endDateTime) else { return startTime }
        guard let start = TRPDateHelper.wallClockMinutes(of: startDateTime),
              let end = TRPDateHelper.wallClockMinutes(of: endDateTime) else {
            return displayText(startTime: startTime, endTime: endTime)
        }
        return start == end ? startTime : rangeText(startTime, endTime)
    }

    /// The time text for two instants, each shown through `clockTime`: the start alone when the end is missing or in
    /// the same minute, otherwise the range.
    static func displayText(start: Date, end: Date?, clockTime: (Date) -> String) -> String {
        guard let end = end, !isUnknownDuration(start: start, end: end) else { return clockTime(start) }
        return rangeText(clockTime(start), clockTime(end))
    }

    private static func rangeText(_ startTime: String, _ endTime: String) -> String {
        return "\(startTime) - \(endTime)"
    }

    /// True when two items collide. Ranges that only touch do not collide; a point collides with a range that
    /// starts at or before it and ends after it, and with another point in the same minute.
    static func overlaps(start: Date, end: Date, otherStart: Date, otherEnd: Date) -> Bool {
        switch (isUnknownDuration(start: start, end: end), isUnknownDuration(start: otherStart, end: otherEnd)) {
        case (true, true):
            return minuteIndex(of: start) == minuteIndex(of: otherStart)
        case (true, false):
            return otherStart <= start && start < otherEnd
        case (false, true):
            return start <= otherStart && otherStart < end
        case (false, false):
            return start < otherEnd && otherStart < end
        }
    }

    private static func minuteIndex(of date: Date) -> Int64 {
        return Int64((date.timeIntervalSince1970 / 60).rounded(.down))
    }
}
