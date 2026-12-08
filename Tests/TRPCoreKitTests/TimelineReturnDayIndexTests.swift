import Foundation
import Testing
@testable import TRPCoreKit

/// The day index the timeline selects when the POI listing returns with the day an item was added to.
@Suite("Timeline Return Day Index Tests")
struct TimelineReturnDayIndexTests {

    private let firstDay = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeTimeline(dayCount: Int) -> TRPTimelineItineraryViewModel {
        let timeline = TRPTimelineItineraryViewModel(timeline: nil)
        timeline.allTripDates = (0..<dayCount).map { firstDay.addingTimeInterval(Double($0) * 86_400) }
        return timeline
    }

    @Test func targetDayResolvesToItsTripDayIndex() {
        let timeline = makeTimeline(dayCount: 4)

        #expect(timeline.availableDayIndex(of: firstDay.addingTimeInterval(2 * 86_400)) == 2)
    }

    @Test func targetDayMatchesByTripDayRegardlessOfTimeOfDay() {
        let timeline = makeTimeline(dayCount: 3)
        let laterOnSecondDay = firstDay.addingTimeInterval(86_400 + 3_600)

        #expect(CityDayClock.dayCalendar.isDate(laterOnSecondDay, inSameDayAs: firstDay.addingTimeInterval(86_400)))
        #expect(timeline.availableDayIndex(of: laterOnSecondDay) == 1)
    }

    @Test func dayOutsideTheTripHasNoIndex() {
        let timeline = makeTimeline(dayCount: 2)

        #expect(timeline.availableDayIndex(of: firstDay.addingTimeInterval(10 * 86_400)) == nil)
    }
}
