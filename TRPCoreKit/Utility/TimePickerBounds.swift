//
//  TimePickerBounds.swift
//  TRPCoreKit
//

import Foundation

/// Pure, city-timezone-aware computations for what a `TRPSingleTimePickerViewController`
/// should consider valid (`minimumTime`) and what it should sit on by default
/// (`initialTime`) when the user hasn't picked anything yet.
///
/// Lives outside the picker and its host VCs so that:
/// - the same rules drive smart-recommendation (`AddPlanTimeAndTravelersViewModel`)
///   and manual-POI (`TRPTimeRangeSelectionViewController`) without duplication,
/// - the VCs stay focused on view wiring (no business logic),
/// - the helpers are trivially unit-testable (`now` is injectable; day identity and
///   city clock come from `CityDayClock`).
///
/// Contract with the picker — `TRPSingleTimePickerViewController.applyTimeRestrictions`
/// extracts HH:mm from the Date we hand it and reattaches them to the
/// **device-local** start-of-day. So the Date we return is a proxy: only its
/// HH:mm matters. All conversions use `CityDayClock.deviceLocalProxy(forMinute:)`
/// to make sure the wall-clock the user sees in the picker reads the same as the
/// city-local wall clock.
public enum TimePickerBounds {

    /// Lead time added to "now" for the earliest selectable start on the city's today.
    static let minimumStartLeadSeconds: TimeInterval = 5 * 60

    /// Minimum selectable start time. When `selectedDay` is "today" in the
    /// city's timezone, the user must pick at least `now + 5 minutes` in that
    /// timezone. On future days there is no restriction.
    /// Falls back to device timezone when `city` is nil or carries no usable
    /// IANA id — so existing single-city / unknown-tz flows behave unchanged.
    public static func minimumStartTime(selectedDay: Date?, city: TRPCity?) -> Date? {
        return minimumStartTime(selectedDay: selectedDay, city: city, now: Date())
    }

    static func minimumStartTime(selectedDay: Date?, city: TRPCity?, now: Date) -> Date? {
        guard let selectedDay = selectedDay else { return nil }
        let zone = cityTimeZone(of: city)
        guard CityDayClock.isToday(selectedDay, cityTimeZone: zone, now: now) else { return nil }

        let leadMinutes = Int(minimumStartLeadSeconds / 60)
        let minute = min(CityDayClock.currentMinute(cityTimeZone: zone, now: now) + leadMinutes,
                         CityDayClock.minutesPerDay - 1)
        return CityDayClock.deviceLocalProxy(forMinute: minute, now: now)
    }

    /// Minimum selectable end time. The end-time picker is opened in
    /// strict-minimum mode when a start time exists (`endTimeButtonTapped` flips
    /// the picker into "minimum is the wheel start but not confirmable"); when
    /// no start time has been picked yet the same "earliest sensible moment"
    /// applies as `minimumStartTime`.
    public static func minimumEndTime(selectedDay: Date?, city: TRPCity?, currentStartTime: Date?) -> Date? {
        if let startTime = currentStartTime {
            return startTime
        }
        return minimumStartTime(selectedDay: selectedDay, city: city)
    }

    /// Default `initialTime` for the end-time picker when the user hasn't
    /// selected one yet. When a start time exists, returns `startTime + 1h`
    /// preserving the minute (13:30 → 14:30, 13:00 → 14:00) so the end picker
    /// opens one hour past start by default. When no start time exists, falls
    /// back to `defaultInitialTime` (next top of the hour in the city's tz).
    ///
    /// Wrap-around guard: when start is 23:xx, `+1h` would land in the next
    /// calendar day, which the picker's HH:mm-only comparison treats as
    /// *before* start — that disables the confirm button on open. We return
    /// `nil` for that edge so the picker keeps its own default (which the
    /// strict-minimum gate then clamps).
    public static func defaultInitialEndTime(selectedDay: Date?, city: TRPCity?, currentStartTime: Date?) -> Date? {
        if let startTime = currentStartTime {
            let cal = Calendar.current
            let comps = cal.dateComponents([.hour, .minute], from: startTime)
            let startHour = comps.hour ?? 0
            guard startHour < 23 else { return nil }
            let minute = comps.minute ?? 0
            let today = cal.startOfDay(for: Date())
            return cal.date(bySettingHour: startHour + 1, minute: minute, second: 0, of: today)
        }
        return defaultInitialTime(selectedDay: selectedDay, city: city)
    }

    /// Default `initialTime` for the picker when the user hasn't selected one
    /// yet. For "today" (in the city's timezone), returns the next top of the
    /// hour in that timezone — e.g. city-local 13:36 → 14:00, 13:00 stays
    /// 13:00. For future days or the 23:xx edge case, returns `nil` so the
    /// picker keeps its own default (`getDefaultTime`).
    public static func defaultInitialTime(selectedDay: Date?, city: TRPCity?) -> Date? {
        return defaultInitialTime(selectedDay: selectedDay, city: city, now: Date())
    }

    static func defaultInitialTime(selectedDay: Date?, city: TRPCity?, now: Date) -> Date? {
        guard let selectedDay = selectedDay else { return nil }
        let zone = cityTimeZone(of: city)
        guard CityDayClock.isToday(selectedDay, cityTimeZone: zone, now: now) else { return nil }

        let current = CityDayClock.currentMinute(cityTimeZone: zone, now: now)
        let nextHour = (current + 59) / 60
        guard nextHour < 24 else { return nil }
        return CityDayClock.deviceLocalProxy(forMinute: nextHour * 60, now: now)
    }

    /// The city's timezone, or the device timezone when the city is nil or carries no usable IANA id.
    static func cityTimeZone(of city: TRPCity?) -> TimeZone {
        return city?.resolvedTimezone() ?? .current
    }

    /// GMT offset of `timeZone` at `date`, daylight saving included, formatted as
    /// " (GMT+3)", " (GMT-5)", " (GMT+5:30)", or " (GMT)" for a zero offset.
    static func gmtOffsetSuffix(timeZone: TimeZone, at date: Date) -> String {
        let seconds = timeZone.secondsFromGMT(for: date)
        guard seconds != 0 else { return " (GMT)" }
        let sign = seconds > 0 ? "+" : "-"
        let totalMinutes = abs(seconds) / 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        let offset = minutes == 0 ? "\(hours)" : String(format: "%d:%02d", hours, minutes)
        return " (GMT\(sign)\(offset))"
    }
}

/// Explanatory lines shown under the time picker title.
struct TimePickerHint: Equatable {
    /// Destination-time notice with the city's GMT offset; `nil` when the city timezone is unknown.
    let localTimeText: String?
    /// Shown only when the earliest selectable time comes from the day being today.
    let pastTimesText: String?

    /// Builds the hint from already-localized texts. `day` is the instant the offset is read at.
    static func make(timeZone: TimeZone?,
                     day: Date,
                     hasTodayMinimum: Bool,
                     localTimeHint: String,
                     pastTimesUnavailable: String) -> TimePickerHint? {
        let localTimeText = timeZone.map { localTimeHint + TimePickerBounds.gmtOffsetSuffix(timeZone: $0, at: day) }
        let pastTimesText = hasTodayMinimum ? pastTimesUnavailable : nil
        guard localTimeText != nil || pastTimesText != nil else { return nil }
        return TimePickerHint(localTimeText: localTimeText, pastTimesText: pastTimesText)
    }

    /// Hint for a picker planning `selectedDay` in `city`; the offset is read at noon of that day.
    static func make(city: TRPCity?, selectedDay: Date?, hasTodayMinimum: Bool) -> TimePickerHint? {
        let day = selectedDay ?? Date()
        let noon = CityDayClock.dayCalendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        return make(
            timeZone: city?.resolvedTimezone(),
            day: noon,
            hasTodayMinimum: hasTodayMinimum,
            localTimeHint: AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.localTimeHint),
            pastTimesUnavailable: AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.pastTimesUnavailable)
        )
    }
}
