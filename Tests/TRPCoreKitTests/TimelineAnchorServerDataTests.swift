import XCTest
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// Anchors of segments that arrive as timeline response JSON, so that models and cities are filled by the SDK itself.
/// Every segment has its own `dayIds` and plans as the server sends them: a one-day plan is named after the day id, a
/// multi-day one joins its day ids with hyphens. Unless a test fills `TRPCityCache`, the two city ids are absent from it.
final class TimelineAnchorServerDataTests: XCTestCase {

    private struct Sent: Equatable {
        var activityId: String?
        var title: String?
        var start: String
        var end: String
        var lat: Double?
        var lng: Double?
    }

    private let cityA = 990001
    private let cityB = 990002
    private let bookedDay = 55732
    private let reservedDay = 55733
    private let recommendationDay = 55734
    private let multiDays = Array(55726...55731)
    private let thirdDay = 55735
    private let suite = "TimelineAnchorServerDataTests"
    private let repository = F57ParkingRepository()
    private var savedTimeZone: TimeZone!
    private var savedProvider: TripianProvider!

    override func setUp() {
        super.setUp()
        savedTimeZone = NSTimeZone.default
        savedProvider = TRPCoreKit.shared.provider
        NSTimeZone.default = TimeZone(identifier: "Europe/Istanbul")!
        TRPCoreKit.shared.provider = .nexus
        repository.createEditResult = .success(false)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        NSTimeZone.default = savedTimeZone
        TRPCoreKit.shared.provider = savedProvider
        TRPTimelineRefreshState.shared.setIdle()
        super.tearDown()
    }

    private func text(_ value: String?) -> String {
        value.map { "\"\($0)\"" } ?? "null"
    }

    private func segmentJSON(type: String = "booked_activity",
                             activityId: String?,
                             bookingId: String? = nil,
                             title: String? = "Tour",
                             start: String = "2027-01-12 13:00",
                             end: String = "2027-01-12 15:00",
                             dataStart: String?? = nil,
                             dataEnd: String?? = nil,
                             coordinate: String? = "{\"lat\":20.6843,\"lng\":-88.5678}",
                             cityId: Int? = nil,
                             dayIds: [Int]? = nil) -> String {
        var data = [
            "\"activityId\":\(text(activityId))",
            "\"bookingId\":\(text(bookingId))",
            "\"title\":\(text(title))",
            "\"startDatetime\":\(text(dataStart ?? start))",
            "\"endDatetime\":\(text(dataEnd ?? end))",
            "\"duration\":120"
        ]
        if let coordinate { data.append("\"coordinate\":\(coordinate)") }
        var fields = [
            "\"segmentType\":\"\(type)\"",
            "\"title\":\"Segment title\"",
            "\"available\":false",
            "\"startDate\":\"\(start)\"",
            "\"endDate\":\"\(end)\"",
            "\"adults\":4",
            "\"additionalData\":{\(data.joined(separator: ","))}"
        ]
        if let cityId { fields.append("\"cityId\":\(cityId)") }
        if let dayIds { fields.append("\"dayIds\":\(dayIds)") }
        return "{\(fields.joined(separator: ","))}"
    }

    private func cityJSON(_ id: Int) -> String {
        "{\"id\":\(id),\"name\":\"City\(id)\",\"coordinate\":{\"lat\":21.1619,\"lng\":-86.8515}}"
    }

    private func itineraryJSON(dayIds: [Int], start: String, end: String, cityId: Int? = nil) -> String {
        "{\"segmentType\":\"itinerary\",\"title\":\"Recommendations\",\"available\":true,\"startDate\":\"\(start)\","
            + "\"endDate\":\"\(end)\",\"adults\":4,\"dayIds\":\(dayIds)"
            + (cityId.map { ",\"cityId\":\($0)}" } ?? "}")
    }

    private func planJSON(_ dayIds: [Int], city: Int?) -> String {
        "{\"id\":\"\(dayIds.map(String.init).joined(separator: "-"))\",\"startDate\":\"2027-01-12 09:00\","
            + "\"endDate\":\"2027-01-12 22:00\",\"generatedStatus\":1,\"steps\":[],\"city\":\(city.map(cityJSON) ?? "null")}"
    }

    private func serverTimeline(_ segments: [String], plans: [String], tripCity: Int? = nil) throws -> TRPTimeline {
        let tripCity = tripCity ?? cityA
        let dateRange = "{\"segmentType\":\"itinerary\",\"title\":\"TimelineDate\",\"available\":false,"
            + "\"startDate\":\"2027-01-11 00:00\",\"endDate\":\"2027-01-15 23:59\"}"
        let json = """
        {"id":1,"tripHash":"\(F57.tripHash)","city":\(cityJSON(tripCity)),
         "tripProfile":{"cityId":\(tripCity),"hash":"profile","adults":4,"answerIds":[],"considerWeather":false,
                        "segments":[\(([dateRange] + segments).joined(separator: ","))]},
         "plans":[\(plans.joined(separator: ","))]}
        """
        let model = try JSONDecoder().decode(TRPTimelineModel.self, from: Data(json.utf8))
        return try XCTUnwrap(TimelineMapper().map(model))
    }

    private func mappedSegment(_ json: String) throws -> TRPTimelineSegment {
        let model = try JSONDecoder().decode(TRPTimelineSegmentModel.self, from: Data(json.utf8))
        return TimelineSegmentMapper().map(model)
    }

    private func collect(_ segments: [TRPTimelineSegment]) -> [Sent] {
        TRPTimelineAnchorCollector.anchors(in: segments, targetDay: "2027-01-12", targetCityId: cityA).map {
            Sent(activityId: $0.activityId, title: $0.title, start: $0.startDatetime, end: $0.endDatetime,
                 lat: $0.coordinate?.lat, lng: $0.coordinate?.lon)
        }
    }

    private func viewModel() -> TRPTimelineItineraryViewModel {
        let model = TRPTimelineItineraryViewModel(timeline: nil)
        model.currentDate = F57.fixedNow
        model.timelineRepository = repository
        model.removedActivityExclusionDefaults = UserDefaults(suiteName: suite)!
        return model
    }

    /// Fills `TRPCityCache` with both cities from its own disk store, so that nothing is fetched; the stored copy the
    /// test found is put back afterwards.
    private func cacheBothCities() throws {
        let previous = TRPCityStorage.shared.load()
        addTeardownBlock {
            TRPCityCache.shared.clearCache()
            _ = TRPCityCache.shared.getAllCities()
            if let previous { TRPCityStorage.shared.save(previous.cities, at: previous.fetchedAt) }
        }
        TRPCityCache.shared.clearCache()
        _ = TRPCityCache.shared.getAllCities()
        TRPCityStorage.shared.save([cityA, cityB].map {
            TRPCity(id: $0, name: "City\($0)", coordinate: TRPLocation(lat: 21.1619, lon: -86.8515))
        }, at: Date())
        _ = try XCTUnwrap(TRPCityStorage.shared.load())
        let filled = expectation(description: "city cache filled")
        TRPCityCache.shared.fetchCitiesIfNeeded { _ in filled.fulfill() }
        wait(for: [filled], timeout: 5)
    }

    /// The view model after the first load of `timeline`, with the segment cities filled by that load.
    private func loaded(_ timeline: TRPTimeline, mergeProfile: TRPTimelineProfile? = nil,
                        citiesCached: Bool = false) -> TRPTimelineItineraryViewModel {
        for cityId in [cityA, cityB] {
            XCTAssertEqual(TRPCityCache.shared.getCity(byId: cityId) != nil, citiesCached, "cached city \(cityId)")
        }
        let model = viewModel()
        model.applyInitialTimeline(timeline, mergeProfile: mergeProfile)
        F57.spin { model.hasLoadedData }
        XCTAssertTrue(model.hasLoadedData)
        return model
    }

    private func requestAnchors(_ model: TRPTimelineItineraryViewModel, cityId: Int,
                                file: StaticString = #filePath, line: UInt = #line) throws -> [[String: Any]] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = NSTimeZone.default
        let city = TRPCity(id: cityId, name: "City\(cityId)", coordinate: TRPLocation(lat: 21.1619, lon: -86.8515))
        var data = AddPlanData()
        data.selectedCity = city
        data.startTime = calendar.date(from: DateComponents(year: 2027, month: 1, day: 12, hour: 9))
        data.endTime = calendar.date(from: DateComponents(year: 2027, month: 1, day: 12, hour: 22))
        data.startingPointLocation = city.coordinate
        data.travelers = 4
        let before = repository.createdProfiles.count

        model.createSmartRecommendationSegment(from: data)
        F57.spin { repository.createdProfiles.count > before }

        XCTAssertEqual(repository.createdProfiles.count, before + 1, file: file, line: line)
        let profile = try XCTUnwrap(repository.createdProfiles.last, file: file, line: line)
        let settings = try XCTUnwrap(TimelineProfileMapper().makeTimelineSegmentSettings(editTimelineProfile: profile,
                                                                                        tripHash: F57.tripHash),
                                     file: file, line: line)
        let params = try XCTUnwrap(settings.getParameters(), file: file, line: line)
        let serialized = try JSONSerialization.data(withJSONObject: params)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: serialized) as? [String: Any], file: file, line: line)
        XCTAssertEqual(body["cityId"] as? Int, cityId, file: file, line: line)
        return body["anchors"] as? [[String: Any]] ?? []
    }

    private func activityIds(_ anchors: [[String: Any]]) -> [String] {
        anchors.compactMap { $0["activityId"] as? String }
    }

    private func profileCityIds(_ model: TRPTimelineItineraryViewModel) -> [Int?] {
        (model.timeline?.tripProfile?.segments ?? []).filter { $0.additionalData != nil }.map { $0.city?.id }
    }

    func testAServerBookedActivityWithTimesWithoutSecondsBecomesAnAnchor() throws {
        let segment = try mappedSegment(segmentJSON(activityId: "4695", bookingId: "LOC-1", title: "Chichen Itza"))

        XCTAssertEqual(collect([segment]), [Sent(activityId: "4695", title: "Chichen Itza", start: "2027-01-12 13:00",
                                                 end: "2027-01-12 15:00", lat: 20.6843, lng: -88.5678)])
    }

    func testAServerReservedActivityWithSecondsAndASuffixedIdIsReducedToMinutes() throws {
        let segment = try mappedSegment(segmentJSON(type: "reserved_activity", activityId: "9148¬TKT", title: "Xcaret",
                                                    start: "2027-01-12 13:00:00", end: "2027-01-12 17:30:45",
                                                    coordinate: "{\"lat\":20.5795,\"lng\":-87.1197}"))

        XCTAssertEqual(collect([segment]), [Sent(activityId: "9148¬TKT", title: "Xcaret", start: "2027-01-12 13:00",
                                                 end: "2027-01-12 17:30", lat: 20.5795, lng: -87.1197)])
    }

    func testAServerSegmentWithNullActivityFieldsFallsBackToTheSegment() throws {
        let segment = try mappedSegment(segmentJSON(activityId: nil, title: nil,
                                                    start: "2027-01-12 10:00:00", end: "2027-01-12 11:00:00",
                                                    dataStart: .some(nil), dataEnd: .some(nil)))

        XCTAssertEqual(collect([segment]), [Sent(activityId: nil, title: "Segment title", start: "2027-01-12 10:00",
                                                 end: "2027-01-12 11:00", lat: 20.6843, lng: -88.5678)])
    }

    func testAServerSegmentWithoutAUsableCoordinateIsAnAnchorWithoutOne() throws {
        for coordinate in [String?.some("null"), nil, "{\"lat\":0,\"lng\":0}"] {
            let segment = try mappedSegment(segmentJSON(activityId: "4695", coordinate: coordinate))

            XCTAssertEqual(segment.additionalData?.coordinate.lat, 0, coordinate ?? "absent")
            XCTAssertEqual(segment.additionalData?.coordinate.lon, 0, coordinate ?? "absent")
            XCTAssertEqual(collect([segment]), [Sent(activityId: "4695", title: "Tour", start: "2027-01-12 13:00",
                                                     end: "2027-01-12 15:00", lat: nil, lng: nil)],
                           coordinate ?? "absent")
        }
    }

    func testTheRequestBodyOfAServerSegmentWithANullCoordinateHasNoCoordinateKey() throws {
        for type in ["booked_activity", "reserved_activity"] {
            let model = viewModel()
            model.timeline = try serverTimeline([
                segmentJSON(type: type, activityId: "4695", start: "2027-01-12 09:00", end: "2027-01-12 10:00",
                            coordinate: "null", dayIds: [bookedDay]),
                segmentJSON(type: type, activityId: "8463", start: "2027-01-12 15:00", end: "2027-01-12 16:00",
                            dayIds: [reservedDay])
            ], plans: [planJSON([bookedDay], city: cityA), planJSON([reservedDay], city: cityA)])

            let anchors = try requestAnchors(model, cityId: cityA)

            XCTAssertEqual(anchors.map { Set($0.keys) },
                           [["activityId", "title", "startDatetime", "endDatetime"],
                            ["activityId", "title", "startDatetime", "endDatetime", "coordinate"]], type)
            XCTAssertEqual(activityIds(anchors), ["4695", "8463"], type)
            XCTAssertEqual(anchors.last?["coordinate"] as? [String: Double], ["lat": 20.6843, "lng": -88.5678], type)
        }
    }

    private func booking(_ activityId: String, type: String = "booked_activity", hour: Int, dayIds: [Int]?,
                         cityId: Int? = nil) -> String {
        segmentJSON(type: type, activityId: activityId, bookingId: "LOC-\(activityId)",
                    start: String(format: "2027-01-12 %02d:00", hour),
                    end: String(format: "2027-01-12 %02d:00", hour + 1), cityId: cityId, dayIds: dayIds)
    }

    private func assertSent(_ model: TRPTimelineItineraryViewModel, inA: [String], inB: [String], _ message: String = "",
                            file: StaticString = #filePath, line: UInt = #line) throws {
        for (cityId, expected) in [(cityA, inA), (cityB, inB)] {
            let sent = try requestAnchors(model, cityId: cityId, file: file, line: line)
            XCTAssertEqual(activityIds(sent), expected, "city \(cityId) \(message)", file: file, line: line)
        }
    }

    func testEachBookingTakesTheCityOfItsOwnPlanWhileTheMultiDayItineraryCoversTheDayInTheOtherCity() throws {
        for bookedCity in [cityA, cityB] {
            let otherCity = bookedCity == cityA ? cityB : cityA
            let timeline = try serverTimeline([
                itineraryJSON(dayIds: multiDays, start: "2027-01-10 09:00", end: "2027-01-15 21:00"),
                itineraryJSON(dayIds: [recommendationDay], start: "2027-01-12 09:00", end: "2027-01-12 22:00"),
                booking("BOOKED", hour: 9, dayIds: [bookedDay]),
                booking("RESERVED", type: "reserved_activity", hour: 11, dayIds: [reservedDay])
            ], plans: [planJSON(multiDays, city: otherCity), planJSON([recommendationDay], city: otherCity),
                       planJSON([bookedDay], city: bookedCity), planJSON([reservedDay], city: otherCity)])
            XCTAssertTrue((timeline.tripProfile?.segments ?? []).allSatisfy { $0.city == nil && $0.cityId == nil })

            let model = loaded(timeline)

            XCTAssertEqual(profileCityIds(model), [bookedCity, otherCity])
            try assertSent(model, inA: [bookedCity == cityA ? "BOOKED" : "RESERVED"],
                           inB: [bookedCity == cityB ? "BOOKED" : "RESERVED"])
        }
    }

    func testTheHyphenatedPlanIsNotMatchedSoItsSegmentTakesTheCityOfItsCityIdOrNone() throws {
        for (cityId, planCity) in [(Int?.some(cityA), cityB), (cityB, cityA), (nil, cityA), (nil, cityB)] {
            let model = loaded(try serverTimeline([
                itineraryJSON(dayIds: multiDays, start: "2027-01-10 09:00", end: "2027-01-15 21:00", cityId: cityId),
                booking("OTHER", hour: 9, dayIds: [bookedDay])
            ], plans: [planJSON(multiDays, city: planCity), planJSON([bookedDay], city: cityId ?? planCity)]))

            let segment = try XCTUnwrap(model.timeline?.tripProfile?.segments.first { $0.title == "Recommendations" })

            XCTAssertEqual(segment.dayIds, multiDays)
            XCTAssertEqual(segment.city?.id, cityId, "cityId \(String(describing: cityId)), plan city \(planCity)")
        }
    }

    func testABookingWhosePlanHasNoCityFallsBackToItsCityId() throws {
        let model = loaded(try serverTimeline([
            itineraryJSON(dayIds: multiDays, start: "2027-01-10 09:00", end: "2027-01-15 21:00"),
            booking("IN-A", hour: 9, dayIds: [bookedDay]),
            booking("FALLBACK", type: "reserved_activity", hour: 11, dayIds: [reservedDay], cityId: cityB)
        ], plans: [planJSON(multiDays, city: cityB), planJSON([bookedDay], city: cityA),
                   planJSON([reservedDay], city: nil)]))

        XCTAssertEqual(profileCityIds(model), [cityA, cityB])
        try assertSent(model, inA: ["IN-A"], inB: ["FALLBACK"])
    }

    func testABookingWhosePlanHasNoCityAndNoCityIdIsSentForEitherCity() throws {
        let model = loaded(try serverTimeline([
            booking("IN-A", hour: 9, dayIds: [bookedDay]),
            booking("IN-B", type: "reserved_activity", hour: 11, dayIds: [reservedDay]),
            booking("UNKNOWN", hour: 13, dayIds: [thirdDay])
        ], plans: [planJSON([bookedDay], city: cityA), planJSON([reservedDay], city: cityB),
                   planJSON([thirdDay], city: nil)]))

        XCTAssertEqual(profileCityIds(model), [cityA, cityB, nil])
        try assertSent(model, inA: ["IN-A", "UNKNOWN"], inB: ["IN-B", "UNKNOWN"])
    }

    func testCurrentBehaviourThePlanCityWinsOverADifferentCityIdOfTheBooking() throws {
        for planCity in [cityA, cityB] {
            let cityIdCity = planCity == cityA ? cityB : cityA
            let model = loaded(try serverTimeline(
                [booking("BOOKED", hour: 9, dayIds: [bookedDay], cityId: cityIdCity)],
                plans: [planJSON([bookedDay], city: planCity)]))

            XCTAssertEqual(profileCityIds(model), [planCity])
            try assertSent(model, inA: planCity == cityA ? ["BOOKED"] : [], inB: planCity == cityB ? ["BOOKED"] : [],
                           "plan city \(planCity)")
        }
    }

    func testABookingWithNoCityIdAndNoMatchingPlanIsSentForEitherCity() throws {
        for dayIds in [[Int]?.none, [], [999]] {
            let model = loaded(try serverTimeline([
                booking("IN-A", hour: 9, dayIds: [bookedDay]),
                booking("IN-B", type: "reserved_activity", hour: 11, dayIds: [reservedDay]),
                booking("UNKNOWN", hour: 13, dayIds: dayIds)
            ], plans: [planJSON([bookedDay], city: cityA), planJSON([reservedDay], city: cityB)]))

            XCTAssertEqual(profileCityIds(model), [cityA, cityB, nil])
            try assertSent(model, inA: ["IN-A", "UNKNOWN"], inB: ["IN-B", "UNKNOWN"], String(describing: dayIds))
        }
    }

    /// A booking of the predev trip in city 141, loaded as the server returned it.
    private func predevTrip(cityId: Int?, plans: [String], coordinate: String? = "{\"lat\":20.6843,\"lng\":-88.5678}",
                            type: String) throws -> TRPTimelineItineraryViewModel {
        loaded(try serverTimeline(
            [segmentJSON(type: type, activityId: "4695", bookingId: "LOC-1", coordinate: coordinate, cityId: cityId,
                         dayIds: [bookedDay])],
            plans: plans, tripCity: 141))
    }

    private let activityTypes = ["booked_activity", "reserved_activity"]

    func testABookingSentWithItsCityIdBelongsToThatCityAndNotToTheTripCity() throws {
        for type in activityTypes {
            let model = try predevTrip(cityId: 566, plans: [planJSON([bookedDay], city: 566)], type: type)

            XCTAssertEqual(activityIds(try requestAnchors(model, cityId: 141)), [], type)
            XCTAssertEqual(activityIds(try requestAnchors(model, cityId: 566)), ["4695"], type)
        }
    }

    /// Known result: without a `cityId` the server may guess a neighbouring city, which the SDK then trusts.
    func testKnownResultABookingTheServerPlacedInANeighbouringCityIsNotSentForTheTripCity() throws {
        for type in activityTypes {
            let model = try predevTrip(cityId: 603, plans: [planJSON([bookedDay], city: 603)], type: type)

            XCTAssertEqual(activityIds(try requestAnchors(model, cityId: 141)), [], type)
        }
    }

    func testABookingWithCityIdZeroNoCoordinateAndANullPlanCityIsSentWithoutACoordinate() throws {
        for type in activityTypes {
            let model = try predevTrip(cityId: 0, plans: [planJSON([bookedDay], city: nil)], coordinate: nil,
                                       type: type)

            let anchors = try requestAnchors(model, cityId: 141)

            XCTAssertEqual(anchors.map { Set($0.keys) }, [["activityId", "title", "startDatetime", "endDatetime"]], type)
            XCTAssertEqual(activityIds(anchors), ["4695"], type)
        }
    }

    func testWithoutAMatchingPlanTheSegmentCityIdDecidesWhetherTheTripCityGetsTheAnchor() throws {
        let plansCases = [("no plans", [String]()), ("no matching plan", [planJSON([thirdDay], city: 603)])]
        for (name, plans) in plansCases {
            for (cityId, expected) in [(141, ["4695"]), (566, []), (0, ["4695"])] {
                let model = try predevTrip(cityId: cityId, plans: plans, type: "booked_activity")

                XCTAssertEqual(activityIds(try requestAnchors(model, cityId: 141)), expected, "\(name), cityId \(cityId)")
            }
        }
    }

    /// The first load after creating a trip, where the host's own booking segments are merged into the server timeline.
    private func loadedAfterCreation(locators: (String, String),
                                     citiesCached: Bool = false) throws -> TRPTimelineItineraryViewModel {
        let rows = [(id: "IN-A", locator: locators.0, city: cityA, day: bookedDay,
                     start: "2027-01-12 09:00", end: "2027-01-12 10:00"),
                    (id: "IN-B", locator: locators.1, city: cityB, day: thirdDay,
                     start: "2027-01-12 15:00", end: "2027-01-12 16:00")]
        let items = rows.map { row in
            TRPSegmentActivityItem(activityId: row.id, bookingId: row.locator, title: "Tour", imageUrl: nil,
                                   description: nil, startDatetime: row.start, endDatetime: row.end,
                                   coordinate: TRPLocation(lat: 20.6843, lon: -88.5678), cancellation: nil,
                                   adultCount: 4, childCount: 0, duration: 60, cityId: row.city)
        }
        let itinerary = TRPItineraryWithActivities(
            tripName: nil, startDatetime: "2027-01-11 00:00", endDatetime: "2027-01-15 23:59", uniqueId: "",
            tripianHash: nil,
            destinationItems: [TRPSegmentDestinationItem(title: "A", coordinate: "21.1619,-86.8515", cityId: cityA)],
            favouriteItems: nil, tripItems: items)
        let server = try serverTimeline(rows.map { row in
            segmentJSON(activityId: row.id, bookingId: row.locator, start: row.start, end: row.end, cityId: row.city,
                        dayIds: [row.day])
        }, plans: rows.map { planJSON([$0.day], city: $0.city) })
        return loaded(server, mergeProfile: itinerary.createTimelineProfileFromBookings(), citiesCached: citiesCached)
    }

    func testAfterCreationBookingsWithTheirOwnLocatorsStayInTheirOwnCities() throws {
        let model = try loadedAfterCreation(locators: ("LOC-1", "LOC-2"))

        XCTAssertEqual(activityIds(try requestAnchors(model, cityId: cityA)), ["IN-A"])
        XCTAssertEqual(activityIds(try requestAnchors(model, cityId: cityB)), ["IN-B"])
    }

    func testAfterCreationActivitiesOfOneLocatorInTwoCitiesStayInTheirOwnCities() throws {
        let model = try loadedAfterCreation(locators: ("LOC-1", "LOC-1"))

        XCTAssertEqual(activityIds(try requestAnchors(model, cityId: cityA)), ["IN-A"])
        XCTAssertEqual(activityIds(try requestAnchors(model, cityId: cityB)), ["IN-B"])
    }

    func testAfterCreationActivitiesOfOneLocatorStayInTheirOwnCitiesWhenBothCitiesAreCached() throws {
        try cacheBothCities()
        let model = try loadedAfterCreation(locators: ("LOC-1", "LOC-1"), citiesCached: true)

        XCTAssertEqual(activityIds(try requestAnchors(model, cityId: cityA)), ["IN-A"])
        XCTAssertEqual(activityIds(try requestAnchors(model, cityId: cityB)), ["IN-B"])
    }
}
