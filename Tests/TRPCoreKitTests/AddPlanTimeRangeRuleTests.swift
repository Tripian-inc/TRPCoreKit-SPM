import Foundation
import Testing
@testable import TRPCoreKit

private let utc = TimeZone(identifier: "UTC")!
private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
private let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    return calendar
}

private func utcDate(_ day: Int, _ hour: Int, _ minute: Int, month: Int = 1) -> Date {
    calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute))!
}

private func clock(_ date: Date) -> String {
    let parts = calendar.dateComponents([.day, .hour, .minute], from: date)
    return "\(parts.day!) \(parts.hour!):\(parts.minute!)"
}

@Suite("Add Plan Time Range Rule Tests")
struct AddPlanTimeRangeRuleTests {

    private let now = utcDate(15, 10, 0)

    @Test func movingKeepsHourAndMinuteAndReplacesDate() {
        let moved = AddPlanTimeRangeRule.moving(utcDate(15, 9, 45), to: utcDate(20, 23, 59), calendar: calendar)
        #expect(clock(moved) == "20 9:45")
    }

    @Test func rebaseMovesBothTimesToFutureDayEvenWithEarlyTime() {
        let result = AddPlanTimeRangeRule.rebase(start: utcDate(15, 1, 0), end: utcDate(15, 3, 0), onto: utcDate(18, 12, 0),
                                                 cityTimeZone: utc, now: now, calendar: calendar)
        #expect(result == .moved(start: utcDate(18, 1, 0), end: utcDate(18, 3, 0)))
    }

    @Test func rebaseKeepsNilStartAndEnd() {
        let result = AddPlanTimeRangeRule.rebase(start: nil, end: nil, onto: utcDate(15, 12, 0),
                                                 cityTimeZone: utc, now: now, calendar: calendar)
        #expect(result == .moved(start: nil, end: nil))
    }

    @Test func rebaseKeepsNilEndWhenStartIsValid() {
        let result = AddPlanTimeRangeRule.rebase(start: utcDate(14, 15, 0), end: nil, onto: utcDate(15, 12, 0),
                                                 cityTimeZone: utc, now: now, calendar: calendar)
        #expect(result == .moved(start: utcDate(15, 15, 0), end: nil))
    }

    @Test func rebaseResetsWhenMovedStartIsInThePastOnCityToday() {
        let result = AddPlanTimeRangeRule.rebase(start: utcDate(20, 8, 0), end: utcDate(20, 9, 0), onto: now,
                                                 cityTimeZone: utc, now: now, calendar: calendar)
        #expect(result == .reset)
    }

    @Test func rebaseKeepsStartExactlyAtNowPlusLead() {
        let result = AddPlanTimeRangeRule.rebase(start: utcDate(20, 10, 5), end: utcDate(20, 11, 0), onto: now,
                                                 cityTimeZone: utc, now: now, calendar: calendar)
        #expect(result == .moved(start: utcDate(15, 10, 5), end: utcDate(15, 11, 0)))
    }

    @Test func rebaseResetsOneMinuteBeforeNowPlusLead() {
        let result = AddPlanTimeRangeRule.rebase(start: utcDate(20, 10, 4), end: utcDate(20, 11, 0), onto: now,
                                                 cityTimeZone: utc, now: now, calendar: calendar)
        #expect(result == .reset)
    }

    @Test func earliestStartIsNilOnAnotherDay() {
        #expect(AddPlanTimeRangeRule.earliestStartMinute(on: utcDate(16, 12, 0), cityTimeZone: utc, now: now, calendar: calendar) == nil)
    }

    @Test func earliestStartIsNowPlusLeadOnToday() {
        #expect(AddPlanTimeRangeRule.earliestStartMinute(on: now, cityTimeZone: utc, now: now, calendar: calendar) == 10 * 60 + 5)
    }

    @Test func earliestStartUsesCityClockWhenCityDayDiffersFromDeviceDay() {
        let instant = utcDate(15, 20, 0)
        let cityToday = utcDate(16, 12, 0)
        #expect(AddPlanTimeRangeRule.earliestStartMinute(on: cityToday, cityTimeZone: tokyo, now: instant, calendar: calendar) == 5 * 60 + 5)
        #expect(AddPlanTimeRangeRule.earliestStartMinute(on: cityToday, cityTimeZone: utc, now: instant, calendar: calendar) == nil)
    }

    @Test func earliestStartIsNilForDeviceTodayThatIsNotCityToday() {
        let instant = utcDate(15, 20, 0)
        #expect(AddPlanTimeRangeRule.earliestStartMinute(on: utcDate(15, 3, 0), cityTimeZone: tokyo, now: instant, calendar: calendar) == nil)
    }

    @Test func earliestStartForWestCityUsesCityDay() {
        let instant = utcDate(15, 7, 30)
        #expect(AddPlanTimeRangeRule.earliestStartMinute(on: utcDate(14, 12, 0), cityTimeZone: losAngeles, now: instant, calendar: calendar) == 23 * 60 + 35)
        #expect(AddPlanTimeRangeRule.earliestStartMinute(on: utcDate(15, 12, 0), cityTimeZone: losAngeles, now: instant, calendar: calendar) == nil)
    }

    @Test func earliestStartIsFullDayWhenLeadCrossesCityMidnight() {
        let instant = utcDate(15, 14, 58)
        let result = AddPlanTimeRangeRule.earliestStartMinute(on: utcDate(15, 12, 0), cityTimeZone: tokyo, now: instant, calendar: calendar)
        #expect(result == AddPlanTimeRangeRule.minutesPerDay)
    }

    @Test func rebaseResetsEveryStartWhenLeadCrossesCityMidnight() {
        let instant = utcDate(15, 14, 58)
        let result = AddPlanTimeRangeRule.rebase(start: utcDate(15, 23, 59), end: nil, onto: utcDate(15, 12, 0),
                                                 cityTimeZone: tokyo, now: instant, calendar: calendar)
        #expect(result == .reset)
    }

    @Test func startInPastIsTrueBeforeCurrentCityMinute() {
        #expect(AddPlanTimeRangeRule.isStartInPast(utcDate(15, 9, 59), on: now, cityTimeZone: utc, now: now, calendar: calendar))
    }

    @Test func startInPastIsFalseAtCurrentCityMinute() {
        #expect(!AddPlanTimeRangeRule.isStartInPast(utcDate(15, 10, 0), on: now, cityTimeZone: utc, now: now, calendar: calendar))
    }

    @Test func startInPastIsFalseOnAnotherDay() {
        #expect(!AddPlanTimeRangeRule.isStartInPast(utcDate(16, 1, 0), on: utcDate(16, 12, 0), cityTimeZone: utc, now: now, calendar: calendar))
    }

    @Test func startInPastComparesAgainstCityMinute() {
        let instant = utcDate(15, 20, 0)
        let cityToday = utcDate(16, 12, 0)
        #expect(AddPlanTimeRangeRule.isStartInPast(utcDate(16, 4, 59), on: cityToday, cityTimeZone: tokyo, now: instant, calendar: calendar))
        #expect(!AddPlanTimeRangeRule.isStartInPast(utcDate(16, 5, 0), on: cityToday, cityTimeZone: tokyo, now: instant, calendar: calendar))
    }
}
