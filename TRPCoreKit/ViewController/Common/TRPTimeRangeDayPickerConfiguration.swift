//
//  TRPTimeRangeDayPickerConfiguration.swift
//  TRPCoreKit
//

import Foundation

/// Opt-in day row for the time range sheet when a new item is added: the trip days offered, the day the sheet opens on,
/// and per-day lookups for the past-day clock, the duplicate check and the schedule warning.
struct TRPTimeRangeDayPickerConfiguration {
    let days: [Date]
    let initialIndex: Int
    let cityForDay: (Date) -> TRPCity?
    let isAlreadyPlanned: (Date) -> Bool
    let scheduleWarningSource: (Date) -> TRPTimeRangeScheduleWarningSource?

    /// Nil when `days` is empty or does not contain `initialDay`, so the sheet keeps its plain layout.
    init?(days: [Date],
          initialDay: Date?,
          cityForDay: @escaping (Date) -> TRPCity?,
          isAlreadyPlanned: @escaping (Date) -> Bool,
          scheduleWarningSource: @escaping (Date) -> TRPTimeRangeScheduleWarningSource?) {
        guard let initialDay = initialDay,
              let index = Self.index(of: initialDay, in: days) else { return nil }
        self.days = days
        self.initialIndex = index
        self.cityForDay = cityForDay
        self.isAlreadyPlanned = isAlreadyPlanned
        self.scheduleWarningSource = scheduleWarningSource
    }

    var initialDay: Date {
        days[initialIndex]
    }

    /// Index of the trip day matching `day`, compared as trip days (UTC calendar days).
    static func index(of day: Date, in days: [Date]) -> Int? {
        days.firstIndex { CityDayClock.dayCalendar.isDate($0, inSameDayAs: day) }
    }
}
