import Foundation
import Testing
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// Traveller counts and product position of booked items, fed with reservation JSON shaped like the NexusApp payload
/// (server `TripServiceRS` line plus the aliases added by `buildTripianReservations`).
@Suite("Nexus Booked Item Pax And Location Tests")
struct NexusBookedItemPaxAndLocationTests {

    private typealias Facts = NexusItineraryBuilder.ProductFacts

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var products: [String] = []
        func recordProduct(_ id: String) { lock.lock(); products.append(id); lock.unlock() }
        var productCalls: [String] { lock.lock(); defer { lock.unlock() }; return products }
    }

    private static var unavailable: Error { NSError(domain: TRPErrors.errorDomain, code: 404) }
    private static var transient: Error { URLError(.notConnectedToInternet) }

    private func dependencies(recorder: Recorder = Recorder(),
                              products: [String: Result<NexusItineraryBuilder.ProductFacts, Error>] = [:],
                              cityFetchFailure: Error = URLError(.notConnectedToInternet)) -> NexusItineraryBuilder.Dependencies {
        NexusItineraryBuilder.Dependencies(
            warmCityCache: { done in done() },
            cityIdForDestination: { dest, completion in completion(dest == "7" ? .success(20) : .success(0)) },
            lookupProduct: { productId, completion in
                recorder.recordProduct(productId)
                completion(products[productId] ?? .failure(Self.unavailable))
            },
            city: { [10, 20].contains($0) ? TRPCity(id: $0, name: "City\($0)", coordinate: TRPLocation(lat: 1, lon: 2)) : nil },
            fetchCity: { _, completion in completion(.failure(cityFetchFailure)) }
        )
    }

    private func product(cityId: Int = 10, at coordinate: TRPLocation? = nil) -> Result<NexusItineraryBuilder.ProductFacts, Error> {
        .success(Facts(cityId: cityId, durationMinutes: 90, coordinate: coordinate))
    }

    /// One host line. Pax values are raw JSON literals; nil leaves the field out.
    private func reservation(adults: String? = "2",
                             children: String? = "0",
                             babies: String? = "0",
                             productId: Int? = 500,
                             lineId: Int = 1,
                             type: String = "EXC",
                             trfType: String? = nil,
                             cancelled: Bool = false) -> String {
        let product = productId.map(String.init) ?? "null"
        let relative = productId.flatMap { $0 > 0 ? "/services/details.aspx?productID=\($0)&startDate=2026-07-02&endDate=2026-07-02&destinationID=7" : nil }
        let information = cancelled ? "{\"isCancelledStatus\":true,\"CoverImageUrl\":null,\"Description\":null}" : "null"
        var fields = [
            "\"Date\":\"2026-07-02T10:00:00\"", "\"MeetingTimeAssigned\":true", "\"Destination\":null",
            "\"Direction\":null", "\"FlightCode\":null", "\"Id\":\(lineId)", "\"BookingId\":\"\(lineId)\"",
            "\"ProductId\":\(product)", "\"DestinationId\":7", "\"IsScheduledGrouped\":false",
            "\"Locator\":\"LOC1\"", "\"AgencyRef\":null", "\"MeetingPoint\":\"Lobby\"", "\"Origin\":null",
            "\"Title\":\"Line \(lineId)\"", "\"TrfType\":\(trfType.map { "\"\($0)\"" } ?? "null")",
            "\"Type\":\"\(type)\"", "\"Paxes\":[\"A B\"]", "\"QrValue\":\"LOC1;\(lineId);u\"", "\"DelegationId\":1",
            "\"DetailUrl\":\(relative.map { "\"\($0)\"" } ?? "null")", "\"IsActiveTracking\":false",
            "\"NexusBookingInformation\":\(information)",
            "\"productId\":\(product)", "\"bookingId\":\"\(lineId)\"", "\"destinationId\":7",
            "\"detailURL\":\"https://nexus.example\(relative ?? "/")\"", "\"meetingPoint\":\"Lobby\"", "\"locator\":\"LOC1\""
        ]
        if let adults { fields.append("\"PaxAdults\":\(adults)") }
        if let children { fields.append("\"PaxChildren\":\(children)") }
        if let babies { fields.append("\"PaxBabies\":\(babies)") }
        return "{\(fields.joined(separator: ","))}"
    }

    private func array(_ items: [String]) -> String { "[\(items.joined(separator: ","))]" }

    private func build(_ items: [String],
                       _ deps: NexusItineraryBuilder.Dependencies? = nil) async -> TRPItineraryWithActivities? {
        let deps = deps ?? dependencies(products: ["500": product()])
        return await withCheckedContinuation { continuation in
            NexusItineraryBuilder.build(reservationsJson: array(items), dependencies: deps) { continuation.resume(returning: $0) }
        }
    }

    private func bookedSettings(_ itinerary: TRPItineraryWithActivities) throws -> [TRPTimelineSegmentSettings] {
        let profile = itinerary.createTimelineProfileFromBookings()
        let settings = try #require(TimelineProfileMapper().makeTimelineSettings(profile: profile))
        return try #require(settings.segments).filter { $0.additionalData != nil }
    }

    private func expectAdults(_ expected: Int, raw: String?) async throws {
        let itinerary = try #require(await build([reservation(adults: raw)]))
        let item = try #require(itinerary.tripItems?.first)
        #expect(item.adultCount == expected)
        let profile = itinerary.createTimelineProfileFromBookings()
        #expect(profile.adults == expected)
        #expect(!profile.segments.isEmpty)
        #expect(profile.segments.map(\.adults) == Array(repeating: expected, count: profile.segments.count))
        let settings = try #require(TimelineProfileMapper().makeTimelineSettings(profile: profile))
        #expect(settings.adults == expected)
        let sent = try #require(settings.segments)
        #expect(sent.map(\.adults) == Array(repeating: expected, count: sent.count))
    }

    @Test("Missing, null, zero or negative PaxAdults becomes 1 on item, profile and segments",
          arguments: [nil, "null", "0", "-1", "-2147483648"] as [String?])
    func testUnusableAdultCountBecomesOne(raw: String?) async throws {
        try await expectAdults(1, raw: raw)
    }

    @Test("Positive PaxAdults is unchanged on item, profile and segments",
          arguments: [("1", 1), ("2", 2), ("99", 99), ("2.0", 2)])
    func testPositiveAdultCountIsUnchanged(raw: String, expected: Int) async throws {
        try await expectAdults(expected, raw: raw)
    }

    @Test("Children and babies are clamped to zero separately and then summed", arguments: [
        ([nil, nil], 0), (["null", "null"], 0), (["0", "0"], 0), (["2", nil], 2), ([nil, "1"], 1), (["2", "1"], 3),
        (["-1", "-2"], 0), (["-1", "2"], 2), (["3", "-2"], 3), (["-5", "1"], 1), (["99", "99"], 198)
    ] as [([String?], Int)])
    func testChildCount(pax: [String?], expected: Int) async throws {
        let itinerary = try #require(await build([reservation(children: pax[0], babies: pax[1])]))
        #expect(itinerary.tripItems?.first?.childCount == expected)
        let profile = itinerary.createTimelineProfileFromBookings()
        #expect(profile.children == expected)
        #expect(profile.segments.map(\.children) == Array(repeating: expected, count: profile.segments.count))
    }

    @Test("First line with 0 adults and second with 3: profile takes the first item's clamped count")
    func testProfileAdultsComeFromFirstItem() async throws {
        let itinerary = try #require(await build([reservation(adults: "0", lineId: 1), reservation(adults: "3", lineId: 2)]))
        #expect(itinerary.tripItems?.map(\.adultCount) == [1, 3])
        let profile = itinerary.createTimelineProfileFromBookings()
        #expect(profile.adults == 1)
        #expect(try bookedSettings(itinerary).map(\.adults) == [1, 3])
    }

    private func expectPositioned(_ item: TRPSegmentActivityItem, _ lat: Double, _ lon: Double) {
        #expect(item.coordinate.lat == lat)
        #expect(item.coordinate.lon == lon)
        #expect(item.isNoLocation == false)
        #expect(item.lacksLocation == false)
    }

    private func expectUnpositioned(_ item: TRPSegmentActivityItem) {
        #expect(item.coordinate.lat == 0)
        #expect(item.coordinate.lon == 0)
        #expect(item.isNoLocation == true)
        #expect(item.lacksLocation == true)
    }

    @Test("A valid product position reaches the item, the segment and additionalData", arguments: [
        (41.3851, 2.1734), (-33.8688, -70.6483), (-22.9, 43.2), (36.7, -4.4),
        (90.0, 180.0), (-90.0, -180.0), (90.0, -180.0), (-90.0, 180.0), (0.000001, -0.000001)
    ])
    func testValidPosition(lat: Double, lon: Double) async throws {
        let deps = dependencies(products: ["500": product(at: TRPLocation(lat: lat, lon: lon))])
        let itinerary = try #require(await build([reservation()], deps))
        expectPositioned(try #require(itinerary.tripItems?.first), lat, lon)
        let segment = try #require(try bookedSettings(itinerary).first)
        let additional = try #require(segment.additionalData)
        #expect(additional.coordinate?.lat == lat)
        #expect(additional.coordinate?.lon == lon)
        #expect(additional.isNoLocation == false)
        #expect(segment.coordinate?.lat == lat)
        #expect(segment.coordinate?.lon == lon)
    }

    private func expectNoPositionAnywhere(_ itinerary: TRPItineraryWithActivities) throws {
        expectUnpositioned(try #require(itinerary.tripItems?.first))
        let segment = try #require(try bookedSettings(itinerary).first)
        let additional = try #require(segment.additionalData)
        #expect(additional.coordinate == nil)
        #expect(additional.isNoLocation == true)
        #expect(segment.coordinate == nil)
    }

    @Test("A missing or invalid product position is sent as no location", arguments: [
        nil, (0, 0), (0, 2.17), (41.38, 0), (-0.0, 2.17), (41.38, -0.0),
        (.nan, 2.17), (41.38, .nan), (.nan, .nan), (.signalingNaN, 2.17),
        (.infinity, 2.17), (41.38, .infinity), (-.infinity, 2.17), (41.38, -.infinity),
        (90.000001, 2.17), (-90.000001, 2.17), (41.38, 180.000001), (41.38, -180.000001),
        (2.17, 200), (1000, 1000), (.greatestFiniteMagnitude, 1)
    ] as [(Double, Double)?])
    func testInvalidPosition(position: (Double, Double)?) async throws {
        let coordinate = position.map { TRPLocation(lat: $0.0, lon: $0.1) }
        let deps = dependencies(products: ["500": product(at: coordinate)])
        try expectNoPositionAnywhere(try #require(await build([reservation()], deps)))
    }

    @Test("Product with city 0 is placed by its zone and keeps its position")
    func testZonePlacedItemKeepsPosition() async throws {
        let deps = dependencies(products: ["500": product(cityId: 0, at: TRPLocation(lat: 41.3, lon: 2.1))])
        let itinerary = try #require(await build([reservation()], deps))
        #expect(itinerary.tripItems?.first?.cityId == 20)
        expectPositioned(try #require(itinerary.tripItems?.first), 41.3, 2.1)
        #expect(try bookedSettings(itinerary).first?.additionalData?.coordinate?.lat == 41.3)
    }

    @Test("Unavailable product city: the zone places the item and the position is kept")
    func testUnavailableCityKeepsPosition() async throws {
        let deps = dependencies(products: ["500": product(cityId: 99, at: TRPLocation(lat: 41.3, lon: 2.1))],
                                cityFetchFailure: Self.unavailable)
        let itinerary = try #require(await build([reservation()], deps))
        #expect(itinerary.tripItems?.first?.cityId == 20)
        #expect(itinerary.tripItems?.first?.isCityResolutionPending == false)
        expectPositioned(try #require(itinerary.tripItems?.first), 41.3, 2.1)
    }

    @Test("City-pending item of a found product keeps its position")
    func testPendingItemKeepsPosition() async throws {
        let deps = dependencies(products: ["500": product(cityId: 99, at: TRPLocation(lat: 41.3, lon: 2.1))],
                                cityFetchFailure: Self.transient)
        let itinerary = try #require(await build([reservation()], deps))
        #expect(itinerary.tripItems?.first?.isCityResolutionPending == true)
        expectPositioned(try #require(itinerary.tripItems?.first), 41.3, 2.1)
    }

    @Test("Transient product lookup: pending item without a position")
    func testTransientLookupHasNoPosition() async throws {
        let deps = dependencies(products: ["500": .failure(Self.transient)])
        let itinerary = try #require(await build([reservation()], deps))
        let item = try #require(itinerary.tripItems?.first)
        #expect(item.isCityResolutionPending == true)
        #expect(item.adultCount == 2)
        expectUnpositioned(item)
    }

    @Test("Unavailable product lookup: zone-placed item without a position")
    func testUnavailableLookupHasNoPosition() async throws {
        let deps = dependencies(products: ["500": .failure(Self.unavailable)])
        let itinerary = try #require(await build([reservation()], deps))
        #expect(itinerary.tripItems?.first?.cityId == 20)
        try expectNoPositionAnywhere(itinerary)
    }

    @Test("Line without a product id performs no lookup and has no position", arguments: [nil, 0] as [Int?])
    func testNoProductIdHasNoPosition(productId: Int?) async throws {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": product(at: TRPLocation(lat: 41.3, lon: 2.1))])
        let line = reservation(productId: productId)
        let itinerary = try #require(await build([line], deps))
        #expect(recorder.productCalls.isEmpty)
        try expectNoPositionAnywhere(itinerary)
    }

    @Test("Two lines sharing a product both get its position from one lookup")
    func testSharedProduct() async throws {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": product(at: TRPLocation(lat: 41.3, lon: 2.1))])
        let itinerary = try #require(await build([reservation(adults: "1", lineId: 1), reservation(adults: "4", lineId: 2)], deps))
        #expect(recorder.productCalls == ["500"])
        let items = itinerary.tripItems ?? []
        #expect(items.map(\.adultCount) == [1, 4])
        for item in items { expectPositioned(item, 41.3, 2.1) }
    }

    @Test("A positioned product and an unpositioned one do not leak into each other", arguments: [false, true])
    func testMixedPositions(reversed: Bool) async throws {
        let deps = dependencies(products: ["500": product(at: TRPLocation(lat: 41.3, lon: 2.1)), "501": product()])
        let lines = [reservation(productId: 500, lineId: 1), reservation(productId: 501, lineId: 2)]
        let itinerary = try #require(await build(reversed ? lines.reversed() : lines, deps))
        let items = itinerary.tripItems ?? []
        try #require(items.count == 2)
        expectPositioned(items[reversed ? 1 : 0], 41.3, 2.1)
        expectUnpositioned(items[reversed ? 0 : 1])
        let sent = try bookedSettings(itinerary).map { $0.additionalData?.coordinate?.lat }
        #expect(sent == (reversed ? [nil, 41.3] : [41.3, nil]))
    }

    @Test("An empty reservation list builds nothing")
    func testEmptyList() async {
        #expect(await build([]) == nil)
    }

    @Test("Transfer line without a product keeps the pax and position contract")
    func testTransferLine() async throws {
        let deps = dependencies(products: ["500": product(at: TRPLocation(lat: 41.3, lon: 2.1))])
        let transfer = reservation(adults: "0", children: "-1", babies: "1", productId: nil, lineId: 2,
                                   type: "TRF", trfType: "shared")
        let itinerary = try #require(await build([reservation(lineId: 1), transfer], deps))
        let items = try #require(itinerary.tripItems)
        try #require(items.count == 2)
        #expect(items[1].adultCount == 1)
        #expect(items[1].childCount == 1)
        expectUnpositioned(items[1])
    }

    @Test("Cancelled line keeps the pax and position contract")
    func testCancelledLine() async throws {
        let deps = dependencies(products: ["500": product(at: TRPLocation(lat: 41.3, lon: 2.1))])
        let itinerary = try #require(await build([reservation(adults: "0", cancelled: true)], deps))
        let items = try #require(itinerary.tripItems)
        try #require(items.count == 1)
        #expect(items[0].adultCount == 1)
        expectPositioned(items[0], 41.3, 2.1)
    }

    /// Characterizes current decoding of a pax literal that is not a plain integer. This records what the
    /// builder does today; it is not a desired contract. A nil `expected` means the whole list builds nothing.
    @Test("Current behaviour, not a contract: non-integer pax literals",
          arguments: [("\"2\"", nil), ("2.5", nil), ("true", nil), ("2.0", 2), ("1e2", 100)] as [(String, Int?)],
          ["PaxAdults", "PaxChildren", "PaxBabies"])
    func testCurrentNonIntegerPaxBehaviour(literal: (raw: String, expected: Int?), field: String) async throws {
        let odd = reservation(adults: field == "PaxAdults" ? literal.raw : "2",
                              children: field == "PaxChildren" ? literal.raw : "0",
                              babies: field == "PaxBabies" ? literal.raw : "0",
                              lineId: 2)
        let itinerary = await build([reservation(lineId: 1), odd, reservation(lineId: 3)])
        guard let expected = literal.expected else {
            #expect(itinerary == nil)
            return
        }
        let items = try #require(itinerary?.tripItems)
        #expect(items.map(\.adultCount) == [2, field == "PaxAdults" ? expected : 2, 2])
        #expect(items.map(\.childCount) == [0, field == "PaxAdults" ? 0 : expected, 0])
    }

    /// A tour-api product decoded from JSON and mapped as the live lookup does; nil `locations` leaves the field out.
    private func mappedProduct(locations: String?) throws -> TRPTourProduct {
        let field = locations.map { ",\"locations\":\($0)" } ?? ""
        let json = "{\"productId\":\"500\",\"providerId\":15,\"id\":\"C_500_15\",\"cityId\":10,"
            + "\"title\":\"Tour\",\"duration\":90\(field)}"
        let model = try JSONDecoder().decode(TRPTourProductInfoModel.self, from: Data(json.utf8))
        return try #require(TourMapper().map(model))
    }

    @Test("Product facts carry the city, duration and position of a mapped tour product")
    func testFactsOfPositionedProduct() async throws {
        let facts = Facts(product: try mappedProduct(locations: "[{\"lat\":41.3,\"lon\":2.1}]"))
        #expect(facts.cityId == 10)
        #expect(facts.durationMinutes == 90)
        #expect(facts.coordinate?.lat == 41.3)
        #expect(facts.coordinate?.lon == 2.1)
        let itinerary = try #require(await build([reservation()], dependencies(products: ["500": .success(facts)])))
        expectPositioned(try #require(itinerary.tripItems?.first), 41.3, 2.1)
    }

    @Test("A tour product without a complete location gives an item without a position", arguments: [
        nil, "null", "[]", "[{\"lat\":41.3}]", "[{\"lon\":2.1}]", "[{\"lat\":41.3,\"lon\":null}]", "[{}]"
    ] as [String?])
    func testFactsOfProductWithoutCompleteLocation(locations: String?) async throws {
        let facts = Facts(product: try mappedProduct(locations: locations))
        #expect(facts.cityId == 10)
        let itinerary = try #require(await build([reservation()], dependencies(products: ["500": .success(facts)])))
        try expectNoPositionAnywhere(itinerary)
    }
}
