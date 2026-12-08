import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private let utc = TimeZone(identifier: "UTC")!
private let bogota = TimeZone(identifier: "America/Bogota")!
private let istanbul = TimeZone(identifier: "Europe/Istanbul")!

private var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    return calendar
}

private func utcDate(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    utcCalendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
}

private func tripDay(_ day: Int) -> Date {
    utcDate(day)
}

private func bogotaCity() -> TRPCity {
    var city = TRPCity(id: 0, name: "Bogota", coordinate: TRPLocation(lat: 4.7, lon: -74.1))
    city.timezone = "America/Bogota"
    return city
}

private func hhmm(_ date: Date) -> String {
    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
    return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
}

@Suite("City Day Clock Tests")
struct CityDayClockTests {

    /// 2027-01-15 03:00 UTC: 22:00 on Jan 14 in Bogota (GMT-5), 06:00 on Jan 15 in Istanbul (GMT+3).
    private let now = utcDate(15, 3, 0)

    @Test func cityTodayFollowsCityClockNotUTCOrDevice() {
        #expect(CityDayClock.isToday(tripDay(14), cityTimeZone: bogota, now: now))
        #expect(!CityDayClock.isToday(tripDay(15), cityTimeZone: bogota, now: now))
        #expect(CityDayClock.isToday(tripDay(15), cityTimeZone: istanbul, now: now))
    }

    @Test func pastDayFollowsCityClock() {
        #expect(CityDayClock.isPastDay(tripDay(13), cityTimeZone: bogota, now: now))
        #expect(!CityDayClock.isPastDay(tripDay(14), cityTimeZone: bogota, now: now))
        #expect(CityDayClock.isPastDay(tripDay(14), cityTimeZone: istanbul, now: now))
    }

    @Test func compareOrdersAgainstCityToday() {
        #expect(CityDayClock.compare(tripDay(13), cityTimeZone: bogota, now: now) == .orderedAscending)
        #expect(CityDayClock.compare(tripDay(14), cityTimeZone: bogota, now: now) == .orderedSame)
        #expect(CityDayClock.compare(tripDay(15), cityTimeZone: bogota, now: now) == .orderedDescending)
    }

    @Test func compareAcrossMonthAndYearBoundaries() {
        let newYearsEve = utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 31))!
        let newYearUTCNow = utcCalendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 2))!
        #expect(CityDayClock.isToday(newYearsEve, cityTimeZone: bogota, now: newYearUTCNow))
        #expect(CityDayClock.isPastDay(newYearsEve, cityTimeZone: utc, now: newYearUTCNow))
    }

    @Test func currentMinuteReadsCityWallClock() {
        #expect(CityDayClock.currentMinute(cityTimeZone: bogota, now: now) == 22 * 60)
        #expect(CityDayClock.currentMinute(cityTimeZone: istanbul, now: now) == 6 * 60)
    }

    @Test func minSelectableMinuteMirrorsAndroid() {
        #expect(CityDayClock.minSelectableMinute(on: tripDay(13), cityTimeZone: bogota, now: now) == CityDayClock.minutesPerDay)
        #expect(CityDayClock.minSelectableMinute(on: tripDay(14), cityTimeZone: bogota, now: now) == 22 * 60)
        #expect(CityDayClock.minSelectableMinute(on: tripDay(15), cityTimeZone: bogota, now: now) == 0)
    }

    @Test func timeSlotPastOnCityToday() {
        #expect(CityDayClock.isTimeSlotInPast("21:30", on: tripDay(14), cityTimeZone: bogota, now: now))
        #expect(!CityDayClock.isTimeSlotInPast("22:00", on: tripDay(14), cityTimeZone: bogota, now: now))
        #expect(!CityDayClock.isTimeSlotInPast("22:30", on: tripDay(14), cityTimeZone: bogota, now: now))
    }

    @Test func timeSlotOnFutureAndPastDays() {
        #expect(!CityDayClock.isTimeSlotInPast("00:00", on: tripDay(15), cityTimeZone: bogota, now: now))
        #expect(CityDayClock.isTimeSlotInPast("23:59", on: tripDay(13), cityTimeZone: bogota, now: now))
    }

    @Test func deviceClockWouldDisagree() {
        #expect(!CityDayClock.isTimeSlotInPast("08:00", on: tripDay(15), cityTimeZone: bogota, now: now))
        #expect(CityDayClock.isTimeSlotInPast("05:00", on: tripDay(15), cityTimeZone: istanbul, now: now))
    }

    @Test(arguments: [nil, "", "abc", "25:00", "12:60", "12"])
    func malformedSlotIsNotPast(_ slot: String?) {
        #expect(!CityDayClock.isTimeSlotInPast(slot, on: tripDay(13), cityTimeZone: bogota, now: now))
    }

    @Test func startMinuteInPast() {
        #expect(CityDayClock.isStartMinuteInPast(21 * 60, on: tripDay(14), cityTimeZone: bogota, now: now))
        #expect(!CityDayClock.isStartMinuteInPast(22 * 60 + 1, on: tripDay(14), cityTimeZone: bogota, now: now))
        #expect(CityDayClock.isStartMinuteInPast(CityDayClock.minutesPerDay - 1, on: tripDay(13), cityTimeZone: bogota, now: now))
    }

    @Test func defaultStartOnCityTodayAddsLead() {
        let minute = CityDayClock.defaultStartMinute(on: tripDay(14), cityTimeZone: bogota, now: now)
        #expect(minute == 22 * 60 + CityDayClock.defaultStartLeadMinutes)
    }

    @Test func defaultStartOnFutureOrUnknownDay() {
        #expect(CityDayClock.defaultStartMinute(on: tripDay(15), cityTimeZone: bogota, now: now) == 9 * 60)
        #expect(CityDayClock.defaultStartMinute(on: nil, cityTimeZone: bogota, now: now) == 9 * 60)
    }

    @Test func defaultStartClampsToBounds() {
        #expect(CityDayClock.defaultStartMinute(on: tripDay(14), cityTimeZone: bogota, now: now,
                                                maximumMinute: 22 * 60 + 10) == 22 * 60 + 10)
        #expect(CityDayClock.defaultStartMinute(on: tripDay(14), cityTimeZone: bogota, now: now,
                                                minimumMinute: 23 * 60) == 23 * 60)
        #expect(CityDayClock.defaultStartMinute(on: tripDay(15), cityTimeZone: bogota, now: now,
                                                minimumMinute: 10 * 60) == 10 * 60)
        #expect(CityDayClock.defaultStartMinute(on: tripDay(15), cityTimeZone: bogota, now: now,
                                                maximumMinute: 5 * 60) == 9 * 60)
    }

    @Test func defaultStartNearMidnightCapsAt2359() {
        let lateNow = utcDate(15, 4, 45)
        #expect(CityDayClock.defaultStartMinute(on: tripDay(14), cityTimeZone: bogota, now: lateNow)
                == CityDayClock.minutesPerDay - 1)
    }

    @Test func minuteOfDayReadsHHmm() {
        #expect(TRPDateHelper.minuteOfDay("09:05") == 9 * 60 + 5)
        #expect(TRPDateHelper.minuteOfDay("09:05:30") == 9 * 60 + 5)
        #expect(TRPDateHelper.minuteOfDay(" 09 : 05") == 9 * 60 + 5)
        #expect(TRPDateHelper.minuteOfDay("23:59") == CityDayClock.minutesPerDay - 1)
        #expect(TRPDateHelper.minuteOfDay("24:00") == nil)
        #expect(TRPDateHelper.minuteOfDay("09:60") == nil)
        #expect(TRPDateHelper.minuteOfDay("abc") == nil)
        #expect(TRPDateHelper.minuteOfDay("") == nil)
        #expect(TRPDateHelper.minuteOfDay(nil) == nil)
    }

    @Test func deviceLocalProxyCarriesMinuteAsDeviceHHmm() {
        let proxy = CityDayClock.deviceLocalProxy(forMinute: 22 * 60 + 30, now: now)
        #expect(hhmm(proxy) == "22:30")
        #expect(hhmm(CityDayClock.deviceLocalProxy(forMinute: 5000, now: now)) == "23:59")
        #expect(hhmm(CityDayClock.deviceLocalProxy(forMinute: -10, now: now)) == "00:00")
    }

    @Test func dateExtensionUsesCityAndFallsBackToDeviceZone() {
        let city = bogotaCity()
        #expect(tripDay(14).isToday(in: city, now: now))
        #expect(tripDay(13).isPastDay(in: city, now: now))
        #expect(!tripDay(14).isPastDay(in: city, now: now))
        #expect(tripDay(13).isPastDay(in: nil, now: utcDate(20, 12)) == CityDayClock.isPastDay(tripDay(13), cityTimeZone: .current, now: utcDate(20, 12)))
    }
}

@Suite("Time Picker Bounds City Clock Tests")
struct TimePickerBoundsCityClockTests {

    private let now = utcDate(15, 3, 0)

    @Test func minimumStartIsCityNowPlusLeadOnCityToday() {
        let minimum = TimePickerBounds.minimumStartTime(selectedDay: tripDay(14), city: bogotaCity(), now: now)
        #expect(minimum.map(hhmm) == "22:05")
    }

    @Test func minimumStartIsNilOnFutureCityDay() {
        #expect(TimePickerBounds.minimumStartTime(selectedDay: tripDay(15), city: bogotaCity(), now: now) == nil)
        #expect(TimePickerBounds.minimumStartTime(selectedDay: nil, city: bogotaCity(), now: now) == nil)
    }

    @Test func minimumStartCapsAt2359() {
        let lateNow = utcDate(15, 4, 57)
        let minimum = TimePickerBounds.minimumStartTime(selectedDay: tripDay(14), city: bogotaCity(), now: lateNow)
        #expect(minimum.map(hhmm) == "23:59")
    }

    @Test func defaultInitialIsNextTopOfHourOnCityToday() {
        let initial = TimePickerBounds.defaultInitialTime(selectedDay: tripDay(14), city: bogotaCity(), now: utcDate(15, 3, 36))
        #expect(initial.map(hhmm) == "23:00")
        let onTheHour = TimePickerBounds.defaultInitialTime(selectedDay: tripDay(14), city: bogotaCity(), now: now)
        #expect(onTheHour.map(hhmm) == "22:00")
    }

    @Test func defaultInitialIsNilAt23xxAndOnFutureDays() {
        #expect(TimePickerBounds.defaultInitialTime(selectedDay: tripDay(14), city: bogotaCity(), now: utcDate(15, 4, 10)) == nil)
        #expect(TimePickerBounds.defaultInitialTime(selectedDay: tripDay(15), city: bogotaCity(), now: now) == nil)
    }

    @Test func cityTimeZoneFallsBackToDevice() {
        #expect(TimePickerBounds.cityTimeZone(of: bogotaCity()).identifier == "America/Bogota")
        #expect(TimePickerBounds.cityTimeZone(of: nil) == .current)
    }
}

/// Reading and matching trip days by their UTC year-month-day.
@Suite("City Day Clock Trip Day Tests")
struct CityDayClockTripDayTests {

    @Test func ymdReadsTheUTCYearMonthDay() {
        #expect(CityDayClock.ymd(of: utcDate(5)) == "2027-01-05")
        #expect(CityDayClock.ymd(of: utcDate(5, 23, 59)) == "2027-01-05")
    }

    @Test func ymdZeroPadsMonthAndDay() {
        let day = utcCalendar.date(from: DateComponents(year: 2026, month: 3, day: 9))!
        #expect(CityDayClock.ymd(of: day) == "2026-03-09")
    }

    @Test func isTripDayComparesTheYMD() {
        #expect(CityDayClock.isTripDay(tripDay(5), ymd: "2027-01-05"))
        #expect(!CityDayClock.isTripDay(tripDay(5), ymd: "2027-01-06"))
    }

    @Test func isTripDayIsFalseWithoutAYMD() {
        #expect(!CityDayClock.isTripDay(tripDay(5), ymd: nil))
    }

    @Test func tripDayMatchingYMDReturnsTheMatchingDay() {
        let days = [tripDay(4), tripDay(5), tripDay(6)]
        #expect(CityDayClock.tripDay(matchingYMD: "2027-01-05", in: days) == tripDay(5))
    }

    @Test func tripDayMatchingYMDIsNilWhenNothingMatches() {
        let days = [tripDay(4), tripDay(5)]
        #expect(CityDayClock.tripDay(matchingYMD: "2027-01-09", in: days) == nil)
        #expect(CityDayClock.tripDay(matchingYMD: nil, in: days) == nil)
        #expect(CityDayClock.tripDay(matchingYMD: "2027-01-05", in: []) == nil)
    }

    @Test func tripDayFromYMDBuildsUTCMidnight() {
        #expect(CityDayClock.tripDay(fromYMD: "2027-01-05") == tripDay(5))
    }

    @Test func tripDayFromYMDAcceptsALeapDay() {
        let leapDay = utcCalendar.date(from: DateComponents(year: 2028, month: 2, day: 29))!
        #expect(CityDayClock.tripDay(fromYMD: "2028-02-29") == leapDay)
    }

    @Test(arguments: ["2026-02-30", "2027-02-29", "2027-13-01", "2027-00-10", "2027-01-32", "2027-01", "garbage", "", "2027-01-xx"])
    func tripDayFromYMDIsNilForMalformedOrInvalidDates(_ text: String) {
        #expect(CityDayClock.tripDay(fromYMD: text) == nil)
    }

    @Test func tripDayFromYMDIsNilForNil() {
        #expect(CityDayClock.tripDay(fromYMD: nil) == nil)
    }

    @Test func ymdAndTripDayFromYMDRoundTrip() {
        #expect(CityDayClock.ymd(of: CityDayClock.tripDay(fromYMD: "2026-12-31")!) == "2026-12-31")
    }
}
