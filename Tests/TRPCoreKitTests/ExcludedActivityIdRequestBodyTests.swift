import XCTest
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// Encoded request bodies built by a mapper that reads catalogue records from the given suite.
enum TimelineBodyFixtures {

    static func mapper(_ defaults: UserDefaults) -> TimelineProfileMapper {
        TimelineProfileMapper {
            TRPActivityCatalogIdStorage.typedCode(providerId: $0, productCode: $1, defaults: defaults)
        }
    }

    static func segmentBody(_ profile: TRPCreateEditTimelineSegmentProfile,
                            defaults: UserDefaults) throws -> [String: Any] {
        let settings = try XCTUnwrap(mapper(defaults).makeTimelineSegmentSettings(editTimelineProfile: profile,
                                                                                  tripHash: profile.tripHash))
        return try decoded(settings.getParameters())
    }

    static func timelineBody(_ profile: TRPTimelineProfile, defaults: UserDefaults) throws -> [String: Any] {
        let settings = try XCTUnwrap(mapper(defaults).makeTimelineSettings(profile: profile))
        return try decoded(settings.getParameters())
    }

    private static func decoded(_ parameters: [String: Any]) throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: parameters)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

/// `excludedActivityIds` of segment bodies built from stored values. XCTest, because the provider is a global.
final class ExcludedActivityIdRequestBodyTests: XCTestCase {

    private var suite: String!
    private var defaults: UserDefaults!
    private var savedTimeZone: TimeZone!
    private var savedProvider: TripianProvider!
    private var savedCurrency: String!

    override func setUp() {
        super.setUp()
        savedTimeZone = NSTimeZone.default
        savedProvider = TRPCoreKit.shared.provider
        savedCurrency = TRPClient.getCurrency()
        NSTimeZone.default = TimeZone(identifier: "Europe/Istanbul")!
        TRPCoreKit.shared.provider = .nexus
        TRPClient.changeCurrency("USD")
        suite = "trp.tests.excludedbody.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        NSTimeZone.default = savedTimeZone
        TRPCoreKit.shared.provider = savedProvider
        TRPClient.changeCurrency(savedCurrency)
        TRPTimelineRefreshState.shared.setIdle()
        super.tearDown()
    }

    private func record(_ code: String, _ type: String = "TKT", providerId: Int = 7) {
        defaults.set("\(code)¬\(type)", forKey: TRPActivityCatalogIdStorage.key(providerId: providerId,
                                                                              productCode: code))
    }

    private func storedSegment(_ excluded: [String]?) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = .itinerary
        segment.title = "Recommendations"
        segment.available = true
        segment.distinctPlan = true
        segment.smartRecommendation = true
        segment.startDate = "2027-01-12 09:00"
        segment.endDate = "2027-01-12 22:00"
        segment.city = AnchorFixtures.city()
        segment.cityId = AnchorFixtures.cityId
        segment.adults = 4
        segment.excludedActivityIds = excluded
        return segment
    }

    /// Built as the edit callers build it: copied from the segment, `additionalData` set afterwards.
    private func editProfile(_ segment: TRPTimelineSegment) -> TRPCreateEditTimelineSegmentProfile {
        let profile = TRPCreateEditTimelineSegmentProfile(from: segment, tripHash: F57.tripHash, segmentIndex: 2)
        profile.additionalData = segment.additionalData
        return profile
    }

    private func editBody(_ excluded: [String]?) throws -> [String: Any] {
        try TimelineBodyFixtures.segmentBody(editProfile(storedSegment(excluded)), defaults: defaults)
    }

    private func sent(_ excluded: [String]?) throws -> [String]? {
        try editBody(excluded)["excludedActivityIds"] as? [String]
    }

    private func assertUnchanged(_ ids: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try sent(ids), ids, file: file, line: line)
    }

    func testAStoredBareListIsSentTyped() throws {
        record("4695")
        record("218169", "CVT")

        XCTAssertEqual(try sent(["J_4695_7_141", "J_218169_7_141"]),
                       ["J_4695¬TKT_7_141", "J_218169¬CVT_7_141"])
    }

    func testATimeEditThroughTheViewModelSendsTheStoredListTyped() throws {
        record("4695")
        record("218169", "CVT")
        let stored = ["J_4695_7_141", "J_218169_7_141"]
        let segment = storedSegment(stored)
        let repository = F57ParkingRepository()
        repository.createEditResult = .success(false)
        let viewModel = F57.makeViewModel(F57.timeline([segment]), repository: repository, defaultsSuite: suite)

        viewModel.updateSegmentTime(segment: segment, startTime: "10:00", endTime: "12:00") { _ in }
        F57.spin { !repository.createdProfiles.isEmpty }

        let profile = try XCTUnwrap(repository.createdProfiles.first)
        let body = try TimelineBodyFixtures.segmentBody(profile, defaults: defaults)
        XCTAssertEqual(body["excludedActivityIds"] as? [String], ["J_4695¬TKT_7_141", "J_218169¬CVT_7_141"])
        XCTAssertEqual(body["segmentIndex"] as? Int, 1)
        XCTAssertEqual(segment.excludedActivityIds, stored)
    }

    func testAStoredTypedListIsSentAsItIs() throws {
        record("4695")
        record("218169", "CVT")

        try assertUnchanged(["J_4695¬TKT_7_141", "J_218169¬CVT_7_141"])
    }

    func testAStoredTypeWinsOverADifferentRecord() throws {
        record("4695", "CVT")

        try assertUnchanged(["J_4695¬TKT_7_141"])
    }

    func testAStoredBareListIsSentAsItIsWithoutRecords() throws {
        try assertUnchanged(["J_4695_7_141", "J_218169_7_141"])
    }

    func testABareAndATypedFormOfOneProductAreSentOnceInFirstSeenOrder() throws {
        record("4695")

        XCTAssertEqual(try sent(["J_1_7_141", "J_4695_7_141", "J_2_7_141", "J_4695¬TKT_7_141"]),
                       ["J_1_7_141", "J_4695¬TKT_7_141", "J_2_7_141"])
        XCTAssertEqual(try sent(["J_4695¬TKT_7_141", "J_2_7_141", "J_4695_7_141"]),
                       ["J_4695¬TKT_7_141", "J_2_7_141"])
    }

    func testABareAndATypedFormStayApartWithoutARecord() throws {
        try assertUnchanged(["J_4695_7_141", "J_4695¬TKT_7_141"])
    }

    func testASegmentWithoutAListSendsNoKey() throws {
        record("4695")
        let settings = try XCTUnwrap(TimelineBodyFixtures.mapper(defaults).makeTimelineSegmentSettings(
            editTimelineProfile: editProfile(storedSegment(nil)), tripHash: F57.tripHash))

        XCTAssertNil(settings.excludedActivityIds)
        XCTAssertNil(try editBody(nil)["excludedActivityIds"])
    }

    func testAnEmptyListStaysEmptyInTheSettingsAndSendsNoKey() throws {
        let settings = try XCTUnwrap(TimelineBodyFixtures.mapper(defaults).makeTimelineSegmentSettings(
            editTimelineProfile: editProfile(storedSegment([])), tripHash: F57.tripHash))

        XCTAssertEqual(settings.excludedActivityIds, [])
        XCTAssertNil(try editBody([])["excludedActivityIds"])
    }

    func testAnIdWithoutACityNumberIsTypedAndKeptWithoutOne() throws {
        record("4695")

        XCTAssertEqual(try sent(["J_4695_7"]), ["J_4695¬TKT_7"])
    }

    func testIdsOfAnotherProviderNumberOrShapeAreSentAsTheyAre() throws {
        record("4695")
        record("4695", providerId: 15)
        record("4695", providerId: 4)

        try assertUnchanged(["J_4695_15_141", "J_4695_4_141", "C_4695_7_141", "4695", "J_4695", "J_4695_x_141",
                             "J_4695_7_141_9", "J__7_141", " J_4695_7_141", "J_4695_7_", ""])
    }

    func testACivitatisListIsSentAsItIsDespiteRecords() throws {
        record("15423")
        TRPCoreKit.shared.provider = .civitatis

        try assertUnchanged(["C_15423_15", "C_15423_15_141"])
    }

    func testARecordUnderTheCivitatisNumberIsApplied() throws {
        record("15423", providerId: 15)
        TRPCoreKit.shared.provider = .civitatis

        XCTAssertEqual(try sent(["C_15423_15_141"]), ["C_15423¬TKT_15_141"])
    }

    func testAGetYourGuideListIsSentAsItIsDespiteANexusRecord() throws {
        record("15423")
        TRPCoreKit.shared.provider = .getYourGuide

        try assertUnchanged(["G_15423_4", "G_15423_4_141"])
    }

    func testAnExactDuplicateIsSentOnceForCivitatisToo() throws {
        TRPCoreKit.shared.provider = .civitatis

        XCTAssertEqual(try sent(["C_15423_15_141", "C_2_15_141", "C_15423_15_141"]),
                       ["C_15423_15_141", "C_2_15_141"])
    }

    func testEverySegmentOfAWholeTimelineIsConvertedOnItsOwn() throws {
        record("4695")
        record("218169", "CVT")
        let profile = TRPTimelineProfile(cityId: AnchorFixtures.cityId)
        profile.segments = [storedSegment(["J_4695_7_141", "J_4695¬TKT_7_141"]),
                            storedSegment(nil),
                            storedSegment(["J_218169_7_141", "J_4695_7_141"]),
                            storedSegment([])]

        let body = try TimelineBodyFixtures.timelineBody(profile, defaults: defaults)

        let segments = try XCTUnwrap(body["segments"] as? [[String: Any]])
        XCTAssertEqual(segments.map { $0["excludedActivityIds"] as? [String] },
                       [["J_4695¬TKT_7_141"], nil, ["J_218169¬CVT_7_141", "J_4695¬TKT_7_141"], nil])
    }

    func testAnEditKeepsEverythingButTheExclusionList() throws {
        let segment = storedSegment(["J_4695_7_141"])
        segment.activityIds = ["J_4695_7_141", "4695"]
        segment.additionalData = TRPSegmentActivityItem(
            activityId: "4695", bookingId: "B-1", title: "Booked", imageUrl: nil, description: nil,
            startDatetime: "2027-01-12 13:00", endDatetime: "2027-01-12 15:00",
            coordinate: TRPLocation(lat: 21.16, lon: -86.85), cancellation: nil, adultCount: 4, childCount: 0)
        let profile = editProfile(segment)
        profile.anchors = [TRPSegmentAnchor(activityId: "4695", title: "Booked", startDatetime: "2027-01-12 13:00",
                                            endDatetime: "2027-01-12 15:00",
                                            coordinate: TRPLocation(lat: 21.16, lon: -86.85))]
        let before = try TimelineBodyFixtures.segmentBody(profile, defaults: defaults)
        record("4695")

        var after = try TimelineBodyFixtures.segmentBody(profile, defaults: defaults)

        XCTAssertEqual(after["excludedActivityIds"] as? [String], ["J_4695¬TKT_7_141"])
        XCTAssertEqual((after["anchors"] as? [[String: Any]])?.first?["activityId"] as? String, "4695")
        XCTAssertEqual((after["additionalData"] as? [String: Any])?["activityId"] as? String, "4695")
        XCTAssertEqual(after["activityIds"] as? [String], ["J_4695_7_141", "4695"])
        XCTAssertEqual(after["startDate"] as? String, "2027-01-12 09:00")
        XCTAssertEqual(after["endDate"] as? String, "2027-01-12 22:00")
        XCTAssertEqual(after["segmentIndex"] as? Int, 2)
        after["excludedActivityIds"] = before["excludedActivityIds"]
        XCTAssertEqual(after as NSDictionary, before as NSDictionary)
    }
}
