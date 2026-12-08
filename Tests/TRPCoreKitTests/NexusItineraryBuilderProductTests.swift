import Foundation
import Testing
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// Product-driven city and timing resolution of `NexusItineraryBuilder.build` with injected lookups.
@Suite("Nexus Itinerary Builder Product Tests")
struct NexusItineraryBuilderProductTests {

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var products: [String] = []
        private var destinations: [String] = []
        private var fetches: [Int] = []
        func recordFetch(_ id: Int) { lock.lock(); fetches.append(id); lock.unlock() }
        var fetchCalls: [Int] { lock.lock(); defer { lock.unlock() }; return fetches }
        func recordProduct(_ id: String) { lock.lock(); products.append(id); lock.unlock() }
        func recordDestination(_ id: String) { lock.lock(); destinations.append(id); lock.unlock() }
        var productCalls: [String] { lock.lock(); defer { lock.unlock() }; return products }
        var destinationCalls: [String] { lock.lock(); defer { lock.unlock() }; return destinations }
    }

    private struct LookupFailure: Error {}

    private func city(_ id: Int) -> TRPCity {
        TRPCity(id: id, name: "City\(id)", coordinate: TRPLocation(lat: 1, lon: 2))
    }

    private func dependencies(recorder: Recorder,
                              destinationCities: [String: Int] = [:],
                              products: [String: Result<NexusItineraryBuilder.ProductFacts, Error>] = [:],
                              knownCities: Set<Int> = [10, 20, 30],
                              fetchableCities: Set<Int> = []) -> NexusItineraryBuilder.Dependencies {
        NexusItineraryBuilder.Dependencies(
            warmCityCache: { done in done() },
            cityIdForDestination: { dest, completion in
                recorder.recordDestination(dest)
                if let id = destinationCities[dest] { completion(.success(id)) } else { completion(.failure(LookupFailure())) }
            },
            lookupProduct: { productId, completion in
                recorder.recordProduct(productId)
                completion(products[productId] ?? .failure(LookupFailure()))
            },
            city: { knownCities.contains($0) ? TRPCity(id: $0, name: "City\($0)", coordinate: TRPLocation(lat: 1, lon: 2)) : nil },
            fetchCity: { cityId, completion in
                recorder.recordFetch(cityId)
                completion(fetchableCities.contains(cityId)
                           ? .success(TRPCity(id: cityId, name: "City\(cityId)", coordinate: TRPLocation(lat: 1, lon: 2)))
                           : .failure(URLError(.notConnectedToInternet)))
            }
        )
    }

    private func build(_ json: String, _ deps: NexusItineraryBuilder.Dependencies) async -> TRPItineraryWithActivities? {
        await withCheckedContinuation { continuation in
            NexusItineraryBuilder.build(reservationsJson: json, dependencies: deps) { continuation.resume(returning: $0) }
        }
    }

    private func reservation(date: String? = "2026-07-02T10:00:00", productId: Int? = 500, destinationId: Int? = 7,
                             meetingTimeAssigned: Bool? = nil) -> String {
        var fields: [String] = ["\"Title\": \"Tour\""]
        if let date { fields.append("\"Date\": \"\(date)\"") }
        if let productId { fields.append("\"ProductId\": \(productId)") }
        if let destinationId { fields.append("\"DestinationId\": \(destinationId)") }
        if let meetingTimeAssigned { fields.append("\"MeetingTimeAssigned\": \(meetingTimeAssigned)") }
        return "{\(fields.joined(separator: ","))}"
    }

    private func array(_ items: String...) -> String { "[\(items.joined(separator: ","))]" }

    @Test("Product city wins over the destination city")
    func testProductCityWinsOverDestination() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, destinationCities: ["7": 20],
                                products: ["500": .success(.init(cityId: 10, durationMinutes: nil))])
        let result = await build(array(reservation()), deps)
        #expect(result?.tripItems?.first?.cityId == 10)
        #expect(result?.destinationItems.map { $0.cityId } == [10])
    }

    @Test("Product with city 0 falls back to the destination city")
    func testProductCityZeroUsesDestination() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, destinationCities: ["7": 20],
                                products: ["500": .success(.init(cityId: 0, durationMinutes: nil))])
        let result = await build(array(reservation()), deps)
        #expect(result?.tripItems?.first?.cityId == 20)
        #expect(result?.destinationItems.map { $0.cityId } == [20])
    }

    @Test("Failed product lookup alone yields a pending item whose destination city is the fallback")
    func testLookupFailureUsesDestination() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, destinationCities: ["7": 20])
        let result = await build(array(reservation()), deps)
        #expect(result?.tripItems?.first?.isCityResolutionPending == true)
        #expect(result?.tripItems?.first?.cityId == nil)
        #expect(result?.destinationItems.map { $0.cityId } == [20])
        #expect(result?.hasPendingCityResolution == true)
    }

    @Test("Reservation without a product id performs no product lookup and uses the destination city")
    func testNoProductIdSkipsLookup() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, destinationCities: ["7": 20])
        let result = await build(array(reservation(productId: nil)), deps)
        #expect(recorder.productCalls.isEmpty)
        #expect(result?.tripItems?.first?.cityId == 20)
    }

    @Test("The same product id on two reservations is looked up once")
    func testSameProductLookedUpOnce() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder,
                                products: ["500": .success(.init(cityId: 10, durationMinutes: nil))])
        let result = await build(array(reservation(), reservation(date: "2026-07-03T10:00:00")), deps)
        #expect(recorder.productCalls == ["500"])
        #expect(result?.tripItems?.count == 2)
    }

    @Test("Failed lookup with no destination city yields nil")
    func testUnresolvableCityYieldsNil() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder)
        let result = await build(array(reservation()), deps)
        #expect(result == nil)
    }

    @Test("Product city unknown to cache and fetch with no destination city yields nil")
    func testUnknownCityWithoutFallbackYieldsNil() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": .success(.init(cityId: 99, durationMinutes: nil))])
        let result = await build(array(reservation()), deps)
        #expect(result == nil)
        #expect(recorder.fetchCalls == [99])
    }

    @Test("Product city unknown to cache and fetch keeps a pending item and uses the destination fallback")
    func testUnknownCityIsPendingWithFallbackDestination() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, destinationCities: ["7": 20],
                                products: ["500": .success(.init(cityId: 99, durationMinutes: nil))])
        let result = await build(array(reservation()), deps)
        #expect(result?.tripItems?.count == 1)
        #expect(result?.tripItems?.first?.isCityResolutionPending == true)
        #expect(result?.tripItems?.first?.cityId == 99)
        #expect(result?.destinationItems.map { $0.cityId } == [20])
        #expect(result?.hasPendingCityResolution == true)
    }

    @Test("Product city missing from the cache but fetched resolves normally")
    func testFetchedCityResolvesItem() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, destinationCities: ["7": 20],
                                products: ["500": .success(.init(cityId: 99, durationMinutes: nil))],
                                fetchableCities: [99])
        let result = await build(array(reservation()), deps)
        #expect(recorder.fetchCalls == [99])
        #expect(result?.tripItems?.first?.isCityResolutionPending == false)
        #expect(result?.tripItems?.first?.cityId == 99)
        #expect(result?.destinationItems.map { $0.cityId } == [99])
        #expect(result?.hasPendingCityResolution == false)
    }

    @Test("Cached product city triggers no city fetch")
    func testCachedCityIsNotFetched() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": .success(.init(cityId: 10, durationMinutes: nil))])
        _ = await build(array(reservation()), deps)
        #expect(recorder.fetchCalls.isEmpty)
    }

    @Test("One failed lookup among two products: failed item pending without a destination, other resolved")
    func testMixedLookupFailureAndSuccess() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, destinationCities: ["7": 20],
                                products: ["500": .success(.init(cityId: 10, durationMinutes: nil)),
                                           "501": .failure(LookupFailure())])
        let result = await build(array(reservation(productId: 500), reservation(productId: 501)), deps)
        let items = result?.tripItems ?? []
        #expect(items.count == 2)
        #expect(items[0].isCityResolutionPending == false)
        #expect(items[0].cityId == 10)
        #expect(items[1].isCityResolutionPending == true)
        #expect(result?.destinationItems.map { $0.cityId } == [10])
        #expect(result?.hasPendingCityResolution == true)
    }

    @Test("Successful lookup with city 0 is not pending and uses the destination city")
    func testCityZeroIsNotPending() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, destinationCities: ["7": 20],
                                products: ["500": .success(.init(cityId: 0, durationMinutes: nil))])
        let result = await build(array(reservation()), deps)
        #expect(result?.tripItems?.first?.isCityResolutionPending == false)
        #expect(result?.hasPendingCityResolution == false)
        #expect(recorder.fetchCalls.isEmpty)
    }

    @Test("Pending flag is not encoded")
    func testPendingFlagNotEncoded() async throws {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, destinationCities: ["7": 20])
        let item = try #require(await build(array(reservation()), deps)?.tripItems?.first)
        let json = String(data: try JSONEncoder().encode(item), encoding: .utf8) ?? ""
        #expect(!json.contains("isCityResolutionPending"))
    }

    @Test("Product duration sets the end and the covered duration")
    func testDurationSetsEnd() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": .success(.init(cityId: 10, durationMinutes: 90))])
        let item = await build(array(reservation()), deps)?.tripItems?.first
        #expect(item?.startDatetime == "2026-07-02 10:00")
        #expect(item?.endDatetime == "2026-07-02 11:30")
        #expect(item?.duration == 90)
    }

    @Test("Duration overflowing midnight is clipped to 23:59 with the minutes actually covered")
    func testDurationOverflowClipsToEndOfDay() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": .success(.init(cityId: 10, durationMinutes: 180))])
        let item = await build(array(reservation(date: "2026-07-02T22:30:00")), deps)?.tripItems?.first
        #expect(item?.startDatetime == "2026-07-02 22:30")
        #expect(item?.endDatetime == "2026-07-02 23:59")
        #expect(item?.duration == 89)
    }

    @Test("Product without duration leaves end equal to start and duration nil")
    func testNoDurationEndEqualsStart() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": .success(.init(cityId: 10, durationMinutes: nil))])
        let item = await build(array(reservation()), deps)?.tripItems?.first
        #expect(item?.endDatetime == "2026-07-02 10:00")
        #expect(item?.duration == nil)
    }

    @Test("Zero duration leaves end equal to start and duration nil")
    func testZeroDurationEndEqualsStart() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": .success(.init(cityId: 10, durationMinutes: 0))])
        let item = await build(array(reservation()), deps)?.tripItems?.first
        #expect(item?.endDatetime == "2026-07-02 10:00")
        #expect(item?.duration == nil)
    }

    @Test("Meeting time not assigned keeps the all-day placeholder even with a duration")
    func testUnassignedMeetingTimeKeepsPlaceholder() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": .success(.init(cityId: 10, durationMinutes: 90))])
        let item = await build(array(reservation(meetingTimeAssigned: false)), deps)?.tripItems?.first
        #expect(item?.startDatetime == "2026-07-02 00:00")
        #expect(item?.endDatetime == "2026-07-02 23:59")
        #expect(item?.duration == -1)
    }

    @Test("Date-only reservation starts at 09:00")
    func testDateOnlyStartsAtNine() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": .success(.init(cityId: 10, durationMinutes: 60))])
        let item = await build(array(reservation(date: "2026-07-02")), deps)?.tripItems?.first
        #expect(item?.startDatetime == "2026-07-02 09:00")
        #expect(item?.endDatetime == "2026-07-02 10:00")
    }

    @Test("Reservation with no date and no detail URL has no start or end")
    func testNoStartHasNoTimes() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": .success(.init(cityId: 10, durationMinutes: 90))])
        let item = await build(array(reservation(date: nil)), deps)?.tripItems?.first
        #expect(item != nil)
        #expect(item?.startDatetime == nil)
        #expect(item?.endDatetime == nil)
    }

    private func failingLookupResult(_ error: Error, destinationCities: [String: Int] = ["7": 20]) async -> TRPItineraryWithActivities? {
        let deps = dependencies(recorder: Recorder(), destinationCities: destinationCities,
                                products: ["500": .failure(error)])
        return await build(array(reservation()), deps)
    }

    @Test("Transient lookup failures leave the item pending")
    func testTransientLookupFailuresArePending() async {
        let errors: [Error] = [
            GeneralError.customMessage("Tours require online connection"),
            URLError(.timedOut),
            NSError(domain: TRPErrors.errorDomain, code: 503),
            NSError(domain: TRPErrors.errorDomain, code: 408),
            NSError(domain: TRPErrors.errorDomain, code: 429)
        ]
        for error in errors {
            let result = await failingLookupResult(error)
            #expect(result?.tripItems?.first?.isCityResolutionPending == true)
            #expect(result?.hasPendingCityResolution == true)
        }
    }

    @Test("Product-unavailable lookup failures use the destination city and are not pending")
    func testProductUnavailableFailuresUseDestination() async {
        let errors: [Error] = [
            NSError(domain: TRPErrors.errorDomain, code: 404),
            NSError(domain: TRPErrors.errorDomain, code: 400),
            TRPErrors.emptyDataOrParserError as NSError
        ]
        for error in errors {
            let result = await failingLookupResult(error)
            #expect(result?.tripItems?.first?.isCityResolutionPending == false)
            #expect(result?.tripItems?.first?.cityId == 20)
            #expect(result?.hasPendingCityResolution == false)
        }
    }

    @Test("A city fetch that never calls back is bounded by the injected timeout and leaves the item pending")
    func testCityFetchTimeoutLeavesItemPending() async {
        var deps = dependencies(recorder: Recorder(), destinationCities: ["7": 20],
                                products: ["500": .success(.init(cityId: 99, durationMinutes: nil))])
        deps.fetchCity = { _, _ in }
        deps.cityFetchTimeout = 0.2
        let result = await build(array(reservation()), deps)
        #expect(result?.tripItems?.first?.isCityResolutionPending == true)
        #expect(result?.hasPendingCityResolution == true)
    }
}
