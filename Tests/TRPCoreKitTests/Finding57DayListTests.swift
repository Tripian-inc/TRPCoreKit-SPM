import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// I3 and I4: item identity collisions and which manual activities the day list and the flat timeline show.
final class Finding57DayListTests: XCTestCase {

    private var suite: String!
    private var savedProvider: TripianProvider!
    private var repository: F57ParkingRepository!

    override func setUp() {
        super.setUp()
        savedProvider = TRPCoreKit.shared.provider
        TRPCoreKit.shared.provider = .nexus
        suite = "Finding57Day-\(UUID().uuidString)"
        repository = F57ParkingRepository()
    }

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        TRPCoreKit.shared.provider = savedProvider
        repository = nil
        super.tearDown()
    }

    private func merged(_ segment: TRPTimelineSegment, index: Int = 0) -> TRPMergedTimelineItem {
        TRPMergedTimelineItem(segment: segment, plan: nil, originalSegmentIndex: index)
    }

    private func dayTwoModel(_ segments: [TRPTimelineSegment]) -> TRPTimelineItineraryViewModel {
        let model = F57.makeViewModel(F57.timeline(segments), repository: repository, defaultsSuite: suite)
        F57.selectDay(F57.dayTwo, in: model)
        return model
    }

    private func plainSegment(title: String?, start: String?) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = .reservedActivity
        segment.title = title
        segment.startDate = start
        return segment
    }

    // MARK: - I3 identity

    func testSameActivityOnTheSameDayHasTheSameUniqueIdAndComparesEqual_documentsCollision() {
        let first = merged(F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00"), index: 1)
        let second = merged(F57.manualActivity("A", start: "2026-07-02 15:00", end: "2026-07-02 17:00"), index: 2)

        XCTAssertEqual(first.uniqueId, "activity_A_2026-07-02")
        XCTAssertEqual(first.uniqueId, second.uniqueId)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.hashValue, second.hashValue)
        XCTAssertEqual(Set([first, second]).count, 1)
    }

    func testSameActivityOnDifferentDaysHasDifferentUniqueIds() {
        let first = merged(F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00"))
        let second = merged(F57.manualActivity("A", start: "2026-07-03 10:00", end: "2026-07-03 12:00"))

        XCTAssertNotEqual(first.uniqueId, second.uniqueId)
        XCTAssertNotEqual(first, second)
    }

    func testDifferentActivitiesAtTheSameTimeOnTheSameDayAreDistinct() {
        let first = merged(F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00"))
        let second = merged(F57.manualActivity("B", start: "2026-07-02 10:00", end: "2026-07-02 12:00"))

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(Set([first, second]).count, 2)
    }

    func testSegmentsWithoutActivityIdAndTheSameTitleAndStartShareAUniqueId_documentsCollision() {
        let first = merged(plainSegment(title: "Walk", start: "2026-07-02 10:00"), index: 1)
        let second = merged(plainSegment(title: "Walk", start: "2026-07-02 10:00"), index: 2)

        XCTAssertEqual(first.uniqueId, "segment_2026-07-02 10:00_Walk")
        XCTAssertEqual(first, second)
    }

    func testSegmentsWithoutTitleFallBackToTheirSegmentIndex() {
        let first = merged(plainSegment(title: nil, start: nil), index: 1)
        let second = merged(plainSegment(title: nil, start: nil), index: 2)

        XCTAssertEqual(first.uniqueId, "segment_1")
        XCTAssertNotEqual(first, second)
    }

    func testBookingIdWinsOverActivityIdInTheUniqueId() {
        let segment = F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00")
        segment.additionalData?.bookingId = "bk1"

        XCTAssertEqual(merged(segment).uniqueId, "booking_bk1")
    }

    func testDayListKeepsBothRowsOfTheSameActivityAddedTwiceOnOneDay() {
        let model = dayTwoModel([
            F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00"),
            F57.manualActivity("A", start: "2026-07-02 15:00", end: "2026-07-02 17:00")
        ])

        XCTAssertEqual(F57.listedItems(model).count, 2)
        XCTAssertEqual(F57.flatItems(model).count, 2)
    }

    func testDateGroupedTimelineDoesNotDedupeItemsWithEqualUniqueIds() {
        let first = merged(F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00"), index: 1)
        let second = merged(F57.manualActivity("A", start: "2026-07-02 15:00", end: "2026-07-02 17:00"), index: 2)

        let grouped = TRPDateGroupedTimeline(items: [first, second])

        XCTAssertEqual(grouped.items(forDateString: "2026-07-02").count, 2)
    }

    // MARK: - I4 day list and flat timeline

    func testThreeAddsOnOneDayAllShowInTheDayListAndTheFlatTimeline() {
        let model = dayTwoModel([
            F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00"),
            F57.manualActivity("B", start: "2026-07-02 13:00", end: "2026-07-02 15:00"),
            F57.manualActivity("C", start: "2026-07-02 16:00", end: "2026-07-02 18:00")
        ])

        XCTAssertEqual(F57.listedItems(model).count, 3)
        XCTAssertEqual(F57.flatTitles(model), ["Tour A", "Tour B", "Tour C"])
    }

    func testFlatTimelineOrdersByStartTimeNotByInsertionOrder() {
        let model = dayTwoModel([
            F57.manualActivity("C", start: "2026-07-02 16:00", end: "2026-07-02 18:00"),
            F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00"),
            F57.manualActivity("B", start: "2026-07-02 13:00", end: "2026-07-02 15:00")
        ])

        XCTAssertEqual(F57.flatTitles(model), ["Tour A", "Tour B", "Tour C"])
    }

    func testUnknownDurationItemEndingWhereItStartsStaysInTheFlatTimeline() {
        let model = dayTwoModel([
            F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 10:00", duration: nil),
            F57.manualActivity("B", start: "2026-07-02 13:00", end: "2026-07-02 15:00")
        ])

        XCTAssertEqual(F57.flatTitles(model), ["Tour A", "Tour B"])
    }

    func testItemSpillingIntoTheNextDayShowsOnlyOnItsStartDay() {
        let model = dayTwoModel([
            F57.manualActivity("A", start: "2026-07-02 23:00", end: "2026-07-03 01:00")
        ])

        XCTAssertEqual(F57.flatTitles(model), ["Tour A"])
        F57.selectDay("2026-07-03", in: model)
        XCTAssertEqual(F57.listedItems(model).count, 0)
    }

    func testItemsAtMidnightAndAtTheEndOfTheDayWithARealDurationAreTimedRowsNotFlexible() {
        let model = dayTwoModel([
            F57.manualActivity("A", start: "2026-07-02 00:00", end: "2026-07-02 01:00", duration: 60),
            F57.manualActivity("B", start: "2026-07-02 23:59", end: "2026-07-02 23:59", duration: 60)
        ])

        XCTAssertEqual(F57.listedItems(model).filter { $0.isFlexibleActivity }.count, 0)
        XCTAssertEqual(F57.flatTitles(model), ["Tour A", "Tour B"])
    }

    func testFlexibleItemOccupiesExactlyOneFlatRowAndIsListedFirst() {
        let model = dayTwoModel([
            F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00"),
            F57.manualActivity("F", start: "2026-07-02 00:00", end: "2026-07-02 23:59", duration: -1)
        ])

        XCTAssertEqual(F57.listedItems(model).first?.title, "Tour F")
        XCTAssertEqual(F57.flatTitles(model), ["Tour F", "Tour A"])
        let flexibleRows = model.flatSections.flatMap { $0.rows }.filter {
            if case .flexibleActivity = $0 { return true }
            return false
        }
        XCTAssertEqual(flexibleRows.count, 1)
    }

    func testThreeItemsAtTheSameTimeAreNeverDroppedOnlyFlaggedAsConflicts() {
        let model = dayTwoModel([
            F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00"),
            F57.manualActivity("B", start: "2026-07-02 10:00", end: "2026-07-02 12:00"),
            F57.manualActivity("C", start: "2026-07-02 11:00", end: "2026-07-02 13:00")
        ])

        XCTAssertEqual(F57.listedItems(model).count, 3)
        XCTAssertEqual(F57.flatItems(model).count, 3)
        XCTAssertTrue(F57.listedItems(model).allSatisfy { $0.hasConflict })
    }

    func testSpaceSeparatedStartWithAndWithoutSecondsLandsOnTheSameDayAndParses() {
        let short = merged(F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 11:00"))
        let long = merged(F57.manualActivity("B", start: "2026-07-02 10:00:00", end: "2026-07-02 11:00:00"))

        XCTAssertEqual(short.dateString, "2026-07-02")
        XCTAssertEqual(long.dateString, "2026-07-02")
        XCTAssertNotNil(short.startDate)
        XCTAssertNotNil(long.startDate)
        XCTAssertEqual(short.startDate, long.startDate)
    }

    func testIsoTAndOffsetStartsKeepTheirDayButHaveNoParsedStartDate_documentsFormatSensitivity() {
        let withT = merged(F57.manualActivity("A", start: "2026-07-02T10:00:00", end: "2026-07-02T11:00:00"))
        let withOffset = merged(F57.manualActivity("B", start: "2026-07-02T10:00:00-05:00", end: "2026-07-02T11:00:00-05:00"))

        XCTAssertEqual(withT.dateString, "2026-07-02")
        XCTAssertEqual(withOffset.dateString, "2026-07-02")
        XCTAssertNil(withT.startDate)
        XCTAssertNil(withOffset.startDate)
    }

    func testItemWithAnUnparsedStartSortsAfterTimedItemsInTheFlatTimeline_documentsFormatSensitivity() {
        let model = dayTwoModel([
            F57.manualActivity("T", start: "2026-07-02T09:00:00", end: "2026-07-02T10:00:00"),
            F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00")
        ])

        XCTAssertEqual(F57.flatTitles(model), ["Tour A", "Tour T"])
    }

    func testDayTabsComeFromTheDateSentinelAndNotFromTheItems() {
        let model = dayTwoModel([F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00")])

        XCTAssertEqual(F57.dayKeys(model), ["2026-07-01", "2026-07-02", "2026-07-03", "2026-07-04", "2026-07-05"])
    }
}
