import Foundation
import Testing
import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// Segments and coordinates shared by the time-pending route suites.
private protocol TimePendingRouteFixtures {}

private extension TimePendingRouteFixtures {

    var a: TRPLocation { TRPLocation(lat: 21.01, lon: -86.01) }
    var b: TRPLocation { TRPLocation(lat: 21.02, lon: -86.02) }
    var c: TRPLocation { TRPLocation(lat: 21.03, lon: -86.03) }
    var d: TRPLocation { TRPLocation(lat: 21.04, lon: -86.04) }
    var p: TRPLocation { TRPLocation(lat: 21.09, lon: -86.09) }
    var q: TRPLocation { TRPLocation(lat: 21.08, lon: -86.08) }
    var nowhere: TRPLocation { TRPLocation(lat: 0, lon: 0) }

    var day: String { F57.dayTwo }

    func segment(_ id: String,
                 type: TRPTimelineSegmentType = .bookedActivity,
                 from start: String,
                 to end: String,
                 duration: Double?,
                 at coordinate: TRPLocation?,
                 isNoLocation: Bool = false) -> TRPTimelineSegment {
        let startDateTime = "\(day) \(start)"
        let endDateTime = "\(day) \(end)"
        let segment = TRPTimelineSegment()
        segment.segmentType = type
        segment.available = false
        segment.cityId = 1
        segment.city = F57.city()
        segment.title = id
        segment.startDate = startDateTime
        segment.endDate = endDateTime
        segment.additionalData = TRPSegmentActivityItem(
            activityId: id, bookingId: nil, title: id, imageUrl: nil, description: nil,
            startDatetime: startDateTime, endDatetime: endDateTime, coordinate: coordinate ?? nowhere,
            cancellation: nil, adultCount: 2, childCount: 0, duration: duration, cityId: 1,
            isNoLocation: isNoLocation)
        return segment
    }

    func timed(_ id: String, _ start: String, _ end: String, at coordinate: TRPLocation?,
               type: TRPTimelineSegmentType = .bookedActivity) -> TRPTimelineSegment {
        segment(id, type: type, from: start, to: end, duration: 120, at: coordinate, isNoLocation: coordinate == nil)
    }

    func pending(_ id: String, at coordinate: TRPLocation?, end: String = "23:59") -> TRPTimelineSegment {
        segment(id, from: "00:00", to: end, duration: -1, at: coordinate, isNoLocation: coordinate == nil)
    }

    func pairs(_ locations: [TRPLocation]) -> [[Double]] {
        locations.map { [$0.lat, $0.lon] }
    }
}

/// Route chains of the flat timeline around booked activities whose time is pending, built directly from rows.
@MainActor
@Suite("Timeline Flat Route Time Pending Tests", .serialized)
struct TimelineFlatRouteTimePendingTests: TimePendingRouteFixtures {

    private func booked(_ segment: TRPTimelineSegment, index: Int) -> TimelineFlatRow {
        .bookedActivity(TRPMergedTimelineItem(segment: segment, plan: nil, originalSegmentIndex: index), order: index)
    }

    private func startingPointRow(at coordinate: TRPLocation) -> TimelineFlatRow {
        let item = TRPMergedTimelineItem(segment: TRPTimelineSegment(), plan: nil, originalSegmentIndex: 99)
        return .startingPoint(name: "Hotel", coordinate: coordinate, item: item)
    }

    private func poi(at coordinate: TRPLocation) -> TRPPoi {
        TRPPoi(id: "poi", cityId: 1, name: "Poi",
               image: TRPImage(url: "", width: 1, height: 1),
               icon: "poi", coordinate: coordinate, status: true)
    }

    private func planItem(type: TRPTimelineSegmentType, stepId: Int, at coordinate: TRPLocation, index: Int) -> TRPMergedTimelineItem {
        let segment = TRPTimelineSegment()
        segment.segmentType = type
        segment.startDate = "\(day) 12:00"
        let step = TRPTimelineStep(id: stepId, poi: poi(at: coordinate), score: nil, planId: "1", scoreDetails: [], order: 0,
                                   startDateTimes: "\(day) 12:00:00", endDateTimes: "\(day) 13:00:00",
                                   stepType: "poi", attention: nil, alternatives: [], warningMessage: [])
        let plan = TRPTimelinePlan(id: "1", startDate: "\(day) 12:00", endDate: "\(day) 13:00", steps: [step], generatedStatus: 1)
        return TRPMergedTimelineItem(segment: segment, plan: plan, originalSegmentIndex: index)
    }

    private func chains(_ rows: [TimelineFlatRow]) -> [TimelineFlatRouteChain] {
        TimelineFlatRouteChain.chains(cityId: 1, rows: rows)
    }

    private func keys(_ rows: [TimelineFlatRow]) -> [[String]] {
        chains(rows).map { $0.waypointKeys }
    }

    @Test func pendingBookedWithALocationBetweenTwoTimedItemsLeavesOneChainFromAToC() throws {
        let rows = [booked(timed("A", "09:00", "10:00", at: a), index: 1),
                    booked(pending("P", at: p), index: 2),
                    booked(timed("C", "14:00", "15:00", at: c), index: 3)]

        #expect(rows[1].item?.isBookedTimePending == true)
        #expect(rows[1].routeWaypoint == nil)
        #expect(!rows[1].breaksRouteChain)

        let result = chains(rows)
        try #require(result.count == 1)
        #expect(result[0].waypointKeys == ["g1", "g3"])
        #expect(pairs(result[0].locations) == pairs([a, c]))
        #expect(result[0].destinationKey(ofLeg: 0) == "g3")
        #expect(result[0].destinationKey(ofLeg: 1) == nil)
    }

    /// Deliberate rule: a pending time alone keeps the neighbours linked, even when the item has no location. Only a
    /// timed item without a location breaks the chain.
    @Test(arguments: [true, false])
    func aPendingBookedItemWithoutALocationDoesNotBreakTheChain(flaggedNoLocation: Bool) throws {
        let unlocated = segment("P", from: "00:00", to: "23:59", duration: -1, at: nil, isNoLocation: flaggedNoLocation)
        let rows = [booked(timed("A", "09:00", "10:00", at: a), index: 1),
                    booked(unlocated, index: 2),
                    booked(timed("C", "14:00", "15:00", at: c), index: 3)]

        #expect(rows[1].item?.isBookedTimePending == true)
        #expect(rows[1].item?.isNoLocation == true)
        #expect(rows[1].routeWaypoint == nil)
        #expect(!rows[1].breaksRouteChain)

        let result = chains(rows)
        try #require(result.count == 1)
        #expect(result[0].waypointKeys == ["g1", "g3"])
        #expect(pairs(result[0].locations) == pairs([a, c]))
        #expect(result[0].destinationKey(ofLeg: 0) == "g3")
    }

    @Test func aTimedBookedItemWithoutALocationSplitsTheChainInTwo() throws {
        let rows = [booked(timed("A", "08:00", "09:00", at: a), index: 1),
                    booked(timed("B", "09:00", "10:00", at: b), index: 2),
                    booked(timed("X", "11:00", "12:00", at: nil), index: 3),
                    booked(timed("C", "13:00", "14:00", at: c), index: 4),
                    booked(timed("D", "15:00", "16:00", at: d), index: 5)]

        #expect(rows[2].routeWaypoint == nil)
        #expect(rows[2].breaksRouteChain)

        let result = chains(rows)
        try #require(result.count == 2)
        #expect(result[0].waypointKeys == ["g1", "g2"])
        #expect(pairs(result[0].locations) == pairs([a, b]))
        #expect(result[1].waypointKeys == ["g4", "g5"])
        #expect(pairs(result[1].locations) == pairs([c, d]))
    }

    @Test func aTimedBookedItemWithoutALocationBetweenSingleItemsLeavesNoChain() {
        let rows = [booked(timed("A", "09:00", "10:00", at: a), index: 1),
                    booked(timed("X", "11:00", "12:00", at: nil), index: 2),
                    booked(timed("C", "13:00", "14:00", at: c), index: 3)]

        #expect(chains(rows).count == 0)
    }

    @Test func aTimedBookedItemWithALocationGivesItsWaypointAndIsLinked() throws {
        let rows = [booked(timed("A", "09:00", "10:00", at: a), index: 1),
                    booked(timed("B", "11:00", "12:00", at: b), index: 2),
                    booked(timed("C", "13:00", "14:00", at: c), index: 3)]

        let waypoint = try #require(rows[1].routeWaypoint)
        #expect(waypoint.key == "g2")
        #expect(pairs([waypoint.coordinate]) == pairs([b]))
        let result = chains(rows)
        try #require(result.count == 1)
        #expect(result[0].waypointKeys == ["g1", "g2", "g3"])
        #expect(pairs(result[0].locations) == pairs([a, b, c]))
    }

    @Test func aSinglePendingItemGivesNoWaypointAndNoChain() {
        for coordinate in [p, nil] {
            let row = booked(pending("P", at: coordinate), index: 1)
            #expect(row.routeWaypoint == nil)
            #expect(chains([row]).count == 0)
            #expect(chains([startingPointRow(at: a), row]).count == 0)
        }
    }

    @Test func aStartingPointLinksPastAPendingItemToTheNextTimedItem() {
        let rows = [startingPointRow(at: a),
                    booked(pending("P", at: nil), index: 1),
                    booked(timed("C", "13:00", "14:00", at: c), index: 2)]

        #expect(keys(rows) == [["start", "g2"]])
    }

    @Test func twoPendingItemsAloneFormNoChain() {
        let rows = [booked(pending("P", at: p), index: 1),
                    booked(pending("Q", at: q), index: 2)]

        #expect(rows.compactMap { $0.routeWaypoint }.count == 0)
        #expect(chains(rows).count == 0)
    }

    @Test func twoPendingItemsBetweenTimedItemsLeaveOneChainFromAToC() throws {
        let rows = [booked(timed("A", "09:00", "10:00", at: a), index: 1),
                    booked(pending("P", at: p), index: 2),
                    booked(pending("Q", at: nil), index: 3),
                    booked(timed("C", "14:00", "15:00", at: c), index: 4)]

        let result = chains(rows)
        try #require(result.count == 1)
        #expect(result[0].waypointKeys == ["g1", "g4"])
        #expect(pairs(result[0].locations) == pairs([a, c]))
        #expect(result[0].destinationKey(ofLeg: 0) == "g4")
    }

    @Test func anUnlocatedManualPoiStillBreaksTheChain() {
        let manual = TimelineFlatRow.manualPoi(planItem(type: .manualPoi, stepId: 7, at: nowhere, index: 3), order: 3)
        #expect(manual.breaksRouteChain)
        #expect(manual.routeWaypoint == nil)

        let rows = [booked(timed("A", "08:00", "09:00", at: a), index: 1),
                    booked(timed("B", "09:00", "10:00", at: b), index: 2),
                    manual,
                    booked(timed("C", "13:00", "14:00", at: c), index: 4),
                    booked(timed("D", "15:00", "16:00", at: d), index: 5)]

        #expect(keys(rows) == [["g1", "g2"], ["g4", "g5"]])
    }

    @Test func anUnlocatedPlanStepStillBreaksTheChain() {
        let step = TimelineFlatRow.planStep(planItem(type: .itinerary, stepId: 8, at: nowhere, index: 3), stepIndex: 0, order: 3)
        #expect(step.breaksRouteChain)
        #expect(step.routeWaypoint == nil)

        let rows = [booked(timed("A", "08:00", "09:00", at: a), index: 1),
                    booked(timed("B", "09:00", "10:00", at: b), index: 2),
                    step,
                    booked(timed("C", "13:00", "14:00", at: c), index: 4),
                    booked(timed("D", "15:00", "16:00", at: d), index: 5)]

        #expect(keys(rows) == [["g1", "g2"], ["g4", "g5"]])
    }

    @Test func locatedManualPoiAndPlanStepKeepTheirWaypoints() {
        let rows = [TimelineFlatRow.manualPoi(planItem(type: .manualPoi, stepId: 7, at: a, index: 1), order: 1),
                    booked(pending("P", at: p), index: 2),
                    TimelineFlatRow.planStep(planItem(type: .itinerary, stepId: 8, at: c, index: 3), stepIndex: 0, order: 3)]

        #expect(rows[0].breaksRouteChain)
        #expect(rows[2].breaksRouteChain)
        #expect(keys(rows) == [["s7", "s8"]])
    }

    @Test func aFlexibleReservedItemInABookedRowIsUnaffected() throws {
        let flexible = segment("F", type: .reservedActivity, from: "00:00", to: "23:59", duration: -1, at: b)
        let row = booked(flexible, index: 2)

        #expect(row.item?.isFlexibleActivity == true)
        #expect(row.item?.isBookedTimePending == false)
        #expect(row.breaksRouteChain)
        let waypoint = try #require(row.routeWaypoint)
        #expect(waypoint.key == "g2")
        #expect(pairs([waypoint.coordinate]) == pairs([b]))
    }

    @Test func aTimedReservedItemInABookedRowIsLinkedWhenLocatedAndBreaksWhenNot() {
        func rows(middle coordinate: TRPLocation?) -> [TimelineFlatRow] {
            [booked(timed("A", "08:00", "09:00", at: a), index: 1),
             booked(timed("B", "09:00", "10:00", at: b), index: 2),
             booked(timed("R", "11:00", "12:00", at: coordinate, type: .reservedActivity), index: 3),
             booked(timed("C", "13:00", "14:00", at: c), index: 4),
             booked(timed("D", "15:00", "16:00", at: d), index: 5)]
        }

        #expect(keys(rows(middle: p)) == [["g1", "g2", "g3", "g4", "g5"]])
        #expect(keys(rows(middle: nil)) == [["g1", "g2"], ["g4", "g5"]])
    }

    @Test func aMidnightZeroRangeWithThePlaceholderDurationIsPending() {
        let row = booked(pending("P", at: p, end: "00:00"), index: 1)

        #expect(row.item?.isBookedTimePending == true)
        #expect(row.routeWaypoint == nil)
        #expect(!row.breaksRouteChain)
    }

    private struct NearPending: Sendable {
        let start: String
        let end: String
        let duration: Double?
    }

    @Test(arguments: [NearPending(start: "10:00", end: "12:00", duration: -1),
                      NearPending(start: "00:00", end: "12:00", duration: -1),
                      NearPending(start: "10:00", end: "23:59", duration: -1),
                      NearPending(start: "00:00", end: "23:59", duration: 600),
                      NearPending(start: "00:00", end: "23:59", duration: nil)])
    private func aNearPendingBookedItemKeepsTheTimedBehaviour(_ slot: NearPending) throws {
        let located = booked(segment("N", from: slot.start, to: slot.end, duration: slot.duration, at: p), index: 3)
        #expect(located.item?.isBookedTimePending == false)
        #expect(located.breaksRouteChain)
        let waypoint = try #require(located.routeWaypoint)
        #expect(waypoint.key == "g3")
        #expect(pairs([waypoint.coordinate]) == pairs([p]))

        let unlocated = booked(segment("U", from: slot.start, to: slot.end, duration: slot.duration,
                                       at: nil, isNoLocation: true), index: 3)
        #expect(unlocated.routeWaypoint == nil)
        #expect(unlocated.breaksRouteChain)
        let rows = [booked(timed("A", "08:00", "09:00", at: a), index: 1),
                    booked(timed("B", "09:00", "10:00", at: b), index: 2),
                    unlocated,
                    booked(timed("C", "13:00", "14:00", at: c), index: 4),
                    booked(timed("D", "15:00", "16:00", at: d), index: 5)]
        #expect(keys(rows) == [["g1", "g2"], ["g4", "g5"]])
    }
}

/// Time-pending booked activities listed by the view model of a flat-timeline provider: row order, route chains and
/// map pins. No test requests a route.
final class TimelineFlatRouteTimePendingModelTests: XCTestCase, TimePendingRouteFixtures {

    private var suite: String!
    private var savedProvider: TripianProvider!
    private var repository: F57ParkingRepository!

    override func setUp() {
        super.setUp()
        savedProvider = TRPCoreKit.shared.provider
        TRPCoreKit.shared.provider = .nexus
        suite = "FlatRoutePending-\(UUID().uuidString)"
        repository = F57ParkingRepository()
    }

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        TRPCoreKit.shared.provider = savedProvider
        repository = nil
        super.tearDown()
    }

    private func dayModel(_ segments: [TRPTimelineSegment]) -> TRPTimelineItineraryViewModel {
        let model = F57.makeViewModel(F57.timeline(segments), repository: repository, defaultsSuite: suite)
        F57.selectDay(day, in: model)
        return model
    }

    func testATimedItemAtMidnightListedBeforeThePendingItemIsLinkedToTheNextTimedItem() {
        let model = dayModel([timed("A", "00:00", "02:00", at: a),
                              pending("P", at: p),
                              timed("C", "14:00", "15:00", at: c)])
        XCTAssertEqual(F57.flatTitles(model), ["A", "P", "C"])
        let items = F57.flatItems(model)
        guard items.count == 3 else { return XCTFail("Expected 3 items, got \(items.count)") }
        XCTAssertEqual(items[0].startDate, items[1].startDate)
        XCTAssertEqual(items.map { $0.isBookedTimePending }, [false, true, false])

        let result = model.flatRouteChains()
        guard result.count == 1 else { return XCTFail("Expected 1 chain, got \(result.count)") }
        XCTAssertEqual(result[0].waypointKeys, ["g1", "g3"])
        XCTAssertEqual(pairs(result[0].locations), pairs([a, c]))
        XCTAssertEqual(result[0].destinationKey(ofLeg: 0), "g3")
    }

    func testAPendingItemSortingFirstLeavesTheTimedItemsAsTheWholeChain() {
        let model = dayModel([timed("A", "10:00", "11:00", at: a),
                              timed("C", "14:00", "15:00", at: c),
                              pending("P", at: p)])
        XCTAssertEqual(F57.flatTitles(model), ["P", "A", "C"])
        let result = model.flatRouteChains()
        guard result.count == 1 else { return XCTFail("Expected 1 chain, got \(result.count)") }
        XCTAssertEqual(result[0].waypointKeys, ["g1", "g2"])
        XCTAssertEqual(pairs(result[0].locations), pairs([a, c]))
    }

    func testTheMapKeepsThePinOfALocatedPendingItemWithItsListOrder() {
        let model = dayModel([timed("A", "00:00", "02:00", at: a),
                              pending("P", at: p),
                              timed("C", "14:00", "15:00", at: c)])
        let pins = model.flatOrderedItemsForMap()
        guard pins.count == 3 else { return XCTFail("Expected 3 pins, got \(pins.count)") }
        XCTAssertEqual(pins.map { $0.order }, [1, 2, 3])
        XCTAssertEqual(pins.map { $0.item.coordinate?.lat }, [a.lat, p.lat, c.lat])
        XCTAssertEqual(pins[1].item.coordinate?.lon, p.lon)
        XCTAssertFalse(pins[1].item.isNoLocation)
        XCTAssertTrue(pins[1].item.isFlexibleActivity)
    }

    func testTheMapNumbersAPendingItemThatSortsFirstAsOne() {
        let model = dayModel([timed("A", "10:00", "11:00", at: a), pending("P", at: p)])
        let pins = model.flatOrderedItemsForMap()
        guard pins.count == 2 else { return XCTFail("Expected 2 pins, got \(pins.count)") }
        XCTAssertEqual(pins.map { $0.order }, [1, 2])
        XCTAssertEqual(pins[0].item.coordinate?.lat, p.lat)
        XCTAssertEqual(pins[0].item.coordinate?.lon, p.lon)
        XCTAssertFalse(pins[0].item.isNoLocation)
    }

    func testAFlexibleReservedItemListedByTheViewModelNeitherRoutesNorBreaksTheChain() {
        let flexible = segment("F", type: .reservedActivity, from: "00:00", to: "23:59", duration: -1, at: b)
        let model = dayModel([timed("A", "09:00", "10:00", at: a), flexible, timed("C", "14:00", "15:00", at: c)])
        let rows = model.flatSections.flatMap { $0.rows }
        let flexibleRows = rows.filter { if case .flexibleActivity = $0 { return true } else { return false } }
        guard flexibleRows.count == 1 else { return XCTFail("Expected 1 flexible row, got \(flexibleRows.count)") }
        XCTAssertNil(flexibleRows[0].routeWaypoint)
        XCTAssertFalse(flexibleRows[0].breaksRouteChain)
        XCTAssertEqual(model.flatRouteChains().map { $0.waypointKeys }, [["g1", "g3"]])
    }
}
