//
//  NexusItineraryBuilder.swift
//  TRPCoreKit
//
//  Parses the Nexus `reservations` JSON into a TRPItineraryWithActivities so the
//  SDK can create a timeline via the standard create path. Mirrors Android's
//  ACSplashVM.buildItinerary:
//   - the trip range comes from each reservation's service Date; the detailURL's
//     startDate/endDate are the host site's search window (they move with today)
//     and only fill in when Date is missing; productId/destinationId come from the
//     reservation JSON first, then from the detailURL query (productID/destinationID);
//   - each productId is looked up once in tour-api (provider nexus); the product's
//     cityId wins when it is > 0 and resolves, otherwise destinationId (zone) → cityId via
//     JuniperZoneCityLookup (status-aware), asked once per zone and only for items
//     the product city does not place; the product's duration (minutes)
//     sets the activity end, clipped to 23:59 of the start day;
//   - one destination per unique city + one booked activity per reservation;
//   - the trip range starts at the EARLIEST start across reservations and ends at
//     the LATEST end/service date across reservations PLUS 5 days, so ancillary
//     services can be planned after the last booked reservation.
//
//  A booked activity carries its product's coordinate when `bookedItemLocation(from:)` accepts it; without
//  one it is marked `isNoLocation` and sent without a coordinate, and the backend places it in its
//  city. A product or zone city missing from the cache is fetched
//  once; a product city the endpoint rejects (4xx, unparsable response) is ignored and the item is
//  placed by its zone. When any lookup the item's placement depends on (product, zone, city fetch)
//  fails transiently, the item is kept with `isCityResolutionPending` (no segment, no re-time, no
//  city-based removal on this open); a definite answer without a city (no zone match, zone city
//  rejected) drops the item. Every remote request completes once; later callbacks are ignored.
//  `buildOutcome` tells "nothing to build" apart from "only city-pending items, nothing placed".
//  Completion runs on the main queue; `build` yields nil when no destination was found.
//

import Foundation
import TRPRestKit
import TRPFoundationKit

enum NexusItineraryBuilder {

    /// The parts of a tour-api product the builder uses; `durationMinutes` and `coordinate` are nil when the
    /// product has none. `coordinate` is the raw product value, see `bookedItemLocation(from:)`.
    struct ProductFacts {
        let cityId: Int
        let durationMinutes: Int?
        var coordinate: TRPLocation? = nil
    }

    /// How a failed remote lookup (product or city) is classified. `transient`: no connection, timeout,
    /// HTTP 5xx, 408, 429, or an error that cannot be told apart. `unavailable`: any other HTTP 4xx, or an
    /// unparsable or unmappable response.
    enum RemoteLookupFailure: Equatable {
        case transient
        case unavailable

        static func classify(_ error: Error) -> RemoteLookupFailure {
            if let restError = error as? TRPErrors {
                switch restError {
                case .wrongData, .emptyData, .emptyDataOrParserError, .jsonParserError:
                    return .unavailable
                default:
                    return classify(httpStatus: restError.errorCode)
                }
            }
            if let generalError = error as? GeneralError {
                if case .customMessage(let message) = generalError,
                   message == TRPTourRemoteApi.productMappingFailureMessage {
                    return .unavailable
                }
                return .transient
            }
            let nsError = error as NSError
            if nsError.domain == TRPErrors.errorDomain {
                return classify(httpStatus: nsError.code)
            }
            return .transient
        }

        static func classify(httpStatus: Int) -> RemoteLookupFailure {
            switch httpStatus {
            case 408, 429, 500...599: return .transient
            case 400...499: return .unavailable
            default: return .transient
            }
        }
    }

    /// Outcome of mapping a reservation's zone (destination id) to a Tripian city id. `noMatch` is a definitive
    /// answer without a city (id 0, or an `unavailable` failure); `transient` leaves the zone unknown this open.
    enum ZoneLookup: Equatable {
        case resolved(Int)
        case noMatch
        case transient

        init(_ result: Result<Int, Error>) {
            switch result {
            case .success(let cityId):
                self = cityId > 0 ? .resolved(cityId) : .noMatch
            case .failure(let error):
                self = RemoteLookupFailure.classify(error) == .transient ? .transient : .noMatch
            }
        }

        var cityId: Int? {
            if case .resolved(let cityId) = self { return cityId }
            return nil
        }
    }

    /// Cities fetched for ids the cache did not hold. `unavailableCityIds` are ids whose fetch failed with a
    /// `RemoteLookupFailure.unavailable` error; other requested ids (transient failure, or no answer before the
    /// timeout) stay unresolved.
    struct CityFetchResults {
        var cities: [Int: TRPCity] = [:]
        var unavailableCityIds: Set<Int> = []

        func merging(_ other: CityFetchResults) -> CityFetchResults {
            CityFetchResults(cities: cities.merging(other.cities) { current, _ in current },
                             unavailableCityIds: unavailableCityIds.union(other.unavailableCityIds))
        }
    }

    /// Lookups the builder performs, injectable for tests; `live` calls tour-api, the common API, the city
    /// cache and the city endpoint. Every request's completion is taken once (`SingleCompletion`); failures
    /// are classified by `RemoteLookupFailure`. `cityFetchTimeout` bounds each zone lookup and city fetch so a
    /// lost callback never blocks the open; an expired request counts as transient.
    struct Dependencies {
        let warmCityCache: (@escaping () -> Void) -> Void
        let cityIdForDestination: (String, @escaping (Result<Int, Error>) -> Void) -> Void
        let lookupProduct: (String, @escaping (Result<ProductFacts, Error>) -> Void) -> Void
        let city: (Int) -> TRPCity?
        var fetchCity: (Int, @escaping (Result<TRPCity, Error>) -> Void) -> Void = { _, completion in
            completion(.failure(TRPErrors.undefined))
        }
        var cityFetchTimeout: TimeInterval = 15

        static var live: Dependencies {
            Dependencies(
                warmCityCache: { done in TRPCityCache.shared.fetchCitiesIfNeeded { _ in done() } },
                cityIdForDestination: { destinationId, completion in
                    JuniperZoneCityLookup().cityId(forZone: destinationId, completion: completion)
                },
                lookupProduct: { productId, completion in
                    TRPTourUseCases().executeLookupTourProduct(providerId: TripianProvider.nexus.id,
                                                               productId: productId) { result in
                        completion(result.map(ProductFacts.init(product:)))
                    }
                },
                city: { TRPCityCache.shared.getCity(byId: $0) },
                fetchCity: { cityId, completion in
                    TRPCityRemoteApi().fetchCity(cityId: cityId, completion: completion)
                }
            )
        }
    }

    private struct Parsed {
        let destinationId: String?
        let startDate: String?
        let endDate: String?
        let productId: String?
        let reservation: NexusReservationDTO
    }

    /// What a build produced. `pendingOnly` means every kept item waits for its city on this open, so no
    /// itinerary could be built; `empty` means there was nothing to build.
    enum Outcome {
        case itinerary(TRPItineraryWithActivities)
        case pendingOnly(pendingCount: Int)
        case empty

        var itinerary: TRPItineraryWithActivities? {
            if case .itinerary(let itinerary) = self { return itinerary }
            return nil
        }

        fileprivate var logDescription: String {
            switch self {
            case .itinerary(let itinerary): return "itinerary pendingCity=\(itinerary.hasPendingCityResolution)"
            case .pendingOnly(let pendingCount): return "no itinerary, pendingOnly=\(pendingCount)"
            case .empty: return "no itinerary"
            }
        }
    }

    static func build(reservationsJson: String?,
                      dependencies: Dependencies = .live,
                      completion: @escaping (TRPItineraryWithActivities?) -> Void) {
        buildOutcome(reservationsJson: reservationsJson, dependencies: dependencies) { completion($0.itinerary) }
    }

    static func buildOutcome(reservationsJson: String?,
                             dependencies: Dependencies = .live,
                             completion: @escaping (Outcome) -> Void) {
        guard let json = reservationsJson, let data = json.data(using: .utf8) else {
            print("[NexusSDK] builder: no reservations json")
            DispatchQueue.main.async { completion(.empty) }
            return
        }
        let reservations: [NexusReservationDTO]
        do {
            reservations = try JSONDecoder().decode([NexusReservationDTO].self, from: data)
        } catch {
            print("[NexusSDK] builder: decode FAILED \(error)")
            DispatchQueue.main.async { completion(.empty) }
            return
        }
        print("[NexusSDK] builder: decoded \(reservations.count) reservations")
        if reservations.isEmpty {
            DispatchQueue.main.async { completion(.empty) }
            return
        }

        let parsed: [Parsed] = reservations.map { r in
            let comps = URLComponents(string: r.detailURL ?? r.detailUrlRelative ?? "")
            let items = comps?.queryItems ?? []
            func q(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
            return Parsed(
                destinationId: r.zoneId ?? q("destinationID") ?? q("destinationId"),
                startDate: q("startDate"),
                endDate: q("endDate"),
                productId: r.catalogueProductId ?? q("productID") ?? q("productId"),
                reservation: r
            )
        }

        dependencies.warmCityCache {
            let uniqueProducts = Set(parsed.compactMap { $0.productId }.filter { !$0.isEmpty })
            print("[NexusSDK] builder: productIds=\(uniqueProducts.count)")
            lookupProducts(uniqueProducts, using: dependencies) { productById, failedProductIds in
                let productCityIds = Set(productById.values.map(\.cityId).filter { $0 > 0 && dependencies.city($0) == nil })
                fetchCities(productCityIds, using: dependencies) { productCities in
                    let zoneIds = Set(parsed.filter { p in
                        guard let product = p.productId.flatMap({ productById[$0] }), product.cityId > 0,
                              !productCities.unavailableCityIds.contains(product.cityId) else { return true }
                        return dependencies.city(product.cityId) == nil && productCities.cities[product.cityId] == nil
                    }.compactMap { $0.destinationId }.filter { !$0.isEmpty })
                    lookupZones(zoneIds, using: dependencies) { zoneById in
                        let zoneCityIds = Set(zoneById.values.compactMap(\.cityId)
                            .filter { dependencies.city($0) == nil && !productCityIds.contains($0) })
                        fetchCities(zoneCityIds, using: dependencies) { zoneCities in
                            let fetched = productCities.merging(zoneCities)
                            let outcome = assemble(parsed: parsed,
                                                   zoneById: zoneById,
                                                   productById: productById,
                                                   failedProductIds: failedProductIds,
                                                   unavailableCityIds: fetched.unavailableCityIds,
                                                   city: { dependencies.city($0) ?? fetched.cities[$0] })
                            print("[NexusSDK] builder: assembled \(outcome.logDescription)")
                            completion(outcome)
                        }
                    }
                }
            }
        }
    }

    /// Looks every product up once. Completes on the main queue with the products found and the ids whose
    /// lookup failed transiently; an `unavailable` failure leaves the id in neither.
    private static func lookupProducts(_ productIds: Set<String>,
                                       using dependencies: Dependencies,
                                       completion: @escaping ([String: ProductFacts], Set<String>) -> Void) {
        collect(productIds, request: dependencies.lookupProduct) { results in
            var productById: [String: ProductFacts] = [:]
            var failedProductIds = Set<String>()
            for (productId, result) in results {
                switch result {
                case .success(let product):
                    productById[productId] = product
                    print("[NexusSDK] builder: product \(productId) -> cityId \(product.cityId) duration \(product.durationMinutes.map(String.init) ?? "nil")")
                case .failure(let error):
                    let failure = RemoteLookupFailure.classify(error)
                    if failure == .transient { failedProductIds.insert(productId) }
                    print("[NexusSDK] builder: product \(productId) lookup FAILED (\(failure)) \(error)")
                }
            }
            completion(productById, failedProductIds)
        }
    }

    /// Maps every zone to a city id once, waiting at most `dependencies.cityFetchTimeout` per zone.
    private static func lookupZones(_ zoneIds: Set<String>,
                                    using dependencies: Dependencies,
                                    completion: @escaping ([String: ZoneLookup]) -> Void) {
        collect(zoneIds,
                expiry: (dependencies.cityFetchTimeout, .failure(URLError(.timedOut))),
                request: dependencies.cityIdForDestination) { results in
            let zoneById = results.mapValues(ZoneLookup.init)
            for (zoneId, zone) in zoneById {
                print("[NexusSDK] builder: zone \(zoneId) -> \(zone)")
            }
            completion(zoneById)
        }
    }

    /// Fetches `cityIds` through `dependencies.fetchCity`, waiting at most `dependencies.cityFetchTimeout`.
    /// Completes on the main queue; a missing answer counts as a transient failure.
    private static func fetchCities(_ cityIds: Set<Int>,
                                    using dependencies: Dependencies,
                                    completion: @escaping (CityFetchResults) -> Void) {
        collect(cityIds,
                expiry: (dependencies.cityFetchTimeout, .failure(URLError(.timedOut))),
                request: dependencies.fetchCity) { results in
            var fetched = CityFetchResults()
            for (cityId, result) in results {
                switch result {
                case .success(let city):
                    fetched.cities[cityId] = city
                    print("[NexusSDK] builder: city \(cityId) fetch ok")
                case .failure(let error):
                    let failure = RemoteLookupFailure.classify(error)
                    if failure == .unavailable { fetched.unavailableCityIds.insert(cityId) }
                    print("[NexusSDK] builder: city \(cityId) fetch FAILED (\(failure)) \(error)")
                }
            }
            completion(fetched)
        }
    }

    /// Sends `request` once per key and completes on the main queue with each key's first answer; later
    /// answers are dropped through `SingleCompletion`. With `expiry`, a key still unanswered after its interval
    /// gets its value instead.
    private static func collect<Key: Hashable, Value>(_ keys: Set<Key>,
                                                      expiry: (after: TimeInterval, value: Value)? = nil,
                                                      request: (Key, @escaping (Value) -> Void) -> Void,
                                                      completion: @escaping ([Key: Value]) -> Void) {
        let resultsQueue = DispatchQueue(label: "com.tripian.nexus.itineraryBuilder.results")
        var results: [Key: Value] = [:]
        let group = DispatchGroup()
        for key in keys {
            group.enter()
            let finish = SingleCompletion<Value> { value in
                resultsQueue.async {
                    results[key] = value
                    group.leave()
                }
            }
            request(key) { finish($0) }
            if let expiry = expiry {
                finish.expire(after: expiry.after, with: expiry.value)
            }
        }
        group.notify(queue: .main) {
            completion(resultsQueue.sync { results })
        }
    }

    /// Start/end/duration of a reservation. A reservation whose meeting time the host has not
    /// assigned yet (MeetingTimeAssigned == false) becomes a pending all-day slot (00:00–23:59,
    /// duration -1). Otherwise a product duration (minutes) > 0 sets end = min(start + duration,
    /// 23:59 of the start day) and duration = the minutes actually covered; without one the end
    /// sits on the start slot.
    private static func activityTiming(for p: Parsed, durationMinutes: Int?) -> (start: String?, end: String?, duration: Double?) {
        let start = reservationDatetime(p.reservation.date)
            ?? p.startDate.map { "\($0.prefix(10)) 09:00" }
        if p.reservation.meetingTimeAssigned == false, let day = start.map({ String($0.prefix(10)) }) {
            return ("\(day) \(TRPDateHelper.placeholderStartTime)",
                    "\(day) \(TRPDateHelper.placeholderEndTime)",
                    TRPDateHelper.placeholderDuration)
        }
        guard let start = start,
              let minutes = durationMinutes, minutes > 0,
              let startTime = TRPDateHelper.extractHourMinute(from: start),
              let startMinute = TRPDateHelper.minuteOfDay(startTime),
              let endTime = TRPDateHelper.addMinutes(toTime: startTime, minutes: minutes),
              let endMinute = TRPDateHelper.minuteOfDay(endTime),
              endMinute > startMinute else {
            return (start, start, nil)
        }
        return (start, "\(start.prefix(10)) \(endTime)", Double(endMinute - startMinute))
    }

    /// Places each reservation in its product city when that city resolves. A product lookup or product city
    /// fetch that failed transiently makes the item city-resolution pending with `cityId` = the product city
    /// (nil after a failed lookup); its zone city is listed only when no resolved item produced a destination.
    /// Any other item (no product city, a product city in `unavailableCityIds`, an unavailable product) is
    /// placed by its zone: a resolved zone city places it, a transient zone lookup or zone city fetch makes it
    /// pending with `cityId` nil, and no zone, no zone match or an unavailable zone city drops it.
    private static func assemble(parsed: [Parsed],
                                 zoneById: [String: ZoneLookup],
                                 productById: [String: ProductFacts],
                                 failedProductIds: Set<String>,
                                 unavailableCityIds: Set<Int>,
                                 city cityById: (Int) -> TRPCity?) -> Outcome {
        var destinations: [Int: TRPSegmentDestinationItem] = [:]
        var orderedCityIds: [Int] = []
        var pendingFallbackCityIds: [Int] = []
        var activities: [TRPSegmentActivityItem] = []
        var startDates: [String] = []
        var endDates: [String] = []

        func addDestination(_ cityId: Int, _ city: TRPCity) {
            guard destinations[cityId] == nil else { return }
            destinations[cityId] = TRPSegmentDestinationItem(
                title: city.name,
                coordinate: "\(city.coordinate.lat),\(city.coordinate.lon)",
                cityId: cityId,
                dates: nil
            )
            orderedCityIds.append(cityId)
        }

        for p in parsed {
            let serviceDate = p.reservation.date.flatMap { $0.count >= 10 ? String($0.prefix(10)) : nil }
            if let s = serviceDate ?? p.startDate ?? p.endDate { startDates.append(s) }
            if let e = serviceDate ?? p.endDate ?? p.startDate { endDates.append(e) }

            let product = p.productId.flatMap { productById[$0] }
            let productCityId = product.flatMap { $0.cityId > 0 && !unavailableCityIds.contains($0.cityId) ? $0.cityId : nil }
            let zone = p.destinationId.flatMap { zoneById[$0] }
            let lookupFailed = p.productId.map(failedProductIds.contains) ?? false
            let timing = activityTiming(for: p, durationMinutes: product?.durationMinutes)
            let location = bookedItemLocation(from: product?.coordinate)

            func addPending(cityId: Int?) {
                var activity = activityItem(for: p, timing: timing, location: location, cityId: cityId)
                activity.isCityResolutionPending = true
                activities.append(activity)
            }

            func addPlaced(cityId: Int, city: TRPCity) {
                addDestination(cityId, city)
                activities.append(activityItem(for: p, timing: timing, location: location, cityId: cityId))
            }

            if let cityId = productCityId, let city = cityById(cityId) {
                addPlaced(cityId: cityId, city: city)
                continue
            }

            if lookupFailed || productCityId != nil {
                if let fallback = zone?.cityId { pendingFallbackCityIds.append(fallback) }
                addPending(cityId: productCityId)
                continue
            }

            switch zone {
            case .resolved(let cityId):
                if let city = cityById(cityId) {
                    addPlaced(cityId: cityId, city: city)
                } else if !unavailableCityIds.contains(cityId) {
                    addPending(cityId: nil)
                }
            case .transient:
                addPending(cityId: nil)
            case .noMatch, nil:
                continue
            }
        }

        if destinations.isEmpty {
            for cityId in pendingFallbackCityIds {
                if let city = cityById(cityId) { addDestination(cityId, city) }
            }
        }

        guard !destinations.isEmpty else {
            let pendingCount = activities.filter(\.isCityResolutionPending).count
            return pendingCount > 0 ? .pendingOnly(pendingCount: pendingCount) : .empty
        }

        let start = startDates.min()
        let latestEnd = endDates.max() ?? start
        let end = addDays(to: latestEnd, days: 5) ?? latestEnd
        return .itinerary(TRPItineraryWithActivities(
            tripName: nil,
            startDatetime: toDatetime(start, "00:00"),
            endDatetime: toDatetime(end, "23:59"),
            uniqueId: "",
            tripianHash: nil,
            destinationItems: orderedCityIds.compactMap { destinations[$0] },
            favouriteItems: nil,
            tripItems: activities
        ))
    }

    /// `coordinate` when it is a real position, else nil: finite, within the latitude/longitude ranges, and
    /// with neither axis exactly 0, because `TourMapper` writes 0 for a missing axis.
    private static func bookedItemLocation(from coordinate: TRPLocation?) -> TRPLocation? {
        guard let coordinate = coordinate,
              !coordinate.isMissingOrZero,
              coordinate.lat != 0, coordinate.lon != 0,
              (-90...90).contains(coordinate.lat),
              (-180...180).contains(coordinate.lon) else { return nil }
        return coordinate
    }

    /// The reservation's adult count, at least 1.
    private static func adultCount(of reservation: NexusReservationDTO) -> Int {
        max(1, reservation.paxAdults ?? 1)
    }

    /// The reservation's children plus babies; a missing or negative field counts as 0.
    private static func childCount(of reservation: NexusReservationDTO) -> Int {
        max(0, reservation.paxChildren ?? 0) + max(0, reservation.paxBabies ?? 0)
    }

    /// The booked activity of a reservation; a nil `location` marks it `isNoLocation` at (0, 0).
    private static func activityItem(for p: Parsed,
                                     timing: (start: String?, end: String?, duration: Double?),
                                     location: TRPLocation?,
                                     cityId: Int?) -> TRPSegmentActivityItem {
        TRPSegmentActivityItem(
            activityId: p.productId,
            bookingId: p.reservation.locator ?? p.reservation.locatorAlias,
            title: p.reservation.title,
            imageUrl: p.reservation.nexusBookingInformation?.coverImageUrl,
            description: p.reservation.nexusBookingInformation?.description,
            startDatetime: timing.start,
            endDatetime: timing.end,
            coordinate: location ?? TRPLocation(lat: 0, lon: 0),
            cancellation: p.reservation.nexusBookingInformation?.cancellationPolicyDescription,
            adultCount: adultCount(of: p.reservation),
            childCount: childCount(of: p.reservation),
            bookingUrl: p.reservation.detailURL,
            duration: timing.duration,
            cityId: cityId,
            isNoLocation: location == nil,
            lineId: p.reservation.juniperLineId
        )
    }

    /// Normalize a "yyyy-MM-dd" date (or nil) into the SDK's "yyyy-MM-dd HH:mm".
    private static func toDatetime(_ date: String?, _ time: String) -> String {
        guard let d = date, !d.isEmpty else {
            return "\(today()) \(time)"
        }
        if d.count >= 16 && d.contains(" ") { return d }
        return "\(d.prefix(10)) \(time)"
    }

    /// Shifts a "yyyy-MM-dd" date string by `days`, preserving the format. Returns the input unchanged when it can't be parsed.
    private static func addDays(to date: String?, days: Int) -> String? {
        guard let d = date, d.count >= 10 else { return date }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let parsed = formatter.date(from: String(d.prefix(10))),
              let shifted = calendar.date(byAdding: .day, value: days, to: parsed) else { return date }
        return formatter.string(from: shifted)
    }

    private static func today() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// Converts a reservation date — "2026-07-02T20:30:00" / "2026-07-02 20:30" /
    /// "2026-07-02" — into the SDK's "yyyy-MM-dd HH:mm". Nil when malformed.
    private static func reservationDatetime(_ raw: String?) -> String? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), s.count >= 10 else { return nil }
        let datePart = String(s.prefix(10))
        let chars = Array(datePart)
        guard chars[4] == "-", chars[7] == "-" else { return nil }
        var timePart = "09:00"
        if s.count >= 16 {
            let sep = Array(s)[10]
            if sep == "T" || sep == " " {
                let startIdx = s.index(s.startIndex, offsetBy: 11)
                let endIdx = s.index(s.startIndex, offsetBy: 16)
                timePart = String(s[startIdx..<endIdx])
            }
        }
        return "\(datePart) \(timePart)"
    }
}

extension NexusItineraryBuilder.ProductFacts {

    init(product: TRPTourProduct) {
        self.init(cityId: product.cityId, durationMinutes: product.duration, coordinate: product.coordinate)
    }
}
