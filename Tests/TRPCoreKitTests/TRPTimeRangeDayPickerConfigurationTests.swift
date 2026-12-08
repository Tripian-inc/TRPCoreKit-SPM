import Foundation
import Testing
@testable import TRPCoreKit

/// The day row opens on the incoming trip day and is refused when that day is not among the offered days.
@Suite("Time Range Day Picker Configuration Tests")
struct TRPTimeRangeDayPickerConfigurationTests {

    private let days = ["2031-03-10", "2031-03-11", "2031-03-12"].compactMap { CityDayClock.tripDay(fromYMD: $0) }

    private func make(days: [Date], initialDay: Date?) -> TRPTimeRangeDayPickerConfiguration? {
        TRPTimeRangeDayPickerConfiguration(days: days,
                                           initialDay: initialDay,
                                           cityForDay: { _ in nil },
                                           isAlreadyPlanned: { _ in false },
                                           scheduleWarningSource: { _ in nil })
    }

    @Test func opensOnTheIncomingDay() throws {
        let configuration = try #require(make(days: days, initialDay: days[1]))
        #expect(configuration.initialIndex == 1)
        #expect(CityDayClock.dayKey(configuration.initialDay) == "2031-03-11")
    }

    @Test func initialDayMatchesByTripDayNotByInstant() throws {
        let sameDayLater = days[2].addingTimeInterval(5 * 3600)
        let configuration = try #require(make(days: days, initialDay: sameDayLater))
        #expect(configuration.initialIndex == 2)
    }

    @Test func emptyDaysYieldNoConfiguration() {
        #expect(make(days: [], initialDay: days[0]) == nil)
    }

    @Test func missingInitialDayYieldsNoConfiguration() {
        #expect(make(days: days, initialDay: nil) == nil)
    }

    @Test func initialDayOutsideTheOfferedDaysYieldsNoConfiguration() throws {
        let other = try #require(CityDayClock.tripDay(fromYMD: "2031-04-01"))
        #expect(make(days: days, initialDay: other) == nil)
    }

    @Test func indexLookupReturnsNilWhenAbsent() throws {
        let other = try #require(CityDayClock.tripDay(fromYMD: "2031-04-01"))
        #expect(TRPTimeRangeDayPickerConfiguration.index(of: other, in: days) == nil)
        #expect(TRPTimeRangeDayPickerConfiguration.index(of: days[0], in: days) == 0)
    }
}
