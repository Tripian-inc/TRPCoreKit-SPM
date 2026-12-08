import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private final class TargetDayDelegateSpy: AddPlanPOIListingViewModelDelegate {
    var errors: [Error] = []
    var createdOnDays: [Date?] = []
    var onCreated: (() -> Void)?
    var onError: (() -> Void)?

    func poisDidLoad() {}
    func segmentCreatedSuccessfully() {}
    func segmentCreatedSuccessfully(on day: Date?) {
        createdOnDays.append(day)
        onCreated?()
    }
    func viewModel(dataLoaded: Bool) {}
    func viewModel(error: Error) {
        errors.append(error)
        onError?()
    }
    func viewModel(showPreloader: Bool) {}
    func viewModel(showMessage: String, type: EvrAlertLevel) {}
}

private final class LegacyOnlyDelegate: AddPlanPOIListingViewModelDelegate {
    var legacyCalls = 0
    func poisDidLoad() {}
    func segmentCreatedSuccessfully() { legacyCalls += 1 }
    func viewModel(dataLoaded: Bool) {}
    func viewModel(error: Error) {}
    func viewModel(showPreloader: Bool) {}
    func viewModel(showMessage: String, type: EvrAlertLevel) {}
}

/// Adding a place from the Time sheet's day row targets the picked day for the checks, the request, the local marks and the callbacks,
/// while the listing's own selected day never changes.
/// Days are built around "today" on the Bogota clock; past-start cases need a start at 00:00 and are skipped in the first minute of that day.
@MainActor
@Suite("Add Plan POI Listing Target Day Tests")
struct AddPlanPOIListingTargetDayTests {

    private static let zone = TimeZone(identifier: "America/Bogota")!

    private var city: TRPCity {
        var city = TRPCity(id: 0, name: "Bogota", coordinate: TRPLocation(lat: 4.7, lon: -74.1))
        city.timezone = "America/Bogota"
        return city
    }

    private func day(offset: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Self.zone
        let shifted = calendar.date(byAdding: .day, value: offset, to: Date())!
        let parts = calendar.dateComponents([.year, .month, .day], from: shifted)
        return CityDayClock.tripDay(fromYMD: String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!))!
    }

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
    }

    private func time(on day: Date, _ hour: Int, _ minute: Int = 0) -> Date {
        var parts = CityDayClock.dayCalendar.dateComponents([.year, .month, .day], from: day)
        parts.hour = hour
        parts.minute = minute
        return Calendar.current.date(from: parts)!
    }

    private var cityMinuteIsMidnight: Bool {
        CityDayClock.currentMinute(cityTimeZone: Self.zone) == 0
    }

    private func samplePoi() -> TRPPoi {
        TRPTimelineMockData.getMockTimeline().plans!.flatMap { $0.steps }.first { $0.poi != nil }!.poi!
    }

    private struct Harness {
        let viewModel: AddPlanPOIListingViewModel
        let repository: RecordingTimelineRepository
        let delegate: TargetDayDelegateSpy
    }

    private func makeHarness(listingDay: Date, days: [Date]) -> Harness {
        var data = AddPlanData()
        data.selectedCity = city
        data.selectedDay = listingDay
        data.availableDays = days
        data.tripHash = "hash"
        let viewModel = AddPlanPOIListingViewModel(planData: data, categoryType: .placesOfInterest)
        let repository = RecordingTimelineRepository(recorder: CallRecorder())
        viewModel.timelineRepository = repository
        viewModel.awaitSegmentGeneration = { _, onGenerated in onGenerated() }
        let delegate = TargetDayDelegateSpy()
        viewModel.delegate = delegate
        return Harness(viewModel: viewModel, repository: repository, delegate: delegate)
    }

    private func awaitCallback(_ harness: Harness, _ trigger: () -> Void) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var resumed = false
            let finish = {
                guard !resumed else { return }
                resumed = true
                continuation.resume()
            }
            harness.delegate.onCreated = finish
            harness.delegate.onError = finish
            trigger()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: finish)
        }
    }

    @Test func segmentIsWrittenOnTheTargetDayAndTheCallbackCarriesIt() async throws {
        let listing = day(offset: 3)
        let target = day(offset: 5)
        let harness = makeHarness(listingDay: listing, days: [listing, target])

        await awaitCallback(harness) {
            harness.viewModel.createManualPoiSegment(poi: samplePoi(), startTime: time(9), endTime: time(10, 30), on: target)
        }

        let profile = try #require(harness.repository.createEditCalls.first)
        #expect(profile.startDate == "\(CityDayClock.dayKey(target)) 09:00")
        #expect(profile.endDate == "\(CityDayClock.dayKey(target)) 10:30")
        #expect(harness.delegate.createdOnDays.count == 1)
        #expect(harness.delegate.createdOnDays.first.flatMap { $0 }.map(CityDayClock.dayKey) == CityDayClock.dayKey(target))
        #expect(harness.delegate.errors.isEmpty)
    }

    @Test func addedMarksLandOnTheTargetDayOnly() async {
        let listing = day(offset: 3)
        let target = day(offset: 5)
        let harness = makeHarness(listingDay: listing, days: [listing, target])
        let poi = samplePoi()

        await awaitCallback(harness) {
            harness.viewModel.createManualPoiSegment(poi: poi, startTime: time(9), endTime: time(10), on: target)
        }

        #expect(harness.viewModel.isPlanned(poi, on: target))
        #expect(!harness.viewModel.isPlanned(poi, on: listing))
        #expect(!harness.viewModel.isPlannedOnSelectedDay(poi))
        #expect(harness.viewModel.isPlannedOnAnyDay(poi))
        #expect(harness.viewModel.timeSlotsByDay[CityDayClock.dayKey(target)]?.count == 1)
        #expect(harness.viewModel.timeSlotsByDay[CityDayClock.dayKey(listing)] == nil)
    }

    @Test func listingSelectedDayNeverChanges() async {
        let listing = day(offset: 3)
        let target = day(offset: 5)
        let harness = makeHarness(listingDay: listing, days: [listing, target])

        await awaitCallback(harness) {
            harness.viewModel.createManualPoiSegment(poi: samplePoi(), startTime: time(9), endTime: time(10), on: target)
        }

        #expect(harness.viewModel.getSelectedDay().map(CityDayClock.dayKey) == CityDayClock.dayKey(listing))
    }

    @Test func withoutATargetDayTheListingDayIsUsed() async throws {
        let listing = day(offset: 3)
        let harness = makeHarness(listingDay: listing, days: [listing])
        let poi = samplePoi()

        await awaitCallback(harness) {
            harness.viewModel.createManualPoiSegment(poi: poi, startTime: time(9), endTime: time(10))
        }

        let profile = try #require(harness.repository.createEditCalls.first)
        #expect(profile.startDate == "\(CityDayClock.dayKey(listing)) 09:00")
        #expect(harness.viewModel.isPlanned(poi, on: listing))
        #expect(harness.delegate.createdOnDays.first.flatMap { $0 }.map(CityDayClock.dayKey) == CityDayClock.dayKey(listing))
    }

    @Test func failedCreateMarksNothingAndSendsNoSuccessCallback() async {
        let listing = day(offset: 3)
        let target = day(offset: 5)
        let harness = makeHarness(listingDay: listing, days: [listing, target])
        harness.repository.createEditResult = .failure(GeneralError.customMessage("boom"))
        let poi = samplePoi()

        await awaitCallback(harness) {
            harness.viewModel.createManualPoiSegment(poi: poi, startTime: time(9), endTime: time(10), on: target)
        }

        #expect(harness.delegate.errors.count == 1)
        #expect(harness.delegate.createdOnDays.isEmpty)
        #expect(!harness.viewModel.isPlanned(poi, on: target))
    }

    @Test func pastStartIsJudgedOnTheTargetDayNotTheListingDay() throws {
        try #require(!cityMinuteIsMidnight)
        let listingInFuture = day(offset: 3)
        let today = day(offset: 0)
        let harness = makeHarness(listingDay: listingInFuture, days: [listingInFuture, today])

        harness.viewModel.createManualPoiSegment(poi: samplePoi(), startTime: time(0), endTime: time(1), on: today)

        #expect(harness.delegate.errors.count == 1)
        #expect(harness.delegate.errors.first is AddPlanStartInPastError)
        #expect(harness.repository.createEditCalls.isEmpty)
    }

    @Test func aStartPastOnTheListingDayIsAcceptedWhenTheTargetDayIsInTheFuture() async throws {
        try #require(!cityMinuteIsMidnight)
        let today = day(offset: 0)
        let target = day(offset: 4)
        let harness = makeHarness(listingDay: today, days: [today, target])

        await awaitCallback(harness) {
            harness.viewModel.createManualPoiSegment(poi: samplePoi(), startTime: time(0), endTime: time(1), on: target)
        }

        #expect(harness.delegate.errors.isEmpty)
        #expect(harness.repository.createEditCalls.count == 1)
    }

    @Test func scheduleWarningUsesTheTargetDaysSlotsNotTheListingDays() async {
        let listing = day(offset: 3)
        let target = day(offset: 5)
        let harness = makeHarness(listingDay: listing, days: [listing, target])
        let viewModel = harness.viewModel
                viewModel.timeSlotsByDay[CityDayClock.dayKey(target)] = [
            PlannedTimeSlot(id: "other", title: "Other", start: time(on: target, 10), end: time(on: target, 11), coordinate: nil)
        ]

        #expect(viewModel.makeScheduleWarningSource(for: samplePoi(), on: listing) == nil)
        #expect(viewModel.makeScheduleWarningSource(for: samplePoi()) == nil)
        let source = viewModel.makeScheduleWarningSource(for: samplePoi(), on: target)
        #expect(source != nil)

        source?.timeRangeSelectionChanged(from: time(10, 15), to: time(10, 45))
        let overlapping: String? = await withCheckedContinuation { continuation in
            source?.resolveWarningText { continuation.resume(returning: $0) }
        }
        #expect(overlapping != nil)

        source?.timeRangeSelectionChanged(from: time(12), to: time(13))
        let clear: String? = await withCheckedContinuation { continuation in
            source?.resolveWarningText { continuation.resume(returning: $0) }
        }
        #expect(clear == nil)
    }

    @Test func scheduleWarningWithoutADayFallsBackToTheListingDay() {
        let listing = day(offset: 3)
        let harness = makeHarness(listingDay: listing, days: [listing])
        harness.viewModel.timeSlotsByDay[CityDayClock.dayKey(listing)] = [
            PlannedTimeSlot(id: "other", title: "Other", start: time(on: listing, 10), end: time(on: listing, 11), coordinate: nil)
        ]

        #expect(harness.viewModel.makeScheduleWarningSource(for: samplePoi()) != nil)
    }

    @Test func duplicateLookupIsPerDay() {
        let listing = day(offset: 3)
        let target = day(offset: 5)
        let harness = makeHarness(listingDay: listing, days: [listing, target])
        let poi = samplePoi()
        harness.viewModel.poiIdsByDay[CityDayClock.dayKey(target)] = [poi.id]

        #expect(harness.viewModel.isPlanned(poi, on: target))
        #expect(!harness.viewModel.isPlanned(poi, on: listing))
    }

    @Test func dayPickerCityFollowsThePlannedCityResolverAndFallsBackToTheSelectedCity() {
        let listing = day(offset: 3)
        let harness = makeHarness(listingDay: listing, days: [listing])
        #expect(harness.viewModel.cityForDayPicker(on: listing)?.name == "Bogota")

        var other = TRPCity(id: 0, name: "Lima", coordinate: TRPLocation(lat: -12, lon: -77))
        other.timezone = "America/Lima"
        harness.viewModel.plannedCityForDay = { _ in other }

        #expect(harness.viewModel.cityForDayPicker(on: listing)?.name == "Lima")
    }

    @Test func delegateWithoutTheDayCallbackStillGetsTheLegacySuccessCall() async {
        let listing = day(offset: 3)
        let target = day(offset: 5)
        let harness = makeHarness(listingDay: listing, days: [listing, target])
        let legacy = LegacyOnlyDelegate()
        harness.viewModel.delegate = legacy

        harness.viewModel.createManualPoiSegment(poi: samplePoi(), startTime: time(9), endTime: time(10), on: target)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { continuation.resume() }
        }

        #expect(legacy.legacyCalls == 1)
    }

    @Test func addedToastNamesTheTargetDay() {
        let target = day(offset: 5)
        let message = AddPlanPOIListingVC.addedToastMessage(activityName: "Museum", day: target)

        #expect(message.contains("Museum"))
        #expect(message.contains(target.weekdayWithDayMonth()))
    }

    @Test func addedToastWithoutADayHasNoDayLabel() {
        let message = AddPlanPOIListingVC.addedToastMessage(activityName: "Museum", day: nil)
        #expect(message.contains("Museum"))
        #expect(!message.contains("%"))
    }

    @Test func dayPickerOffersAllTripDaysAndOpensOnTheIncomingDay() throws {
        let days = [day(offset: 1), day(offset: 2), day(offset: 3)]
        let harness = makeHarness(listingDay: days[1], days: days)
        let viewController = AddPlanPOIListingVC()
        viewController.viewModel = harness.viewModel

        let configuration = try #require(viewController.makeDayPicker(for: samplePoi()))

        #expect(configuration.days.count == 3)
        #expect(configuration.initialIndex == 1)
        #expect(CityDayClock.dayKey(configuration.initialDay) == CityDayClock.dayKey(days[1]))
    }

    @Test func dayPickerDuplicateAndScheduleLookupsUseTheViewModelPerDay() throws {
        let days = [day(offset: 1), day(offset: 2)]
        let harness = makeHarness(listingDay: days[0], days: days)
        let poi = samplePoi()
        harness.viewModel.poiIdsByDay[CityDayClock.dayKey(days[1])] = [poi.id]
        harness.viewModel.timeSlotsByDay[CityDayClock.dayKey(days[1])] = [
            PlannedTimeSlot(id: "other", title: "Other", start: time(on: days[1], 10), end: time(on: days[1], 11), coordinate: nil)
        ]
        let viewController = AddPlanPOIListingVC()
        viewController.viewModel = harness.viewModel

        let configuration = try #require(viewController.makeDayPicker(for: poi))

        #expect(!configuration.isAlreadyPlanned(days[0]))
        #expect(configuration.isAlreadyPlanned(days[1]))
        #expect(configuration.scheduleWarningSource(days[0]) == nil)
        #expect(configuration.scheduleWarningSource(days[1]) != nil)
    }

    @Test func dayPickerIsAbsentWhenThereIsNoSelectedDay() {
        var data = AddPlanData()
        data.selectedCity = city
        data.availableDays = [day(offset: 1)]
        let viewController = AddPlanPOIListingVC()
        viewController.viewModel = AddPlanPOIListingViewModel(planData: data, categoryType: .placesOfInterest)

        #expect(viewController.makeDayPicker(for: samplePoi()) == nil)
    }
}
