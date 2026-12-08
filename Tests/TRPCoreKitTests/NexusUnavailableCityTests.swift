import Foundation
import Testing
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// Classification of failed city lookups and how an unavailable product city is placed by `NexusItineraryBuilder.build`.
@Suite("Nexus Unavailable City Tests")
struct NexusUnavailableCityTests {

    private typealias Failure = NexusItineraryBuilder.RemoteLookupFailure

    private struct LookupFailure: Error {}

    private func http(_ code: Int) -> TRPErrors {
        .httpResult(code: code, des: "", info: [:])
    }

    private func city(_ id: Int) -> TRPCity {
        TRPCity(id: id, name: "City\(id)", coordinate: TRPLocation(lat: 1, lon: 2))
    }

    @Test("Client HTTP errors from the city endpoint are unavailable")
    func testClientHttpErrorsAreUnavailable() {
        for code in [400, 401, 403, 404] {
            #expect(Failure.classify(http(code)) == .unavailable)
            #expect(Failure.classify(httpStatus: code) == .unavailable)
        }
    }

    @Test("Retryable and server HTTP errors from the city endpoint are transient")
    func testRetryableHttpErrorsAreTransient() {
        for code in [408, 429, 500, 503] {
            #expect(Failure.classify(http(code)) == .transient)
            #expect(Failure.classify(httpStatus: code) == .transient)
        }
    }

    @Test("Connectivity errors are transient")
    func testConnectivityErrorsAreTransient() {
        #expect(Failure.classify(URLError(.timedOut)) == .transient)
        #expect(Failure.classify(URLError(.notConnectedToInternet)) == .transient)
        #expect(Failure.classify(LookupFailure()) == .transient)
    }

    @Test("A city response of the wrong type is unavailable")
    func testTypeMismatchIsUnavailable() {
        #expect(Failure.classify(TRPErrors.emptyDataOrParserError) == .unavailable)
    }

    @Test("NSError in the rest error domain follows its code")
    func testNSErrorFollowsCode() {
        #expect(Failure.classify(NSError(domain: TRPErrors.errorDomain, code: 400)) == .unavailable)
        #expect(Failure.classify(NSError(domain: TRPErrors.errorDomain, code: 500)) == .transient)
    }

    private func dependencies(zoneCities: [String: Int] = ["7": 20],
                              knownCities: Set<Int> = [20],
                              productCity: Int = 10,
                              productIds: Set<String> = ["500"],
                              fetch: @escaping (Int, @escaping (Result<TRPCity, Error>) -> Void) -> Void,
                              timeout: TimeInterval = 15) -> NexusItineraryBuilder.Dependencies {
        var deps = NexusItineraryBuilder.Dependencies(
            warmCityCache: { done in done() },
            cityIdForDestination: { dest, completion in
                if let id = zoneCities[dest] { completion(.success(id)) } else { completion(.failure(LookupFailure())) }
            },
            lookupProduct: { productId, completion in
                completion(productIds.contains(productId)
                           ? .success(.init(cityId: productCity, durationMinutes: nil))
                           : .failure(LookupFailure()))
            },
            city: { knownCities.contains($0) ? TRPCity(id: $0, name: "City\($0)", coordinate: TRPLocation(lat: 1, lon: 2)) : nil },
            fetchCity: fetch
        )
        deps.cityFetchTimeout = timeout
        return deps
    }

    private func failing(_ error: Error) -> (Int, @escaping (Result<TRPCity, Error>) -> Void) -> Void {
        { _, completion in completion(.failure(error)) }
    }

    private func build(_ json: String, _ deps: NexusItineraryBuilder.Dependencies) async -> TRPItineraryWithActivities? {
        await withCheckedContinuation { continuation in
            NexusItineraryBuilder.build(reservationsJson: json, dependencies: deps) { continuation.resume(returning: $0) }
        }
    }

    private func reservation(productId: Int = 500, destinationId: Int = 7, date: String = "2026-07-02T10:00:00") -> String {
        "{\"Title\": \"Tour\",\"Date\": \"\(date)\",\"ProductId\": \(productId),\"DestinationId\": \(destinationId)}"
    }

    private func array(_ items: String...) -> String { "[\(items.joined(separator: ","))]" }

    private func expectPlacedInZoneCity(_ result: TRPItineraryWithActivities?) {
        #expect(result?.tripItems?.count == 1)
        #expect(result?.tripItems?.first?.isCityResolutionPending == false)
        #expect(result?.tripItems?.first?.cityId == 20)
        #expect(result?.hasPendingCityResolution == false)
        #expect(result?.destinationItems.map { $0.cityId } == [20])
    }

    @Test("HTTP 400 for the product city places the item in the zone city")
    func testHttp400PlacesInZoneCity() async {
        let result = await build(array(reservation()), dependencies(fetch: failing(http(400))))
        expectPlacedInZoneCity(result)
    }

    @Test("HTTP 404 for the product city places the item in the zone city")
    func testHttp404PlacesInZoneCity() async {
        let result = await build(array(reservation()), dependencies(fetch: failing(http(404))))
        expectPlacedInZoneCity(result)
    }

    @Test("A city response of the wrong type places the item in the zone city")
    func testTypeMismatchPlacesInZoneCity() async {
        let result = await build(array(reservation()), dependencies(fetch: failing(TRPErrors.emptyDataOrParserError)))
        expectPlacedInZoneCity(result)
    }

    private func expectPending(_ result: TRPItineraryWithActivities?) {
        #expect(result?.tripItems?.first?.isCityResolutionPending == true)
        #expect(result?.tripItems?.first?.cityId == 10)
        #expect(result?.hasPendingCityResolution == true)
        #expect(result?.destinationItems.map { $0.cityId } == [20])
    }

    @Test("HTTP 500 for the product city leaves the item pending")
    func testHttp500StaysPending() async {
        expectPending(await build(array(reservation()), dependencies(fetch: failing(http(500)))))
    }

    @Test("HTTP 503 for the product city leaves the item pending")
    func testHttp503StaysPending() async {
        expectPending(await build(array(reservation()), dependencies(fetch: failing(http(503)))))
    }

    @Test("A timed out city request leaves the item pending")
    func testTimedOutStaysPending() async {
        expectPending(await build(array(reservation()), dependencies(fetch: failing(URLError(.timedOut)))))
    }

    @Test("An offline city request leaves the item pending")
    func testOfflineStaysPending() async {
        expectPending(await build(array(reservation()), dependencies(fetch: failing(URLError(.notConnectedToInternet)))))
    }

    @Test("A city fetch that never answers leaves the item pending after the timeout")
    func testNoAnswerStaysPending() async {
        let deps = dependencies(fetch: { _, _ in }, timeout: 0.2)
        expectPending(await build(array(reservation()), deps))
    }

    @Test("Unavailable product city and unresolvable zone city drop the only item")
    func testUnavailableCityAndUnresolvableZoneYieldsNoItinerary() async {
        let deps = dependencies(knownCities: [], fetch: failing(http(404)))
        let result = await build(array(reservation()), deps)
        #expect(result == nil)
    }

    @Test("Unavailable product city and unresolvable zone city keep only the other reservation")
    func testUnresolvableItemIsDroppedOthersRemain() async {
        let deps = dependencies(zoneCities: ["7": 99, "8": 20], knownCities: [20], productIds: ["500", "501"],
                                fetch: failing(http(404)))
        let result = await build(array(reservation(productId: 500, destinationId: 7),
                                       reservation(productId: 501, destinationId: 8)), deps)
        #expect(result?.tripItems?.count == 1)
        #expect(result?.tripItems?.first?.activityId == "501")
        #expect(result?.tripItems?.first?.cityId == 20)
        #expect(result?.destinationItems.map { $0.cityId } == [20])
        #expect(result?.hasPendingCityResolution == false)
    }

    @Test("Unavailable product city and a zone city that fetches transiently keep the item pending without a city")
    func testTransientZoneCityFetchKeepsItemPending() async {
        let fetch: (Int, @escaping (Result<TRPCity, Error>) -> Void) -> Void = { cityId, completion in
            completion(.failure(cityId == 10 ? http(404) : http(503)))
        }
        let deps = dependencies(zoneCities: ["7": 99, "8": 20], knownCities: [20], productIds: ["500", "501"], fetch: fetch)
        let result = await build(array(reservation(productId: 500, destinationId: 7),
                                       reservation(productId: 501, destinationId: 8)), deps)
        let items = result?.tripItems ?? []
        #expect(items.count == 2)
        #expect(items.first?.activityId == "500")
        #expect(items.first?.isCityResolutionPending == true)
        #expect(items.first?.cityId == nil)
        #expect(items.last?.activityId == "501")
        #expect(items.last?.isCityResolutionPending == false)
        #expect(result?.destinationItems.map { $0.cityId } == [20])
        #expect(result?.hasPendingCityResolution == true)
    }

    private func zoneSegment(activityId: String, cityId: Int) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = .bookedActivity
        segment.cityId = cityId
        segment.city = city(cityId)
        segment.startDate = "2026-07-02 10:00"
        segment.endDate = "2026-07-02 10:00"
        segment.additionalData = TRPSegmentActivityItem(
            activityId: activityId, bookingId: nil, title: "Tour", imageUrl: nil, description: nil,
            startDatetime: "2026-07-02 10:00", endDatetime: "2026-07-02 10:00",
            coordinate: TRPLocation(lat: 0, lon: 0), cancellation: nil, adultCount: 1, childCount: 0,
            cityId: cityId, isNoLocation: true)
        return segment
    }

    @Test("With a 400 city response the removed-city scan runs and keeps a zone city segment")
    func testRemovedCityScanRunsAndKeepsZoneSegment() async throws {
        let result = await build(array(reservation()), dependencies(fetch: failing(http(400))))
        let itinerary = try #require(result)
        #expect(itinerary.hasPendingCityResolution == false)

        let viewModel = TRPTimelineItineraryViewModel(tripHash: "hash-1")
        viewModel.itineraryModel = itinerary
        let zone = zoneSegment(activityId: "500", cityId: 20)
        let foreign = zoneSegment(activityId: "9", cityId: 5)

        let candidates = viewModel.collectSegmentsForRemovedCities(in: [zone, foreign], itinerary: itinerary)

        #expect(candidates.count == 1)
        #expect(candidates.first?.reason == .cityRemoved)
        #expect(candidates.first?.index == 1)
    }

    @Test("With a transient city failure the removed-city scan is skipped")
    func testRemovedCityScanSkippedWhenPending() async throws {
        let result = await build(array(reservation()), dependencies(fetch: failing(http(503))))
        let itinerary = try #require(result)

        let viewModel = TRPTimelineItineraryViewModel(tripHash: "hash-1")
        viewModel.itineraryModel = itinerary
        let candidates = viewModel.collectSegmentsForRemovedCities(
            in: [zoneSegment(activityId: "9", cityId: 5)], itinerary: itinerary)

        #expect(candidates.isEmpty)
    }
}
