import XCTest
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// Product lookups answered from memory; `completionQueue` makes the answers arrive concurrently.
private final class LookupRemoteApiFake: TourRemoteApi {
    var answer: (_ providerId: Int, _ productId: String) -> TourResultValue = { _, _ in
        .failure(GeneralError.customMessage("no answer"))
    }
    var completionQueue: DispatchQueue?

    func lookupTourProduct(providerId: Int, productId: String, completion: @escaping (TourResultValue) -> Void) {
        let result = answer(providerId, productId)
        guard let queue = completionQueue else { return completion(result) }
        queue.async { completion(result) }
    }

    func fetchTours(cityId: Int, parameters: TourParameters, completion: @escaping (TourResultsValue) -> Void) {}
    func fetchTours(coordinate: TRPLocation, parameters: TourParameters, completion: @escaping (TourResultsValue) -> Void) {}
    func getTourSchedule(productId: String, date: String, to: String?, currency: String, lang: String,
                         completion: @escaping (Result<TRPTourSchedule, Error>) -> Void) {}
    func getTourScheduleAvailability(items: [String], date: String, currency: String?, lang: String?,
                                     completion: @escaping (Result<[TRPTourScheduleAvailability], Error>) -> Void) {}
}

/// Records the body of every request on the shared session and fails it, so nothing reaches the network.
private final class BodyCapturingURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var requests: [(path: String, body: Data)] = []

    static func bodies(pathContaining fragment: String) -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        return requests.filter { $0.path.contains(fragment) }.map(\.body)
    }

    static func reset() {
        lock.lock()
        requests = []
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                body.append(buffer, count: count)
            }
            stream.close()
        }
        if !body.isEmpty {
            Self.lock.lock()
            Self.requests.append((request.url?.path ?? "", body))
            Self.lock.unlock()
        }
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

/// Excluded activity ids take the catalogue type a product lookup answered with. XCTest, because the provider is a global.
final class ActivityCatalogIdExclusionTests: XCTestCase {

    private static let storageKeyPrefix = "trp_activity_catalog_id_"

    /// Smart recommendation body captured from the app: two bookings and one planned, already typed, step.
    private let capturedBody = """
    {"anchors":[{"coordinate":{"lat":21.156694999999999,"lng":-86.841521999999998},"startDatetime":"2027-01-12 09:00",
    "activityId":"4695","endDatetime":"2027-01-12 13:00","title":"A4 booked 4695 morning"},{"activityId":"8463",
    "coordinate":{"lat":21.156373952810998,"lng":-86.799271091806006},"startDatetime":"2027-01-12 15:00",
    "endDatetime":"2027-01-12 17:30","title":"A4 booked 8463 afternoon"}],"title":"Recommendations 2",
    "activityFreeText":"guided tours, free tours,tickets","currency":"USD",
    "excludedActivityIds":["J_4695_7_141","J_8463_7_141","J_7482¬TKT_7_141"],"smartRecommendation":true,"cityId":141,
    "startDate":"2027-01-12 09:00","children":0,"segmentType":"itinerary","adults":4,"distinctPlan":true,
    "doNotGenerate":0,"pets":0,"available":true,"endDate":"2027-01-12 22:00"}
    """

    private var suite: String!
    private var defaults: UserDefaults!
    private let api = LookupRemoteApiFake()
    private let timelineRepository = F57ParkingRepository()
    private var savedTimeZone: TimeZone!
    private var savedProvider: TripianProvider!
    private var savedCurrency: String!
    private var standardKeysBefore: Set<String> = []

    override func setUp() {
        super.setUp()
        savedTimeZone = NSTimeZone.default
        savedProvider = TRPCoreKit.shared.provider
        savedCurrency = TRPClient.getCurrency()
        NSTimeZone.default = TimeZone(identifier: "Europe/Istanbul")!
        TRPCoreKit.shared.provider = .nexus
        TRPClient.changeCurrency("USD")
        timelineRepository.createEditResult = .success(false)
        suite = "trp.tests.catalog.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        standardKeysBefore = standardCatalogKeys()
        BodyCapturingURLProtocol.reset()
        URLProtocol.registerClass(BodyCapturingURLProtocol.self)
    }

    override func tearDown() {
        URLProtocol.unregisterClass(BodyCapturingURLProtocol.self)
        XCTAssertEqual(standardCatalogKeys(), standardKeysBefore, "a catalogue record leaked into .standard")
        defaults.removePersistentDomain(forName: suite)
        NSTimeZone.default = savedTimeZone
        TRPCoreKit.shared.provider = savedProvider
        TRPClient.changeCurrency(savedCurrency)
        TRPTimelineRefreshState.shared.setIdle()
        super.tearDown()
    }

    private func standardCatalogKeys() -> Set<String> {
        Set(UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix(Self.storageKeyPrefix) })
    }

    private func catalogRecords() -> [String: String] {
        let domain = defaults.persistentDomain(forName: suite) ?? [:]
        return domain.filter { $0.key.hasPrefix(Self.storageKeyPrefix) }.compactMapValues { $0 as? String }
    }

    private func product(id: String, productId: String) -> TRPTourProduct {
        TRPTourProduct(id: id, productId: productId, cityId: 141, name: "Tour", image: nil, gallery: nil,
                       duration: 120, price: nil, rating: nil, ratingCount: nil, description: nil, webUrl: nil,
                       phone: nil, hours: nil, address: nil, icon: "",
                       coordinate: TRPLocation(lat: 21.1619, lon: -86.8515), categories: [], tags: [],
                       distance: nil, status: true, offers: [], additionalData: nil, slots: nil)
    }

    @discardableResult
    private func lookUp(_ requested: String, providerId: Int = 7, answer: TourResultValue) -> TourResultValue? {
        api.answer = { _, _ in answer }
        let repository = TRPTourRepository(remoteApi: api, catalogIdDefaults: defaults)
        var delivered: TourResultValue?
        repository.lookupTourProduct(providerId: providerId, productId: requested) { delivered = $0 }
        return delivered
    }

    private func lookUp(_ requested: String, providerId: Int = 7, id: String, productId: String) {
        lookUp(requested, providerId: providerId, answer: .success(product(id: id, productId: productId)))
    }

    /// The answer the Nexus catalogue gives for a bare code.
    private func learn(_ code: String, _ type: String = "TKT", providerId: Int = 7) {
        lookUp(code, providerId: providerId, id: "J_\(code)¬\(type)_\(providerId)_141", productId: "\(code)¬\(type)")
    }

    private func record(_ code: String, providerId: Int = 7) -> String? {
        TRPActivityCatalogIdStorage.typedCode(providerId: providerId, productCode: code, defaults: defaults)
    }

    private func converted(_ ids: [String]) -> [String] {
        TRPActivityIdFormat.excludedIdsForRequest(ids) {
            TRPActivityCatalogIdStorage.typedCode(providerId: $0, productCode: $1, defaults: defaults)
        }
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

    private func timeline(_ segments: [TRPTimelineSegment], steps: [TRPTimelineStep]) -> TRPTimeline {
        let profile = TRPTimelineProfile()
        profile.segments = [F57.sentinel(start: "2027-01-11 00:00", end: "2027-01-15 23:59")] + segments
        var plans: [TRPTimelinePlan] = []
        if !steps.isEmpty {
            var plan = TRPTimelineMockData.getMockTimeline().plans!.first!
            plan.steps = steps
            plan.city = AnchorFixtures.city()
            plans = [plan]
        }
        return TRPTimeline(id: 1, tripHash: F57.tripHash, tripProfile: profile, city: AnchorFixtures.city(),
                           plans: plans, segments: segments)
    }

    private func model(_ segments: [TRPTimelineSegment], steps: [TRPTimelineStep] = []) -> TRPTimelineItineraryViewModel {
        let model = TRPTimelineItineraryViewModel(timeline: timeline(segments, steps: steps))
        model.removedActivityExclusionDefaults = defaults
        return model
    }

    private func excluded(_ model: TRPTimelineItineraryViewModel, cityId: Int = 141) -> [String] {
        model.collectExcludedActivityIds(for: AnchorFixtures.city(cityId), on: "2027-01-12")
    }

    /// The `excludedActivityIds` of the request body for what `model` collects.
    private func sentExcluded(_ model: TRPTimelineItineraryViewModel, cityId: Int = 141) throws -> [String]? {
        let profile = TRPCreateEditTimelineSegmentProfile(tripHash: F57.tripHash)
        profile.excludedActivityIds = excluded(model, cityId: cityId)
        return try TimelineBodyFixtures.segmentBody(profile, defaults: defaults)["excludedActivityIds"] as? [String]
    }

    private func storeRemoved(_ ids: [String]) {
        defaults.set(ids, forKey: TRPRemovedActivityExclusionStorage.key(for: F57.tripHash))
    }

    private func removedOnDisk() -> [String]? {
        defaults.stringArray(forKey: TRPRemovedActivityExclusionStorage.key(for: F57.tripHash))
    }

    func testTheRealCatalogueAnswersAreRecordedWithTheirTypes() {
        learn("218169", "CVT")
        learn("2079511", "GB13")
        learn("4695")
        learn("8463")

        XCTAssertEqual(record("218169"), "218169¬CVT")
        XCTAssertEqual(record("2079511"), "2079511¬GB13")
        XCTAssertEqual(record("4695"), "4695¬TKT")
        XCTAssertEqual(record("8463"), "8463¬TKT")
        XCTAssertEqual(catalogRecords().count, 4)
    }

    func testTheCompletionReceivesTheAnswerUnchanged() throws {
        let delivered = lookUp("218169", answer: .success(product(id: "J_218169¬CVT_7_141", productId: "218169¬CVT")))

        let received = try XCTUnwrap(delivered).get()
        XCTAssertEqual(received.id, "J_218169¬CVT_7_141")
        XCTAssertEqual(received.productId, "218169¬CVT")
    }

    func testAnUntypedAnswerRecordsNothing() {
        lookUp("4695", id: "J_4695_7_141", productId: "4695")

        XCTAssertEqual(catalogRecords(), [:])
    }

    func testATypedIdIsUsedWhenTheProductCodeIsBare() {
        lookUp("4695", id: "J_4695¬TKT_7_141", productId: "4695")

        XCTAssertEqual(record("4695"), "4695¬TKT")
    }

    func testAnAnswerForAnotherProductRecordsNothingAndKeepsTheOldRecord() {
        learn("4695")

        lookUp("4695", id: "J_9999¬CVT_7_141", productId: "9999¬CVT")
        lookUp("8463", id: "J_9999¬CVT_7_141", productId: "9999¬CVT")
        lookUp("8463", id: "J_8463¬TKT_7_141", productId: "9999¬CVT")

        XCTAssertEqual(catalogRecords(), [Self.storageKeyPrefix + "7_4695": "4695¬TKT"])
    }

    func testTheRequestedAndAnsweredCodesAreComparedWithoutTheirTypes() {
        lookUp("4695¬TKT", id: "J_4695¬CVT_7_141", productId: "4695¬CVT")

        XCTAssertEqual(record("4695"), "4695¬CVT")
    }

    func testEmptyAndBlankFieldsRecordNothing() {
        lookUp("", id: "J_¬TKT_7_141", productId: "¬TKT")
        lookUp("   ", id: "   ¬TKT", productId: "   ¬TKT")
        lookUp("4695", id: "", productId: "")
        lookUp("4695", id: "  ", productId: "  ")
        lookUp("4695", id: "J_4695¬_7_141", productId: "4695¬")
        lookUp("4695", id: "4695¬  ", productId: "4695¬  ")

        XCTAssertEqual(catalogRecords(), [:])
    }

    func testAFailedLookupIsDeliveredAndKeepsTheOldRecord() {
        learn("4695")

        let delivered = lookUp("4695", answer: .failure(GeneralError.customMessage("offline")))

        guard case .failure? = delivered else { return XCTFail("the failure did not reach the completion") }
        XCTAssertEqual(record("4695"), "4695¬TKT")
    }

    func testTheLatestTypedAnswerWinsAndAnUntypedOneErasesNothing() {
        learn("4695")
        learn("4695")
        XCTAssertEqual(record("4695"), "4695¬TKT")

        learn("4695", "CVT")
        XCTAssertEqual(record("4695"), "4695¬CVT")

        lookUp("4695", id: "J_4695_7_141", productId: "4695")
        XCTAssertEqual(record("4695"), "4695¬CVT")
    }

    func testARecordBelongsToTheProviderThatWasAsked() {
        learn("4695", providerId: 4)

        XCTAssertEqual(record("4695", providerId: 4), "4695¬TKT")
        XCTAssertNil(record("4695"))
    }

    func testParallelLookupsKeepEveryProduct() {
        let codes = (1000..<1300).map(String.init)
        api.answer = { _, code in .success(self.product(id: "J_\(code)¬TKT_7_141", productId: "\(code)¬TKT")) }
        api.completionQueue = DispatchQueue(label: "lookups", attributes: .concurrent)
        let repository = TRPTourRepository(remoteApi: api, catalogIdDefaults: defaults)
        let group = DispatchGroup()

        for code in codes {
            group.enter()
            repository.lookupTourProduct(providerId: 7, productId: code) { _ in group.leave() }
        }

        XCTAssertEqual(group.wait(timeout: .now() + 20), .success)
        XCTAssertEqual(codes.filter { record($0) != "\($0)¬TKT" }, [])
    }

    func testACodeWithAHashKeepsIt() {
        learn("4695#2")

        XCTAssertEqual(record("4695#2"), "4695#2¬TKT")
        XCTAssertNil(record("4695"))
        XCTAssertEqual(converted(["J_4695#2_7_141", "J_4695_7_141"]), ["J_4695#2¬TKT_7_141", "J_4695_7_141"])
    }

    func testATypeWithAHashIsKeptWhole() {
        learn("4695", "TKT#2")

        XCTAssertEqual(record("4695"), "4695¬TKT#2")
        XCTAssertEqual(converted(["J_4695_7_141"]), ["J_4695¬TKT#2_7_141"])
    }

    func testATypedAnswerIsRecordedWithoutSurroundingWhitespace() {
        lookUp("4695", id: "J_4695¬TKT_7_141", productId: "4695¬TKT ")
        lookUp("8463", id: "", productId: "\n 8463¬TKT\r\n")
        lookUp("218169", id: " J_218169¬CVT _7_141\n", productId: "218169")

        XCTAssertEqual(record("4695"), "4695¬TKT")
        XCTAssertEqual(record("8463"), "8463¬TKT")
        XCTAssertEqual(record("218169"), "218169¬CVT")
        XCTAssertEqual(converted(["J_4695_7_141"]), ["J_4695¬TKT_7_141"])
    }

    func testAnAnswerLeftWithoutATypeAfterTrimmingRecordsNothing() {
        lookUp("4695", id: "J_4695¬ \n_7_141", productId: "4695¬\n")

        XCTAssertEqual(catalogRecords(), [:])
    }

    func testALookupAnswerDecodedFromJSONIsRecorded() throws {
        let json = """
        {"id":"J_218169¬CVT_7_141","productId":"218169¬CVT","providerId":7,"cityId":141,"title":"Island tour",
        "description":"A day trip","url":"https://example.com/tour","price":120.5,"currency":"USD",
        "current_price":99.9,"duration":480,"rating":4.6,"ratingCount":12,"status":1,"available":true,"version":"1",
        "images":[{"is_cover":true,"url":"https://example.com/cover.jpg"}],"locationNames":["Cancun"],
        "tagIds":[3],"tags":["Tours"],"locations":[{"lat":21.16,"lon":-86.85}],"tripianPois":[],"distanceKm":null,
        "slots":[{"date":"2027-01-12","time":"09:00","price":99.9}]}
        """
        let answer = try JSONDecoder().decode(TRPTourProductInfoModel.self, from: Data(json.utf8))
        let product = try XCTUnwrap(TourMapper().map(answer))

        lookUp("218169", answer: .success(product))

        XCTAssertEqual(catalogRecords(), [Self.storageKeyPrefix + "7_218169": "218169¬CVT"])
        XCTAssertEqual(converted(["J_218169_7_141"]), ["J_218169¬CVT_7_141"])
    }

    func testCodesWithAnUnderscoreOrSeveralTypeSeparatorsAreLeftAlone() {
        learn("4695")
        learn("46")
        let ids = ["J_46_95_7_141", "J_4695_1_7_141", "J_46_95_7", "J_4695¬TKT¬CVT_7_141", "J_4695¬¬TKT_7_141",
                   "J_4695¬TKT¬_7"]

        XCTAssertEqual(converted(ids), ids)
    }

    func testCivitatisAndGetYourGuideAnswersRecordNothing() {
        TRPCoreKit.shared.provider = .civitatis
        lookUp("4695", providerId: 15, id: "C_4695_15_141", productId: "4695")
        TRPCoreKit.shared.provider = .getYourGuide
        lookUp("8463", providerId: 4, id: "G_8463_4_141", productId: "8463")

        XCTAssertEqual(catalogRecords(), [:])
    }

    func testBareIdsTakeTheRecordedTypeWithAndWithoutACityNumber() {
        learn("4695")
        learn("218169", "CVT")

        XCTAssertEqual(converted(["J_4695_7_141", "J_218169_7_141", "J_4695_7", "J_555_7_141"]),
                       ["J_4695¬TKT_7_141", "J_218169¬CVT_7_141", "J_4695¬TKT_7", "J_555_7_141"])
    }

    func testAnIdThatAlreadyHasATypeKeepsItWhateverTheRecordSays() {
        learn("4695", "CVT")

        XCTAssertEqual(converted(["J_4695¬TKT_7_141", "J_4695¬TKT_7"]), ["J_4695¬TKT_7_141", "J_4695¬TKT_7"])
    }

    func testATypedIdIsNeverLookedUp() {
        var asked: [String] = []

        let result = TRPActivityIdFormat.replacingBareCode(in: "J_4695¬TKT_7_141") {
            asked.append($0)
            return "4695¬CVT"
        }

        XCTAssertEqual(result, "J_4695¬TKT_7_141")
        XCTAssertEqual(asked, [])
    }

    func testOtherShapesAndOtherProvidersIdsAreLeftAlone() {
        learn("4695")
        learn("8463")
        learn("8463", "CVT", providerId: 4)
        let ids = ["J_8463_4_141", "C_4695_7_141", "4695", "J_4695", "J_4695_x_141", "J_4695_7_141_9", ""]

        XCTAssertEqual(converted(ids), ids)
    }

    func testARecordUnderAnotherProviderNumberIsNotRead() {
        learn("4695", providerId: 4)

        XCTAssertEqual(converted(["J_4695_7_141"]), ["J_4695_7_141"])
    }

    func testABareAndATypedFormOfOneProductBecomeOneEntryInFirstSeenOrder() {
        learn("4695")

        XCTAssertEqual(converted(["J_1_7_141", "J_4695_7_141", "J_2_7_141", "J_4695¬TKT_7_141", "J_3_7_141"]),
                       ["J_1_7_141", "J_4695¬TKT_7_141", "J_2_7_141", "J_3_7_141"])
        XCTAssertEqual(converted(["J_4695¬TKT_7_141", "J_2_7_141", "J_4695_7_141"]),
                       ["J_4695¬TKT_7_141", "J_2_7_141"])
    }

    func testBookingsAreExcludedUnderTheirCatalogueTypes() throws {
        learn("4695")
        learn("218169", "CVT")

        let viewModel = model([segment("4695"), segment("218169"), segment("555")])

        XCTAssertEqual(try sentExcluded(viewModel), ["J_4695¬TKT_7_141", "J_218169¬CVT_7_141", "J_555_7_141"])
    }

    func testBookingsStayBareWithoutARecord() throws {
        XCTAssertEqual(try sentExcluded(model([segment("4695"), segment("218169")])), ["J_4695_7_141", "J_218169_7_141"])
    }

    func testABookingWithoutACityTakesTheTargetCityAndTheType() throws {
        learn("4695")

        XCTAssertEqual(try sentExcluded(model([segment("4695", cityId: nil)]), cityId: 77), ["J_4695¬TKT_7_77"])
    }

    func testReservedIdsStoredBareTakeTheTypeAndTypedOnesKeepTheirs() throws {
        learn("4695")
        learn("9148", "CVT")

        let viewModel = model([segment("4695", type: .reservedActivity),
                               segment("J_9148¬TKT_7_141", type: .reservedActivity),
                               segment("8463¬TKT", type: .reservedActivity)])

        XCTAssertEqual(try sentExcluded(viewModel), ["J_4695¬TKT_7_141", "J_9148¬TKT_7_141", "J_8463¬TKT_7_141"])
    }

    func testStepsFollowTheSameRule() throws {
        learn("4695")
        learn("7482", "CVT")
        learn("8463")

        let viewModel = model([], steps: [step(1, productId: "4695"), step(2, productId: "J_7482¬TKT_7_141"),
                                          step(3, productId: "8463", providerId: 4)])

        XCTAssertEqual(try sentExcluded(viewModel), ["J_4695¬TKT_7_141", "J_7482¬TKT_7_141", "J_8463_4_141"])
    }

    func testRemovedRecordsAreSentTypedAndStayAsTheyAreOnDisk() throws {
        learn("4695")
        learn("8463")
        learn("777", "GB13")
        let onDisk = ["J_4695_15_141", "J_8463_7_141", "J_555¬CVT_7_141", "J_777_15", "J_888_4_141"]
        storeRemoved(onDisk)

        XCTAssertEqual(try sentExcluded(model([])), ["J_4695¬TKT_7_141", "J_8463¬TKT_7_141", "J_555¬CVT_7_141",
                                             "J_777¬GB13_7", "J_888_4_141"])
        XCTAssertEqual(removedOnDisk(), onDisk)
    }

    func testARemovedBareRecordAndATypedBookingAreSentOnce() throws {
        learn("4695")
        storeRemoved(["J_1_7_141", "J_4695_15_141"])

        XCTAssertEqual(try sentExcluded(model([segment("4695¬TKT", type: .reservedActivity)])),
                       ["J_4695¬TKT_7_141", "J_1_7_141"])
    }

    func testARemovedFavouriteTakesTheRecordedType() throws {
        let favouritesKey = "trp_favourite_excluded_\(F57.tripHash)"
        let favouritesBefore = UserDefaults.standard.stringArray(forKey: favouritesKey)
        defer { UserDefaults.standard.set(favouritesBefore, forKey: favouritesKey) }
        UserDefaults.standard.set(["4695"], forKey: favouritesKey)

        XCTAssertEqual(try sentExcluded(model([])), ["J_4695_7_141"])

        learn("4695")

        XCTAssertEqual(try sentExcluded(model([])), ["J_4695¬TKT_7_141"])
        XCTAssertEqual(TRPFavouriteExclusionStorage.excludedActivityIds(tripHash: F57.tripHash), ["4695"])
    }

    func testCivitatisOutputIgnoresANexusRecordOfTheSameCode() throws {
        learn("4695")
        learn("8463")
        TRPCoreKit.shared.provider = .civitatis
        storeRemoved(["C_8463_15_141"])
        let viewModel = model([segment("4695")], steps: [step(1, productId: "777")])

        XCTAssertEqual(try sentExcluded(viewModel), ["C_4695_15_141", "C_777_15_141", "C_8463_15_141"])
    }

    func testGetYourGuideOutputIgnoresANexusRecordOfTheSameCode() throws {
        learn("4695")
        TRPCoreKit.shared.provider = .getYourGuide

        XCTAssertEqual(try sentExcluded(model([segment("4695")])), ["G_4695_4_141"])
    }

    func testTheOtherConsumersKeepTheBareCodes() {
        learn("4695")
        learn("8463")
        let booked = segment("4695")
        let viewModel = model([booked], steps: [step(1, productId: "8463")])

        _ = excluded(viewModel)

        XCTAssertEqual(viewModel.plannedActivityIdsByDay(), ["2027-01-12": ["J_4695_7_141", "J_8463_7_141"]])
        XCTAssertEqual(Set(viewModel.plannedActivities().map(\.productId)), ["4695", "8463"])
        XCTAssertEqual(booked.additionalData?.activityId, "4695")
    }

    private func hostSegment(_ activityId: String, title: String, start: String, end: String,
                             coordinate: TRPLocation) -> TRPTimelineSegment {
        let item = TRPSegmentActivityItem(activityId: activityId, bookingId: "LOC-\(activityId)", title: title,
                                          imageUrl: nil, description: nil, startDatetime: start, endDatetime: end,
                                          coordinate: coordinate, cancellation: nil, adultCount: 4, childCount: 0,
                                          duration: 120, cityId: AnchorFixtures.cityId)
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
        let bookings = [
            hostSegment("4695", title: "A4 booked 4695 morning", start: "2027-01-12 09:00", end: "2027-01-12 13:00",
                        coordinate: TRPLocation(lat: 21.156694999999999, lon: -86.841521999999998)),
            hostSegment("8463", title: "A4 booked 8463 afternoon", start: "2027-01-12 15:00", end: "2027-01-12 17:30",
                        coordinate: TRPLocation(lat: 21.156373952810998, lon: -86.799271091806006))]
        let earlier = TRPTimelineSegment()
        earlier.title = "Recommendations"
        earlier.segmentType = .itinerary
        earlier.available = true
        earlier.startDate = "2027-01-12 09:00"
        earlier.endDate = "2027-01-12 22:00"
        earlier.city = AnchorFixtures.city()
        let viewModel = F57.makeViewModel(timeline(bookings + [earlier], steps: [step(1, productId: "7482¬TKT")]),
                                          repository: timelineRepository, defaultsSuite: suite)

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
        F57.spin { !timelineRepository.createdProfiles.isEmpty }

        let sent = try XCTUnwrap(timelineRepository.createdProfiles.first)
        return try TimelineBodyFixtures.segmentBody(sent, defaults: defaults)
    }

    private func canonical(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    private func assertSmartBody(excluding expected: [String],
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let sent = try smartRecommendationBody()
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(capturedBody.utf8)) as? [String: Any])

        XCTAssertEqual(sent["excludedActivityIds"] as? [String], expected, file: file, line: line)
        for (key, value) in fixture where key != "excludedActivityIds" {
            XCTAssertEqual(try canonical(sent[key] ?? NSNull()), try canonical(value), key, file: file, line: line)
        }
        XCTAssertEqual(Set(sent.keys), Set(fixture.keys), file: file, line: line)
    }

    func testTheSmartRecommendationBodyCarriesTheTypedIdsAndBareAnchors() throws {
        learn("4695")
        learn("8463")

        try assertSmartBody(excluding: ["J_4695¬TKT_7_141", "J_8463¬TKT_7_141", "J_7482¬TKT_7_141"])
    }

    func testTheSmartRecommendationBodyIsAsCapturedWithoutRecords() throws {
        try assertSmartBody(excluding: ["J_4695_7_141", "J_8463_7_141", "J_7482¬TKT_7_141"])
    }

    /// Drives the reserved add through the real timeline repository and returns the body it put on the wire.
    private func reservedAddBody(dayIds: [String: [String]]) throws -> [String: Any] {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let day = try XCTUnwrap(utc.date(from: DateComponents(year: 2027, month: 1, day: 12)))
        var city = AnchorFixtures.city()
        city.timezone = "America/Cancun"
        var data = AddPlanData()
        data.selectedDay = day
        data.selectedCity = city
        data.availableDays = [day]
        data.tripHash = F57.tripHash
        data.travelers = 4
        let tour = TRPTourProduct(id: "J_1111¬TKT_7_141", productId: "1111¬TKT", cityId: 141, name: "New tour",
                                  image: nil, gallery: nil, duration: 90, price: nil, rating: nil, ratingCount: nil,
                                  description: nil, webUrl: nil, phone: nil, hours: nil, address: nil, icon: "",
                                  coordinate: TRPLocation(lat: 21.16, lon: -86.85), categories: [], tags: [],
                                  distance: nil, status: true, offers: [], additionalData: nil,
                                  slots: [TRPTourSlot(date: CityDayClock.dayKey(day), time: "18:00", price: nil)])
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour, planData: data, plannedActivityIdsByDay: dayIds)
        viewModel.currentDate = { Date(timeIntervalSince1970: 1_780_000_000) }
        viewModel.removedActivityExclusionDefaults = defaults
        viewModel.selectTimeSlot(try XCTUnwrap(viewModel.getDisplayedTimeSlots().first))

        BodyCapturingURLProtocol.reset()
        viewModel.createReservedActivitySegment()
        let timelinePath = "/timeline/\(F57.tripHash)"
        F57.spin(timeout: 10) { !BodyCapturingURLProtocol.bodies(pathContaining: timelinePath).isEmpty }
        let body = try XCTUnwrap(BodyCapturingURLProtocol.bodies(pathContaining: timelinePath).first)
        F57.spin(timeout: 0.3) { false }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    /// The real repository builds its mapper on `.standard`, so the records for `codes` live there for the
    /// duration of `body`, and the previous values come back afterwards.
    private func withStandardRecords(_ records: [String: String?], _ body: () throws -> Void) rethrows {
        let keys = records.keys.map { TRPActivityCatalogIdStorage.key(providerId: 7, productCode: $0) }
        let previous = keys.map { ($0, UserDefaults.standard.string(forKey: $0)) }
        defer { previous.forEach { UserDefaults.standard.set($0.1, forKey: $0.0) } }
        for (code, typed) in records {
            UserDefaults.standard.set(typed, forKey: TRPActivityCatalogIdStorage.key(providerId: 7, productCode: code))
        }
        try body()
    }

    func testTheReservedAddBodyCarriesTheTypedIds() throws {
        let dayIds = model([segment("4695"), segment("218169", type: .reservedActivity)],
                           steps: [step(1, productId: "4695¬TKT"), step(2, productId: "8463", providerId: 4)])
            .plannedActivityIdsByDay()

        try withStandardRecords(["4695": "4695¬TKT", "218169": "218169¬CVT"]) {
            let body = try reservedAddBody(dayIds: dayIds)

            XCTAssertEqual(body["excludedActivityIds"] as? [String],
                           ["J_4695¬TKT_7_141", "J_218169¬CVT_7_141", "J_8463_4_141"])
            XCTAssertEqual(body["segmentType"] as? String, "reserved_activity")
        }
    }

    func testTheReservedAddBodyStaysBareWithoutRecords() throws {
        let dayIds = model([segment("4695"), segment("8463")]).plannedActivityIdsByDay()

        try withStandardRecords(["4695": nil, "8463": nil]) {
            let body = try reservedAddBody(dayIds: dayIds)

            XCTAssertEqual(body["excludedActivityIds"] as? [String], ["J_4695_7_141", "J_8463_7_141"])
        }
    }
}
