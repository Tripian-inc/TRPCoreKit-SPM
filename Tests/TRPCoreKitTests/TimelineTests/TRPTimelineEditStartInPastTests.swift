import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

private final class PastStartDelegateSpy: TRPTimelineItineraryViewModelDelegate {
    var errors: [Error] = []
    var lottieShowCount = 0
    var preloaderShowCount = 0

    func timelineItineraryViewModel(didUpdateTimeline: Bool) {}
    func timelineItineraryViewModel(noCitiesAvailable: Bool) {}
    func timelineItineraryViewModel(someCitiesUnavailable cityNames: [String]) {}
    func timelineItineraryViewModel(showLottieLoading: Bool, textMode: LottieLoadingTextMode) { preloaderShowCount += 1 }

    func viewModel(error: Error) { errors.append(error) }

    func viewModel(showLottie presentation: LottieLoaderPresentation, textMode: LottieLoadingTextMode, completion: (() -> Void)?) {
        lottieShowCount += 1
        completion?()
    }

    func viewModel(hideLottie presentation: LottieLoaderPresentation, completion: (() -> Void)?) {
        completion?()
    }
}

/// Time edits on the timeline refuse a new start that is already behind the item's city clock and send nothing.
/// The mock trip's days are 2025-12-07 to 2025-12-11; the clock is fixed, so results do not depend on the device zone.
final class TRPTimelineEditStartInPastTests: XCTestCase {

    private let bogota = TimeZone(identifier: "America/Bogota")!
    private let istanbul = TimeZone(identifier: "Europe/Istanbul")!

    private func instant(_ ymd: String, _ hour: Int, _ minute: Int, in zone: TimeZone) -> Date {
        let parts = ymd.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour, minute: minute))!
    }

    private func makeTimeline(timezone: String?) -> TRPTimeline {
        var timeline = TRPTimelineMockData.getMockTimeline()
        timeline.city.timezone = timezone
        if var plans = timeline.plans {
            for index in plans.indices { plans[index].city?.timezone = timezone }
            timeline.plans = plans
        }
        for segment in timeline.tripProfile?.segments ?? [] { segment.city?.timezone = timezone }
        for segment in timeline.segments ?? [] { segment.city?.timezone = timezone }
        return timeline
    }

    private func makeViewModel(timezone: String? = "America/Bogota", now: Date)
        -> (TRPTimelineItineraryViewModel, RecordingTimelineRepository, RecordingStepRepository, PastStartDelegateSpy) {
        let viewModel = TRPTimelineItineraryViewModel(timeline: makeTimeline(timezone: timezone))
        viewModel.currentDate = { now }
        let recorder = CallRecorder()
        let repository = RecordingTimelineRepository(recorder: recorder)
        repository.fetchTimelineResult = .success(viewModel.timeline!)
        let stepRepository = RecordingStepRepository(recorder: recorder)
        viewModel.timelineRepository = repository
        viewModel.timelineModeUseCases = TRPTimelineModeUseCases(
            timelineRepository: repository,
            planRepository: MockTimelinePlanRepository(),
            stepRepository: stepRepository,
            timelineModelRepository: MockTimelineModelRepository(),
            poiRepository: MockPoiRepository()
        )
        let spy = PastStartDelegateSpy()
        viewModel.delegate = spy
        return (viewModel, repository, stepRepository, spy)
    }

    private func step(in viewModel: TRPTimelineItineraryViewModel) -> TRPTimelineStep {
        viewModel.timeline!.plans!.first { $0.id == "25459" }!.steps.first { $0.id == 126396 }!
    }

    private func segment(in viewModel: TRPTimelineItineraryViewModel) -> TRPTimelineSegment {
        viewModel.timeline!.tripProfile!.segments.first { $0.title == "Gothic Quarter Deep Dive" }!
    }

    private func assertStartInPast(_ error: Error?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(error is AddPlanStartInPastError, "expected AddPlanStartInPastError, got \(String(describing: error))", file: file, line: line)
    }

    // MARK: - isEditedStartInPast

    func testStartBeforeTheCityClockOnTheSavedDayIsInThePast() {
        let (viewModel, _, _, _) = makeViewModel(now: instant("2025-12-07", 12, 0, in: bogota))
        XCTAssertTrue(viewModel.isEditedStartInPast("11:59", savedDateTime: "2025-12-07 16:00:00", preferredCity: nil))
    }

    func testStartAtTheCurrentCityMinuteIsNotInThePast() {
        let (viewModel, _, _, _) = makeViewModel(now: instant("2025-12-07", 12, 0, in: bogota))
        XCTAssertFalse(viewModel.isEditedStartInPast("12:00", savedDateTime: "2025-12-07 16:00:00", preferredCity: nil))
    }

    func testAnyStartOnADayAlreadyPastInTheCityIsInThePast() {
        let (viewModel, _, _, _) = makeViewModel(now: instant("2025-12-08", 8, 0, in: bogota))
        XCTAssertTrue(viewModel.isEditedStartInPast("23:30", savedDateTime: "2025-12-07 16:00:00", preferredCity: nil))
    }

    func testAnyStartOnAFutureDayIsNotInThePast() {
        let (viewModel, _, _, _) = makeViewModel(now: instant("2025-12-07", 23, 0, in: bogota))
        XCTAssertFalse(viewModel.isEditedStartInPast("00:00", savedDateTime: "2025-12-08 09:00:00", preferredCity: nil))
    }

    func testDecisionFollowsTheCityZoneNotTheDeviceZone() {
        let now = instant("2025-12-07", 12, 0, in: bogota)
        let (bogotaModel, _, _, _) = makeViewModel(timezone: "America/Bogota", now: now)
        let (istanbulModel, _, _, _) = makeViewModel(timezone: "Europe/Istanbul", now: now)
        XCTAssertFalse(bogotaModel.isEditedStartInPast("16:00", savedDateTime: "2025-12-07 16:00:00", preferredCity: nil))
        XCTAssertTrue(istanbulModel.isEditedStartInPast("16:00", savedDateTime: "2025-12-07 16:00:00", preferredCity: nil))
    }

    func testPreferredCityWithATimezoneOverridesTheTripCity() {
        let now = instant("2025-12-07", 12, 0, in: bogota)
        let (viewModel, _, _, _) = makeViewModel(timezone: "America/Bogota", now: now)
        var istanbulCity = TRPCity(id: 0, name: "Istanbul", coordinate: TRPLocation(lat: 41, lon: 29))
        istanbulCity.timezone = "Europe/Istanbul"
        XCTAssertTrue(viewModel.isEditedStartInPast("16:00", savedDateTime: "2025-12-07 16:00:00", preferredCity: istanbulCity))
    }

    func testMalformedInputsAreNotInThePast() {
        let (viewModel, _, _, _) = makeViewModel(now: instant("2025-12-20", 12, 0, in: bogota))
        XCTAssertFalse(viewModel.isEditedStartInPast("soon", savedDateTime: "2025-12-07 16:00:00", preferredCity: nil))
        XCTAssertFalse(viewModel.isEditedStartInPast("10:00", savedDateTime: nil, preferredCity: nil))
        XCTAssertFalse(viewModel.isEditedStartInPast("10:00", savedDateTime: "not a date", preferredCity: nil))
    }

    // MARK: - updateStepTime

    func testStepTimeWithAPastStartIsRejectedWithoutSendingAnything() {
        let (viewModel, repository, stepRepository, spy) = makeViewModel(now: instant("2025-12-07", 12, 0, in: bogota))
        var result: Result<TRPTimelineStep, Error>?

        viewModel.updateStepTime(step: step(in: viewModel), startTime: "11:00", endTime: "12:30") { result = $0 }

        guard case .failure(let error)? = result else { return XCTFail("expected a synchronous failure") }
        assertStartInPast(error)
        XCTAssertEqual(spy.errors.count, 1)
        assertStartInPast(spy.errors.first)
        XCTAssertTrue(repository.callOrder.isEmpty)
        XCTAssertTrue(stepRepository.editedSteps.isEmpty)
        XCTAssertEqual(spy.lottieShowCount, 0)
    }

    func testStepTimeOnAWholePastDayIsRejected() {
        let (viewModel, repository, stepRepository, spy) = makeViewModel(now: instant("2025-12-08", 8, 0, in: bogota))
        var result: Result<TRPTimelineStep, Error>?

        viewModel.updateStepTime(step: step(in: viewModel), startTime: "23:00", endTime: "23:30") { result = $0 }

        guard case .failure(let error)? = result else { return XCTFail("expected a synchronous failure") }
        assertStartInPast(error)
        XCTAssertEqual(spy.errors.count, 1)
        XCTAssertTrue(repository.callOrder.isEmpty)
        XCTAssertTrue(stepRepository.editedSteps.isEmpty)
    }

    func testStepTimeWithAFutureStartPassesTheGuardAndIsSent() {
        let (viewModel, _, stepRepository, spy) = makeViewModel(now: instant("2025-12-07", 12, 0, in: bogota))
        let target = step(in: viewModel)
        stepRepository.editResult = .success(target)
        let done = expectation(description: "updateStepTime")

        viewModel.updateStepTime(step: target, startTime: "13:00", endTime: "14:00") { result in
            guard case .success = result else { return XCTFail("expected success") }
            done.fulfill()
        }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(stepRepository.editedSteps.map { $0.stepId }, [target.id])
        XCTAssertTrue(spy.errors.isEmpty)
    }

    func testStepTimeStartedExactlyNowPassesTheGuard() {
        let (viewModel, _, stepRepository, _) = makeViewModel(now: instant("2025-12-07", 12, 0, in: bogota))
        let target = step(in: viewModel)
        stepRepository.editResult = .success(target)
        let done = expectation(description: "updateStepTime")

        viewModel.updateStepTime(step: target, startTime: "12:00", endTime: "13:00") { result in
            guard case .success = result else { return XCTFail("expected success") }
            done.fulfill()
        }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(stepRepository.editedSteps.count, 1)
    }

    func testStepCityClockDecidesWhenDeviceAndCityZonesDiffer() {
        let now = instant("2025-12-07", 12, 0, in: bogota)
        let (istanbulModel, _, istanbulSteps, istanbulSpy) = makeViewModel(timezone: "Europe/Istanbul", now: now)

        istanbulModel.updateStepTime(step: step(in: istanbulModel), startTime: "15:30", endTime: "17:00") { _ in }

        XCTAssertEqual(istanbulSpy.errors.count, 1)
        XCTAssertTrue(istanbulSteps.editedSteps.isEmpty)
    }

    // MARK: - updateSegmentTime

    func testSegmentTimeWithAPastStartIsRejectedWithoutSendingAnything() {
        let (viewModel, repository, _, spy) = makeViewModel(now: instant("2025-12-07", 12, 0, in: bogota))
        let target = segment(in: viewModel)
        let day = TRPDateHelper.extractDateOnly(from: target.startDate)!
        let now = instant(day, 12, 0, in: bogota)
        viewModel.currentDate = { now }
        var result: Result<Bool, Error>?

        viewModel.updateSegmentTime(segment: target, startTime: "08:00", endTime: "10:00") { result = $0 }

        guard case .failure(let error)? = result else { return XCTFail("expected a synchronous failure") }
        assertStartInPast(error)
        XCTAssertEqual(spy.errors.count, 1)
        assertStartInPast(spy.errors.first)
        XCTAssertTrue(repository.createEditCalls.isEmpty)
        XCTAssertEqual(spy.lottieShowCount, 0)
    }

    func testSegmentTimeOnAWholePastDayIsRejected() {
        let (viewModel, repository, _, spy) = makeViewModel(now: instant("2030-01-01", 0, 0, in: bogota))

        viewModel.updateSegmentTime(segment: segment(in: viewModel), startTime: "23:00", endTime: "23:30") { result in
            guard case .failure(let error) = result else { return XCTFail("expected failure") }
            self.assertStartInPast(error)
        }

        XCTAssertEqual(spy.errors.count, 1)
        XCTAssertTrue(repository.createEditCalls.isEmpty)
    }

    func testSegmentTimeWithAFutureStartPassesTheGuardAndIsSent() {
        let (viewModel, repository, _, spy) = makeViewModel(now: instant("2025-12-01", 12, 0, in: bogota))
        let done = expectation(description: "updateSegmentTime")

        viewModel.updateSegmentTime(segment: segment(in: viewModel), startTime: "09:00", endTime: "22:00") { result in
            guard case .success = result else { return XCTFail("expected success") }
            done.fulfill()
        }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(repository.createEditCalls.count, 1)
        XCTAssertTrue(spy.errors.isEmpty)
    }

    func testSegmentCityClockDecidesWhenDeviceAndCityZonesDiffer() {
        let (viewModel, repository, _, spy) = makeViewModel(timezone: "Europe/Istanbul",
                                                            now: instant("2025-12-07", 12, 0, in: bogota))
        let target = segment(in: viewModel)
        let day = TRPDateHelper.extractDateOnly(from: target.startDate)!
        viewModel.currentDate = { self.instant(day, 12, 0, in: self.bogota) }
        let istanbulMinute = CityDayClock.currentMinute(cityTimeZone: istanbul, now: viewModel.currentDate())
        XCTAssertEqual(istanbulMinute, 20 * 60)

        viewModel.updateSegmentTime(segment: target, startTime: "19:00", endTime: "21:00") { _ in }

        XCTAssertEqual(spy.errors.count, 1)
        XCTAssertTrue(repository.createEditCalls.isEmpty)
    }

    // MARK: - Smart recommendations

    func testSmartRecommendationOnAPastDayIsRejectedWithoutShowingTheLoader() {
        let (viewModel, repository, _, spy) = makeViewModel(now: Date())
        var city = TRPCity(id: 0, name: "Bogota", coordinate: TRPLocation(lat: 4.7, lon: -74.1))
        city.timezone = "America/Bogota"
        var data = AddPlanData()
        data.selectedCity = city
        data.selectedDay = CityDayClock.tripDay(fromYMD: "2020-01-01")
        data.startTime = Date()
        data.endTime = Date().addingTimeInterval(3600)
        data.startingPointLocation = TRPLocation(lat: 4.7, lon: -74.1)
        data.travelers = 1

        viewModel.createSmartRecommendationSegment(from: data)

        XCTAssertEqual(spy.errors.count, 1)
        XCTAssertEqual(spy.errors.first?.localizedDescription,
                       AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.pastTimesUnavailable))
        XCTAssertEqual(spy.preloaderShowCount, 0)
        XCTAssertTrue(repository.createEditCalls.isEmpty)
    }

    // MARK: - tripDay(ofDateTime:) and timeReferenceCity

    func testTripDayOfDateTimeReturnsTheMatchingTripDay() {
        let (viewModel, _, _, _) = makeViewModel(now: Date())
        let expected = viewModel.getDayDates().first { CityDayClock.isTripDay($0, ymd: "2025-12-09") }
        XCTAssertNotNil(expected)
        XCTAssertEqual(viewModel.tripDay(ofDateTime: "2025-12-09 14:30:00"), expected)
    }

    func testTripDayOfDateTimeBuildsTheDayWhenItIsOutsideTheTrip() {
        let (viewModel, _, _, _) = makeViewModel(now: Date())
        XCTAssertEqual(viewModel.tripDay(ofDateTime: "2031-05-04 10:00"), CityDayClock.tripDay(fromYMD: "2031-05-04"))
    }

    func testTripDayOfDateTimeIsNilForMissingOrMalformedText() {
        let (viewModel, _, _, _) = makeViewModel(now: Date())
        XCTAssertNil(viewModel.tripDay(ofDateTime: nil))
        XCTAssertNil(viewModel.tripDay(ofDateTime: "tomorrow"))
        XCTAssertNil(viewModel.tripDay(ofDateTime: "2026-02-30 10:00"))
    }

    func testTimeReferenceCityPrefersTheCityWithATimezone() {
        let (viewModel, _, _, _) = makeViewModel(timezone: nil, now: Date())
        var preferred = TRPCity(id: 0, name: "Bogota", coordinate: TRPLocation(lat: 4.7, lon: -74.1))
        preferred.timezone = "America/Bogota"
        let day = CityDayClock.tripDay(fromYMD: "2025-12-07")
        XCTAssertEqual(viewModel.timeReferenceCity(preferred: preferred, on: day)?.name, "Bogota")
    }

    func testTimeReferenceCityFallsBackToTheCityPlannedForTheDay() {
        let (viewModel, _, _, _) = makeViewModel(timezone: nil, now: Date())
        viewModel.destinationItems = [TRPSegmentDestinationItem(title: "Madrid", coordinate: "40.4,-3.7", cityId: 308, dates: ["2025-12-09"])]
        let preferred = TRPCity(id: 0, name: "Nowhere", coordinate: TRPLocation(lat: 0, lon: 0))
        let day = CityDayClock.tripDay(fromYMD: "2025-12-09")
        XCTAssertEqual(viewModel.timeReferenceCity(preferred: preferred, on: day)?.id, 308)
    }

    func testTimeReferenceCityFallsBackToTheFirstTripCityWithoutAMappingOrDay() {
        let (viewModel, _, _, _) = makeViewModel(timezone: nil, now: Date())
        let preferred = TRPCity(id: 0, name: "Nowhere", coordinate: TRPLocation(lat: 0, lon: 0))
        XCTAssertEqual(viewModel.timeReferenceCity(preferred: preferred, on: nil)?.id, viewModel.getCities().first?.id)
        XCTAssertEqual(viewModel.timeReferenceCity(preferred: nil, on: nil)?.id, viewModel.getCities().first?.id)
    }

    func testTripCityWithIdResolvesOnlyKnownIds() {
        let (viewModel, _, _, _) = makeViewModel(now: Date())
        XCTAssertEqual(viewModel.tripCity(withId: 109)?.name, "Barcelona")
        XCTAssertNil(viewModel.tripCity(withId: 424242))
        XCTAssertNil(viewModel.tripCity(withId: nil))
    }
}

/// Past-start rejection exempts a start the user left at its saved value, so only the end of a started item can change.
extension TRPTimelineEditStartInPastTests {

    func testSavedStartMinuteParsesDateTimeStrings() {
        XCTAssertEqual(EditedItemStartRule.savedStartMinute(of: "2025-12-07 16:05:00"), 16 * 60 + 5)
        XCTAssertEqual(EditedItemStartRule.savedStartMinute(of: "2025-12-07 09:30"), 9 * 60 + 30)
        XCTAssertNil(EditedItemStartRule.savedStartMinute(of: nil))
        XCTAssertNil(EditedItemStartRule.savedStartMinute(of: "not a date"))
    }

    func testPastStartCheckIsSkippedOnlyWhenBothMinutesAreKnownAndEqual() {
        XCTAssertFalse(EditedItemStartRule.requiresPastStartCheck(editedStartMinute: 600, savedStartMinute: 600))
        XCTAssertTrue(EditedItemStartRule.requiresPastStartCheck(editedStartMinute: 601, savedStartMinute: 600))
        XCTAssertTrue(EditedItemStartRule.requiresPastStartCheck(editedStartMinute: 600, savedStartMinute: nil))
        XCTAssertTrue(EditedItemStartRule.requiresPastStartCheck(editedStartMinute: nil, savedStartMinute: 600))
    }

    func testUnchangedPastStartIsNotRejected() {
        let (viewModel, _, _, _) = makeViewModel(now: instant("2025-12-07", 18, 0, in: bogota))
        XCTAssertFalse(viewModel.shouldRejectEditedStart("16:00", savedDateTime: "2025-12-07 16:00:00", preferredCity: nil))
    }

    func testChangedPastStartIsRejected() {
        let (viewModel, _, _, _) = makeViewModel(now: instant("2025-12-07", 18, 0, in: bogota))
        XCTAssertTrue(viewModel.shouldRejectEditedStart("15:00", savedDateTime: "2025-12-07 16:00:00", preferredCity: nil))
    }

    func testUnknownSavedStartFallsBackToThePastStartRule() {
        let (viewModel, _, _, _) = makeViewModel(now: instant("2025-12-07", 18, 0, in: bogota))
        XCTAssertTrue(viewModel.shouldRejectEditedStart("16:00", savedDateTime: nil, preferredCity: nil) == viewModel.isEditedStartInPast("16:00", savedDateTime: nil, preferredCity: nil))
        XCTAssertFalse(viewModel.shouldRejectEditedStart("19:00", savedDateTime: nil, preferredCity: nil))
    }

    func testStepEndChangeKeepingAPastStartIsSent() {
        let (viewModel, _, stepRepository, spy) = makeViewModel(now: instant("2025-12-07", 23, 0, in: bogota))
        let target = step(in: viewModel)
        let savedStart = TRPDateHelper.extractHourMinute(from: target.startDateTimes)!
        stepRepository.editResult = .success(target)
        let done = expectation(description: "updateStepTime")

        viewModel.updateStepTime(step: target, startTime: savedStart, endTime: "23:45") { result in
            guard case .success = result else { return XCTFail("expected success") }
            done.fulfill()
        }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(stepRepository.editedSteps.count, 1)
        XCTAssertTrue(spy.errors.isEmpty)
    }

    func testStepStartChangedToAPastMinuteIsStillRejected() {
        let (viewModel, _, stepRepository, spy) = makeViewModel(now: instant("2025-12-07", 23, 0, in: bogota))
        let target = step(in: viewModel)
        let savedMinute = EditedItemStartRule.savedStartMinute(of: target.startDateTimes)!
        let changed = String(format: "%02d:%02d", (savedMinute + 1) / 60, (savedMinute + 1) % 60)

        viewModel.updateStepTime(step: target, startTime: changed, endTime: "23:45") { result in
            guard case .failure(let error) = result else { return XCTFail("expected failure") }
            self.assertStartInPast(error)
        }

        XCTAssertEqual(spy.errors.count, 1)
        XCTAssertTrue(stepRepository.editedSteps.isEmpty)
    }

    func testSegmentEndChangeKeepingAPastStartIsSent() {
        let (viewModel, repository, _, spy) = makeViewModel(now: instant("2025-12-07", 12, 0, in: bogota))
        let target = segment(in: viewModel)
        let day = TRPDateHelper.extractDateOnly(from: target.startDate)!
        viewModel.currentDate = { self.instant(day, 23, 0, in: self.bogota) }
        let savedStart = TRPDateHelper.extractHourMinute(from: target.startDate)!
        let done = expectation(description: "updateSegmentTime")

        viewModel.updateSegmentTime(segment: target, startTime: savedStart, endTime: "23:50") { result in
            guard case .success = result else { return XCTFail("expected success") }
            done.fulfill()
        }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(repository.createEditCalls.count, 1)
        XCTAssertTrue(spy.errors.isEmpty)
    }
}
