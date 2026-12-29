import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// Builders for segments shaped like the ones hosts and the manual add flow write.
enum AnchorFixtures {

    static let day = "2027-01-12"
    static let cityId = 141

    static func city(_ id: Int = cityId) -> TRPCity {
        TRPCity(id: id, name: "City\(id)", coordinate: TRPLocation(lat: 21.1619, lon: -86.8515))
    }

    static func segment(_ activityId: String? = "4695",
                        bookingId: String? = nil,
                        start: String? = "2027-01-12 13:00",
                        end: String? = "2027-01-12 15:00",
                        segmentStart: String? = nil,
                        segmentEnd: String? = nil,
                        type: TRPTimelineSegmentType = .bookedActivity,
                        title: String? = "Tour",
                        segmentTitle: String? = nil,
                        duration: Double? = 120,
                        coordinate: TRPLocation = TRPLocation(lat: 20.6843, lon: -88.5678),
                        isNoLocation: Bool = false,
                        cityObject: Int? = cityId,
                        segmentCityId: Int? = nil,
                        itemCityId: Int? = nil) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = type
        segment.available = false
        segment.title = segmentTitle
        segment.startDate = segmentStart ?? start
        segment.endDate = segmentEnd ?? end
        segment.city = cityObject.map { city($0) }
        segment.cityId = segmentCityId
        segment.additionalData = TRPSegmentActivityItem(
            activityId: activityId, bookingId: bookingId, title: title, imageUrl: nil, description: nil,
            startDatetime: start, endDatetime: end, coordinate: coordinate, cancellation: nil,
            adultCount: 4, childCount: 0, duration: duration, cityId: itemCityId, isNoLocation: isNoLocation)
        return segment
    }

    /// Checks what the backend rejects: missing or malformed times, a span over two days, an end before
    /// the start, a blank or padded activity id or title, an empty coordinate and more than 50 entries.
    static func assertBackendAccepts(_ anchors: [TRPSegmentAnchor], day: String = day,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let pattern = "\\A[0-9]{4}-[0-9]{2}-[0-9]{2} ([01][0-9]|2[0-3]):[0-5][0-9]\\z"
        XCTAssertLessThanOrEqual(anchors.count, 50, file: file, line: line)
        for anchor in anchors {
            for text in [anchor.startDatetime, anchor.endDatetime] {
                XCTAssertNotNil(text.range(of: pattern, options: .regularExpression), "format: \(text)", file: file, line: line)
                XCTAssertEqual(String(text.prefix(10)), day, file: file, line: line)
            }
            XCTAssertLessThanOrEqual(anchor.startDatetime, anchor.endDatetime, file: file, line: line)
            for text in [anchor.activityId, anchor.title].compactMap({ $0 }) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                XCTAssertFalse(trimmed.isEmpty, "blank: \(String(reflecting: text))", file: file, line: line)
                XCTAssertEqual(text, trimmed, "padded", file: file, line: line)
            }
            if let coordinate = anchor.coordinate {
                XCTAssertTrue(coordinate.lat.isFinite && coordinate.lon.isFinite, file: file, line: line)
                XCTAssertTrue((-90.0...90.0).contains(coordinate.lat) && coordinate.lat != 0, "lat \(coordinate.lat)", file: file, line: line)
                XCTAssertTrue((-180.0...180.0).contains(coordinate.lon) && coordinate.lon != 0, "lon \(coordinate.lon)", file: file, line: line)
            }
        }
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

final class TimelineAnchorCollectorTests: XCTestCase {

    private var savedTimeZone: TimeZone!

    override func setUp() {
        super.setUp()
        savedTimeZone = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "Europe/Istanbul")!
    }

    override func tearDown() {
        NSTimeZone.default = savedTimeZone
        super.tearDown()
    }

    private func collect(_ segments: [TRPTimelineSegment], day: String = AnchorFixtures.day,
                         cityId: Int = AnchorFixtures.cityId) -> [TRPSegmentAnchor] {
        TRPTimelineAnchorCollector.anchors(in: segments, targetDay: day, targetCityId: cityId)
    }

    private func one(_ segment: TRPTimelineSegment, file: StaticString = #filePath, line: UInt = #line) throws -> TRPSegmentAnchor {
        let anchors = collect([segment])
        XCTAssertEqual(anchors.count, 1, file: file, line: line)
        AnchorFixtures.assertBackendAccepts(anchors, file: file, line: line)
        return try XCTUnwrap(anchors.first, file: file, line: line)
    }

    private func value(_ anchor: TRPSegmentAnchor) -> String {
        "\(anchor.activityId ?? "-")|\(anchor.title ?? "-")|\(anchor.startDatetime)|\(anchor.endDatetime)|"
            + "\(anchor.coordinate?.lat ?? 999)|\(anchor.coordinate?.lon ?? 999)"
    }

    private func clock(_ minutes: Int) -> String {
        String(format: "%@ %02d:%02d", AnchorFixtures.day, minutes / 60, minutes % 60)
    }

    private func distinct(_ count: Int) -> [TRPTimelineSegment] {
        (0..<count).map { index in
            AnchorFixtures.segment("\(1000 + index)", bookingId: "B\(index)",
                                   start: clock(index * 5), end: clock(index * 5 + 5))
        }
    }

    func testBookedAndReservedActivitiesBecomeAnchors() {
        let anchors = collect([
            AnchorFixtures.segment("1", type: .bookedActivity),
            AnchorFixtures.segment("2", start: "2027-01-12 16:00", end: "2027-01-12 17:00", type: .reservedActivity)
        ])

        XCTAssertEqual(anchors.map { $0.activityId }, ["1", "2"])
    }

    func testEveryOtherSegmentTypeIsNeverAnAnchorEvenWithActivityData() {
        for type in [TRPTimelineSegmentType.itinerary, .manualPoi] {
            XCTAssertTrue(collect([AnchorFixtures.segment(type: type)]).isEmpty, "\(type)")
        }
    }

    func testBookedSegmentWithoutActivityDataIsNotAnAnchor() {
        let segment = AnchorFixtures.segment()
        segment.additionalData = nil

        XCTAssertTrue(collect([segment]).isEmpty)
    }

    func testNoSegmentsGiveNoAnchors() {
        XCTAssertTrue(collect([]).isEmpty)
    }

    func testTheSameSegmentTwiceCountsOnce() {
        let withLocator = AnchorFixtures.segment(bookingId: "ABC123")
        let withoutLocator = AnchorFixtures.segment("8463", start: "2027-01-12 17:00", end: "2027-01-12 18:00")

        XCTAssertEqual(collect([withLocator, withoutLocator, withLocator, withoutLocator]).count, 2)
    }

    func testTheSameActivityAtTwoTimesIsTwoAnchors() {
        let anchors = collect([
            AnchorFixtures.segment(start: "2027-01-12 09:00", end: "2027-01-12 10:00"),
            AnchorFixtures.segment(start: "2027-01-12 15:00", end: "2027-01-12 16:00")
        ])

        XCTAssertEqual(anchors.map { $0.startDatetime }, ["2027-01-12 09:00", "2027-01-12 15:00"])
    }

    func testActivitiesOfOneBookingOnDifferentDaysEachAnchorTheirOwnDay() {
        let segments = [
            AnchorFixtures.segment("1", bookingId: "LOC1"),
            AnchorFixtures.segment("2", bookingId: "LOC1", start: "2027-01-13 13:00", end: "2027-01-13 15:00")
        ]

        XCTAssertEqual(collect(segments).map { $0.activityId }, ["1"])
        XCTAssertEqual(collect(segments, day: "2027-01-13").map { $0.activityId }, ["2"])
    }

    func testSeveralActivitiesUnderOneBookingIdOnOneDayAreAllSent() {
        for locator in [String?.none, "", "LOC1"] {
            let segments = [
                AnchorFixtures.segment("1", bookingId: locator, start: "2027-01-12 09:00", end: "2027-01-12 10:00"),
                AnchorFixtures.segment("2", bookingId: locator, start: "2027-01-12 12:00", end: "2027-01-12 13:00"),
                AnchorFixtures.segment("3", bookingId: locator, start: "2027-01-12 15:00", end: "2027-01-12 16:00")
            ]

            XCTAssertEqual(collect(segments).map { $0.activityId }, ["1", "2", "3"], "locator '\(String(describing: locator))'")
        }
    }

    func testDifferentSegmentsGivingEqualValuesAreSentOnce() {
        let original = AnchorFixtures.segment(bookingId: "A")
        let otherBooking = AnchorFixtures.segment(bookingId: "B")
        let otherType = AnchorFixtures.segment(bookingId: "C", type: .reservedActivity, duration: 45,
                                               cityObject: nil, segmentCityId: nil)
        let timesFromSegment = AnchorFixtures.segment(bookingId: "D", start: nil, end: nil,
                                                      segmentStart: "2027-01-12 13:00:00", segmentEnd: "2027-01-12T15:00Z")
        let titleFromSegment = AnchorFixtures.segment(bookingId: "E", title: nil, segmentTitle: "Tour")
        let otherSegmentCoordinate = AnchorFixtures.segment(bookingId: "F")
        otherSegmentCoordinate.coordinate = TRPLocation(lat: 1, lon: 2)

        for twin in [otherBooking, otherType, timesFromSegment, titleFromSegment, otherSegmentCoordinate] {
            XCTAssertEqual(collect([original, twin]).count, 1, "bookingId \(twin.additionalData?.bookingId ?? "")")
        }
        XCTAssertEqual(collect([original, otherBooking, otherType, timesFromSegment, titleFromSegment]).count, 1)
    }

    func testTwinsDifferingInExactlyOneFieldAreBothSent() {
        let original = AnchorFixtures.segment()
        let twins: [(field: String, segment: TRPTimelineSegment)] = [
            ("activityId", AnchorFixtures.segment("4696")),
            ("activityId absent", AnchorFixtures.segment(nil)),
            ("title", AnchorFixtures.segment(title: "tour")),
            ("title absent", AnchorFixtures.segment(title: nil)),
            ("start", AnchorFixtures.segment(start: "2027-01-12 13:01")),
            ("end", AnchorFixtures.segment(end: "2027-01-12 15:01")),
            ("latitude", AnchorFixtures.segment(coordinate: TRPLocation(lat: 20.6844, lon: -88.5678))),
            ("longitude", AnchorFixtures.segment(coordinate: TRPLocation(lat: 20.6843, lon: -88.5679))),
            ("coordinate absent", AnchorFixtures.segment(isNoLocation: true))
        ]

        for twin in twins {
            XCTAssertEqual(collect([original, twin.segment]).count, 2, twin.field)
            XCTAssertEqual(collect([twin.segment, original]).count, 2, "reversed \(twin.field)")
        }
    }

    func testDifferentStoredValuesThatProduceTheSameAnchorAreSentOnce() {
        let pairs: [(name: String, first: TRPTimelineSegment, second: TRPTimelineSegment)] = [
            ("missing and earlier end", AnchorFixtures.segment(end: nil), AnchorFixtures.segment(end: "2027-01-12 08:00")),
            ("two later days", AnchorFixtures.segment(end: "2027-01-13 01:00"), AnchorFixtures.segment(end: "2027-01-20 09:00")),
            ("later day and 23:59", AnchorFixtures.segment(end: "2027-01-13 01:00"), AnchorFixtures.segment(end: "2027-01-12 23:59")),
            ("two unusable coordinates", AnchorFixtures.segment(coordinate: TRPLocation(lat: 0, lon: 0)),
             AnchorFixtures.segment(coordinate: TRPLocation(lat: .nan, lon: .nan))),
            ("nil and empty id", AnchorFixtures.segment(nil), AnchorFixtures.segment("")),
            ("nil and empty title", AnchorFixtures.segment(title: nil), AnchorFixtures.segment(title: ""))
        ]

        for pair in pairs {
            XCTAssertEqual(collect([pair.first, pair.second]).count, 1, pair.name)
        }
    }

    func testTwoSpellingsOfTheSameTimeAreSentOnce() {
        let spellings = ["2027-01-12 09:05", "2027-1-12 9:5", "2027-01-12T09:05", "2027-01-12 09:05:00",
                         "2027-01-12 09:05:59.999", "2027-01-12T09:05:00Z", "2027-01-12T09:05:00+03:00",
                         "2027-01-12T09:05-05:00"]
        let segments = spellings.enumerated().map { index, text in
            AnchorFixtures.segment(bookingId: "B\(index)", start: text, end: text)
        }

        let anchors = collect(segments)

        XCTAssertEqual(anchors.map { $0.startDatetime }, ["2027-01-12 09:05"])
        XCTAssertEqual(anchors.map { $0.endDatetime }, ["2027-01-12 09:05"])
    }

    func testAnotherDayIsNotAnAnchor() {
        for start in ["2027-01-11 23:59", "2027-01-13 00:00", "2026-01-12 13:00"] {
            XCTAssertTrue(collect([AnchorFixtures.segment(start: start, end: start)]).isEmpty, start)
        }
    }

    func testTheActivityStartDecidesTheDayOverTheSegmentStart() {
        let segment = AnchorFixtures.segment(start: "2027-01-13 13:00", end: "2027-01-13 15:00",
                                             segmentStart: "2027-01-12 13:00", segmentEnd: "2027-01-12 15:00")

        XCTAssertTrue(collect([segment]).isEmpty)
    }

    func testTheSegmentStartAndEndAreUsedWhenTheActivityHasNone() throws {
        for missing in [String?.none, ""] {
            let anchor = try one(AnchorFixtures.segment(start: missing, end: missing,
                                                        segmentStart: "2027-01-12 09:30", segmentEnd: "2027-01-12 11:00"))

            XCTAssertEqual(anchor.startDatetime, "2027-01-12 09:30")
            XCTAssertEqual(anchor.endDatetime, "2027-01-12 11:00")
        }
    }

    func testEndOnlyInTheSegmentIsUsed() throws {
        let anchor = try one(AnchorFixtures.segment(end: nil, segmentEnd: "2027-01-12 18:45"))

        XCTAssertEqual(anchor.endDatetime, "2027-01-12 18:45")
    }

    func testCityIsTakenFromTheCityThenTheSegmentIdThenTheActivityId() {
        let rows: [(city: Int?, segment: Int?, item: Int?, included: Bool)] = [
            (141, 9, 9, true), (9, 141, 141, false),
            (nil, 141, 9, true), (nil, 9, 141, false),
            (nil, nil, 141, true), (nil, nil, 9, false),
            (nil, nil, nil, true), (nil, 0, nil, true), (nil, nil, 0, true), (0, 0, 0, true),
            (0, 9, nil, false), (nil, 0, 9, false), (0, 0, 141, true)
        ]

        for row in rows {
            let segment = AnchorFixtures.segment(cityObject: row.city, segmentCityId: row.segment, itemCityId: row.item)

            XCTAssertEqual(!collect([segment]).isEmpty, row.included, "\(row)")
        }
    }

    func testAnUnknownDurationIsNotAnAnchor() {
        let flexible = AnchorFixtures.segment(start: "2027-01-12 00:00", end: "2027-01-12 00:00",
                                              type: .reservedActivity, duration: -1)
        let undatedBooking = AnchorFixtures.segment(start: "2027-01-12 00:00", end: "2027-01-12 23:59", duration: -1)

        XCTAssertTrue(collect([flexible, undatedBooking]).isEmpty)
    }

    func testADurationThatIsMissingOrZeroDoesNotHideTheActivity() {
        for duration in [Double?.none, 0, 90] {
            XCTAssertEqual(collect([AnchorFixtures.segment(duration: duration)]).count, 1, "\(String(describing: duration))")
        }
    }

    func testStoredSecondsAreDropped() throws {
        let anchor = try one(AnchorFixtures.segment("9148¬TKT", start: "2027-01-12 13:00:00", end: "2027-01-12 15:30:59",
                                                    type: .reservedActivity))

        XCTAssertEqual(anchor.startDatetime, "2027-01-12 13:00")
        XCTAssertEqual(anchor.endDatetime, "2027-01-12 15:30")
        XCTAssertEqual(anchor.activityId, "9148¬TKT")
    }

    func testTheDeviceTimeZoneNeverChangesTheText() {
        let cases = [("2027-01-12", "00:00"), ("2027-01-12", "23:59"), ("2027-03-14", "00:30"),
                     ("2027-03-14", "02:30"), ("2027-03-28", "01:30"), ("2027-10-31", "01:30"), ("2028-02-29", "12:00")]
        let zones = ["UTC", "Europe/Istanbul", "Europe/London", "America/New_York", "America/Havana",
                     "America/Santiago", "Pacific/Apia", "Pacific/Kiritimati", "Pacific/Pago_Pago", "Asia/Kathmandu"]

        for zone in zones {
            NSTimeZone.default = TimeZone(identifier: zone)!
            for (day, time) in cases {
                let text = "\(day) \(time)"
                let anchors = collect([AnchorFixtures.segment(start: text, end: text)], day: day)

                XCTAssertEqual(anchors.map { $0.startDatetime }, [text], "\(zone) \(text)")
                XCTAssertEqual(anchors.map { $0.endDatetime }, [text], "\(zone) \(text)")
            }
        }
    }

    func testMissingUnreadableOrEarlierEndBecomesTheStart() throws {
        let ends: [String?] = [nil, "", "garbage", "2027-01-12", "2027-01-12 24:00", "2027-01-12 15:60",
                               "2027-02-30 15:00", "2027-13-01 15:00", "2027-01-12 12:59", "2027-01-11 23:00", "15:00"]

        for end in ends {
            let anchor = try one(AnchorFixtures.segment(end: end))

            XCTAssertEqual(anchor.endDatetime, "2027-01-12 13:00", "\(String(describing: end))")
        }
    }

    func testStartEqualToEndIsKept() throws {
        let anchor = try one(AnchorFixtures.segment(end: "2027-01-12 13:00"))

        XCTAssertEqual(anchor.startDatetime, anchor.endDatetime)
    }

    func testAnEndOnALaterDayIsCutToTheLastMinute() throws {
        for end in ["2027-01-13 00:00", "2027-01-13 02:00", "2027-01-19 13:00", "2028-01-12 09:00:00"] {
            let anchor = try one(AnchorFixtures.segment(start: "2027-01-12 22:00", end: end))

            XCTAssertEqual(anchor.endDatetime, "2027-01-12 23:59", end)
        }
    }

    func testAnUnreadableStartIsNotAnAnchor() {
        let starts = ["garbage", "2027-01-12", "2027-01-12 ", "2027-01-12 24:00", "2027-01-12 25:00", "2027-01-12 13:60",
                      "2027-01-12 13", "2027-01-12 13:00 PM", "13:00", "2027-01-12 ١٣:٠٠"]

        for start in starts {
            XCTAssertTrue(collect([AnchorFixtures.segment(start: start)]).isEmpty, start)
        }
        XCTAssertTrue(collect([AnchorFixtures.segment(start: nil, end: nil)]).isEmpty)
    }

    func testEveryAcceptedSpellingIsSentZeroPadded() throws {
        let rows: [(stored: String, sent: String)] = [
            ("2027-01-12 13:00", "2027-01-12 13:00"), ("2027-01-12T13:00", "2027-01-12 13:00"),
            ("2027-01-12T13:00:45", "2027-01-12 13:00"), ("2027-01-12 13:00:45.1", "2027-01-12 13:00"),
            ("2027-01-12T13:00:45.123456789", "2027-01-12 13:00"), ("2027-01-12T13:00:00.000Z", "2027-01-12 13:00"),
            ("2027-01-12T13:00Z", "2027-01-12 13:00"), ("2027-01-12T13:00:00+03:00", "2027-01-12 13:00"),
            ("2027-01-12 13:00+03:00", "2027-01-12 13:00"), ("2027-01-12T13:00:00.5-05:30", "2027-01-12 13:00"),
            ("2027-1-12 13:00", "2027-01-12 13:00"), ("2027-01-12 9:00", "2027-01-12 09:00"),
            ("2027-01-12 09:5", "2027-01-12 09:05"), ("2027-1-12T1:0:7", "2027-01-12 01:00"),
            ("2027-01-12 0:0", "2027-01-12 00:00"), ("2027-01-12 23:59:59", "2027-01-12 23:59")
        ]

        for row in rows {
            let anchor = try one(AnchorFixtures.segment(start: row.stored, end: row.stored))

            XCTAssertEqual(anchor.startDatetime, row.sent, row.stored)
            XCTAssertEqual(anchor.endDatetime, row.sent, row.stored)
        }
    }

    func testSingleDigitMonthAndDayMatchThePaddedTargetDay() {
        let segment = AnchorFixtures.segment(start: "2027-2-3 4:5", end: "2027-2-3 6:7")

        let anchors = collect([segment], day: "2027-02-03")

        XCTAssertEqual(anchors.map { $0.startDatetime }, ["2027-02-03 04:05"])
        XCTAssertEqual(anchors.map { $0.endDatetime }, ["2027-02-03 06:07"])
    }

    func testTheSegmentDatesAreReadByTheSameRules() throws {
        let anchor = try one(AnchorFixtures.segment(start: nil, end: nil,
                                                    segmentStart: "2027-1-12T9:5:00.000Z",
                                                    segmentEnd: "2027-1-12T11:7+03:00"))

        XCTAssertEqual(anchor.startDatetime, "2027-01-12 09:05")
        XCTAssertEqual(anchor.endDatetime, "2027-01-12 11:07")
    }

    func testAZoneSuffixNearMidnightNeverShiftsTheDayOrTheTime() throws {
        let rows: [(stored: String, sent: String)] = [
            ("2027-01-12T00:00:00+14:00", "2027-01-12 00:00"), ("2027-01-12T00:30:00+03:00", "2027-01-12 00:30"),
            ("2027-01-12T23:30:00-05:00", "2027-01-12 23:30"), ("2027-01-12T23:59:59-12:00", "2027-01-12 23:59"),
            ("2027-01-12T00:00:00Z", "2027-01-12 00:00"), ("2027-01-12T23:59Z", "2027-01-12 23:59")
        ]

        for zone in ["Europe/Istanbul", "Pacific/Kiritimati", "Pacific/Pago_Pago"] {
            NSTimeZone.default = TimeZone(identifier: zone)!
            for row in rows {
                let segment = AnchorFixtures.segment(start: row.stored, end: row.stored)

                XCTAssertEqual(try one(segment).startDatetime, row.sent, "\(zone) \(row.stored)")
                XCTAssertTrue(collect([segment], day: "2027-01-11").isEmpty, "\(zone) \(row.stored)")
                XCTAssertTrue(collect([segment], day: "2027-01-13").isEmpty, "\(zone) \(row.stored)")
            }
        }
    }

    private let unreadableTimes = [
        "garbage", "2027-01-12", "13:00", "2027-01-12 13", "2027-01-12 24:00", "2027-01-12T24:00:00Z",
        "2027-01-12 23:60", "2027-01-12T23:60:00+03:00", "2027-02-30 13:00", "2027-13-01 13:00",
        "2027-01-12  13:00",
        "2027-01-12 13:00.5", "2027-01-12 013:00", "2027/01/12 13:00", "12-01-2027 13:00", "2027-01-12 13:00 +03:00"
    ]

    func testAFilledButUnreadableStartNeverFallsBackToTheSegmentStart() {
        for start in unreadableTimes {
            let segment = AnchorFixtures.segment(start: start, segmentStart: "2027-01-12 13:00",
                                                 segmentEnd: "2027-01-12 15:00")

            XCTAssertTrue(collect([segment]).isEmpty, "'\(start)'")
        }
    }

    func testAFilledButUnreadableEndBecomesTheStartNotTheSegmentEnd() throws {
        for end in unreadableTimes {
            let anchor = try one(AnchorFixtures.segment(end: end, segmentEnd: "2027-01-12 18:45"))

            XCTAssertEqual(anchor.endDatetime, "2027-01-12 13:00", "'\(end)'")
        }
    }

    func testAnUnreadableSegmentDateIsNoBetterWhenTheActivityHasNone() throws {
        for text in unreadableTimes {
            XCTAssertTrue(collect([AnchorFixtures.segment(start: nil, segmentStart: text)]).isEmpty, "'\(text)'")
            let anchor = try one(AnchorFixtures.segment(end: nil, segmentEnd: text))
            XCTAssertEqual(anchor.endDatetime, "2027-01-12 13:00", "'\(text)'")
        }
    }

    func testOnlyARealLeapDayIsReadable() {
        let real = AnchorFixtures.segment(start: "2028-02-29 10:00", end: "2028-02-29 11:00")
        let century = AnchorFixtures.segment(start: "2100-02-29 10:00", end: "2100-02-29 11:00")

        XCTAssertEqual(collect([real], day: "2028-02-29").count, 1)
        XCTAssertTrue(collect([century], day: "2100-02-29").isEmpty)
    }

    func testAnImpossibleDateIsNotAnAnchorEvenForItsOwnDayText() {
        for day in ["2027-02-29", "2027-02-30", "2027-13-01", "2027-00-10", "2027-01-32", "2027-04-31"] {
            let segment = AnchorFixtures.segment(start: "\(day) 10:00", end: "\(day) 11:00")

            XCTAssertTrue(collect([segment], day: day).isEmpty, day)
        }
    }

    func testAMissingActivityIdKeepsTheAnchor() throws {
        for activityId in [String?.none, ""] {
            let anchor = try one(AnchorFixtures.segment(activityId))

            XCTAssertNil(anchor.activityId)
        }
    }

    func testTitleComesFromTheActivityThenTheSegment() throws {
        XCTAssertEqual(try one(AnchorFixtures.segment(title: "Activity", segmentTitle: "Segment")).title, "Activity")
        XCTAssertEqual(try one(AnchorFixtures.segment(title: nil, segmentTitle: "Segment")).title, "Segment")
        XCTAssertEqual(try one(AnchorFixtures.segment(title: "", segmentTitle: "Segment")).title, "Segment")
        XCTAssertNil(try one(AnchorFixtures.segment(title: "", segmentTitle: "")).title)
        XCTAssertNil(try one(AnchorFixtures.segment(title: nil, segmentTitle: nil)).title)
    }

    func testSurroundingWhitespaceIsDroppedFromTheActivityId() throws {
        for (stored, sent) in [(" 4695 ", "4695"), ("\t9148¬TKT", "9148¬TKT")] {
            XCTAssertEqual(try one(AnchorFixtures.segment(stored)).activityId, sent, sent)
        }
    }

    func testAWhitespaceOnlyActivityIdCountsAsMissing() throws {
        for blank in ["  ", "\n"] {
            XCTAssertNil(try one(AnchorFixtures.segment(blank)).activityId, "'\(blank)'")
        }
    }

    func testSurroundingWhitespaceIsDroppedFromTheActivityAndSegmentTitles() throws {
        for (stored, sent) in [(" 4695 ", "4695"), ("\t9148¬TKT", "9148¬TKT")] {
            XCTAssertEqual(try one(AnchorFixtures.segment(title: stored, segmentTitle: "Segment")).title, sent, sent)
            XCTAssertEqual(try one(AnchorFixtures.segment(title: nil, segmentTitle: stored)).title, sent, sent)
        }
    }

    func testAWhitespaceOnlyActivityTitleFallsBackToTheSegmentTitle() throws {
        for blank in ["  ", "\n"] {
            XCTAssertEqual(try one(AnchorFixtures.segment(title: blank, segmentTitle: "Segment")).title, "Segment",
                           "'\(blank)'")
        }
    }

    func testWhitespaceOnlyTitlesOnBothSidesLeaveNoTitle() throws {
        for blank in ["  ", "\n"] {
            XCTAssertNil(try one(AnchorFixtures.segment(title: blank, segmentTitle: blank)).title, "'\(blank)'")
        }
    }

    func testSurroundingWhitespaceIsDroppedFromTheStartAndEnd() throws {
        let anchor = try one(AnchorFixtures.segment(start: " 2027-01-12T09:00:00 ", end: " 2027-01-12 15:00"))

        XCTAssertEqual(anchor.startDatetime, "2027-01-12 09:00")
        XCTAssertEqual(anchor.endDatetime, "2027-01-12 15:00")
    }

    func testSurroundingWhitespaceIsDroppedFromTheSegmentDates() throws {
        let anchor = try one(AnchorFixtures.segment(start: nil, end: nil, segmentStart: " 2027-01-12T09:00:00 ",
                                                    segmentEnd: " 2027-01-12 15:00"))

        XCTAssertEqual(anchor.startDatetime, "2027-01-12 09:00")
        XCTAssertEqual(anchor.endDatetime, "2027-01-12 15:00")
    }

    func testAWhitespaceOnlyStartFallsBackToTheSegmentStart() throws {
        for blank in ["  ", "\n"] {
            let anchor = try one(AnchorFixtures.segment(start: blank, segmentStart: "2027-01-12 09:30"))

            XCTAssertEqual(anchor.startDatetime, "2027-01-12 09:30", "'\(blank)'")
            XCTAssertEqual(anchor.endDatetime, "2027-01-12 15:00", "'\(blank)'")
        }
    }

    func testAWhitespaceOnlyEndFallsBackToTheSegmentEnd() throws {
        for blank in ["  ", "\n"] {
            let anchor = try one(AnchorFixtures.segment(end: blank, segmentEnd: "2027-01-12 18:45"))

            XCTAssertEqual(anchor.endDatetime, "2027-01-12 18:45", "'\(blank)'")
        }
    }

    func testWhitespaceOnlySegmentDatesCountAsMissing() throws {
        for blank in ["  ", "\n"] {
            XCTAssertTrue(collect([AnchorFixtures.segment(start: blank, segmentStart: blank)]).isEmpty, "'\(blank)'")
            let anchor = try one(AnchorFixtures.segment(end: blank, segmentEnd: blank))
            XCTAssertEqual(anchor.endDatetime, "2027-01-12 13:00", "'\(blank)'")
        }
    }

    func testValuesDifferingOnlyInSurroundingWhitespaceAreSentOnce() {
        let original = AnchorFixtures.segment("4695")
        let twins: [(field: String, segment: TRPTimelineSegment)] = [
            ("activityId", AnchorFixtures.segment(" 4695")),
            ("title", AnchorFixtures.segment(title: " Tour\n")),
            ("start", AnchorFixtures.segment(start: " 2027-01-12 13:00")),
            ("end", AnchorFixtures.segment(end: " 2027-01-12 15:00"))
        ]

        for twin in twins {
            let anchors = collect([twin.segment, original])

            XCTAssertEqual(anchors.map { $0.activityId }, ["4695"], twin.field)
        }
    }

    func testOnlyARealActivityCoordinateIsSent() throws {
        let rows: [(lat: Double, lon: Double, real: Bool)] = [
            (20.6843, -88.5678, true), (90, 180, true), (-90, -180, true), (0.0001, -0.0001, true),
            (0, 0, false), (0, -88.5, false), (20.6, 0, false),
            (90.0001, 10, false), (-90.0001, 10, false), (10, 180.0001, false), (10, -180.0001, false),
            (.nan, 10, false), (10, .nan, false), (.infinity, 10, false), (10, -.infinity, false)
        ]

        for row in rows {
            let anchor = try one(AnchorFixtures.segment(coordinate: TRPLocation(lat: row.lat, lon: row.lon)))

            XCTAssertEqual(anchor.coordinate != nil, row.real, "\(row.lat), \(row.lon)")
        }
    }

    func testAnActivityWithoutLocationSendsNoCoordinateEvenWhenOneIsStored() throws {
        let segment = AnchorFixtures.segment(isNoLocation: true)
        segment.coordinate = TRPLocation(lat: 20.1, lon: -88.1)

        XCTAssertNil(try one(segment).coordinate)
    }

    func testTheSegmentCoordinateIsNeverUsed() throws {
        let segment = AnchorFixtures.segment(coordinate: TRPLocation(lat: 0, lon: 0))
        segment.coordinate = TRPLocation(lat: 20.1, lon: -88.1)

        XCTAssertNil(try one(segment).coordinate)
    }

    func testAnchorsAreSortedByStartThenEndThenActivityId() {
        let anchors = collect([
            AnchorFixtures.segment("z", start: "2027-01-12 15:00", end: "2027-01-12 16:00"),
            AnchorFixtures.segment("b", start: "2027-01-12 09:00", end: "2027-01-12 11:00"),
            AnchorFixtures.segment("c", start: "2027-01-12 09:00:00", end: "2027-01-12 10:00:00"),
            AnchorFixtures.segment("a", start: "2027-01-12 09:00", end: "2027-01-12 11:00")
        ])

        XCTAssertEqual(anchors.map { $0.activityId }, ["c", "a", "b", "z"])
    }

    func testOnEqualTimesAMissingActivityIdComesFirst() {
        for missing in [String?.none, ""] {
            let withId = AnchorFixtures.segment("0")
            let withoutId = AnchorFixtures.segment(missing)

            for input in [[withId, withoutId], [withoutId, withId]] {
                XCTAssertEqual(collect(input).map { $0.activityId }, [nil, "0"], "\(String(describing: missing))")
            }
        }
    }

    func testAnEarlierEndComesBeforeAMissingActivityId() {
        let anchors = collect([
            AnchorFixtures.segment(nil, end: "2027-01-12 15:00"),
            AnchorFixtures.segment("9", end: "2027-01-12 14:00")
        ])

        XCTAssertEqual(anchors.map { $0.activityId }, ["9", nil])
    }

    func testCopiesOfTheEarliestActivityDoNotPushOthersPastTheLimit() {
        let copies = (0..<80).map { index in
            AnchorFixtures.segment("1000", bookingId: "copy\(index)",
                                   start: index.isMultiple(of: 2) ? "2027-01-12T0:0:00Z" : clock(0), end: clock(5))
        }

        let anchors = collect(copies + distinct(60))

        XCTAssertEqual(anchors.map { $0.activityId }, (0..<50).map { "\(1000 + $0)" })
    }

    func testCountsUpToTheLimitAreAllSent() {
        for count in [1, 49, 50] {
            XCTAssertEqual(collect(distinct(count)).count, count, "\(count)")
        }
    }

    func testOnlyTheFirstFiftyInOrderAreSentWhateverTheInputOrder() {
        for count in [51, 120] {
            var generator = SeededGenerator(state: UInt64(count))
            let anchors = collect(distinct(count).shuffled(using: &generator))

            XCTAssertEqual(anchors.map { $0.activityId }, (0..<50).map { "\(1000 + $0)" }, "\(count)")
            AnchorFixtures.assertBackendAccepts(anchors)
        }
    }

    func testRepeatsAndOtherRowsDoNotTakeUpTheLimit() {
        let bookings = distinct(60)
        let noise = (0..<60).map { _ in AnchorFixtures.segment(type: .itinerary) }
            + (0..<60).map { AnchorFixtures.segment("x\($0)", start: "2027-01-12 00:00", duration: -1) }

        let anchors = collect(noise + bookings.flatMap { [$0, $0] })

        XCTAssertEqual(anchors.map { $0.activityId }, (0..<50).map { "\(1000 + $0)" })
    }

    func testRandomDamagedInputNeverProducesARowTheBackendRejects() {
        var generator = SeededGenerator(state: 20270112)
        let times: [String?] = [nil, "", "x", "2027-01-12", "2027-01-12 00:00", "2027-01-12 09:15:30", "2027-01-12 23:59",
                                "2027-01-12 24:00", "2027-01-13 01:00", "2027-01-11 22:00", "2027-02-30 10:00",
                                "2027-1-12T9:15Z", "2027-01-12T23:59:59.9+03:00", "2027-01-12 23:60", " "]
        let numbers: [Double] = [0, 20.6, -88.5, 90, 180, 91, -181, .nan, .infinity]
        let types: [TRPTimelineSegmentType] = [.bookedActivity, .reservedActivity, .itinerary, .manualPoi]
        let cities: [Int?] = [nil, 0, 141, 9]

        for round in 0..<400 {
            let segments = (0..<Int.random(in: 0...70, using: &generator)).map { _ in
                AnchorFixtures.segment(
                    [nil, "", " ", "\n\t", "4695", " 4695 ", "9148¬TKT", "9148¬TKT\n"].randomElement(using: &generator)!,
                    bookingId: [nil, "", "L1", "L2", "L3"].randomElement(using: &generator)!,
                    start: times.randomElement(using: &generator)!,
                    end: times.randomElement(using: &generator)!,
                    segmentStart: times.randomElement(using: &generator)!,
                    segmentEnd: times.randomElement(using: &generator)!,
                    type: types.randomElement(using: &generator)!,
                    title: [nil, "", " ", "\n", "T", " T", "T\t"].randomElement(using: &generator)!,
                    duration: [nil, -1, 0, 60].randomElement(using: &generator)!,
                    coordinate: TRPLocation(lat: numbers.randomElement(using: &generator)!,
                                            lon: numbers.randomElement(using: &generator)!),
                    isNoLocation: Bool.random(using: &generator),
                    cityObject: cities.randomElement(using: &generator)!,
                    segmentCityId: cities.randomElement(using: &generator)!,
                    itemCityId: cities.randomElement(using: &generator)!)
            }

            let anchors = collect(segments)

            AnchorFixtures.assertBackendAccepts(anchors)
            let order = anchors.map { "\($0.startDatetime)|\($0.endDatetime)|\($0.activityId ?? "")" }
            XCTAssertEqual(order, order.sorted(), "round \(round)")
            XCTAssertEqual(Set(anchors.map(value)).count, anchors.count, "round \(round)")
            if anchors.count < 50 {
                let resent = collect((segments + segments).shuffled(using: &generator))
                XCTAssertEqual(Set(resent.map(value)), Set(anchors.map(value)), "round \(round)")
                XCTAssertEqual(resent.count, anchors.count, "round \(round)")
            }
        }
    }
}
