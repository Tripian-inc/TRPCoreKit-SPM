import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// The plan scope is the host itinerary widened to the days and cities the server timeline already holds.
final class Finding57PlanScopeMergerTests: XCTestCase {

    private func merged(_ host: TRPItineraryWithActivities, _ segments: [TRPTimelineSegment]) -> TRPItineraryWithActivities {
        TimelinePlanScopeMerger.merged(host, segments: segments)
    }

    private func cityIds(_ itinerary: TRPItineraryWithActivities) -> [Int?] {
        itinerary.destinationItems.map { $0.cityId }
    }

    func testAPlanInsideTheHostScopeKeepsTheHostRangeAndCities() {
        let host = F57.itinerary(start: "2026-06-30 00:00", end: "2026-07-06 23:59")

        let plan = merged(host, [F57.sentinel(), F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00")])

        XCTAssertEqual(plan.startDatetime, "2026-06-30 00:00")
        XCTAssertEqual(plan.endDatetime, "2026-07-06 23:59")
        XCTAssertEqual(cityIds(plan), [1])
    }

    func testTheRangeWidensToTheDateRangeSegmentAndItemDays() {
        let host = F57.itinerary(start: "2026-07-02 00:00", end: "2026-07-04 23:59")

        let plan = merged(host, [F57.sentinel(start: "2026-07-01 00:00", end: "2026-07-05 23:59"),
                                 F57.manualActivity("A", start: "2026-07-08 10:00", end: "2026-07-08 12:00")])

        XCTAssertEqual(plan.startDatetime, "2026-07-01 00:00")
        XCTAssertEqual(plan.endDatetime, "2026-07-08 23:59")
    }

    func testTheRangeWidensOnlyAtTheEndThatThePlanExceeds() {
        let host = F57.itinerary(start: "2026-07-01 08:30", end: "2026-07-05 18:00")

        let plan = merged(host, [F57.sentinel(start: "2026-07-01 00:00", end: "2026-07-05 23:59"),
                                 F57.manualActivity("A", start: "2026-06-28 10:00", end: "2026-06-28 12:00")])

        XCTAssertEqual(plan.startDatetime, "2026-06-28 00:00")
        XCTAssertEqual(plan.endDatetime, "2026-07-05 18:00")
    }

    func testCitiesOfPlanItemsMissingFromTheHostAreAppendedOnce() {
        let host = F57.itinerary(cityIds: [1])

        let plan = merged(host, [F57.sentinel(),
                                 F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00", cityId: 3),
                                 F57.manualActivity("B", start: "2026-07-03 10:00", end: "2026-07-03 12:00", cityId: 3),
                                 F57.manualActivity("C", start: "2026-07-03 13:00", end: "2026-07-03 14:00", cityId: 1)])

        XCTAssertEqual(cityIds(plan), [1, 3])
        XCTAssertEqual(plan.destinationItems.last?.title, "City3")
        XCTAssertEqual(plan.destinationItems.last?.coordinate, "21.1,-86.8")
    }

    func testBookedActivityCitiesAreNotAddedUnlessAnotherItemIsInThatCity() {
        let host = F57.itinerary(cityIds: [1])

        let plan = merged(host, [F57.sentinel(),
                                 F57.bookedActivity("B", start: "2026-07-02 10:00", end: "2026-07-02 12:00", cityId: 4),
                                 F57.bookedActivity("C", start: "2026-07-03 10:00", end: "2026-07-03 12:00", cityId: 5),
                                 F57.manualActivity("A", start: "2026-07-04 10:00", end: "2026-07-04 12:00", cityId: 5)])

        XCTAssertEqual(cityIds(plan), [1, 5])
    }

    func testTheDateRangeSegmentAndCitylessItemsAddNoCity() {
        let host = F57.itinerary(cityIds: [1])
        let sentinel = F57.sentinel()
        sentinel.city = F57.city(9)
        let cityless = F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00")
        cityless.city = nil
        let zeroCity = F57.manualActivity("B", start: "2026-07-02 13:00", end: "2026-07-02 14:00")
        zeroCity.city = F57.city(0)

        let plan = merged(host, [sentinel, cityless, zeroCity])

        XCTAssertEqual(cityIds(plan), [1])
    }

    func testFieldsThePlanDoesNotWidenKeepTheHostValues() {
        let host = F57.itinerary(hostItems: [F57.hostItem("Z")])

        let plan = merged(host, [F57.sentinel(), F57.manualActivity("A", start: "2026-07-09 10:00", end: "2026-07-09 12:00", cityId: 2)])

        XCTAssertEqual(plan.tripItems?.map { $0.activityId }, ["Z"])
        XCTAssertEqual(plan.uniqueId, host.uniqueId)
        XCTAssertEqual(host.endDatetime, "2026-07-05 23:59")
        XCTAssertEqual(cityIds(host), [1])
    }

    func testBookedActivityDaysDoNotWidenTheRange() {
        let host = F57.itinerary(start: "2026-07-01 00:00", end: "2026-07-05 23:59")

        let plan = merged(host, [F57.sentinel(),
                                 F57.bookedActivity("B", start: "2026-07-09 10:00", end: "2026-07-09 12:00"),
                                 F57.manualActivity("A", start: "2026-07-07 10:00", end: "2026-07-07 12:00")])

        XCTAssertEqual(plan.startDatetime, "2026-07-01 00:00")
        XCTAssertEqual(plan.endDatetime, "2026-07-07 23:59")
    }

    func testPlanDaysAreBothDateRangeEndsAndEveryNonBookedItemStartDay() {
        let days = TimelinePlanScopeMerger.planDays(in: [
            F57.sentinel(start: "2026-07-01 00:00", end: "2026-07-05 23:59"),
            F57.manualActivity("A", start: "2026-07-03 22:00", end: "2026-07-04 01:00"),
            F57.bookedActivity("B", start: "2026-06-20 10:00", end: "2026-06-20 12:00"),
        ])

        XCTAssertEqual(days, ["2026-07-01", "2026-07-05", "2026-07-03"])
    }

    func testTheDisplayedRangeWidensBothEndsToItemDaysOutsideTheDateRange() {
        let range = TimelinePlanScopeMerger.displayedDateRange(
            start: "2026-07-01 00:00", end: "2026-07-05 23:59",
            segments: [F57.sentinel(),
                       F57.manualActivity("A", start: "2026-06-29 10:00", end: "2026-06-29 12:00"),
                       F57.bookedActivity("B", start: "2026-07-08 10:00", end: "2026-07-08 12:00")])

        XCTAssertEqual(range.start, "2026-06-29 00:00")
        XCTAssertEqual(range.end, "2026-07-08 23:59")
    }

    func testTheDisplayedRangeIsUnchangedWhenEveryItemIsInsideIt() {
        let range = TimelinePlanScopeMerger.displayedDateRange(
            start: "2026-07-01 08:30", end: "2026-07-05 18:00",
            segments: [F57.sentinel(),
                       F57.manualActivity("A", start: "2026-07-01 10:00", end: "2026-07-01 12:00"),
                       F57.manualActivity("B", start: "2026-07-05 10:00", end: "2026-07-05 12:00")])

        XCTAssertEqual(range.start, "2026-07-01 08:30")
        XCTAssertEqual(range.end, "2026-07-05 18:00")
    }

    func testTheDisplayedRangeIgnoresTheDateRangeSegmentAndUnreadableItemDates() {
        let unreadable = F57.manualActivity("A", start: "2026-07-03 10:00", end: "2026-07-03 12:00")
        unreadable.startDate = "garbage-value"
        unreadable.additionalData?.startDatetime = "garbage-value"
        let undated = F57.manualActivity("B", start: "2026-07-03 10:00", end: "2026-07-03 12:00")
        undated.startDate = nil
        undated.additionalData?.startDatetime = nil

        let range = TimelinePlanScopeMerger.displayedDateRange(
            start: "2026-07-01 00:00", end: "2026-07-05 23:59",
            segments: [F57.sentinel(start: "2026-06-01 00:00", end: "2026-08-01 23:59"), unreadable, undated])

        XCTAssertEqual(range.start, "2026-07-01 00:00")
        XCTAssertEqual(range.end, "2026-07-05 23:59")
    }

    func testTheDisplayedRangeReadsTheItemDayFromItsActivityDataFirst() {
        let item = F57.manualActivity("A", start: "2026-07-03 10:00", end: "2026-07-03 12:00")
        item.additionalData?.startDatetime = "2026-07-09 10:00"

        let range = TimelinePlanScopeMerger.displayedDateRange(
            start: "2026-07-01 00:00", end: "2026-07-05 23:59", segments: [F57.sentinel(), item])

        XCTAssertEqual(range.start, "2026-07-01 00:00")
        XCTAssertEqual(range.end, "2026-07-09 23:59")
    }
}
