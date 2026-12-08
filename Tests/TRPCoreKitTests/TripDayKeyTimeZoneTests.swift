import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private func deviceStyleDayKey(_ day: Date, deviceZone: String) -> String {
    let formatter = DateFormatter()
    formatter.timeZone = TimeZone(identifier: deviceZone)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: day)
}

private func pathOneTripDay(_ ymd: String) -> Date {
    Date.fromString("\(ymd) 00:00", format: "yyyy-MM-dd HH:mm")!
}

private func timelineWithSentinelAndManualPoi(poiDay: String) -> TRPTimeline {
    let sentinel = TRPTimelineSegment()
    sentinel.title = "TimelineDate"
    sentinel.available = false
    sentinel.startDate = "\(poiDay) 00:00"
    sentinel.endDate = "\(poiDay) 23:59"

    let poi = TRPTimelineSegment()
    poi.segmentType = .manualPoi
    poi.startDate = "\(poiDay) 10:00:00"
    poi.endDate = "\(poiDay) 11:00:00"

    let profile = TRPTimelineProfile()
    profile.segments = [sentinel, poi]
    let city = TRPCity(id: 1, name: "Mexico City", coordinate: TRPLocation(lat: 19.4, lon: -99.1))
    return TRPTimeline(id: 1, tripHash: "hash", tripProfile: profile, city: city, plans: [], segments: nil)
}

private func manualPoiItem(on ymd: String) -> TRPMergedTimelineItem {
    let segment = TRPTimelineSegment()
    segment.segmentType = .manualPoi
    segment.startDate = "\(ymd) 10:00:00"
    segment.endDate = "\(ymd) 11:00:00"
    return TRPMergedTimelineItem(segment: segment, plan: nil, originalSegmentIndex: 0)
}

/// Device-zone independent description of how a trip day maps to its "yyyy-MM-dd" key, using explicit zones only.
/// Trip days from both paths (TimelineDate segment and min/max scan) are UTC midnight, so `CityDayClock.dayKey`
/// is stable in every zone while a device-zone key drifts back a day west of UTC.
@Suite("Trip Day Key Zone Model Tests")
struct TripDayKeyZoneModelTests {

    @Test func theDeviceZoneKeyOfAPathOneDayShiftsBackAWestOfUtcDevice() {
        let day = pathOneTripDay("2026-06-15")
        #expect(deviceStyleDayKey(day, deviceZone: "America/Mexico_City") == "2026-06-14")
        #expect(CityDayClock.ymd(of: day) == "2026-06-15")
    }

    @Test func theDeviceZoneKeyOfAPathOneDayIsRightOnAnEastOfUtcDevice() {
        let day = pathOneTripDay("2026-06-15")
        #expect(deviceStyleDayKey(day, deviceZone: "Europe/Istanbul") == "2026-06-15")
        #expect(CityDayClock.ymd(of: day) == "2026-06-15")
    }

    @Test func bothTripDayPathsYieldTheSameUtcMidnight() {
        let pathTwo = CityDayClock.tripDay(fromYMD: "2026-06-15")
        #expect(pathTwo == pathOneTripDay("2026-06-15"))
    }

    @Test func theTripDayKeyIgnoresTheDeviceZoneWhileADeviceZoneKeyDoesNot() {
        let day = CityDayClock.tripDay(fromYMD: "2026-06-15")!
        #expect(deviceStyleDayKey(day, deviceZone: "Asia/Tokyo") == "2026-06-15")
        #expect(deviceStyleDayKey(day, deviceZone: "America/New_York") == "2026-06-14")
        #expect(CityDayClock.dayKey(day) == "2026-06-15")
    }
}

/// Real production keys while the test process runs in a zone west of UTC (launch with `TEST_RUNNER_TZ=America/New_York`).
/// A trip day keys by its UTC year-month-day, so the device zone never moves it.
@MainActor
@Suite("Trip Day Key West Of UTC Tests", .enabled(if: TimeZone.current.secondsFromGMT() < 0))
struct TripDayKeyWestOfUtcTests {

    @Test func processRunsWestOfUtc() {
        let june = pathOneTripDay("2026-06-15")
        #expect(TimeZone.current.secondsFromGMT(for: june) < 0, "zone \(TimeZone.current.identifier)")
    }

    @Test func pathOneTripDayKeyIsStableWestOfUTC() {
        let key = CityDayClock.dayKey(pathOneTripDay("2026-06-15"))
        #expect(key == "2026-06-15", "zone \(TimeZone.current.identifier)")
    }

    @Test func pathOneTripDayFindsItsItemsWestOfUTC() {
        let day = pathOneTripDay("2026-06-15")
        let item = manualPoiItem(on: "2026-06-15")
        let grouped = TRPDateGroupedTimeline(items: [item])
        #expect(grouped.items(for: day).count == 1)
        #expect(grouped.items(forDateString: "2026-06-15").count == 1)
        #expect(item.isOnDate(day))
        #expect(TRPDateHelper.isOnDate("2026-06-15 10:00:00", targetDate: day))
    }

    @Test func pathOneTripDayIsMatchedByTheUtcAwareHelpers() {
        let day = pathOneTripDay("2026-06-15")
        #expect(TRPDateHelper.matchDay(ymd: "2026-06-15", in: [day]) == day)
        #expect(CityDayClock.isTripDay(day, ymd: "2026-06-15"))
    }

    @Test func pathTwoTripDayKeyIsRightWestOfUTC() {
        let day = CityDayClock.tripDay(fromYMD: "2026-06-15")!
        let item = manualPoiItem(on: "2026-06-15")
        #expect(CityDayClock.dayKey(day) == "2026-06-15")
        #expect(item.isOnDate(day))
    }

    @Test func timelineWithATimelineDateSegmentShowsItsItemsOnItsOnlyDayWestOfUTC() {
        let viewModel = TRPTimelineItineraryViewModel(timeline: timelineWithSentinelAndManualPoi(poiDay: "2026-06-15"))
        viewModel.processTimelineData()
        let boundaries = viewModel.getTimelineDateBoundaries()
        #expect(boundaries?.startDate == pathOneTripDay("2026-06-15"))
        #expect(viewModel.allTripDates.count == 1)
        #expect(CityDayClock.dayKey(viewModel.allTripDates[0]) == "2026-06-15")
        #expect(viewModel.displayItems.flatMap { $0.items }.count == 1)
    }
}

/// Counterpart of the west-of-UTC suite for devices at or east of UTC, where a path 1 trip day keys correctly.
@MainActor
@Suite("Trip Day Key East Of UTC Tests", .enabled(if: TimeZone.current.secondsFromGMT() >= 0))
struct TripDayKeyEastOfUtcTests {

    @Test func timelineWithATimelineDateSegmentShowsItsItemsOnItsOnlyDay() {
        let viewModel = TRPTimelineItineraryViewModel(timeline: timelineWithSentinelAndManualPoi(poiDay: "2026-06-15"))
        viewModel.processTimelineData()
        #expect(viewModel.allTripDates.count == 1)
        #expect(CityDayClock.dayKey(viewModel.allTripDates[0]) == "2026-06-15")
        #expect(viewModel.displayItems.flatMap { $0.items }.count == 1)
    }
}
