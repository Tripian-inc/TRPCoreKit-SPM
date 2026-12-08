import XCTest
import UIKit
import TRPFoundationKit
@testable import TRPCoreKit

/// Round 3: deferred loader hide, start-only reservation time text and the grey-day explanation.
final class AddPlanRound3Tests: XCTestCase {

    private let bogotaZone = TimeZone(identifier: "America/Bogota")!
    private let fixedNow = Date(timeIntervalSince1970: 1_773_162_000)

    // MARK: - TRPLottieLoadingVC

    func testHideOnANonPresentedLoaderCompletesImmediately() {
        let loader = TRPLottieLoadingVC()
        var completed = 0
        loader.hide { completed += 1 }
        XCTAssertEqual(completed, 1)
    }

    func testPerformDeferredHideWithNothingPendingDoesNothing() {
        let loader = TRPLottieLoadingVC()
        var completed = 0
        loader.hide { completed += 1 }
        loader.performDeferredHideIfNeeded()
        loader.performDeferredHideIfNeeded()
        XCTAssertEqual(completed, 1)
    }

    // MARK: - TRPMergedTimelineItem.timeRangeString

    private func mergedItem(type: TRPTimelineSegmentType, start: String?, end: String?) -> TRPMergedTimelineItem {
        let segment = TRPTimelineSegment()
        segment.segmentType = type
        segment.startDate = start
        segment.endDate = end
        return TRPMergedTimelineItem(segment: segment, plan: nil, originalSegmentIndex: 0)
    }

    func testReservedActivityWithoutEndShowsOnlyItsStart() {
        let item = mergedItem(type: .reservedActivity, start: "2026-03-10 09:30:00", end: nil)
        XCTAssertEqual(item.timeRangeString, "09:30")
    }

    func testBookedActivityWithoutEndShowsOnlyItsStart() {
        let item = mergedItem(type: .bookedActivity, start: "2026-03-10 09:30:00", end: nil)
        XCTAssertEqual(item.timeRangeString, "09:30")
    }

    func testReservedActivityWithEndEqualToStartShowsOnlyItsStart() {
        let item = mergedItem(type: .reservedActivity, start: "2026-03-10 09:30:00", end: "2026-03-10 09:30:00")
        XCTAssertEqual(item.timeRangeString, "09:30")
    }

    func testReservedActivityWithStartAndEndShowsTheRange() {
        let item = mergedItem(type: .reservedActivity, start: "2026-03-10 09:30:00", end: "2026-03-10 11:00:00")
        XCTAssertEqual(item.timeRangeString, "09:30 - 11:00")
    }

    func testReservedActivityWithNeitherStartNorEndHasNoTimeText() {
        XCTAssertNil(mergedItem(type: .reservedActivity, start: nil, end: nil).timeRangeString)
    }

    func testNonReservationWithoutEndShowsOnlyItsStart() {
        XCTAssertEqual(mergedItem(type: .itinerary, start: "2026-03-10 09:30:00", end: nil).timeRangeString, "09:30")
        XCTAssertEqual(mergedItem(type: .manualPoi, start: "2026-03-10 09:30:00", end: nil).timeRangeString, "09:30")
    }

    // MARK: - TRPTimelineTimeBadgeView

    private func badgeText(for item: TRPMergedTimelineItem) -> String? {
        guard let timeText = item.timeRangeString else { return nil }
        let badge = TRPTimelineTimeBadgeView()
        badge.configure(order: 1, timeText: timeText)
        return badge.allLabels().compactMap(\.text).first { $0.contains("09:30") }
    }

    func testBadgeShowsOnlyStartWhenEndIsEmptyOrEqual() {
        let day = "2026-03-10"
        XCTAssertEqual(badgeText(for: mergedItem(type: .manualPoi, start: "\(day) 09:30:00", end: nil)), "09:30")
        XCTAssertEqual(badgeText(for: mergedItem(type: .manualPoi, start: "\(day) 09:30:00", end: "\(day) 09:30:00")), "09:30")
        XCTAssertEqual(badgeText(for: mergedItem(type: .manualPoi, start: "\(day) 09:30:00", end: "\(day) 11:00:00")), "09:30 - 11:00")
    }

    // MARK: - AddPlanTimeSelectionViewModel.hasUnselectableDays

    private func city() -> TRPCity {
        var city = TRPCity(id: 0, name: "Bogota", coordinate: TRPLocation(lat: 4.7, lon: -74.1))
        city.timezone = "America/Bogota"
        return city
    }

    private func tripDay(_ offset: Int) -> Date {
        var bogota = Calendar(identifier: .gregorian)
        bogota.timeZone = bogotaZone
        let shifted = bogota.date(byAdding: .day, value: offset, to: fixedNow)!
        let parts = bogota.dateComponents([.year, .month, .day], from: shifted)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return utc.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day))!
    }

    private func planData(days: [Date]) -> AddPlanData {
        var data = AddPlanData()
        data.selectedDay = days.first
        data.selectedCity = city()
        data.availableDays = days
        data.tripHash = "hash"
        return data
    }

    private func tour(slots: [TRPTourSlot]) -> TRPTourProduct {
        TRPTourProduct(id: "p1", productId: "p1", cityId: 1, name: "Tour", image: nil, gallery: nil, duration: 60,
                       price: nil, rating: nil, ratingCount: nil, description: nil, webUrl: nil, phone: nil,
                       hours: nil, address: nil, icon: "", coordinate: TRPLocation(lat: 4.7, lon: -74.1),
                       categories: [], tags: [], distance: nil, status: true, offers: [], additionalData: nil,
                       slots: slots)
    }

    private func slot(on day: Date, time: String?) -> TRPTourSlot {
        TRPTourSlot(date: CityDayClock.dayKey(day), time: time, price: nil)
    }

    private func viewModel(days: [Date], slots: [TRPTourSlot],
                           planned: [String: [String]] = [:]) -> AddPlanTimeSelectionViewModel {
        let model = AddPlanTimeSelectionViewModel(tour: tour(slots: slots), planData: planData(days: days),
                                                  plannedActivityIdsByDay: planned)
        model.currentDate = { self.fixedNow }
        return model
    }

    func testNoUnselectableDaysWhenEveryDayHasATimedSlotInTheFuture() {
        let days = [tripDay(1), tripDay(2)]
        let model = viewModel(days: days, slots: days.map { slot(on: $0, time: "10:00") })
        XCTAssertFalse(model.hasUnselectableDays())
    }

    func testFlexibleDayCountsAsSelectable() {
        let days = [tripDay(1), tripDay(2)]
        let model = viewModel(days: days, slots: [slot(on: days[0], time: "10:00"), slot(on: days[1], time: nil)])
        XCTAssertFalse(model.hasUnselectableDays())
    }

    func testPastCityDayMakesDaysUnselectable() {
        let days = [tripDay(-1), tripDay(1)]
        let model = viewModel(days: days, slots: days.map { slot(on: $0, time: "10:00") })
        XCTAssertTrue(model.hasUnselectableDays())
    }

    func testDayWithoutSlotsIsUnselectable() {
        let days = [tripDay(1), tripDay(2)]
        let model = viewModel(days: days, slots: [slot(on: days[0], time: "10:00")])
        XCTAssertTrue(model.hasUnselectableDays())
    }

    func testDayAlreadyHoldingTheActivityIsUnselectable() {
        let days = [tripDay(1), tripDay(2)]
        let planned = [CityDayClock.dayKey(days[1]): ["p1"]]
        let model = viewModel(days: days, slots: days.map { slot(on: $0, time: "10:00") }, planned: planned)
        XCTAssertTrue(model.hasUnselectableDays())
    }

    func testStepEditModeNeverShowsTheExplanation() {
        let timeline = TRPTimelineMockData.getMockTimeline()
        let step = timeline.plans!.first { $0.id == "25459" }!.steps.first { $0.id == 126396 }!
        let days = [tripDay(-1)]
        let model = AddPlanTimeSelectionViewModel(step: step, planData: planData(days: days))
        model.currentDate = { self.fixedNow }
        XCTAssertTrue(model.isStepEditMode)
        XCTAssertFalse(model.hasUnselectableDays())
    }

    // MARK: - Localization

    func testUnavailableDaysInfoKeyAndDefaultText() {
        XCTAssertEqual(AddPlanLocalizationKeys.unavailableDaysInfo, "addPlan.activity.unavailableDaysInfo")
        XCTAssertEqual(AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.unavailableDaysInfo),
                       "Greyed-out days are either unavailable for this activity or already have it in your plan.")
    }
}

private extension UIView {
    func allLabels() -> [UILabel] {
        var result: [UILabel] = (self as? UILabel).map { [$0] } ?? []
        for sub in subviews { result += sub.allLabels() }
        return result
    }
}
