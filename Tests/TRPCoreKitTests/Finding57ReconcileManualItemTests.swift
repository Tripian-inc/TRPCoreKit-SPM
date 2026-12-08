import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// I5: the open-time reconcile must not delete a manual reserved activity; only booked activities follow the host scope.
final class Finding57ReconcileManualItemTests: XCTestCase {

    private var repository: F57ParkingRepository!
    private var model: TRPTimelineItineraryViewModel!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "Finding57Reconcile-\(UUID().uuidString)"
        repository = F57ParkingRepository()
    }

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        model = nil
        repository = nil
        super.tearDown()
    }

    private func buildModel(_ segments: [TRPTimelineSegment], itinerary: TRPItineraryWithActivities) {
        model = F57.makeViewModel(F57.timeline(segments), repository: repository, defaultsSuite: suite)
        model.itineraryModel = itinerary
    }

    private var segments: [TRPTimelineSegment] { model.timeline?.tripProfile?.segments ?? [] }

    private func manual(_ id: String, _ start: String, _ end: String, cityId: Int = 1) -> TRPTimelineSegment {
        F57.manualActivity(id, start: start, end: end, cityId: cityId)
    }

    private func allCandidates(_ itinerary: TRPItineraryWithActivities) -> [Int] {
        let all = segments
        let found = model.collectReservedNowBookedSegments(in: all, itinerary: itinerary)
            + model.collectBookedSegmentsMissingFromHost(in: all, itinerary: itinerary)
            + model.collectSegmentsForRemovedCities(in: all, itinerary: itinerary)
            + model.collectSegmentsOutOfDateRange(in: all, itinerary: itinerary)
        return found.map { $0.index }.sorted()
    }

    func testManualItemsInsideTheRangeAreNoRemovalCandidates() {
        let itinerary = F57.itinerary()
        buildModel([manual("A", "2026-07-02 10:00", "2026-07-02 12:00"),
                    manual("B", "2026-07-02 13:00", "2026-07-02 15:00"),
                    manual("C", "2026-07-02 16:00", "2026-07-02 18:00")], itinerary: itinerary)

        XCTAssertEqual(allCandidates(itinerary), [])
    }

    func testManualItemsOnTheFirstAndLastTripDayAreKept() {
        let itinerary = F57.itinerary()
        buildModel([manual("A", "2026-07-01 00:00", "2026-07-01 01:00"),
                    manual("B", "2026-07-05 22:00", "2026-07-05 23:59")], itinerary: itinerary)

        XCTAssertEqual(model.collectSegmentsOutOfDateRange(in: segments, itinerary: itinerary).count, 0)
    }

    func testManualItemsOutsideTheHostRangeAreNoOutOfDateRangeCandidates() {
        let itinerary = F57.itinerary()
        buildModel([manual("A", "2026-06-30 10:00", "2026-06-30 12:00"),
                    manual("B", "2026-07-06 10:00", "2026-07-06 12:00"),
                    manual("C", "2026-07-03 10:00", "2026-07-03 12:00")], itinerary: itinerary)

        XCTAssertEqual(model.collectSegmentsOutOfDateRange(in: segments, itinerary: itinerary).count, 0)
    }

    func testBookedItemsOutsideTheHostRangeAreOutOfDateRangeCandidates() {
        let itinerary = F57.itinerary()
        buildModel([F57.bookedActivity("A", start: "2026-06-30 10:00", end: "2026-06-30 12:00"),
                    F57.bookedActivity("B", start: "2026-07-06 10:00", end: "2026-07-06 12:00"),
                    F57.bookedActivity("C", start: "2026-07-03 10:00", end: "2026-07-03 12:00")], itinerary: itinerary)

        let found = model.collectSegmentsOutOfDateRange(in: segments, itinerary: itinerary)

        XCTAssertEqual(found.map { $0.index }, [1, 2])
        XCTAssertTrue(found.allSatisfy { $0.reason == .outOfDateRange })
    }

    func testTheDateRangeSentinelIsNeverARemovalCandidate() {
        let itinerary = F57.itinerary(start: "2026-08-01 00:00", end: "2026-08-02 23:59")
        buildModel([], itinerary: itinerary)

        XCTAssertEqual(model.collectSegmentsOutOfDateRange(in: segments, itinerary: itinerary).count, 0)
    }

    func testTwoManualItemsAtTheSameTimeAreKept() {
        let itinerary = F57.itinerary()
        buildModel([manual("A", "2026-07-02 10:00", "2026-07-02 12:00"),
                    manual("B", "2026-07-02 10:00", "2026-07-02 12:00")], itinerary: itinerary)

        XCTAssertEqual(allCandidates(itinerary), [])
    }

    func testTheSameActivityTwiceInsideTheRangeIsKept() {
        let itinerary = F57.itinerary()
        buildModel([manual("A", "2026-07-02 10:00", "2026-07-02 12:00"),
                    manual("A", "2026-07-02 10:00", "2026-07-02 12:00")], itinerary: itinerary)

        XCTAssertEqual(allCandidates(itinerary), [])
    }

    func testManualItemInACityMissingFromTheDestinationsIsNotACityRemovedCandidate() {
        let itinerary = F57.itinerary(cityIds: [1])
        buildModel([manual("A", "2026-07-02 10:00", "2026-07-02 12:00", cityId: 2)], itinerary: itinerary)

        XCTAssertEqual(model.collectSegmentsForRemovedCities(in: segments, itinerary: itinerary).count, 0)
    }

    func testBookedItemInACityMissingFromTheDestinationsIsACityRemovedCandidate() {
        let itinerary = F57.itinerary(cityIds: [1])
        buildModel([F57.bookedActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00", cityId: 2)], itinerary: itinerary)

        let found = model.collectSegmentsForRemovedCities(in: segments, itinerary: itinerary)

        XCTAssertEqual(found.map { $0.index }, [1])
        XCTAssertEqual(found.first?.reason, .cityRemoved)
    }

    func testManualItemInADestinationCityIsNotACityRemovedCandidate() {
        let itinerary = F57.itinerary(cityIds: [1])
        buildModel([manual("A", "2026-07-02 10:00", "2026-07-02 12:00", cityId: 1)], itinerary: itinerary)

        XCTAssertEqual(model.collectSegmentsForRemovedCities(in: segments, itinerary: itinerary).count, 0)
    }

    func testManualReservedItemIsNeverANotInHostReservationsCandidate() {
        let itinerary = F57.itinerary(hostItems: [F57.hostItem("Z")])
        buildModel([manual("A", "2026-07-02 10:00", "2026-07-02 12:00")], itinerary: itinerary)

        XCTAssertEqual(model.collectBookedSegmentsMissingFromHost(in: segments, itinerary: itinerary).count, 0)
    }

    func testManualItemWithAnotherProductThanTheHostBookingIsKept() {
        let itinerary = F57.itinerary(hostItems: [F57.hostItem("Z")])
        buildModel([manual("A", "2026-07-02 10:00", "2026-07-02 12:00")], itinerary: itinerary)

        XCTAssertEqual(model.collectReservedNowBookedSegments(in: segments, itinerary: itinerary).count, 0)
    }

    func testManualItemWithTheSameProductAsAHostBookingIsPairedForRemoval() {
        let itinerary = F57.itinerary(hostItems: [F57.hostItem("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00")])
        buildModel([manual("A", "2026-07-02 10:00", "2026-07-02 12:00")], itinerary: itinerary)

        let found = model.collectReservedNowBookedSegments(in: segments, itinerary: itinerary)

        XCTAssertEqual(found.map { $0.index }, [1])
        XCTAssertEqual(found.first?.reason, .reservedNowBooked)
    }

    func testManualItemWithTheSameProductAsAHostBookingOnAnotherDayIsKept() {
        let itinerary = F57.itinerary(hostItems: [F57.hostItem("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00")])
        buildModel([manual("A", "2026-07-03 10:00", "2026-07-03 12:00")], itinerary: itinerary)
        var finished = false

        XCTAssertEqual(model.collectReservedNowBookedSegments(in: segments, itinerary: itinerary).count, 0)

        model.reconcileSegmentsWithItinerary { _ in finished = true }
        F57.spin { finished }

        XCTAssertTrue(finished)
        XCTAssertEqual(repository.deletedIndexes, [])
        XCTAssertEqual(segments.last?.segmentType, .reservedActivity)
        XCTAssertEqual(segments.last?.additionalData?.activityId, "A")
    }

    func testReconcileWithAllItemsInsideTheRangeSendsNoDeleteAndKeepsEverySegment() {
        buildModel([manual("A", "2026-07-02 10:00", "2026-07-02 12:00"),
                    manual("B", "2026-07-02 13:00", "2026-07-02 15:00")], itinerary: F57.itinerary())
        var finished = false

        model.reconcileSegmentsWithItinerary { _ in finished = true }
        F57.spin { finished }

        XCTAssertTrue(finished)
        XCTAssertEqual(repository.deletedIndexes, [])
        XCTAssertEqual(segments.count, 3)
    }

    func testReconcileKeepsManualItemsOutsideTheHostRange() {
        buildModel([manual("A", "2026-07-02 10:00", "2026-07-02 12:00"),
                    manual("B", "2026-07-07 10:00", "2026-07-07 12:00"),
                    manual("C", "2026-07-03 10:00", "2026-07-03 12:00"),
                    manual("D", "2026-06-20 10:00", "2026-06-20 12:00")], itinerary: F57.itinerary())
        var finished = false

        model.reconcileSegmentsWithItinerary { _ in finished = true }
        F57.spin { finished }

        XCTAssertTrue(finished)
        XCTAssertEqual(repository.deletedIndexes, [])
        XCTAssertEqual(segments.compactMap { $0.additionalData?.activityId }, ["A", "B", "C", "D"])
    }

    func testReconcileDeletesOnlyTheOutOfRangeBookedItemsHighestIndexFirst() {
        buildModel([F57.bookedActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00"),
                    F57.bookedActivity("B", start: "2026-07-07 10:00", end: "2026-07-07 12:00"),
                    manual("C", "2026-07-03 10:00", "2026-07-03 12:00"),
                    F57.bookedActivity("D", start: "2026-06-20 10:00", end: "2026-06-20 12:00")], itinerary: F57.itinerary())
        var finished = false

        model.reconcileSegmentsWithItinerary { _ in finished = true }
        F57.spin { finished }

        XCTAssertTrue(finished)
        XCTAssertEqual(repository.deletedIndexes, [4, 2])
        XCTAssertEqual(segments.compactMap { $0.additionalData?.activityId }, ["A", "C"])
    }
}
