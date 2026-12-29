import XCTest
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// Excluded activity ids carry the active provider's number. XCTest, because the provider is a global.
final class ActiveProviderExclusionTests: XCTestCase {

    /// Smart recommendation body captured from the app under Nexus, with the two bookings' exclusions.
    private let capturedBody = """
    {"currency":"USD","distinctPlan":true,"activityFreeText":"guided tours, free tours,tickets",
     "excludedActivityIds":["J_4695_15_141","J_8463_15_141"],"smartRecommendation":true,"pets":0,"children":0,
     "doNotGenerate":0,"endDate":"2027-01-12 22:00","segmentType":"itinerary","adults":4,
     "startDate":"2027-01-12 09:00","title":"Recommendations","cityId":141,"available":true}
    """

    private var suite: String!
    private var defaults: UserDefaults!
    private let repository = F57ParkingRepository()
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
        repository.createEditResult = .success(false)
        suite = "trp.tests.provider.\(UUID().uuidString)"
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

    private func segment(_ activityId: String, type: TRPTimelineSegmentType = .bookedActivity,
                         cityId: Int? = 141) -> TRPTimelineSegment {
        AnchorFixtures.segment(activityId, start: "2027-01-12 09:00", end: "2027-01-12 13:00",
                               type: type, cityObject: cityId)
    }

    private func step(_ id: Int, productId: String, providerId: Int? = nil) -> TRPTimelineStep {
        var step = TRPTimelineMockData.getMockTimeline().plans!.flatMap { $0.steps }.first { $0.poi != nil }!
        step.id = id
        step.stepType = "activity"
        step.startDateTimes = "2027-01-12 16:00"
        step.poi?.additionalData = TRPAdditionalData(productId: productId, providerId: providerId)
        return step
    }

    private func model(_ segments: [TRPTimelineSegment], steps: [TRPTimelineStep] = []) -> TRPTimelineItineraryViewModel {
        let profile = TRPTimelineProfile()
        profile.segments = [F57.sentinel(start: "2027-01-11 00:00", end: "2027-01-15 23:59")] + segments
        var plans: [TRPTimelinePlan] = []
        if !steps.isEmpty {
            var plan = TRPTimelineMockData.getMockTimeline().plans!.first!
            plan.steps = steps
            plan.city = AnchorFixtures.city()
            plans = [plan]
        }
        let timeline = TRPTimeline(id: 1, tripHash: F57.tripHash, tripProfile: profile, city: AnchorFixtures.city(),
                                   plans: plans, segments: segments)
        let model = TRPTimelineItineraryViewModel(timeline: timeline)
        model.removedActivityExclusionDefaults = defaults
        return model
    }

    private func excluded(_ model: TRPTimelineItineraryViewModel, cityId: Int = 141) -> [String] {
        model.collectExcludedActivityIds(for: AnchorFixtures.city(cityId), on: "2027-01-12")
    }

    private func store(_ ids: [String]) {
        defaults.set(ids, forKey: TRPRemovedActivityExclusionStorage.key(for: F57.tripHash))
    }

    private func storedIds() -> [String] {
        TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: F57.tripHash, defaults: defaults)
    }

    private func add(_ ids: [String]) {
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds(ids, tripHash: F57.tripHash, defaults: defaults)
    }

    private func remove(_ id: String) {
        TRPRemovedActivityExclusionStorage.removeExcludedActivity(matching: id, tripHash: F57.tripHash,
                                                                  defaults: defaults)
    }

    func testABareBookingIsExcludedUnderTheNexusProvider() {
        XCTAssertEqual(excluded(model([segment("4695")])), ["J_4695_7_141"])
    }

    func testAStoredTypedReservedIdIsExcludedAsItIs() {
        let viewModel = model([segment("J_9148¬TKT_7_141", type: .reservedActivity)])

        XCTAssertEqual(excluded(viewModel), ["J_9148¬TKT_7_141"])
    }

    func testAStepWithoutAProviderIsExcludedUnderTheActiveOneAndAStepWithOneKeepsIt() {
        let viewModel = model([], steps: [step(1, productId: "4695"), step(2, productId: "8463", providerId: 4)])

        XCTAssertEqual(excluded(viewModel), ["J_4695_7_141", "J_8463_4_141"])
    }

    func testABookingWithoutACityTakesTheTargetCity() {
        XCTAssertEqual(excluded(model([segment("4695", cityId: nil)]), cityId: 77), ["J_4695_7_77"])
    }

    func testIdsByDayCarryTheActiveProvider() {
        let viewModel = model([segment("4695"), segment("8463", type: .reservedActivity, cityId: nil)],
                              steps: [step(1, productId: "777"), step(2, productId: "888", providerId: 4)])

        XCTAssertEqual(viewModel.plannedActivityIdsByDay(),
                       ["2027-01-12": ["J_4695_7_141", "J_8463_7", "J_777_7_141", "J_888_4_141"]])
    }

    func testRemovingAStepRecordsTheActiveProviderUnlessTheStepHasItsOwn() {
        XCTAssertEqual(TRPRemovedActivityExclusion.activityIds(removing: step(1, productId: "4695"), cityId: 141),
                       ["J_4695_7_141"])
        XCTAssertEqual(TRPRemovedActivityExclusion.activityIds(removing: step(2, productId: "4695", providerId: 4),
                                                               cityId: 141),
                       ["J_4695_4_141"])
    }

    func testRemovingAReservedSegmentRecordsTheActiveProviderUnlessItsIdHasOne() {
        func recorded(_ activityId: String) -> [String] {
            TRPRemovedActivityExclusion.activityIds(removing: segment(activityId, type: .reservedActivity), plan: nil)
        }

        XCTAssertEqual(recorded("4695"), ["J_4695_7_141"])
        XCTAssertEqual(recorded("4695¬TKT"), ["J_4695¬TKT_7_141"])
        XCTAssertEqual(recorded("J_9148¬TKT_4_141"), ["J_9148¬TKT_4_141"])
    }

    func testCivitatisExclusionsStayUnderProviderFifteen() {
        TRPCoreKit.shared.provider = .civitatis
        let viewModel = model([segment("4695"),
                               segment("C_9148_15_141", type: .reservedActivity),
                               segment("8463", cityId: nil)],
                              steps: [step(1, productId: "777"), step(2, productId: "888", providerId: 4)])

        XCTAssertEqual(excluded(viewModel, cityId: 77),
                       ["C_4695_15_141", "C_9148_15_141", "C_8463_15_77", "C_777_15_141", "C_888_4_141"])
        XCTAssertEqual(viewModel.plannedActivityIdsByDay(),
                       ["2027-01-12": ["C_4695_15_141", "C_9148_15_141", "C_8463_15", "C_777_15_141", "C_888_4_141"]])
    }

    func testCivitatisRemovalsRecordProviderFifteen() {
        TRPCoreKit.shared.provider = .civitatis

        XCTAssertEqual(TRPRemovedActivityExclusion.activityIds(removing: step(1, productId: "4695"), cityId: 141),
                       ["C_4695_15_141"])
        XCTAssertEqual(TRPRemovedActivityExclusion.activityIds(
            removing: segment("4695", type: .reservedActivity), plan: nil), ["C_4695_15_141"])
    }

    func testOldRecordsAreReadUnderTheActiveProvider() {
        store(["J_4695_15_141", "J_4695¬TKT_15_142", "J_4695_15", "J_8463_4_141"])

        XCTAssertEqual(storedIds(), ["J_4695_7_141", "J_4695¬TKT_7_142", "J_4695_7", "J_8463_4_141"])
    }

    func testOnlyTheProviderPartOfARecordIsReplaced() {
        store(["J_15_7_141", "J_4695_7_15"])
        XCTAssertEqual(storedIds(), ["J_15_7_141", "J_4695_7_15"])

        store(["J_15_15_141"])
        XCTAssertEqual(storedIds(), ["J_15_7_141"])
    }

    func testAnotherProvidersPrefixIsLeftAloneUnderNexus() {
        store(["C_500_15_33"])

        XCTAssertEqual(storedIds(), ["C_500_15_33"])
    }

    func testNoRecordChangesUnderCivitatis() {
        TRPCoreKit.shared.provider = .civitatis
        let records = ["C_500_15_33", "C_500_7_33", "C_500_15", "C_500_7", "J_4695_15_141", "J_4695_7_141"]
        store(records)

        XCTAssertEqual(storedIds(), records)
    }

    func testOldRecordsAreReadUnderGetYourGuide() {
        TRPCoreKit.shared.provider = .getYourGuide
        store(["G_4695_15_141", "G_8463_15", "G_777_4_141", "G_4695_7_141", "C_500_15_33", "J_4695_15_141"])

        XCTAssertEqual(storedIds(), ["G_4695_4_141", "G_8463_4", "G_777_4_141", "G_4695_7_141", "C_500_15_33",
                                     "J_4695_15_141"])
    }

    func testTheOldAndTheNewFormOfOneRecordReadAsOne() {
        store(["J_4695_7_141", "J_4695_15_141"])

        XCTAssertEqual(storedIds(), ["J_4695_7_141"])
    }

    func testBrokenRecordsAreReadUnchanged() {
        let broken = ["", "J_", "J__15_141", "J_4695", "J_4695_", "J_4695_abc_141", "J_4695_15_",
                      "J_4695_15_141_9", "4695"]
        store(broken)

        XCTAssertEqual(storedIds(), broken)
    }

    func testAnOldRecordIsExcludedOnceBesideTheSameBooking() {
        store(["J_4695_15_141", "J_555_15_141"])

        XCTAssertEqual(excluded(model([segment("4695")])), ["J_4695_7_141", "J_555_7_141"])
    }

    func testAddingToAListHoldingOldRecordsKeepsOneCopyOfEach() {
        store(["J_4695_15_141", "J_8463_15_141"])

        add(["J_4695_7_141", "J_777_7_141"])

        XCTAssertEqual(storedIds(), ["J_4695_7_141", "J_8463_7_141", "J_777_7_141"])
    }

    func testOldRecordsAreRemovedByBareAndTypedCodes() {
        store(["J_4695_15_141", "J_8463¬TKT_15_141", "J_777_15_141"])

        remove("4695")
        XCTAssertEqual(storedIds(), ["J_8463¬TKT_7_141", "J_777_7_141"])

        remove("8463")
        XCTAssertEqual(storedIds(), ["J_777_7_141"])

        remove("777¬TKT")
        XCTAssertEqual(storedIds(), [])
        XCTAssertNil(defaults.object(forKey: TRPRemovedActivityExclusionStorage.key(for: F57.tripHash)))
    }

    /// The stored segment a host booking turns into, built from the profile the SDK writes for it.
    private func stored(_ activityId: String, start: String, end: String,
                        coordinate: TRPLocation) -> TRPTimelineSegment {
        let item = TRPSegmentActivityItem(activityId: activityId, bookingId: "LOC-\(activityId)",
                                          title: "Tour \(activityId)", imageUrl: nil, description: nil,
                                          startDatetime: start, endDatetime: end, coordinate: coordinate,
                                          cancellation: nil, adultCount: 4, childCount: 0, duration: 120,
                                          cityId: AnchorFixtures.cityId)
        let profile = TRPTimelineItineraryViewModel(timeline: nil)
            .createSegmentProfileFromTripItem(item, tripHash: F57.tripHash)
        let segment = TRPTimelineSegment()
        segment.segmentType = profile.segmentType
        segment.title = profile.title
        segment.available = profile.available
        segment.startDate = profile.startDate
        segment.endDate = profile.endDate
        segment.city = AnchorFixtures.city()
        segment.cityId = AnchorFixtures.cityId
        segment.additionalData = profile.additionalData
        return segment
    }

    private func smartRecommendationBody() throws -> [String: Any] {
        let bookings = [stored("4695", start: "2027-01-12 09:00", end: "2027-01-12 13:00",
                               coordinate: TRPLocation(lat: 20.6843, lon: -88.5678)),
                        stored("8463", start: "2027-01-12 15:00", end: "2027-01-12 17:30",
                               coordinate: TRPLocation(lat: 21.1619, lon: -86.8515))]
        let profile = TRPTimelineProfile()
        profile.segments = [F57.sentinel(start: "2027-01-11 00:00", end: "2027-01-15 23:59")] + bookings
        let timeline = TRPTimeline(id: 1, tripHash: F57.tripHash, tripProfile: profile, city: AnchorFixtures.city(),
                                   plans: [], segments: bookings)
        let viewModel = F57.makeViewModel(timeline, repository: repository, defaultsSuite: suite)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = NSTimeZone.default
        var data = AddPlanData()
        data.selectedCity = AnchorFixtures.city()
        data.startTime = calendar.date(from: DateComponents(year: 2027, month: 1, day: 12, hour: 9))
        data.endTime = calendar.date(from: DateComponents(year: 2027, month: 1, day: 12, hour: 22))
        data.startingPointLocation = AnchorFixtures.city().coordinate
        data.travelers = 4
        data.selectedCategories = ["guided tours, free tours", "tickets"]

        viewModel.createSmartRecommendationSegment(from: data)
        F57.spin { !repository.createdProfiles.isEmpty }

        let sent = try XCTUnwrap(repository.createdProfiles.first)
        let settings = try XCTUnwrap(TimelineProfileMapper().makeTimelineSegmentSettings(editTimelineProfile: sent,
                                                                                        tripHash: F57.tripHash))
        let params = try XCTUnwrap(settings.getParameters())
        let json = try JSONSerialization.data(withJSONObject: params)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
    }

    private func canonical(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    private func assertBody(excluding expected: [String],
                            file: StaticString = #filePath, line: UInt = #line) throws {
        let sent = try smartRecommendationBody()
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(capturedBody.utf8)) as? [String: Any])

        XCTAssertEqual(sent["excludedActivityIds"] as? [String], expected, file: file, line: line)
        for (key, value) in fixture where key != "excludedActivityIds" {
            XCTAssertEqual(try canonical(sent[key] ?? NSNull()), try canonical(value), key, file: file, line: line)
        }
        XCTAssertEqual(Set(sent.keys), Set(fixture.keys).union(["anchors"]), file: file, line: line)
    }

    func testTheSmartRecommendationBodyExcludesTheBookingsUnderNexus() throws {
        try assertBody(excluding: ["J_4695_7_141", "J_8463_7_141"])
    }

    func testTheSmartRecommendationBodyIsUnchangedUnderCivitatis() throws {
        TRPCoreKit.shared.provider = .civitatis

        try assertBody(excluding: ["C_4695_15_141", "C_8463_15_141"])
    }
}
