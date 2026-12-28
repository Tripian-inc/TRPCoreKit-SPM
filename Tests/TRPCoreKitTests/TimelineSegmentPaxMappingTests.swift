import Foundation
import Testing
import UIKit
import TRPRestKit
@testable import TRPCoreKit

/// Traveller counts of timeline segments, fed as timeline response JSON and followed through the mappers,
/// the merged items and the activity card. Pax values are raw JSON literals; nil leaves the field out.
/// The view model gets its timeline assigned directly so that no availability request is started.
@MainActor
@Suite("Timeline Segment Pax Mapping Tests")
struct TimelineSegmentPaxMappingTests {

    struct Pax: Sendable, CustomTestStringConvertible {
        let adults: String?
        let children: String?
        let expectedAdults: Int
        let expectedChildren: Int

        var testDescription: String { "adults \(adults ?? "absent"), children \(children ?? "absent")" }
    }

    nonisolated static let paxShapes: [Pax] = [
        Pax(adults: "3", children: "1", expectedAdults: 3, expectedChildren: 1),
        Pax(adults: "1", children: "0", expectedAdults: 1, expectedChildren: 0),
        Pax(adults: "2", children: "4", expectedAdults: 2, expectedChildren: 4),
        Pax(adults: "4", children: nil, expectedAdults: 4, expectedChildren: 0),
        Pax(adults: nil, children: "2", expectedAdults: 1, expectedChildren: 2),
        Pax(adults: nil, children: nil, expectedAdults: 1, expectedChildren: 0),
        Pax(adults: "null", children: "null", expectedAdults: 1, expectedChildren: 0),
        Pax(adults: "5", children: "null", expectedAdults: 5, expectedChildren: 0),
        Pax(adults: "null", children: "3", expectedAdults: 1, expectedChildren: 3),
        Pax(adults: "0", children: "0", expectedAdults: 0, expectedChildren: 0),
        Pax(adults: "0", children: "2", expectedAdults: 0, expectedChildren: 2),
        Pax(adults: "-2", children: "-1", expectedAdults: -2, expectedChildren: -1),
        Pax(adults: "2147483647", children: "100000", expectedAdults: 2147483647, expectedChildren: 100000),
    ]

    private func segment(type: String = "booked_activity",
                         adults: String?,
                         children: String?,
                         additionalData: Bool = true,
                         id: Int = 1,
                         time: (start: String, end: String) = ("10:00", "12:00"),
                         duration: Int = 120,
                         extraAdditionalFields: [String] = []) -> String {
        let start = "2027-06-10 \(time.start)"
        let end = "2027-06-10 \(time.end)"
        var fields = [
            "\"segmentType\":\"\(type)\"",
            "\"title\":\"Segment \(id)\"",
            "\"available\":false",
            "\"startDate\":\"\(start)\"",
            "\"endDate\":\"\(end)\"",
        ]
        if let adults { fields.append("\"adults\":\(adults)") }
        if let children { fields.append("\"children\":\(children)") }
        if additionalData {
            let data = [
                "\"activityId\":\"C_500_15\"",
                "\"bookingId\":\"B\(id)\"",
                "\"title\":\"Activity \(id)\"",
                "\"startDatetime\":\"\(start)\"",
                "\"endDatetime\":\"\(end)\"",
                "\"coordinate\":{\"lat\":21.16,\"lng\":-86.85}",
                "\"duration\":\(duration)",
            ] + extraAdditionalFields
            fields.append("\"additionalData\":{\(data.joined(separator: ","))}")
        }
        return "{\(fields.joined(separator: ","))}"
    }

    private func timeline(_ segments: [String]) throws -> TRPTimeline {
        let json = """
        {"id":1,"tripHash":"hash","city":{"id":1,"name":"Cancun"},
         "tripProfile":{"cityId":1,"hash":"profile","adults":7,"children":6,"answerIds":[],"considerWeather":false,"segments":[\(segments.joined(separator: ","))]},
         "plans":[]}
        """
        let model = try JSONDecoder().decode(TRPTimelineModel.self, from: Data(json.utf8))
        return try #require(TimelineMapper().map(model))
    }

    private func mergedItems(_ segments: [String]) throws -> [TRPMergedTimelineItem] {
        let viewModel = TRPTimelineItineraryViewModel(timeline: nil)
        viewModel.timeline = try timeline(segments)
        return viewModel.mergeTimelineData()
    }

    private func mergedItem(_ segment: String) throws -> TRPMergedTimelineItem {
        try #require(try mergedItems([segment]).first)
    }

    private func child<T>(_ name: String, of cell: TRPTimelineActivityCell) throws -> T {
        try #require(Mirror(reflecting: cell).children.first { $0.label == name }?.value as? T)
    }

    /// Text of the card's traveller row, nil when the card hides the row.
    private func travellerRow(of cell: TRPTimelineActivityCell) throws -> String? {
        let row: UIStackView = try child("personStackView", of: cell)
        let label: UILabel = try child("personLabel", of: cell)
        return row.isHidden ? nil : label.text
    }

    private func travellerRow(for item: TRPMergedTimelineItem) throws -> String? {
        let cell = TRPTimelineActivityCell(style: .default, reuseIdentifier: nil)
        cell.configure(with: BookedActivityCellData(from: item, order: 1))
        return try travellerRow(of: cell)
    }

    private func word(_ key: String) -> String {
        TimelineLocalizationKeys.localized(key)
    }

    private var adultsWord: String { word(TimelineLocalizationKeys.adults) }
    private var childWord: String { word(TimelineLocalizationKeys.child) }
    private var childrenWord: String { word(TimelineLocalizationKeys.children) }

    @Test("Booked segment pax reaches the merged item, additional data and cell data unchanged",
          arguments: paxShapes)
    func testBookedSegmentPaxReachesItemAndCellData(_ pax: Pax) throws {
        let item = try mergedItem(segment(adults: pax.adults, children: pax.children))
        let cellData = BookedActivityCellData(from: item, order: 1)

        #expect(item.segment.additionalData?.adultCount == pax.expectedAdults)
        #expect(item.segment.additionalData?.childCount == pax.expectedChildren)
        #expect(item.adultCount == pax.expectedAdults)
        #expect(item.childCount == pax.expectedChildren)
        #expect(cellData.adultCount == pax.expectedAdults)
        #expect(cellData.childCount == pax.expectedChildren)
    }

    @Test("Reserved segment pax reaches the merged item and both cell data variants", arguments: paxShapes)
    func testReservedSegmentPaxReachesItemAndCellData(_ pax: Pax) throws {
        let item = try mergedItem(segment(type: "reserved_activity", adults: pax.adults, children: pax.children))
        let timed = BookedActivityCellData(from: item, order: 1)
        let flexible = FlexibleActivityCellData(from: item)

        #expect(item.segment.additionalData?.adultCount == pax.expectedAdults)
        #expect(item.segment.additionalData?.childCount == pax.expectedChildren)
        #expect([item.adultCount, timed.adultCount, flexible.adultCount] == Array(repeating: pax.expectedAdults, count: 3))
        #expect([item.childCount, timed.childCount, flexible.childCount] == Array(repeating: pax.expectedChildren, count: 3))
    }

    @Test("Itinerary segment pax is reported with and without additional data", arguments: paxShapes)
    func testItinerarySegmentPaxIsReported(_ pax: Pax) throws {
        for hasAdditionalData in [true, false] {
            let item = try mergedItem(segment(type: "itinerary", adults: pax.adults, children: pax.children,
                                              additionalData: hasAdditionalData))

            #expect((item.segment.additionalData != nil) == hasAdditionalData)
            #expect(item.adultCount == pax.expectedAdults)
            #expect(item.childCount == pax.expectedChildren)
        }
    }

    @Test("Booked and reserved segments without additional data fall back to the segment pax",
          arguments: ["booked_activity", "reserved_activity"], paxShapes)
    func testSegmentsWithoutAdditionalDataUseSegmentPax(_ type: String, _ pax: Pax) throws {
        let item = try mergedItem(segment(type: type, adults: pax.adults, children: pax.children, additionalData: false))

        #expect(item.segment.additionalData == nil)
        #expect(item.adultCount == pax.expectedAdults)
        #expect(item.childCount == pax.expectedChildren)
    }

    @Test("Each segment of one response keeps its own pax")
    func testSegmentsOfOneResponseKeepTheirOwnPax() throws {
        let items = try mergedItems([
            segment(adults: "3", children: "1", id: 1),
            segment(adults: "2", children: "0", id: 2),
            segment(type: "reserved_activity", adults: "5", children: "2", id: 3),
            segment(adults: nil, children: nil, id: 4),
            segment(type: "itinerary", adults: "6", children: "3", additionalData: false, id: 5),
        ])

        #expect(items.map(\.adultCount) == [3, 2, 5, 1, 6])
        #expect(items.map(\.childCount) == [1, 0, 2, 0, 3])
        #expect(items.map { $0.segment.additionalData?.adultCount } == [3, 2, 5, 1, nil])
    }

    @Test("Pax keys inside additional data do not override the segment pax")
    func testPaxKeysInsideAdditionalDataAreIgnored() throws {
        let item = try mergedItem(segment(adults: "3", children: "1",
                                          extraAdditionalFields: ["\"adults\":9", "\"children\":9",
                                                                  "\"adultCount\":9", "\"childCount\":9"]))

        #expect(item.adultCount == 3)
        #expect(item.childCount == 1)
    }

    @Test("Booked card prints the response pax", arguments: [
        ("3", "1"), ("2", "0"), ("1", "2"), ("0", "0"), ("0", "2"), ("-2", "-1"), ("2147483647", "100000"),
    ])
    func testBookedCardPrintsResponsePax(_ adults: String, _ children: String) throws {
        let item = try mergedItem(segment(adults: adults, children: children))

        let childCount = try #require(Int(children))
        var expected = "\(adults) \(adultsWord)"
        if childCount > 0 {
            expected += ", \(children) \(childCount == 1 ? childWord : childrenWord)"
        }
        #expect(try travellerRow(for: item) == expected)
    }

    @Test("Booked card with no time assigned still prints the response pax")
    func testTimePendingBookedCardPrintsResponsePax() throws {
        let item = try mergedItem(segment(adults: "3", children: "2", time: ("00:00", "23:59"), duration: -1))

        #expect(item.isBookedTimePending)
        #expect(try travellerRow(for: item) == "3 \(adultsWord), 2 \(childrenWord)")
    }

    @Test("Booked card without pax fields shows one adult")
    func testBookedCardWithoutPaxFieldsShowsOneAdult() throws {
        let item = try mergedItem(segment(adults: nil, children: nil))

        #expect(try travellerRow(for: item) == "1 \(adultsWord)")
    }

    @Test("Reserved cards hide the traveller row")
    func testReservedCardsHideTravellerRow() throws {
        let item = try mergedItem(segment(type: "reserved_activity", adults: "3", children: "1"))
        let flexibleCell = TRPTimelineActivityCell(style: .default, reuseIdentifier: nil)
        flexibleCell.configure(with: FlexibleActivityCellData(from: item))

        #expect(try travellerRow(for: item) == nil)
        #expect(try travellerRow(of: flexibleCell) == nil)
    }

    @Test("A reused card shows the pax of the item it currently displays")
    func testReusedCardShowsCurrentPax() throws {
        let items = try mergedItems([
            segment(adults: "3", children: "2", id: 1),
            segment(type: "reserved_activity", adults: "8", children: "8", id: 2),
            segment(adults: "2", children: "0", id: 3),
        ])
        let cell = TRPTimelineActivityCell(style: .default, reuseIdentifier: nil)
        var rows: [String?] = []
        for item in items {
            cell.prepareForReuse()
            cell.configure(with: BookedActivityCellData(from: item, order: 1))
            rows.append(try travellerRow(of: cell))
        }

        #expect(rows == ["3 \(adultsWord), 2 \(childrenWord)", nil, "2 \(adultsWord)"])
    }
}
