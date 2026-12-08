import Foundation
import Testing
import UIKit
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

private func utc(_ iso: String) -> Date {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    formatter.timeZone = TimeZone(identifier: "UTC")
    return formatter.date(from: iso)!
}

private func tripDays(_ ymds: [String]) -> [Date] {
    ymds.map { CityDayClock.tripDay(fromYMD: $0)! }
}

private func poiSegment(on ymd: String) -> TRPTimelineSegment {
    let segment = TRPTimelineSegment()
    segment.segmentType = .manualPoi
    segment.startDate = "\(ymd) 10:00:00"
    segment.endDate = "\(ymd) 11:00:00"
    return segment
}

private func istanbulCity() -> TRPCity {
    var city = TRPCity(id: 1, name: "Istanbul", coordinate: TRPLocation(lat: 41.0, lon: 29.0))
    city.timezone = "Europe/Istanbul"
    return city
}

/// Path 1: a TimelineDate sentinel spans 06-15..06-17 and manual pois sit on 06-15 and 06-17.
private func pathOneTimeline() -> TRPTimeline {
    let sentinel = TRPTimelineSegment()
    sentinel.title = "TimelineDate"
    sentinel.available = false
    sentinel.startDate = "2026-06-15 00:00"
    sentinel.endDate = "2026-06-17 23:59"
    let profile = TRPTimelineProfile()
    profile.segments = [sentinel, poiSegment(on: "2026-06-15"), poiSegment(on: "2026-06-17")]
    return TRPTimeline(id: 1, tripHash: "hash", tripProfile: profile, city: istanbulCity(), plans: [], segments: nil)
}

/// Path 2: no sentinel, the range comes from the min/max of the segment date strings (06-15..06-17).
private func pathTwoTimeline() -> TRPTimeline {
    let profile = TRPTimelineProfile()
    profile.segments = [poiSegment(on: "2026-06-15"), poiSegment(on: "2026-06-16"), poiSegment(on: "2026-06-17")]
    return TRPTimeline(id: 1, tripHash: "hash", tripProfile: profile, city: istanbulCity(), plans: [], segments: nil)
}

/// Pure day-key, label and initial-day decisions with injected zones; the device zone is not read.
@Suite("City Day Clock Round 7e Pure Tests")
struct CityDayClockRound7ePureTests {

    @Test func dayKeyIsTheUtcDateOfAnyInstantInThatDay() {
        #expect(CityDayClock.dayKey(utc("2026-06-15T00:00:00Z")) == "2026-06-15")
        #expect(CityDayClock.dayKey(utc("2026-06-15T23:59:59Z")) == "2026-06-15")
        #expect(CityDayClock.dayKey(utc("2026-06-16T00:00:00Z")) == "2026-06-16")
    }

    @Test func dayKeyUsesAsciiDigitsWhateverTheLocale() {
        let key = CityDayClock.dayKey(CityDayClock.tripDay(fromYMD: "2026-06-05")!)
        #expect(key == "2026-06-05")
        #expect(key.unicodeScalars.allSatisfy { $0.isASCII })
    }

    @Test func tripDayFromYMDRoundTripsThroughDayKey() {
        #expect(CityDayClock.tripDay(fromYMD: "2026-06-15") == utc("2026-06-15T00:00:00Z"))
        #expect(CityDayClock.dayKey(CityDayClock.tripDay(fromYMD: "2026-12-31")!) == "2026-12-31")
        #expect(CityDayClock.tripDay(fromYMD: "2026-13-40") == nil)
    }

    @Test func dayLabelCapitalizesTheWeekdayAndAppendsDayMonth() {
        let day = CityDayClock.tripDay(fromYMD: "2026-06-15")!
        #expect(CityDayClock.dayLabel(day, locale: Locale(identifier: "en_US_POSIX")) == "Monday 15/06")
        #expect(CityDayClock.dayLabel(day, locale: Locale(identifier: "es_ES")) == "Lunes 15/06")
    }

    @Test func dayFormatterReadsTheDayOnUtc() {
        let day = CityDayClock.tripDay(fromYMD: "2026-06-15")!
        let formatter = CityDayClock.dayFormatter(format: "yyyy-MM-dd HH:mm", locale: Locale(identifier: "en_US_POSIX"))
        #expect(formatter.string(from: day) == "2026-06-15 00:00")
        #expect(formatter.timeZone.secondsFromGMT() == 0)
    }

    @Test func initialDayIndexPicksTheCityToday() {
        let days = tripDays(["2026-06-14", "2026-06-15", "2026-06-16", "2026-06-17"])
        let now = utc("2026-06-15T12:00:00Z")
        #expect(CityDayClock.initialDayIndex(of: days, now: now) { _ in TimeZone(identifier: "Europe/Istanbul")! } == 1)
    }

    @Test func initialDayIndexFollowsTheCityClockWhenItsDateDiffersFromUtc() {
        let days = tripDays(["2026-06-14", "2026-06-15", "2026-06-16", "2026-06-17"])
        let now = utc("2026-06-15T22:30:00Z")
        #expect(CityDayClock.initialDayIndex(of: days, now: now) { _ in TimeZone(identifier: "Europe/Istanbul")! } == 2)
        #expect(CityDayClock.initialDayIndex(of: days, now: now) { _ in TimeZone(identifier: "America/New_York")! } == 1)
        #expect(CityDayClock.initialDayIndex(of: days, now: now) { _ in TimeZone(identifier: "UTC")! } == 1)
    }

    @Test func initialDayIndexIsZeroBeforeTheTripStarts() {
        let days = tripDays(["2026-06-15", "2026-06-16"])
        #expect(CityDayClock.initialDayIndex(of: days, now: utc("2026-06-01T12:00:00Z")) { _ in TimeZone(identifier: "UTC")! } == 0)
    }

    @Test func initialDayIndexIsTheLastDayAfterTheTripEnds() {
        let days = tripDays(["2026-06-15", "2026-06-16", "2026-06-17"])
        #expect(CityDayClock.initialDayIndex(of: days, now: utc("2026-07-01T12:00:00Z")) { _ in TimeZone(identifier: "UTC")! } == 2)
    }

    /// Tokyo days then Los Angeles days: each day is judged on its own city clock.
    @Test func initialDayIndexJudgesEachDayOnItsOwnCityClockAcrossAnEastToWestCrossing() {
        let days = tripDays(["2026-06-10", "2026-06-11", "2026-06-12", "2026-06-13"])
        let zoneFor: (Date) -> TimeZone = { day in
            let key = CityDayClock.dayKey(day)
            return TimeZone(identifier: key <= "2026-06-11" ? "Asia/Tokyo" : "America/Los_Angeles")!
        }
        let gap = utc("2026-06-11T20:00:00Z")
        #expect(CityDayClock.initialDayIndex(of: days, now: gap, cityTimeZone: zoneFor) == 1)
        #expect(CityDayClock.initialDayIndex(of: days, now: utc("2026-06-12T20:00:00Z"), cityTimeZone: zoneFor) == 2)
        #expect(CityDayClock.initialDayIndex(of: days, now: utc("2026-06-01T12:00:00Z"), cityTimeZone: zoneFor) == 0)
        #expect(CityDayClock.initialDayIndex(of: days, now: utc("2026-07-01T12:00:00Z"), cityTimeZone: zoneFor) == 3)
    }

    @Test func initialDayIndexIsZeroForAnEmptyTrip() {
        #expect(CityDayClock.initialDayIndex(of: [], now: utc("2026-06-15T12:00:00Z")) { _ in TimeZone(identifier: "UTC")! } == 0)
    }
}

/// The reservation request hands the host the trip day's UTC ymd, whatever the device zone.
@Suite("Activity Reservation Bridge Date Tests", .serialized)
struct ActivityReservationBridgeDateTests {

    private func reservationDate(for day: Date) -> String? {
        let bridge = TripianNavigateBridge.shared
        var captured: TripianNavigateParams?
        bridge.onNavigate = { captured = $0 }
        bridge.trpCoreKitDidRequestActivityReservation(activityId: "123", date: day)
        bridge.onNavigate = nil
        return captured?.date
    }

    @Test func reservationDateIsTheTripDayUtcYmd() {
        #expect(reservationDate(for: CityDayClock.tripDay(fromYMD: "2026-06-15")!) == "2026-06-15")
        #expect(reservationDate(for: CityDayClock.tripDay(fromYMD: "2026-01-01")!) == "2026-01-01")
        #expect(reservationDate(for: utc("2026-06-15T23:30:00Z")) == "2026-06-15")
    }

    @Test func reservationTypeIsAvailability() {
        let bridge = TripianNavigateBridge.shared
        var type: String?
        bridge.onNavigate = { type = $0.type }
        bridge.trpCoreKitDidRequestActivityReservation(activityId: "123", date: utc("2026-06-15T00:00:00Z"))
        bridge.onNavigate = nil
        #expect(type == TripianNavigateBridge.typeActivityReservation)
    }
}

/// Reports the zone the test process runs in so a log line proves `TEST_RUNNER_TZ` took effect.
@Suite("Round 7e Zone Report")
struct Round7eZoneReport {
    @Test func printsTheProcessZone() {
        print("R7E_TZ_PROOF zone=\(TimeZone.current.identifier)")
    }
}

/// Four-combination matrix: path 1 and path 2 of the date boundaries, run under whichever device zone the runner uses.
@MainActor
@Suite("Trip Day Mapping Matrix Tests")
struct TripDayMappingMatrixTests {

    private func makeViewModel(_ timeline: TRPTimeline, now: Date = utc("2026-06-15T22:30:00Z")) -> TRPTimelineItineraryViewModel {
        let viewModel = TRPTimelineItineraryViewModel(timeline: timeline)
        viewModel.currentDate = { now }
        viewModel.hasLoadedData = false
        viewModel.processTimelineData()
        return viewModel
    }

    @Test func pathOneKeysItsDaysByTheirUtcDate() {
        let viewModel = makeViewModel(pathOneTimeline())
        #expect(viewModel.allTripDates.map { CityDayClock.dayKey($0) } == ["2026-06-15", "2026-06-16", "2026-06-17"])
    }

    @Test func pathTwoKeysItsDaysByTheirUtcDate() {
        let viewModel = makeViewModel(pathTwoTimeline())
        #expect(viewModel.allTripDates.map { CityDayClock.dayKey($0) } == ["2026-06-15", "2026-06-16", "2026-06-17"])
    }

    @Test func pathTwoBoundariesAreUtcMidnight() {
        let viewModel = makeViewModel(pathTwoTimeline())
        let boundaries = viewModel.getTimelineDateBoundaries()
        #expect(boundaries?.startDate == utc("2026-06-15T00:00:00Z"))
        #expect(boundaries?.endDate == utc("2026-06-17T00:00:00Z"))
    }

    @Test func pathOneFillsItemsOnEveryDayThatHasOne() {
        let viewModel = makeViewModel(pathOneTimeline())
        let merged = try! #require(viewModel.mergedTimeline)
        #expect(merged.items(for: viewModel.allTripDates[0]).count == 1)
        #expect(merged.items(for: viewModel.allTripDates[1]).isEmpty)
        #expect(merged.items(for: viewModel.allTripDates[2]).count == 1)
    }

    @Test func pathTwoFillsItemsOnEveryDay() {
        let viewModel = makeViewModel(pathTwoTimeline())
        let merged = try! #require(viewModel.mergedTimeline)
        for day in viewModel.allTripDates {
            #expect(merged.items(for: day).count == 1, "day \(CityDayClock.dayKey(day))")
        }
    }

    @Test func pathOneSelectsTheCityTodayOnTheCityClock() {
        let viewModel = makeViewModel(pathOneTimeline())
        #expect(viewModel.selectedDayKey() == "2026-06-16")
    }

    @Test func pathTwoSelectsTheCityTodayOnTheCityClock() {
        let viewModel = makeViewModel(pathTwoTimeline())
        #expect(viewModel.selectedDayKey() == "2026-06-16")
        #expect(viewModel.displayItems.flatMap { $0.items }.count == 1)
    }

    @Test func computeInitialSelectedDayIndexUsesTheInjectedNowOnTheCityClock() {
        let viewModel = makeViewModel(pathTwoTimeline(), now: utc("2026-06-15T10:00:00Z"))
        #expect(viewModel.computeInitialSelectedDayIndex() == 0)
        viewModel.currentDate = { utc("2026-06-15T22:30:00Z") }
        #expect(viewModel.computeInitialSelectedDayIndex() == 1)
        viewModel.currentDate = { utc("2026-06-17T21:30:00Z") }
        #expect(viewModel.computeInitialSelectedDayIndex() == 2)
        viewModel.currentDate = { utc("2026-05-01T00:00:00Z") }
        #expect(viewModel.computeInitialSelectedDayIndex() == 0)
        viewModel.currentDate = { utc("2026-09-01T00:00:00Z") }
        #expect(viewModel.computeInitialSelectedDayIndex() == 2)
    }

    @Test func plannedTimeSlotsAndConflictsAreKeyedByDayKey() {
        let viewModel = makeViewModel(pathTwoTimeline())
        #expect(Set(viewModel.plannedTimeSlotsByDay().keys) == ["2026-06-15", "2026-06-16", "2026-06-17"])
    }

    @Test func dayStripLabelsFollowTheTripDays() {
        let viewModel = makeViewModel(pathTwoTimeline())
        let labels = viewModel.getDays()
        #expect(labels.count == 3)
        #expect(labels[0].hasSuffix("15/06"))
        #expect(labels[1].hasSuffix("16/06"))
        #expect(labels[2].hasSuffix("17/06"))
        if TRPClient.getLanguage() == "en" {
            #expect(labels[0] == "Monday 15/06")
        }
    }

    @Test func buildFlatSectionsLandsTheSelectedDaysRowsOnThatTripDay() {
        let viewModel = makeViewModel(pathTwoTimeline())
        viewModel.selectedDayIndex = 2
        viewModel.updateDisplayItems()
        viewModel.buildFlatSections()
        let items = viewModel.flatSections.flatMap { $0.items }
        #expect(items.count == 1)
        #expect(items.first?.segment.startDate?.hasPrefix("2026-06-17") == true)
        #expect(!viewModel.flatSections.flatMap { $0.rows }.isEmpty)
    }

    @Test func buildFlatSectionsIsEmptyOnADayWithoutItems() {
        let viewModel = makeViewModel(pathOneTimeline())
        viewModel.selectedDayIndex = 1
        viewModel.updateDisplayItems()
        viewModel.buildFlatSections()
        #expect(viewModel.flatSections.isEmpty)
    }
}

/// Trip-day labels never move with the device zone.
@Suite("Trip Day Label Tests")
struct TripDayLabelTests {

    @Test func weekdayWithDayMonthReadsTheTripDay() {
        let day = CityDayClock.tripDay(fromYMD: "2026-06-15")!
        #expect(day.weekdayWithDayMonth().hasSuffix("15/06"))
    }

    @Test func formatDayMonthReadsTheTripDay() {
        let day = CityDayClock.tripDay(fromYMD: "2026-06-15")!
        #expect(TRPDateHelper.formatDayMonth(day).hasSuffix("15/06"))
    }
}

/// A reused step cell must not keep the previous step's time on its badge.
@MainActor
@Suite("Activity Step Cell Badge Reuse Tests")
struct ActivityStepCellBadgeReuseTests {

    private func labelTexts(in view: UIView) -> [String] {
        var texts: [String] = []
        if let label = view as? UILabel, let text = label.text { texts.append(text) }
        for subview in view.subviews { texts += labelTexts(in: subview) }
        return texts
    }

    private func timedStep() -> TRPTimelineStep {
        let poi = TRPTimelineMockData.getMockTimeline().plans!.flatMap { $0.steps }.first { $0.poi != nil }!.poi!
        return TRPTimelineStep(id: 1, poi: poi, score: nil, planId: "1", scoreDetails: [], order: 0,
                               startDateTimes: "2026-06-15 10:00:00", endDateTimes: "2026-06-15 11:30:00",
                               stepType: "poi", attention: nil, alternatives: [], warningMessage: [])
    }

    @Test func configureShowsTheStepTimeOnTheBadge() {
        let cell = TRPTimelineActivityStepCell(style: .default, reuseIdentifier: nil)
        cell.configure(with: timedStep(), order: 1)
        #expect(labelTexts(in: cell.contentView).contains("10:00 - 11:30"))
    }

    @Test func prepareForReuseClearsTheBadgeTime() {
        let cell = TRPTimelineActivityStepCell(style: .default, reuseIdentifier: nil)
        cell.configure(with: timedStep(), order: 1)
        cell.prepareForReuse()
        let texts = labelTexts(in: cell.contentView)
        #expect(!texts.contains("10:00 - 11:30"))
        #expect(!texts.contains { $0.contains("10:00") })
    }

    @Test func configuringAStepWithoutATimeLeavesNoStaleTime() {
        let cell = TRPTimelineActivityStepCell(style: .default, reuseIdentifier: nil)
        cell.configure(with: timedStep(), order: 1)
        var untimed = timedStep()
        untimed.startDateTimes = nil
        untimed.endDateTimes = nil
        cell.configure(with: untimed, order: 2)
        #expect(!labelTexts(in: cell.contentView).contains { $0.contains("10:00") })
    }
}
