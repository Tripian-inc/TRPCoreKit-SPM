//
//  TRPDateHelper.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 31.12.2024.
//  Copyright © 2024 Tripian Inc. All rights reserved.
//

import Foundation

/// Centralized date parsing and formatting utility for Timeline feature.
/// Eliminates duplicated date handling logic across ViewModel and cells.
public struct TRPDateHelper {

    // MARK: - Date Formats

    private static let dateTimeWithSeconds = "yyyy-MM-dd HH:mm:ss"
    private static let dateTimeWithoutSeconds = "yyyy-MM-dd HH:mm"
    private static let timeOnly = "HH:mm"

    /// Duration marker of a placeholder slot (flexible reserved activity or booked activity with pending time).
    public static let placeholderDuration: Double = -1
    public static let placeholderStartTime = "00:00"
    public static let placeholderEndTime = "23:59"
    public static let placeholderTimes: Set<String> = [placeholderStartTime, placeholderEndTime]
    private static let displayDate = "dd/MM/yyyy"
    private static let displayDateTime = "dd/MM/yyyy HH:mm"
    private static let dayMonth = "EEEE dd/MM"

    // MARK: - Shared Formatter

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone.current
        formatter.locale = Locale.current
        return formatter
    }()

    // MARK: - Parsing Methods

    /// Parse datetime string (tries both formats: with and without seconds)
    /// - Parameter dateString: Date string in "yyyy-MM-dd HH:mm:ss" or "yyyy-MM-dd HH:mm" format
    /// - Returns: Parsed Date or nil if parsing fails
    public static func parseDateTime(_ dateString: String?) -> Date? {
        guard let dateString = dateString, !dateString.isEmpty else { return nil }

        // Try with seconds first
        formatter.dateFormat = dateTimeWithSeconds
        if let date = formatter.date(from: dateString) {
            return date
        }

        // Try without seconds
        formatter.dateFormat = dateTimeWithoutSeconds
        return formatter.date(from: dateString)
    }

    // MARK: - Formatting Methods

    /// Format date to time string (HH:mm)
    /// - Parameter date: Date to format
    /// - Returns: Time string like "10:00"
    public static func formatTime(_ date: Date) -> String {
        formatter.dateFormat = timeOnly
        return formatter.string(from: date)
    }

    /// Format date to datetime string (yyyy-MM-dd HH:mm). Counterpart to `parseDateTime`.
    /// - Parameter date: Date to format
    /// - Returns: Datetime string like "2025-01-15 10:00"
    public static func formatDateTime(_ date: Date) -> String {
        formatter.dateFormat = dateTimeWithoutSeconds
        return formatter.string(from: date)
    }

    /// Format date to datetime string with seconds (yyyy-MM-dd HH:mm:ss).
    /// - Parameter date: Date to format
    /// - Returns: Datetime string like "2025-01-15 10:00:00"
    public static func formatDateTimeWithSeconds(_ date: Date) -> String {
        formatter.dateFormat = dateTimeWithSeconds
        return formatter.string(from: date)
    }

    /// Format date to display date string (dd/MM/yyyy)
    /// - Parameter date: Date to format
    /// - Returns: Display date string like "15/01/2025"
    public static func formatDisplayDate(_ date: Date) -> String {
        formatter.dateFormat = displayDate
        return formatter.string(from: date)
    }

    /// Format date to display date time string (dd/MM/yyyy HH:mm)
    /// - Parameter date: Date to format
    /// - Returns: Display datetime string like "15/01/2025 10:00"
    public static func formatDisplayDateTime(_ date: Date) -> String {
        formatter.dateFormat = displayDateTime
        return formatter.string(from: date)
    }

    /// Format a trip day to day and month string (EEEE dd/MM), read on the trip-day calendar.
    /// - Parameter date: Trip day to format
    /// - Returns: Day month string like "Monday 15/01"
    public static func formatDayMonth(_ date: Date) -> String {
        CityDayClock.dayFormatter(format: dayMonth, locale: .current).string(from: date)
    }

    // MARK: - Extraction Methods

    /// Extract date string (yyyy-MM-dd) from datetime string
    /// - Parameter dateTimeString: Full datetime string
    /// - Returns: Date portion only, or nil if string is too short
    public static func extractDateString(_ dateTimeString: String?) -> String? {
        guard let str = dateTimeString, str.count >= 10 else { return nil }
        return String(str.prefix(10))
    }

    /// Extract time string (HH:mm) from datetime string
    /// - Parameter dateTimeString: Full datetime string
    /// - Returns: Time portion only, or nil if string is too short
    public static func extractTimeString(_ dateTimeString: String?) -> String? {
        guard let str = dateTimeString, str.count >= 16 else { return nil }
        // "yyyy-MM-dd HH:mm" -> extract "HH:mm" (index 11-15)
        let startIndex = str.index(str.startIndex, offsetBy: 11)
        let endIndex = str.index(str.startIndex, offsetBy: 16)
        return String(str[startIndex..<endIndex])
    }

    // MARK: - Comparison Methods

    /// Check if datetime string falls on a specific date
    /// - Parameters:
    ///   - dateTimeString: Datetime string to check
    ///   - targetDate: Target date to compare
    /// - Returns: true if the datetime string is on the target date
    public static func isOnDate(_ dateTimeString: String?, targetDate: Date) -> Bool {
        guard let dateStr = extractDateString(dateTimeString) else { return false }
        return dateStr == CityDayClock.dayKey(targetDate)
    }

    // MARK: - Flexible Extraction

    /// Extract "HH:mm" from either "yyyy-MM-dd HH:mm[:ss]" or a bare "HH:mm[:ss]".
    /// Returns nil for empty/unparseable input. Unlike `extractTimeString`, this does
    /// not assume a fixed character offset — it splits on the date/time separator — so
    /// it also handles time-only inputs (e.g. a step's "HH:mm" start string).
    public static func extractHourMinute(from raw: String?) -> String? {
        guard let raw = raw, !raw.isEmpty else { return nil }
        let timePart: String
        if let spaceIndex = raw.firstIndex(of: " ") {
            timePart = String(raw[raw.index(after: spaceIndex)...])
        } else {
            timePart = raw
        }
        let parts = timePart.split(separator: ":")
        guard parts.count >= 2 else { return nil }
        return "\(parts[0]):\(parts[1])"
    }

    /// Extract a validated "yyyy-MM-dd" from "yyyy-MM-dd HH:mm[:ss]" (or pass-through
    /// when the input is already date-only). Returns nil for empty input or a malformed
    /// prefix. Stricter than `extractDateString` — it verifies the 10-char dashed shape
    /// rather than blindly taking `prefix(10)`.
    public static func extractDateOnly(from raw: String?) -> String? {
        guard let raw = raw, !raw.isEmpty else { return nil }
        let datePart: String
        if let spaceIndex = raw.firstIndex(of: " ") {
            datePart = String(raw[..<spaceIndex])
        } else {
            datePart = raw
        }
        let chars = Array(datePart)
        guard chars.count == 10, chars[4] == "-", chars[7] == "-" else { return nil }
        return datePart
    }

    // MARK: - Day Matching

    /// Find the trip day in `days` whose day key is `ymd` ("yyyy-MM-dd").
    public static func matchDay(ymd: String?, in days: [Date]) -> Date? {
        CityDayClock.tripDay(matchingYMD: ymd, in: days)
    }

    // MARK: - Time Arithmetic

    private static let minutesPerDay = 24 * 60
    private static let lastMinuteOfDay = minutesPerDay - 1

    /// Add `minutes` to a "HH:mm[:ss]" time string and return "HH:mm" on the same day: a result past 23:59 is 23:59
    /// and one before 00:00 is 00:00, never wrapped. Returns nil for unparseable input so the caller can decide its own fallback.
    public static func addMinutes(toTime time: String, minutes: Int) -> String? {
        guard let start = minuteOfDay(time) else { return nil }
        let total = min(max(start + minutes, 0), lastMinuteOfDay)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// Minute of the day (0...1439) of a "HH:mm[:ss]" clock time, spaces around the hour and minute allowed;
    /// nil when it is missing, unparseable or out of range.
    static func minuteOfDay(_ time: String?) -> Int? {
        guard let components = time?.split(separator: ":"), components.count >= 2,
              let hour = Int(components[0].trimmingCharacters(in: .whitespaces)), (0..<24).contains(hour),
              let minute = Int(components[1].trimmingCharacters(in: .whitespaces)), (0..<60).contains(minute) else {
            return nil
        }
        return hour * 60 + minute
    }

    /// Minutes from 1970-01-01 00:00 to the wall-clock value "yyyy-MM-dd HH:mm[:ss]", read from its digits alone,
    /// so the device time zone, calendar and DST never shift it. Nil when the value is missing or unparseable.
    static func wallClockMinutes(of dateTime: String?) -> Int? {
        guard let dateTime = dateTime,
              let datePart = extractDateOnly(from: dateTime),
              let timePart = extractHourMinute(from: dateTime),
              let minute = minuteOfDay(timePart) else { return nil }
        let dateComponents = datePart.split(separator: "-").compactMap { Int($0) }
        guard dateComponents.count == 3,
              (1...12).contains(dateComponents[1]),
              (1...31).contains(dateComponents[2]) else { return nil }
        let days = daysSinceEpoch(year: dateComponents[0], month: dateComponents[1], day: dateComponents[2])
        return days * minutesPerDay + minute
    }

    /// Wall-clock minutes from `start` to `end` as read in `timeZone` (by default the zone `parseDateTime` parses in),
    /// so a DST change between two parsed values does not shift the result. Seconds are ignored.
    static func wallClockMinutes(from start: Date, to end: Date, in timeZone: TimeZone? = nil) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone ?? formatter.timeZone
        return wallClockMinutes(of: end, calendar: calendar) - wallClockMinutes(of: start, calendar: calendar)
    }

    private static func wallClockMinutes(of date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let days = daysSinceEpoch(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
        return days * minutesPerDay + (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Days from 1970-01-01 to the given proleptic Gregorian date, by integer arithmetic.
    private static func daysSinceEpoch(year: Int, month: Int, day: Int) -> Int {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * ((month + 9) % 12) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    // MARK: - Range Methods

    /// Format time range string from start and end dates
    /// - Parameters:
    ///   - startDate: Start date
    ///   - endDate: End date
    /// - Returns: Time range string like "10:00 - 12:00", or the start alone when both fall in the same minute
    ///   (see `TRPUnknownDurationRule`).
    public static func formatTimeRange(from startDate: Date?, to endDate: Date?) -> String? {
        guard let start = startDate, let end = endDate else { return nil }
        return TRPUnknownDurationRule.displayText(start: start, end: end, clockTime: formatTime)
    }

    /// Format time range string from start and end datetime strings
    /// - Parameters:
    ///   - startDateString: Start datetime string
    ///   - endDateString: End datetime string
    /// - Returns: Time range string like "10:00 - 12:00", or the start alone when both fall on the same day and minute
    ///   (see `TRPUnknownDurationRule`).
    public static func formatTimeRange(fromString startDateString: String?, toString endDateString: String?) -> String? {
        guard extractTimeString(endDateString) != nil else { return nil }
        return TRPUnknownDurationRule.displayText(startDateTime: startDateString, endDateTime: endDateString)
    }
}
