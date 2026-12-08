import Foundation
import Testing
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// `JuniperZoneCityLookup` response mapping, request building and completion contract, and how the builder
/// reacts to the zone answers it produces.
@Suite("Juniper Zone City Lookup Tests")
struct JuniperZoneCityLookupTests {

    private typealias Builder = NexusItineraryBuilder
    private typealias Facts = NexusItineraryBuilder.ProductFacts

    private let url = URL(string: "https://example.invalid/juniper_cities/7")!

    private func http(_ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    private func body(_ text: String) -> Data { Data(text.utf8) }

    private func lookup(status: Int, body text: String?) -> Builder.ZoneLookup {
        let result = JuniperZoneCityLookup.result(data: text.map(body), response: http(status), error: nil)
        return Builder.ZoneLookup(result)
    }

    private func lookup(error: Error) -> Builder.ZoneLookup {
        Builder.ZoneLookup(JuniperZoneCityLookup.result(data: nil, response: nil, error: error))
    }

    private let html = "<html><body>Bad Gateway</body></html>"

    @Test("200 with integer data resolves to that city")
    func testSuccessWithDataResolves() {
        #expect(lookup(status: 200, body: "{\"data\": 42}") == .resolved(42))
        let result = JuniperZoneCityLookup.result(data: body("{\"data\": 42}"), response: http(200), error: nil)
        #expect((try? result.get()) == 42)
    }

    @Test("2xx JSON object whose data is null, zero or negative is a definitive no-match",
          arguments: ["{\"data\": null}", "{\"data\": 0}", "{\"data\": -5}"])
    func testSuccessWithoutCityIsNoMatch(json: String) {
        #expect(lookup(status: 200, body: json) == .noMatch)
        let result = JuniperZoneCityLookup.result(data: body(json), response: http(200), error: nil)
        #expect((try? result.get()) == 0)
    }

    @Test("2xx with a non-object root, a missing data key or a non-integer data is transient",
          arguments: ["[]", "\"x\"", "42", "null", "{}", "{\"message\":\"x\"}", "{\"data\": \"abc\"}",
                      "{\"data\": \"123\"}", "{\"data\": {}}", "{\"data\": []}", "{\"data\": true}",
                      "{\"data\": 1.5}"])
    func testSuccessWithMalformedShapeIsTransient(json: String) {
        #expect(lookup(status: 200, body: json) == .transient)
        let result = JuniperZoneCityLookup.result(data: body(json), response: http(200), error: nil)
        #expect(throws: (any Error).self) { try result.get() }
    }

    @Test("A redirect status is transient")
    func testRedirectIsTransient() {
        #expect(lookup(status: 302, body: "{\"data\": 42}") == .transient)
        let result = JuniperZoneCityLookup.result(data: body("{\"data\": 42}"), response: http(302), error: nil)
        #expect(throws: (any Error).self) { try result.get() }
    }

    @Test("204 is a no-match with or without a body", arguments: [nil, "", "{\"data\": 42}"] as [String?])
    func testNoContentIsNoMatch(json: String?) {
        #expect(lookup(status: 204, body: json) == .noMatch)
        let result = JuniperZoneCityLookup.result(data: json.map(body), response: http(204), error: nil)
        #expect((try? result.get()) == 0)
    }

    @Test("2xx with an empty, missing or HTML body is transient", arguments: [nil, "", "<html><p>hi</p></html>"] as [String?])
    func testSuccessWithUnusableBodyIsTransient(json: String?) {
        #expect(lookup(status: 200, body: json) == .transient)
        let result = JuniperZoneCityLookup.result(data: json.map(body), response: http(200), error: nil)
        #expect(throws: (any Error).self) { try result.get() }
    }

    @Test("Server-side and throttling statuses are transient with any body",
          arguments: [500, 502, 503, 408, 429], ["{\"message\":\"err\"}", "<html>oops</html>"])
    func testRetryableStatusIsTransient(status: Int, json: String) {
        #expect(lookup(status: status, body: json) == .transient)
        let result = JuniperZoneCityLookup.result(data: body(json), response: http(status), error: nil)
        #expect(throws: (any Error).self) { try result.get() }
    }

    @Test("Client-error statuses are a definitive no-match with any body",
          arguments: [404, 400, 401, 403], ["{\"message\":\"err\"}", "<html>nope</html>"])
    func testClientErrorStatusIsNoMatch(status: Int, json: String) {
        #expect(lookup(status: status, body: json) == .noMatch)
    }

    @Test("Transport errors are transient",
          arguments: [URLError(.notConnectedToInternet), URLError(.timedOut), URLError(.cannotConnectToHost),
                      URLError(.networkConnectionLost)] as [URLError])
    func testTransportErrorIsTransient(error: URLError) {
        #expect(lookup(error: error) == .transient)
    }

    @Test("An unrecognised transport error is transient")
    func testUnknownErrorIsTransient() {
        #expect(lookup(error: NSError(domain: "x", code: 1)) == .transient)
    }

    @Test("A non-HTTP or missing response without an error is transient")
    func testMissingHttpResponseIsTransient() {
        let plain = URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
        let nonHttp = JuniperZoneCityLookup.result(data: body("{\"data\": 42}"), response: plain, error: nil)
        let none = JuniperZoneCityLookup.result(data: body("{\"data\": 42}"), response: nil, error: nil)
        #expect(Builder.ZoneLookup(nonHttp) == .transient)
        #expect(Builder.ZoneLookup(none) == .transient)
    }

    private final class RequestBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [URLRequest] = []
        func add(_ request: URLRequest) { lock.lock(); stored.append(request); lock.unlock() }
        var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return stored }
    }

    private final class CallRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var threads: [Bool] = []
        func record() { lock.lock(); threads.append(Thread.isMainThread); lock.unlock() }
        var onMain: [Bool] { lock.lock(); defer { lock.unlock() }; return threads }
    }

    @Test("The request targets https, the injected host and /juniper_cities/<id>")
    func testRequestUrl() async {
        let box = RequestBox()
        let transport: JuniperZoneCityLookup.Transport = { request, completion in
            box.add(request)
            completion(self.body("{\"data\": 9}"), self.http(200), nil)
        }
        let result: Result<Int, Error> = await withCheckedContinuation { continuation in
            JuniperZoneCityLookup(host: "zones.example.invalid", transport: transport)
                .cityId(forZone: "123") { continuation.resume(returning: $0) }
        }
        #expect(box.requests.count == 1)
        #expect(box.requests.first?.url?.scheme == "https")
        #expect(box.requests.first?.url?.host == "zones.example.invalid")
        #expect(box.requests.first?.url?.path == "/juniper_cities/123")
        #expect((try? result.get()) == 9)
    }

    @Test("Completion is called exactly once on the main thread, also for a background transport")
    func testCompletesOnceOnMain() async {
        let recorder = CallRecorder()
        let transport: JuniperZoneCityLookup.Transport = { _, completion in
            DispatchQueue.global().async { completion(self.body("{\"data\": 9}"), self.http(200), nil) }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            JuniperZoneCityLookup(host: "zones.example.invalid", transport: transport).cityId(forZone: "1") { _ in
                recorder.record()
                continuation.resume()
            }
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(recorder.onMain == [true])
    }

    @Test("A synchronous 502 HTML answer completes promptly as transient")
    func testSynchronousBadGatewayIsPromptAndTransient() async {
        let transport: JuniperZoneCityLookup.Transport = { _, completion in
            completion(self.body("<html>502</html>"), self.http(502), nil)
        }
        let started = Date()
        let result: Result<Int, Error> = await withCheckedContinuation { continuation in
            JuniperZoneCityLookup(host: "zones.example.invalid", transport: transport)
                .cityId(forZone: "7") { continuation.resume(returning: $0) }
        }
        #expect(Date().timeIntervalSince(started) < 1)
        #expect(Builder.ZoneLookup(result) == .transient)
    }

    private func companionProducts() -> [String: Result<Facts, Error>] {
        ["501": .success(Facts(cityId: 10, durationMinutes: nil))]
    }

    private func reservation(productId: Int, destinationId: Int, date: String) -> String {
        "{\"Title\":\"Tour\",\"Date\":\"\(date)\",\"ProductId\":\(productId),\"DestinationId\":\(destinationId)}"
    }

    private var lone: String { "[" + reservation(productId: 500, destinationId: 7, date: "2026-07-02T10:00:00") + "]" }
    private var companion: String { reservation(productId: 501, destinationId: 8, date: "2026-07-03T10:00:00") }
    private var pair: String {
        "[" + reservation(productId: 500, destinationId: 7, date: "2026-07-02T10:00:00") + "," + companion + "]"
    }

    private func dependencies(status: Int, body text: String, timeout: TimeInterval = 5) -> Builder.Dependencies {
        let products = companionProducts()
        let transport: JuniperZoneCityLookup.Transport = { request, completion in
            let zone = request.url?.lastPathComponent
            if zone == "7" {
                completion(Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil), nil)
            } else {
                completion(nil, nil, URLError(.notConnectedToInternet))
            }
        }
        let lookup = JuniperZoneCityLookup(host: "zones.example.invalid", transport: transport)
        var deps = Builder.Dependencies(
            warmCityCache: { done in done() },
            cityIdForDestination: { zone, completion in lookup.cityId(forZone: zone, completion: completion) },
            lookupProduct: { productId, completion in
                completion(products[productId] ?? .success(Facts(cityId: 0, durationMinutes: nil)))
            },
            city: { $0 == 10 ? TRPCity(id: 10, name: "City10", coordinate: TRPLocation(lat: 1, lon: 2)) : nil },
            fetchCity: { _, completion in completion(.failure(URLError(.notConnectedToInternet))) }
        )
        deps.cityFetchTimeout = timeout
        return deps
    }

    private func outcome(_ json: String?, _ deps: Builder.Dependencies) async -> Builder.Outcome {
        await withCheckedContinuation { continuation in
            Builder.buildOutcome(reservationsJson: json, dependencies: deps) { continuation.resume(returning: $0) }
        }
    }

    private func cityLessBookedSegment(activityId: String) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = .bookedActivity
        segment.cityId = 10
        segment.startDate = "2026-07-02 10:00"
        segment.endDate = "2026-07-02 10:00"
        segment.additionalData = TRPSegmentActivityItem(
            activityId: activityId, bookingId: nil, title: "Tour", imageUrl: nil, description: nil,
            startDatetime: "2026-07-02 10:00", endDatetime: "2026-07-02 10:00",
            coordinate: TRPLocation(lat: 0, lon: 0), cancellation: nil, adultCount: 2, childCount: 0,
            cityId: 10, isNoLocation: true)
        return segment
    }

    @Test("A 502 HTML zone answer keeps the item pending and no segment is removed")
    func testBadGatewayKeepsItemPendingAndRemovesNothing() async {
        let started = Date()
        let result = await outcome(pair, dependencies(status: 502, body: "<html>bad gateway</html>")).itinerary
        #expect(Date().timeIntervalSince(started) < 4)
        let items = result?.tripItems ?? []
        #expect(items.count == 2)
        let pending = items.first { $0.isCityResolutionPending }
        #expect(pending != nil)
        #expect(pending?.cityId == nil)
        #expect(result?.hasPendingCityResolution == true)

        guard let result, let activityId = pending?.activityId else { return }
        let viewModel = TRPTimelineItineraryViewModel(tripHash: "hash-1")
        viewModel.itineraryModel = result
        let stored = [cityLessBookedSegment(activityId: activityId)]
        let foreign = TRPTimelineSegment()
        foreign.segmentType = .bookedActivity
        foreign.cityId = 5
        foreign.startDate = "2026-07-02 09:00"
        foreign.endDate = "2026-07-02 09:00"
        #expect(viewModel.collectSegmentsForRemovedCities(in: stored + [foreign], itinerary: result).isEmpty)
        #expect(viewModel.collectBookedSegmentsMissingFromHost(in: stored, itinerary: result).isEmpty)
    }

    @Test("A 404 zone answer drops the item")
    func testNotFoundDropsItem() async {
        let result = await outcome(pair, dependencies(status: 404, body: "{\"message\":\"none\"}")).itinerary
        #expect(result?.tripItems?.count == 1)
        #expect(result?.tripItems?.first?.activityId == "501")
        #expect(result?.hasPendingCityResolution == false)
    }

    @Test("Only pending items give a pendingOnly outcome with the pending count")
    func testPendingOnlyOutcome() async {
        let result = await outcome(lone, dependencies(status: 503, body: "<html>down</html>"))
        guard case .pendingOnly(let count) = result else {
            Issue.record("expected pendingOnly, got \(result)")
            return
        }
        #expect(count == 1)
    }

    @Test("build returns nil for the pending-only case")
    func testBuildReturnsNilWhenPendingOnly() async {
        let deps = dependencies(status: 503, body: "<html>down</html>")
        let result: TRPItineraryWithActivities? = await withCheckedContinuation { continuation in
            Builder.build(reservationsJson: lone, dependencies: deps) { continuation.resume(returning: $0) }
        }
        #expect(result == nil)
    }

    @Test("No reservations or an empty list give the empty outcome", arguments: [nil, "[]", ""] as [String?])
    func testEmptyOutcome(json: String?) async {
        let result = await outcome(json, dependencies(status: 200, body: "{\"data\":null}"))
        guard case .empty = result else {
            Issue.record("expected empty, got \(result)")
            return
        }
    }

    @Test("A resolvable item gives the itinerary outcome")
    func testResolvableItemGivesItinerary() async {
        let single = "[" + companion + "]"
        let result = await outcome(single, dependencies(status: 502, body: "x"))
        guard case .itinerary(let itinerary) = result else {
            Issue.record("expected itinerary, got \(result)")
            return
        }
        #expect(itinerary.tripItems?.count == 1)
        #expect(itinerary.hasPendingCityResolution == false)
    }
}
