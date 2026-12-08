//
//  CityDayClock.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Day and wall-clock decisions made on a city's clock instead of the device's.
///
/// A trip day is identified by its year-month-day in UTC, which is how trip days are parsed
/// (`Date.fromString` yields UTC midnight). "Today" is the year-month-day of `now` in the city's timezone.
/// Minutes are minutes into the city's day (0...1439).
enum CityDayClock {

    static let minutesPerDay = 24 * 60

    /// Lead added to the city's current minute for the suggested start on the city's today.
    static let defaultStartLeadMinutes = 30

    /// Suggested start on a day that is not the city's today.
    static let defaultFutureDayStartMinute = 9 * 60

    /// Gregorian calendar in UTC that reads a trip day's year-month-day.
    static var dayCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    /// "yyyy-MM-dd" of a trip day, read on `dayCalendar`.
    static func ymd(of day: Date) -> String {
        let parts = dayCalendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The single "yyyy-MM-dd" key for a trip day; every day lookup, filter and request date uses it.
    static func dayKey(_ day: Date) -> String {
        ymd(of: day)
    }

    /// Formatter for user-facing trip-day labels; reads the day on `dayCalendar` so the device timezone never shifts it.
    static func dayFormatter(format: String, locale: Locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = dayCalendar
        formatter.timeZone = dayCalendar.timeZone
        formatter.locale = locale
        formatter.dateFormat = format
        return formatter
    }

    /// "Weekday dd/MM" label of a trip day, weekday capitalized in `locale`.
    static func dayLabel(_ day: Date, locale: Locale) -> String {
        let weekday = dayFormatter(format: "EEEE", locale: locale).string(from: day).capitalized(with: locale)
        let dayMonth = dayFormatter(format: "dd/MM", locale: locale).string(from: day)
        return "\(weekday) \(dayMonth)"
    }

    /// Index of the trip day to select first: the city's today when it is in `days`, otherwise the last day that is
    /// not after today on its own city's clock, otherwise 0 (also for an empty list or a trip not started yet).
    static func initialDayIndex(of days: [Date], now: Date, cityTimeZone: (Date) -> TimeZone) -> Int {
        if let todayIndex = days.firstIndex(where: { isToday($0, cityTimeZone: cityTimeZone($0), now: now) }) {
            return todayIndex
        }
        return days.lastIndex { compare($0, cityTimeZone: cityTimeZone($0), now: now) != .orderedDescending } ?? 0
    }

    /// True when `day` is the trip day written as `ymd` ("yyyy-MM-dd").
    static func isTripDay(_ day: Date, ymd: String?) -> Bool {
        guard let ymd = ymd else { return false }
        return self.ymd(of: day) == ymd
    }

    /// The day in `days` whose year-month-day is `ymd`; nil when none matches.
    static func tripDay(matchingYMD ymd: String?, in days: [Date]) -> Date? {
        guard let ymd = ymd else { return nil }
        return days.first { isTripDay($0, ymd: ymd) }
    }

    /// Trip day (midnight on `dayCalendar`) for a "yyyy-MM-dd" string; nil when malformed.
    static func tripDay(fromYMD ymd: String?) -> Date? {
        guard let parts = ymd?.split(separator: "-"), parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let components = DateComponents(year: year, month: month, day: day)
        guard components.isValidDate(in: dayCalendar) else { return nil }
        return dayCalendar.date(from: components)
    }

    /// Orders `day` against the city's today: `.orderedAscending` when `day` is already past.
    static func compare(_ day: Date, cityTimeZone: TimeZone, now: Date = Date()) -> ComparisonResult {
        let dayParts = dayCalendar.dateComponents([.year, .month, .day], from: day)
        let todayParts = cityCalendar(cityTimeZone).dateComponents([.year, .month, .day], from: now)
        let dayKey = [dayParts.year ?? 0, dayParts.month ?? 0, dayParts.day ?? 0]
        let todayKey = [todayParts.year ?? 0, todayParts.month ?? 0, todayParts.day ?? 0]
        if dayKey == todayKey { return .orderedSame }
        return dayKey.lexicographicallyPrecedes(todayKey) ? .orderedAscending : .orderedDescending
    }

    static func isToday(_ day: Date, cityTimeZone: TimeZone, now: Date = Date()) -> Bool {
        compare(day, cityTimeZone: cityTimeZone, now: now) == .orderedSame
    }

    static func isPastDay(_ day: Date, cityTimeZone: TimeZone, now: Date = Date()) -> Bool {
        compare(day, cityTimeZone: cityTimeZone, now: now) == .orderedAscending
    }

    /// The city's wall-clock minute at `now`.
    static func currentMinute(cityTimeZone: TimeZone, now: Date = Date()) -> Int {
        let parts = cityCalendar(cityTimeZone).dateComponents([.hour, .minute], from: now)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Earliest minute still selectable on `day`: 0 on a future day, the current city minute on today,
    /// `minutesPerDay` on a past day.
    static func minSelectableMinute(on day: Date, cityTimeZone: TimeZone, now: Date = Date()) -> Int {
        switch compare(day, cityTimeZone: cityTimeZone, now: now) {
        case .orderedAscending: return minutesPerDay
        case .orderedSame: return currentMinute(cityTimeZone: cityTimeZone, now: now)
        case .orderedDescending: return 0
        }
    }

    /// True when a start at `minute` on `day` is already behind the city's clock.
    static func isStartMinuteInPast(_ minute: Int, on day: Date, cityTimeZone: TimeZone, now: Date = Date()) -> Bool {
        minute < minSelectableMinute(on: day, cityTimeZone: cityTimeZone, now: now)
    }

    /// True when the "HH:mm" `slot` on `day` is already behind the city's clock. Malformed slots are not past.
    static func isTimeSlotInPast(_ slot: String?, on day: Date, cityTimeZone: TimeZone, now: Date = Date()) -> Bool {
        guard let minute = TRPDateHelper.minuteOfDay(slot) else { return false }
        return isStartMinuteInPast(minute, on: day, cityTimeZone: cityTimeZone, now: now)
    }

    /// Suggested start minute for a picker opened on `day`: on the city's today the city minute
    /// `defaultStartLeadMinutes` ahead (23:59 when that crosses midnight), otherwise 09:00.
    /// The result is clamped to `minimumMinute`/`maximumMinute` when given. A nil `day` is treated as not today.
    static func defaultStartMinute(on day: Date?,
                                   cityTimeZone: TimeZone,
                                   now: Date = Date(),
                                   minimumMinute: Int? = nil,
                                   maximumMinute: Int? = nil) -> Int {
        let isCityToday = day.map { isToday($0, cityTimeZone: cityTimeZone, now: now) } ?? false
        var result: Int
        if isCityToday {
            result = min(currentMinute(cityTimeZone: cityTimeZone, now: now) + defaultStartLeadMinutes, minutesPerDay - 1)
        } else {
            result = defaultFutureDayStartMinute
        }
        if let minimumMinute = minimumMinute, result < minimumMinute {
            result = minimumMinute
        } else if isCityToday, let maximumMinute = maximumMinute, result > maximumMinute {
            result = maximumMinute
        }
        return result
    }

    /// Minutes into the day of `date` read on `calendar`.
    static func minute(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Device-local date on today's date whose HH:mm reads `minute`; the HH:mm-only proxy the time pickers expect.
    static func deviceLocalProxy(forMinute minute: Int, calendar: Calendar = .current, now: Date = Date()) -> Date {
        let clamped = max(0, min(minute, minutesPerDay - 1))
        let start = calendar.startOfDay(for: now)
        return calendar.date(bySettingHour: clamped / 60, minute: clamped % 60, second: 0, of: start) ?? start
    }

    private static func cityCalendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}
