import Foundation
import Testing
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// Zone-based placement, request deduplication, single completion and timeouts of `NexusItineraryBuilder.build`.
@Suite("Nexus Zone Resolution Tests")
struct NexusZoneResolutionTests {

    private typealias Builder = NexusItineraryBuilder
    private typealias Facts = NexusItineraryBuilder.ProductFacts

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var zones: [String] = []
        private var fetches: [Int] = []
        func recordZone(_ id: String) { lock.lock(); zones.append(id); lock.unlock() }
        func recordFetch(_ id: Int) { lock.lock(); fetches.append(id); lock.unlock() }
        var zoneCalls: [String] { lock.lock(); defer { lock.unlock() }; return zones }
        var fetchCalls: [Int] { lock.lock(); defer { lock.unlock() }; return fetches }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    private final class CompletionBox<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: ((Value) -> Void)?
        func store(_ completion: @escaping (Value) -> Void) { lock.lock(); stored = completion; lock.unlock() }
        func fire(_ value: Value) {
            lock.lock(); let completion = stored; lock.unlock()
            completion?(value)
        }
    }

    enum Scenario: CaseIterable {
        case productCityZero, noProduct, productCityUnavailable, productUnavailable
    }

    enum ZoneFailure: CaseIterable {
        case nsError503, restError503, offline
        var error: Error {
            switch self {
            case .nsError503: return NSError(domain: TRPErrors.errorDomain, code: 503)
            case .restError503: return TRPErrors.httpResult(code: 503, des: "", info: [:])
            case .offline: return URLError(.notConnectedToInternet)
            }
        }
    }

    private let transient503: Error = NSError(domain: TRPErrors.errorDomain, code: 503)
    private let notFound404: Error = NSError(domain: TRPErrors.errorDomain, code: 404)

    private func city(_ id: Int) -> TRPCity {
        TRPCity(id: id, name: "City\(id)", coordinate: TRPLocation(lat: 1, lon: 2))
    }

    private func dependencies(recorder: Recorder,
                              products: [String: Result<Facts, Error>] = [:],
                              zones: [String: Result<Int, Error>] = [:],
                              known: Set<Int> = [10, 20],
                              fetchable: Set<Int> = [],
                              fetchFailures: [Int: Error] = [:],
                              timeout: TimeInterval = 15) -> Builder.Dependencies {
        var deps = Builder.Dependencies(
            warmCityCache: { done in done() },
            cityIdForDestination: { zone, completion in
                recorder.recordZone(zone)
                completion(zones[zone] ?? .failure(NSError(domain: TRPErrors.errorDomain, code: 404)))
            },
            lookupProduct: { productId, completion in
                completion(products[productId] ?? .failure(NSError(domain: TRPErrors.errorDomain, code: 404)))
            },
            city: { known.contains($0) ? TRPCity(id: $0, name: "City\($0)", coordinate: TRPLocation(lat: 1, lon: 2)) : nil },
            fetchCity: { cityId, completion in
                recorder.recordFetch(cityId)
                if fetchable.contains(cityId) {
                    completion(.success(TRPCity(id: cityId, name: "City\(cityId)", coordinate: TRPLocation(lat: 1, lon: 2))))
                } else {
                    completion(.failure(fetchFailures[cityId] ?? URLError(.notConnectedToInternet)))
                }
            }
        )
        deps.cityFetchTimeout = timeout
        return deps
    }

    private func build(_ json: String, _ deps: Builder.Dependencies) async -> TRPItineraryWithActivities? {
        await withCheckedContinuation { continuation in
            Builder.build(reservationsJson: json, dependencies: deps) { continuation.resume(returning: $0) }
        }
    }

    private func buildCountingCompletions(_ json: String, _ deps: Builder.Dependencies,
                                          settle: TimeInterval = 0.3) async -> (TRPItineraryWithActivities?, Int) {
        let counter = Counter()
        let result: TRPItineraryWithActivities? = await withCheckedContinuation { continuation in
            Builder.build(reservationsJson: json, dependencies: deps) { itinerary in
                if counter.next() == 1 { continuation.resume(returning: itinerary) }
            }
        }
        try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
        return (result, counter.count)
    }

    private func reservation(productId: Int? = nil, destinationId: Int? = 7, date: String = "2026-07-02T10:00:00") -> String {
        var fields: [String] = ["\"Title\": \"Tour\"", "\"Date\": \"\(date)\""]
        if let productId { fields.append("\"ProductId\": \(productId)") }
        if let destinationId { fields.append("\"DestinationId\": \(destinationId)") }
        return "{\(fields.joined(separator: ","))}"
    }

    private func array(_ items: String...) -> String { "[\(items.joined(separator: ","))]" }

    private var companion: String { reservation(productId: 501, destinationId: 8, date: "2026-07-03T10:00:00") }
    private var companionProducts: [String: Result<Facts, Error>] { ["501": .success(Facts(cityId: 10, durationMinutes: nil))] }

    private func expectOnlyCompanion(_ result: TRPItineraryWithActivities?) {
        #expect(result?.tripItems?.count == 1)
        #expect(result?.tripItems?.first?.activityId == "501")
        #expect(result?.hasPendingCityResolution == false)
        #expect(result?.destinationItems.map { $0.cityId } == [10])
    }

    private func expectPendingWithoutCity(_ result: TRPItineraryWithActivities?) {
        let items = result?.tripItems ?? []
        #expect(items.count == 2)
        #expect(items.first?.isCityResolutionPending == true)
        #expect(items.first?.cityId == nil)
        #expect(items.last?.activityId == "501")
        #expect(items.last?.isCityResolutionPending == false)
        #expect(result?.hasPendingCityResolution == true)
        #expect(result?.destinationItems.map { $0.cityId } == [10])
    }

    private func scenarioInputs(_ scenario: Scenario, zone: Result<Int, Error>, recorder: Recorder)
        -> (json: String, deps: Builder.Dependencies) {
        var products = companionProducts
        var fetchFailures: [Int: Error] = [:]
        var productId: Int? = 500
        switch scenario {
        case .productCityZero: products["500"] = .success(Facts(cityId: 0, durationMinutes: nil))
        case .noProduct: productId = nil
        case .productCityUnavailable:
            products["500"] = .success(Facts(cityId: 99, durationMinutes: nil))
            fetchFailures[99] = NSError(domain: TRPErrors.errorDomain, code: 404)
        case .productUnavailable: products["500"] = .failure(NSError(domain: TRPErrors.errorDomain, code: 404))
        }
        let deps = dependencies(recorder: recorder, products: products, zones: ["7": zone], fetchFailures: fetchFailures)
        return (array(reservation(productId: productId), companion), deps)
    }

    @Test("Transient zone lookup keeps the item pending without a city in every product-city scenario",
          arguments: Scenario.allCases, ZoneFailure.allCases)
    private func testTransientZoneLeavesItemPending(scenario: Scenario, failure: ZoneFailure) async {
        let (json, deps) = scenarioInputs(scenario, zone: .failure(failure.error), recorder: Recorder())
        expectPendingWithoutCity(await build(json, deps))
    }

    @Test("A lone item with a transient zone lookup has no destination, so no itinerary")
    func testLoneTransientZoneItemYieldsNoItinerary() async {
        let deps = dependencies(recorder: Recorder(), zones: ["7": .failure(transient503)])
        #expect(await build(array(reservation()), deps) == nil)
    }

    @Test("Zone resolved to an uncached city that fetches ok places the item")
    func testZoneCityFetchedPlacesItem() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: companionProducts, zones: ["7": .success(30)], fetchable: [30])
        let result = await build(array(reservation(), companion), deps)
        let items = result?.tripItems ?? []
        #expect(items.count == 2)
        #expect(items.first?.cityId == 30)
        #expect(items.first?.isCityResolutionPending == false)
        #expect(result?.destinationItems.map { $0.cityId } == [30, 10])
        #expect(recorder.fetchCalls == [30])
    }

    @Test("Zone resolved to an uncached city whose fetch is transient leaves the item pending without a city")
    func testZoneCityFetchTransientIsPending() async {
        let deps = dependencies(recorder: Recorder(), products: companionProducts, zones: ["7": .success(30)])
        expectPendingWithoutCity(await build(array(reservation(), companion), deps))
    }

    @Test("Zone resolved to an uncached city whose fetch is rejected drops the item")
    func testZoneCityFetchUnavailableDropsItem() async {
        let deps = dependencies(recorder: Recorder(), products: companionProducts, zones: ["7": .success(30)],
                                fetchFailures: [30: notFound404])
        expectOnlyCompanion(await build(array(reservation(), companion), deps))
    }

    @Test("Zone lookup answering 0 drops the item")
    func testZoneZeroDropsItem() async {
        let deps = dependencies(recorder: Recorder(), products: companionProducts, zones: ["7": .success(0)])
        expectOnlyCompanion(await build(array(reservation(), companion), deps))
    }

    @Test("Zone lookup rejected with a client error drops the item")
    func testZoneClientErrorDropsItem() async {
        let deps = dependencies(recorder: Recorder(), products: companionProducts, zones: ["7": .failure(notFound404)])
        expectOnlyCompanion(await build(array(reservation(), companion), deps))
    }

    @Test("Reservation without a zone and without a product city is dropped")
    func testNoZoneDropsItem() async {
        let deps = dependencies(recorder: Recorder(), products: companionProducts)
        expectOnlyCompanion(await build(array(reservation(destinationId: nil), companion), deps))
    }

    @Test("A product city from the cache places the item and no zone is requested")
    func testCachedProductCitySkipsZone() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": .success(Facts(cityId: 10, durationMinutes: nil))],
                                zones: ["7": .success(20)])
        let result = await build(array(reservation(productId: 500)), deps)
        #expect(result?.tripItems?.first?.cityId == 10)
        #expect(recorder.zoneCalls.isEmpty)
    }

    @Test("A product city placed through a fetch asks no zone")
    func testFetchedProductCitySkipsZone() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: ["500": .success(Facts(cityId: 99, durationMinutes: nil))],
                                zones: ["7": .success(20)], fetchable: [99])
        let result = await build(array(reservation(productId: 500)), deps)
        #expect(result?.tripItems?.first?.cityId == 99)
        #expect(recorder.zoneCalls.isEmpty)
        #expect(recorder.fetchCalls == [99])
    }

    @Test("Only reservations the product city did not place ask for their zone")
    func testZoneAskedOnlyForUnplacedReservations() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, products: companionProducts, zones: ["7": .success(20), "8": .success(20)])
        _ = await build(array(reservation(), companion), deps)
        #expect(recorder.zoneCalls == ["7"])
    }

    @Test("The same zone on several reservations is requested once")
    func testSameZoneRequestedOnce() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, zones: ["7": .success(20)])
        let result = await build(array(reservation(), reservation(date: "2026-07-03T10:00:00"),
                                       reservation(date: "2026-07-04T10:00:00")), deps)
        #expect(recorder.zoneCalls == ["7"])
        #expect(result?.tripItems?.count == 3)
    }

    @Test("Two distinct zones are each requested once, and a shared uncached zone city is fetched once")
    func testDistinctZonesAndSharedCityFetchedOnce() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder, zones: ["7": .success(30), "8": .success(30)], fetchable: [30])
        let result = await build(array(reservation(destinationId: 7), reservation(destinationId: 8),
                                       reservation(destinationId: 7)), deps)
        #expect(recorder.zoneCalls.sorted() == ["7", "8"])
        #expect(recorder.fetchCalls == [30])
        #expect(result?.tripItems?.count == 3)
    }

    @Test("A zone city already fetched as a product city is not fetched again")
    func testZoneCityAlreadyAttemptedAsProductCityIsNotRefetched() async {
        let recorder = Recorder()
        let deps = dependencies(recorder: recorder,
                                products: ["500": .success(Facts(cityId: 99, durationMinutes: nil))],
                                zones: ["7": .success(99)], fetchFailures: [99: notFound404])
        _ = await build(array(reservation(productId: 500)), deps)
        #expect(recorder.fetchCalls == [99])
    }

    enum DoubleAnswer: CaseIterable {
        case successThenFailure, failureThenSuccess, concurrent
    }

    private func answer<Value>(_ mode: DoubleAnswer, success: Value, failure: Error,
                               completion: @escaping (Result<Value, Error>) -> Void) {
        switch mode {
        case .successThenFailure:
            completion(.success(success))
            completion(.failure(failure))
        case .failureThenSuccess:
            completion(.failure(failure))
            completion(.success(success))
        case .concurrent:
            DispatchQueue.global().async { completion(.success(success)) }
            DispatchQueue.global().async { completion(.failure(failure)) }
        }
    }

    @Test("A city fetch that answers twice completes the build once", arguments: DoubleAnswer.allCases)
    func testFetchCityDoubleCompletion(mode: DoubleAnswer) async {
        let transient = transient503
        let iterations = mode == .concurrent ? 40 : 1
        for _ in 0..<iterations {
            var deps = dependencies(recorder: Recorder(), products: ["500": .success(Facts(cityId: 99, durationMinutes: nil))],
                                    zones: ["7": .success(20)])
            let found = city(99)
            deps.fetchCity = { _, completion in
                self.answer(mode, success: found, failure: transient, completion: completion)
            }
            let (result, count) = await buildCountingCompletions(array(reservation(productId: 500)), deps,
                                                                 settle: mode == .concurrent ? 0.02 : 0.2)
            #expect(count == 1)
            let item = result?.tripItems?.first
            switch mode {
            case .successThenFailure:
                #expect(item?.cityId == 99)
                #expect(item?.isCityResolutionPending == false)
            case .failureThenSuccess:
                #expect(item?.cityId == 99)
                #expect(item?.isCityResolutionPending == true)
            case .concurrent:
                #expect(item?.cityId == 99)
            }
        }
    }

    @Test("A product lookup that answers twice completes the build once", arguments: DoubleAnswer.allCases)
    func testLookupProductDoubleCompletion(mode: DoubleAnswer) async {
        let transient = transient503
        let iterations = mode == .concurrent ? 40 : 1
        for _ in 0..<iterations {
            var deps = dependencies(recorder: Recorder(), zones: ["7": .success(20)])
            let facts = Facts(cityId: 10, durationMinutes: nil)
            deps = Builder.Dependencies(
                warmCityCache: deps.warmCityCache,
                cityIdForDestination: deps.cityIdForDestination,
                lookupProduct: { _, completion in
                    self.answer(mode, success: facts, failure: transient, completion: completion)
                },
                city: deps.city,
                fetchCity: deps.fetchCity)
            let (result, count) = await buildCountingCompletions(array(reservation(productId: 500)), deps,
                                                                 settle: mode == .concurrent ? 0.02 : 0.2)
            #expect(count == 1)
            let item = result?.tripItems?.first
            switch mode {
            case .successThenFailure:
                #expect(item?.cityId == 10)
                #expect(item?.isCityResolutionPending == false)
            case .failureThenSuccess:
                #expect(item?.cityId == nil)
                #expect(item?.isCityResolutionPending == true)
            case .concurrent:
                #expect(item != nil)
            }
        }
    }

    @Test("A zone lookup that answers twice completes the build once", arguments: DoubleAnswer.allCases)
    func testZoneLookupDoubleCompletion(mode: DoubleAnswer) async {
        let transient = transient503
        let iterations = mode == .concurrent ? 40 : 1
        for _ in 0..<iterations {
            var deps = dependencies(recorder: Recorder(), products: companionProducts)
            deps = Builder.Dependencies(
                warmCityCache: deps.warmCityCache,
                cityIdForDestination: { _, completion in
                    self.answer(mode, success: 20, failure: transient, completion: completion)
                },
                lookupProduct: deps.lookupProduct,
                city: deps.city,
                fetchCity: deps.fetchCity)
            let (result, count) = await buildCountingCompletions(array(reservation(), companion), deps,
                                                                 settle: mode == .concurrent ? 0.02 : 0.2)
            #expect(count == 1)
            let first = result?.tripItems?.first
            switch mode {
            case .successThenFailure:
                #expect(first?.cityId == 20)
                #expect(first?.isCityResolutionPending == false)
            case .failureThenSuccess:
                #expect(first?.cityId == nil)
                #expect(first?.isCityResolutionPending == true)
            case .concurrent:
                #expect(result?.tripItems?.count == 2)
            }
        }
    }

    @Test("A zone lookup that never answers is bounded by the timeout and leaves the item pending")
    func testZoneTimeoutLeavesItemPending() async {
        var deps = dependencies(recorder: Recorder(), products: companionProducts, timeout: 0.2)
        deps = Builder.Dependencies(
            warmCityCache: deps.warmCityCache,
            cityIdForDestination: { _, _ in },
            lookupProduct: deps.lookupProduct,
            city: deps.city,
            fetchCity: deps.fetchCity,
            cityFetchTimeout: 0.2)
        expectPendingWithoutCity(await build(array(reservation(), companion), deps))
    }

    @Test("A zone answer arriving after the timeout is ignored")
    func testLateZoneAnswerIsIgnored() async {
        let box = CompletionBox<Result<Int, Error>>()
        let base = dependencies(recorder: Recorder(), products: companionProducts)
        let deps = Builder.Dependencies(
            warmCityCache: base.warmCityCache,
            cityIdForDestination: { _, completion in box.store(completion) },
            lookupProduct: base.lookupProduct,
            city: base.city,
            fetchCity: base.fetchCity,
            cityFetchTimeout: 0.2)
        let counter = Counter()
        let result: TRPItineraryWithActivities? = await withCheckedContinuation { continuation in
            Builder.build(reservationsJson: array(reservation(), companion), dependencies: deps) {
                if counter.next() == 1 { continuation.resume(returning: $0) }
            }
        }
        expectPendingWithoutCity(result)
        box.fire(.success(20))
        box.fire(.failure(transient503))
        try? await Task.sleep(nanoseconds: 200_000_000)
        #expect(counter.count == 1)
    }

    @Test("A zone city fetch that never answers leaves the item pending without a city")
    func testZoneCityFetchTimeoutLeavesItemPending() async {
        var deps = dependencies(recorder: Recorder(), products: companionProducts, zones: ["7": .success(30)], timeout: 0.2)
        deps.fetchCity = { _, _ in }
        expectPendingWithoutCity(await build(array(reservation(), companion), deps))
    }

    private func stored(activityId: String, cityId: Int, start: String, type: TRPTimelineSegmentType = .bookedActivity) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = type
        segment.cityId = cityId
        segment.city = city(cityId)
        segment.startDate = start
        segment.endDate = start
        segment.additionalData = TRPSegmentActivityItem(
            activityId: activityId, bookingId: nil, title: "Tour", imageUrl: nil, description: nil,
            startDatetime: start, endDatetime: start, coordinate: TRPLocation(lat: 0, lon: 0), cancellation: nil,
            adultCount: 1, childCount: 0, cityId: cityId, isNoLocation: true)
        return segment
    }

    @Test("A booked card kept pending by a transient zone lookup is neither city-removed nor treated as cancelled on the host")
    func testPendingZoneItemSurvivesReconcile() async throws {
        let deps = dependencies(recorder: Recorder(),
                                products: ["500": .success(Facts(cityId: 0, durationMinutes: nil)),
                                           "501": .success(Facts(cityId: 10, durationMinutes: nil))],
                                zones: ["7": .failure(transient503)])
        let result = await build(array(reservation(productId: 500), companion), deps)
        let itinerary = try #require(result)
        #expect(itinerary.tripItems?.first?.isCityResolutionPending == true)
        #expect(itinerary.tripItems?.first?.cityId == nil)

        let viewModel = TRPTimelineItineraryViewModel(tripHash: "hash-1")
        viewModel.itineraryModel = itinerary
        let pendingCard = stored(activityId: "500", cityId: 5, start: "2026-07-02 10:00")
        let companionCard = stored(activityId: "501", cityId: 10, start: "2026-07-03 10:00")
        let cancelledCard = stored(activityId: "999", cityId: 10, start: "2026-07-04 10:00")
        let segments = [pendingCard, companionCard, cancelledCard]

        #expect(viewModel.collectSegmentsForRemovedCities(in: segments, itinerary: itinerary).isEmpty)
        let cancelled = viewModel.collectBookedSegmentsMissingFromHost(in: segments, itinerary: itinerary)
        #expect(cancelled.map { $0.index } == [2])
        #expect(cancelled.allSatisfy { $0.reason == .notInHostReservations })
    }

    @Test("SingleCompletion delivers only the first value")
    func testSingleCompletionFirstWins() {
        var delivered: [Int] = []
        let completion = SingleCompletion<Int> { delivered.append($0) }
        completion(1)
        completion(2)
        #expect(delivered == [1])
    }

    @Test("SingleCompletion called concurrently delivers exactly once")
    func testSingleCompletionConcurrentCalls() async {
        for _ in 0..<50 {
            let counter = Counter()
            let completion = SingleCompletion<Int> { _ in _ = counter.next() }
            await withTaskGroup(of: Void.self) { group in
                for value in 0..<20 { group.addTask { completion(value) } }
            }
            #expect(counter.count == 1)
        }
    }

    @Test("SingleCompletion expiry delivers the fallback when nothing answers")
    func testSingleCompletionExpiryDeliversFallback() async {
        let counter = Counter()
        let values = Recorder()
        let completion = SingleCompletion<Int> { value in
            _ = counter.next()
            values.recordFetch(value)
        }
        completion.expire(after: 0.05, with: -1)
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(values.fetchCalls == [-1])
        completion(5)
        #expect(counter.count == 1)
    }

    @Test("SingleCompletion expiry is ignored after a real answer")
    func testSingleCompletionExpiryIgnoredAfterAnswer() async {
        let values = Recorder()
        let completion = SingleCompletion<Int> { values.recordFetch($0) }
        completion.expire(after: 0.05, with: -1)
        completion(7)
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(values.fetchCalls == [7])
    }

    @Test("ZoneLookup classifies successes by city id")
    func testZoneLookupSuccessClassification() {
        #expect(Builder.ZoneLookup(.success(20)) == .resolved(20))
        #expect(Builder.ZoneLookup(.success(0)) == .noMatch)
        #expect(Builder.ZoneLookup(.success(-1)) == .noMatch)
        #expect(Builder.ZoneLookup.resolved(20).cityId == 20)
        #expect(Builder.ZoneLookup.noMatch.cityId == nil)
        #expect(Builder.ZoneLookup.transient.cityId == nil)
    }

    @Test("ZoneLookup treats transient failures as transient")
    func testZoneLookupTransientFailures() {
        let errors: [Error] = [
            NSError(domain: TRPErrors.errorDomain, code: 503),
            NSError(domain: TRPErrors.errorDomain, code: 408),
            NSError(domain: TRPErrors.errorDomain, code: 429),
            TRPErrors.httpResult(code: 500, des: "", info: [:]),
            URLError(.notConnectedToInternet),
            URLError(.timedOut)
        ]
        for error in errors {
            #expect(Builder.ZoneLookup(.failure(error)) == .transient)
        }
    }

    @Test("ZoneLookup treats definite failures as no match")
    func testZoneLookupDefiniteFailures() {
        let errors: [Error] = [
            NSError(domain: TRPErrors.errorDomain, code: 404),
            NSError(domain: TRPErrors.errorDomain, code: 400),
            TRPErrors.httpResult(code: 403, des: "", info: [:]),
            TRPErrors.emptyDataOrParserError
        ]
        for error in errors {
            #expect(Builder.ZoneLookup(.failure(error)) == .noMatch)
        }
    }
}
