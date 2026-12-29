import XCTest
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// The `anchors` list as it leaves the SDK: from the view model's writes, through the profile mapper, to the request body.
final class SmartRecommendationAnchorRequestTests: XCTestCase {

    /// Smart recommendation body in the shape the app sends, without `anchors`; excluded ids carry the active provider.
    private let capturedBody = """
    {"currency":"USD","distinctPlan":true,"activityFreeText":"guided tours, free tours,tickets",
     "excludedActivityIds":["J_4695_7_141","J_8463_7_141"],"smartRecommendation":true,"pets":0,"children":0,
     "doNotGenerate":0,"endDate":"2027-01-12 22:00","segmentType":"itinerary","adults":4,
     "startDate":"2027-01-12 09:00","title":"Recommendations","cityId":141,"available":true}
    """

    private let suite = "SmartRecommendationAnchorRequestTests"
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
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        NSTimeZone.default = savedTimeZone
        TRPCoreKit.shared.provider = savedProvider
        TRPClient.changeCurrency(savedCurrency)
        TRPTimelineRefreshState.shared.setIdle()
        super.tearDown()
    }

    private func hostItem(_ activityId: String, start: String, end: String,
                          coordinate: TRPLocation = TRPLocation(lat: 20.6843, lon: -88.5678),
                          isNoLocation: Bool = false) -> TRPSegmentActivityItem {
        TRPSegmentActivityItem(activityId: activityId, bookingId: "LOC-\(activityId)", title: "Tour \(activityId)",
                               imageUrl: nil, description: nil, startDatetime: start, endDatetime: end,
                               coordinate: coordinate, cancellation: nil, adultCount: 4, childCount: 0,
                               duration: 120, cityId: AnchorFixtures.cityId, isNoLocation: isNoLocation)
    }

    /// The stored segment a host booking turns into, built from the profile the SDK writes for it.
    private func stored(_ item: TRPSegmentActivityItem) -> TRPTimelineSegment {
        let writer = TRPTimelineItineraryViewModel(timeline: nil)
        let profile = writer.createSegmentProfileFromTripItem(item, tripHash: F57.tripHash)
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

    private func capturedScenario() -> [TRPTimelineSegment] {
        [stored(hostItem("4695", start: "2027-01-12 09:00", end: "2027-01-12 13:00")),
         stored(hostItem("8463", start: "2027-01-12 15:00", end: "2027-01-12 17:30",
                         coordinate: TRPLocation(lat: 21.1619, lon: -86.8515)))]
    }

    private func timeline(_ segments: [TRPTimelineSegment], listedInPlans: Bool = true) -> TRPTimeline {
        let profile = TRPTimelineProfile()
        profile.segments = [F57.sentinel(start: "2027-01-11 00:00", end: "2027-01-15 23:59")] + segments
        return TRPTimeline(id: 1, tripHash: F57.tripHash, tripProfile: profile, city: AnchorFixtures.city(),
                           plans: [], segments: listedInPlans ? segments : nil)
    }

    private func model(_ timeline: TRPTimeline) -> TRPTimelineItineraryViewModel {
        F57.makeViewModel(timeline, repository: repository, defaultsSuite: suite)
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = NSTimeZone.default
        return calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
    }

    private func planData(day: Int = 12, from: Int = 9, to: Int = 22) -> AddPlanData {
        var data = AddPlanData()
        data.selectedCity = AnchorFixtures.city()
        data.startTime = date(day, from)
        data.endTime = date(day, to)
        data.startingPointLocation = AnchorFixtures.city().coordinate
        data.travelers = 4
        data.selectedCategories = ["guided tours, free tours", "tickets"]
        return data
    }

    private func body(_ profile: TRPCreateEditTimelineSegmentProfile,
                      file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let settings = try XCTUnwrap(TimelineProfileMapper().makeTimelineSegmentSettings(editTimelineProfile: profile,
                                                                                        tripHash: F57.tripHash),
                                     file: file, line: line)
        let params = try XCTUnwrap(settings.getParameters(), file: file, line: line)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(params), file: file, line: line)
        let data = try JSONSerialization.data(withJSONObject: params)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any], file: file, line: line)
    }

    private func canonical(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    private func smartBody(_ model: TRPTimelineItineraryViewModel, _ data: AddPlanData,
                           file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let before = repository.createdProfiles.count
        model.createSmartRecommendationSegment(from: data)
        F57.spin { repository.createdProfiles.count > before }
        XCTAssertEqual(repository.createdProfiles.count, before + 1, file: file, line: line)
        return try body(try XCTUnwrap(repository.createdProfiles.last, file: file, line: line), file: file, line: line)
    }

    private func anchors(_ body: [String: Any]) -> [[String: Any]] {
        body["anchors"] as? [[String: Any]] ?? []
    }

    func testTheCapturedRequestOnlyGainsTheTwoAnchors() throws {
        let sent = try smartBody(model(timeline(capturedScenario())), planData())
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(capturedBody.utf8)) as? [String: Any])

        for (key, value) in fixture {
            XCTAssertEqual(try canonical(sent[key] ?? NSNull()), try canonical(value), key)
        }
        XCTAssertEqual(Set(sent.keys), Set(fixture.keys).union(["anchors"]))
        let expected: [[String: Any]] = [
            ["activityId": "4695", "title": "Tour 4695", "startDatetime": "2027-01-12 09:00",
             "endDatetime": "2027-01-12 13:00", "coordinate": ["lat": 20.6843, "lng": -88.5678]],
            ["activityId": "8463", "title": "Tour 8463", "startDatetime": "2027-01-12 15:00",
             "endDatetime": "2027-01-12 17:30", "coordinate": ["lat": 21.1619, "lng": -86.8515]]
        ]
        XCTAssertEqual(try canonical(anchors(sent)), try canonical(expected))
    }

    func testBookingsListedOnlyInTheTripProfileAreSent() throws {
        let sent = try smartBody(model(timeline(capturedScenario(), listedInPlans: false)), planData())

        XCTAssertEqual(anchors(sent).map { $0["activityId"] as? String }, ["4695", "8463"])
    }

    func testAHostBookingWithoutLocationIsSentWithoutACoordinate() throws {
        let item = hostItem("4695", start: "2027-01-12 09:00", end: "2027-01-12 13:00",
                            coordinate: TRPLocation(lat: 0, lon: 0), isNoLocation: true)

        let sent = try smartBody(model(timeline([stored(item)])), planData())

        XCTAssertEqual(anchors(sent).count, 1)
        XCTAssertNil(anchors(sent).first?["coordinate"])
    }

    func testAnUndatedHostBookingIsExcludedButNotAnAnchor() throws {
        var item = hostItem("4695", start: "2027-01-12 00:00", end: "2027-01-12 23:59")
        item.duration = -1

        let sent = try smartBody(model(timeline([stored(item)])), planData())

        XCTAssertNil(sent["anchors"])
        XCTAssertEqual(sent["excludedActivityIds"] as? [String], ["J_4695_7_141"])
    }

    func testTheChosenTimeWindowDoesNotFilterAnchors() throws {
        let sent = try smartBody(model(timeline(capturedScenario())), planData(from: 19, to: 21))

        XCTAssertEqual(anchors(sent).count, 2)
    }

    func testADayWithoutBookingsSendsNoAnchorsKeyAndKeepsTheOtherKeys() throws {
        let sent = try smartBody(model(timeline(capturedScenario())), planData(day: 13))

        XCTAssertNil(sent["anchors"])
        XCTAssertEqual(Set(sent.keys), ["currency", "distinctPlan", "activityFreeText", "excludedActivityIds",
                                        "smartRecommendation", "pets", "children", "doNotGenerate", "endDate",
                                        "segmentType", "adults", "startDate", "title", "cityId", "available"])
    }

    func testAnchorsFollowTheDayTheUserPickedInEveryDeviceTimeZone() throws {
        for zone in ["America/Cancun", "Pacific/Kiritimati", "Pacific/Pago_Pago", "UTC"] {
            NSTimeZone.default = TimeZone(identifier: zone)!

            let sent = try smartBody(model(timeline(capturedScenario())), planData(from: 0, to: 23))

            XCTAssertEqual(anchors(sent).map { $0["startDatetime"] as? String },
                           ["2027-01-12 09:00", "2027-01-12 15:00"], zone)
        }
    }

    func testAStaleTimelineSendsTheBookingsOfTheRefetchedTimeline() throws {
        let scenario = capturedScenario()
        let viewModel = model(timeline(scenario))
        viewModel.markTimelineStale()

        viewModel.createSmartRecommendationSegment(from: planData())
        F57.spin { repository.parkedFetchCount == 1 }
        XCTAssertEqual(repository.createdProfiles.count, 0)
        let added = stored(hostItem("777", start: "2027-01-12 19:00", end: "2027-01-12 20:00"))
        repository.release(0, with: timeline([scenario[1], added]))
        F57.spin { !repository.createdProfiles.isEmpty }

        let sent = try body(try XCTUnwrap(repository.createdProfiles.first))
        XCTAssertEqual(anchors(sent).map { $0["activityId"] as? String }, ["8463", "777"])
    }

    func testEveryActivityOfOneHostBookingIsSent() throws {
        let segments = [("4695", "09:00", "10:00"), ("8463", "12:00", "13:00"), ("777", "15:00", "16:00")].map { row in
            var item = hostItem(row.0, start: "2027-01-12 \(row.1)", end: "2027-01-12 \(row.2)")
            item.bookingId = "ONE-LOCATOR"
            return stored(item)
        }

        let sent = try smartBody(model(timeline(segments)), planData())

        XCTAssertEqual(anchors(sent).map { $0["activityId"] as? String }, ["4695", "8463", "777"])
    }

    func testTwoCopiesOfABookingWithDifferentlySpelledTimesAreSentOnce() throws {
        let first = stored(hostItem("4695", start: "2027-01-12 09:00", end: "2027-01-12 13:00"))
        let second = stored(hostItem("4695", start: "2027-01-12T09:00:00Z", end: "2027-01-12T13:00:00Z"))
        let viewModel = model(timeline([first, second], listedInPlans: false))

        let sent = try smartBody(viewModel, planData())

        XCTAssertEqual(viewModel.timeline?.tripProfile?.segments.filter { $0.segmentType == .bookedActivity }.count, 2)

        XCTAssertEqual(anchors(sent).count, 1)
        XCTAssertEqual(anchors(sent).first?["startDatetime"] as? String, "2027-01-12 09:00")
        XCTAssertEqual(anchors(sent).first?["endDatetime"] as? String, "2027-01-12 13:00")
    }

    func testAHostBookingWithACorruptStartIsNotSentAsAnAnchorOfItsSegmentDay() throws {
        let segment = stored(hostItem("4695", start: "2027-01-12 09:00", end: "2027-01-12 13:00"))
        segment.additionalData?.startDatetime = "2027-01-12 24:00"

        let sent = try smartBody(model(timeline([segment])), planData())

        XCTAssertNil(sent["anchors"])
    }

    func testAnEmptyAnchorListOnTheProfileIsNotSent() throws {
        let profile = TRPCreateEditTimelineSegmentProfile(tripHash: F57.tripHash)
        profile.anchors = []

        XCTAssertNil(try body(profile)["anchors"])
    }

    func testAMessyTripProducesABodyTheBackendAccepts() throws {
        let segments = [
            AnchorFixtures.segment("9148¬TKT", start: "2027-01-12 00:00:00", end: "2027-01-12 00:00:00",
                                   type: .reservedActivity, duration: -1),
            AnchorFixtures.segment("", start: "2027-01-12 22:00:00", end: "2027-01-13 01:00:00", type: .reservedActivity,
                                   title: nil, coordinate: TRPLocation(lat: 0, lon: 0)),
            AnchorFixtures.segment("2", start: "2027-01-12 10:00", end: "2027-01-12 08:00",
                                   coordinate: TRPLocation(lat: .nan, lon: 200)),
            AnchorFixtures.segment("3", start: "2027-01-12 24:00"),
            AnchorFixtures.segment("4", type: .itinerary),
            AnchorFixtures.segment("5", cityObject: 9)
        ]

        let sent = try smartBody(model(timeline(segments)), planData())

        let expected: [[String: Any]] = [
            ["activityId": "2", "title": "Tour", "startDatetime": "2027-01-12 10:00", "endDatetime": "2027-01-12 10:00"],
            ["startDatetime": "2027-01-12 22:00", "endDatetime": "2027-01-12 23:59"]
        ]
        XCTAssertEqual(try canonical(anchors(sent)), try canonical(expected))
    }

    func testTheRequestBodyCarriesTheTrimmedValues() throws {
        let segments = [
            AnchorFixtures.segment(" 4695 ", start: " 2027-01-12T09:00:00 ", end: " 2027-01-12 13:00",
                                   title: "\tChichen Itza\n"),
            AnchorFixtures.segment("  ", start: "2027-01-12 15:00", end: " 2027-01-12 16:00", title: "\n",
                                   segmentTitle: "  ")
        ]

        let sent = try smartBody(model(timeline(segments)), planData())

        let expected: [[String: Any]] = [
            ["activityId": "4695", "title": "Chichen Itza", "startDatetime": "2027-01-12 09:00",
             "endDatetime": "2027-01-12 13:00", "coordinate": ["lat": 20.6843, "lng": -88.5678]],
            ["startDatetime": "2027-01-12 15:00", "endDatetime": "2027-01-12 16:00",
             "coordinate": ["lat": 20.6843, "lng": -88.5678]]
        ]
        XCTAssertEqual(try canonical(anchors(sent)), try canonical(expected))
    }

    func testABookingWithoutItsOwnTimesIsSentWithTheSegmentTimes() throws {
        for missing in [String?.none, "", "\n"] {
            let segment = AnchorFixtures.segment(start: missing, end: missing, segmentStart: "2027-01-12 15:00",
                                                 segmentEnd: "2027-01-12 16:00")

            let sent = try smartBody(model(timeline([segment])), planData())

            let strict = XCTExpectedFailure.Options()
            strict.isStrict = true
            XCTExpectFailure("Segment dates are overwritten with the additionalData values during the merge",
                             options: strict) {
                XCTAssertEqual(anchors(sent).map { $0["startDatetime"] as? String }, ["2027-01-12 15:00"],
                               String(reflecting: missing))
            }
            XCTExpectFailure("Segment dates are overwritten with the additionalData values during the merge",
                             options: strict) {
                XCTAssertEqual(anchors(sent).map { $0["endDatetime"] as? String }, ["2027-01-12 16:00"],
                               String(reflecting: missing))
            }
        }
    }

    func testTheBookedWriteCarriesNoAnchors() throws {
        let viewModel = model(timeline(capturedScenario()))
        let item = hostItem("999", start: "2027-01-12 19:00", end: "2027-01-12 20:00")

        viewModel.addMissingTripItemsSequentially(tripItems: [item], tripHash: F57.tripHash, index: 0, completion: nil)
        F57.spin { !repository.createdProfiles.isEmpty }

        let profile = try XCTUnwrap(repository.createdProfiles.first)
        XCTAssertEqual(profile.segmentType, .bookedActivity)
        XCTAssertNil(try body(profile)["anchors"])
    }

    func testTheEditWriteCarriesNoAnchors() throws {
        let viewModel = model(timeline(capturedScenario()))
        let segment = try XCTUnwrap(viewModel.timeline?.tripProfile?.segments.first { $0.additionalData?.activityId == "4695" })

        viewModel.updateSegmentTime(segment: segment, startTime: "09:00", endTime: "12:00") { _ in }
        F57.spin { !repository.createdProfiles.isEmpty }

        let profile = try XCTUnwrap(repository.createdProfiles.first)
        XCTAssertNotNil(profile.segmentIndex)
        XCTAssertNil(try body(profile)["anchors"])
    }

    func testTheManualPoiWriteCarriesNoAnchors() throws {
        var data = planData()
        data.tripHash = F57.tripHash
        data.selectedDay = date(12, 12)
        let listing = AddPlanPOIListingViewModel(planData: data, categoryType: .placesOfInterest)
        listing.timelineRepository = repository
        let poi = TRPPoi(id: "poi", cityId: AnchorFixtures.cityId, name: "Poi",
                         image: TRPImage(url: "", width: 1, height: 1), icon: "poi",
                         coordinate: TRPLocation(lat: 21.1, lon: -86.8), status: true)

        listing.createManualPoiSegment(poi: poi, startTime: date(12, 18), endTime: date(12, 19))
        F57.spin { !repository.createdProfiles.isEmpty }

        let profile = try XCTUnwrap(repository.createdProfiles.first)
        XCTAssertEqual(profile.segmentType, .manualPoi)
        XCTAssertNil(try body(profile)["anchors"])
    }
}
