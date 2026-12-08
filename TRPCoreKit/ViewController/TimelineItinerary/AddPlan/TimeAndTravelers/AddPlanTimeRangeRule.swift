//
//  AddPlanTimeRangeRule.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Keeps the smart-recommendation start and end times consistent with the selected day.
/// Times are device-local proxies whose HH:mm is the city wall clock, as in `TimePickerBounds`.
enum AddPlanTimeRangeRule {

    enum Rebase: Equatable {
        case moved(start: Date?, end: Date?)
        case reset
    }

    static let minutesPerDay = 24 * 60

    /// `time` with its date part replaced by the trip day `day` (read as its UTC year-month-day), keeping the
    /// hour and minute `time` shows on `calendar`.
    static func moving(_ time: Date, to day: Date, calendar: Calendar = .current) -> Date {
        let date = CityDayClock.dayCalendar.dateComponents([.year, .month, .day], from: day)
        let clock = calendar.dateComponents([.hour, .minute], from: time)

        var combined = DateComponents()
        combined.year = date.year
        combined.month = date.month
        combined.day = date.day
        combined.hour = clock.hour
        combined.minute = clock.minute

        return calendar.date(from: combined) ?? time
    }

    /// Moves both times onto `day`, or `.reset` when the moved start is earlier than the earliest selectable start of that day.
    static func rebase(start: Date?,
                       end: Date?,
                       onto day: Date,
                       cityTimeZone: TimeZone,
                       now: Date = Date(),
                       calendar: Calendar = .current) -> Rebase {
        let movedStart = start.map { moving($0, to: day, calendar: calendar) }
        let movedEnd = end.map { moving($0, to: day, calendar: calendar) }

        if let movedStart = movedStart,
           let earliest = earliestStartMinute(on: day, cityTimeZone: cityTimeZone, now: now, calendar: calendar),
           minuteOfDay(movedStart, calendar: calendar) < earliest {
            return .reset
        }
        return .moved(start: movedStart, end: movedEnd)
    }

    /// City wall-clock minute of day before which no start can be picked on `day`, using the picker's
    /// `now + TimePickerBounds.minimumStartLeadSeconds` rule; nil when `day` is not today in the city.
    static func earliestStartMinute(on day: Date,
                                    cityTimeZone: TimeZone,
                                    now: Date = Date(),
                                    calendar: Calendar = .current) -> Int? {
        guard CityDayClock.isToday(day, cityTimeZone: cityTimeZone, now: now) else { return nil }
        let cityCalendar = cityCalendar(from: calendar, timeZone: cityTimeZone)

        let lead = now.addingTimeInterval(TimePickerBounds.minimumStartLeadSeconds)
        guard cityCalendar.isDate(lead, inSameDayAs: now) else { return minutesPerDay }
        return minuteOfDay(lead, calendar: cityCalendar)
    }

    /// True when `start` is behind the city's clock on `day`: earlier than the current city minute on the city's today,
    /// or any start on a day that is already past in the city.
    static func isStartInPast(_ start: Date,
                              on day: Date,
                              cityTimeZone: TimeZone,
                              now: Date = Date(),
                              calendar: Calendar = .current) -> Bool {
        return CityDayClock.isStartMinuteInPast(minuteOfDay(start, calendar: calendar),
                                                on: day,
                                                cityTimeZone: cityTimeZone,
                                                now: now)
    }

    private static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    private static func cityCalendar(from calendar: Calendar, timeZone: TimeZone) -> Calendar {
        var cityCalendar = calendar
        cityCalendar.timeZone = timeZone
        return cityCalendar
    }
}
