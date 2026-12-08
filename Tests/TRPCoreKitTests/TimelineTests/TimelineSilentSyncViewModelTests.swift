import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// Delegate spy that records every loader, error and redraw call so tests can prove the sync chain is silent.
final class SilentSyncDelegateSpy: TRPTimelineItineraryViewModelDelegate {
    var errors: [Error] = []
    var messages: [String] = []
    var shownLottie: [LottieLoaderPresentation] = []
    var hiddenLottie: [LottieLoaderPresentation] = []
    var preloaderCalls: [Bool] = []
    var timelineLoaderCalls: [Bool] = []
    var updateCount = 0
    var silentUpdateCount = 0

    var loaderCallCount: Int { shownLottie.count + hiddenLottie.count + preloaderCalls.count + timelineLoaderCalls.count }
    var hasErrorUI: Bool { !errors.isEmpty || !messages.isEmpty }

    func timelineItineraryViewModel(didUpdateTimeline: Bool) { updateCount += 1 }
    func timelineItineraryViewModel(didSilentlyUpdateTimeline: Bool) { silentUpdateCount += 1 }
    func timelineItineraryViewModel(noCitiesAvailable: Bool) {}
    func timelineItineraryViewModel(someCitiesUnavailable cityNames: [String]) {}
    func timelineItineraryViewModel(showLottieLoading: Bool, textMode: LottieLoadingTextMode) { timelineLoaderCalls.append(showLottieLoading) }
    func viewModel(error: Error) { errors.append(error) }
    func viewModel(showPreloader: Bool) { preloaderCalls.append(showPreloader) }
    func viewModel(showMessage: String, type: EvrAlertLevel) { messages.append(showMessage) }
    func viewModel(showLottie presentation: LottieLoaderPresentation, textMode: LottieLoadingTextMode, completion: (() -> Void)?) {
        shownLottie.append(presentation)
        completion?()
    }
    func viewModel(hideLottie presentation: LottieLoaderPresentation, completion: (() -> Void)?) {
        hiddenLottie.append(presentation)
        completion?()
    }
}

/// Timeline repository stub that records segment deletes and edits, serves a configurable fetch and can park delete responses.
final class SilentSyncTimelineRepository: TimelineRepository {
    var fetchResult: TimelineResultValue = .failure(GeneralError.customMessage("no timeline"))
    var deleteResult: TimelineResultStatus = .success(true)
    var createEditResult: TimelineResultStatus = .success(true)
    var holdDeletes = false

    private(set) var fetchCount = 0
    private(set) var deletedIndexes: [Int] = []
    private(set) var createEditCount = 0
    private var parkedDeletes: [(TimelineResultStatus) -> Void] = []

    func releaseParkedDeletes() {
        let parked = parkedDeletes
        parkedDeletes = []
        parked.forEach { $0(deleteResult) }
    }

    func fetchTimeline(tripHash: String, completion: @escaping (TimelineResultValue) -> Void) {
        fetchCount += 1
        completion(fetchResult)
    }

    func createTimeline(profile: TRPTimelineProfile, completion: @escaping (TimelineResultValue) -> Void) {
        completion(.failure(GeneralError.customMessage("unsupported")))
    }

    func createEditTimelineSegment(profile: TRPCreateEditTimelineSegmentProfile, completion: @escaping (TimelineResultStatus) -> Void) {
        createEditCount += 1
        completion(createEditResult)
    }

    func deleteTimeline(tripHash: String, completion: @escaping (TimelineResultStatus) -> Void) { completion(.success(true)) }

    func deleteTimelineSegment(tripHash: String, segmentIndex: Int, completion: @escaping (TimelineResultStatus) -> Void) {
        deletedIndexes.append(segmentIndex)
        if holdDeletes {
            parkedDeletes.append(completion)
        } else {
            completion(deleteResult)
        }
    }

    func fetchLocalTimeline(tripHash: String, completion: @escaping (TimelineResultValue) -> Void) { completion(.failure(GeneralError.customMessage("unsupported"))) }
    func saveTimeline(tripHash: String, data: TRPTimeline) {}
}

/// Drives the silent sync chain and the write gate of the timeline view model against stub repositories.
final class TimelineSilentSyncViewModelTests: XCTestCase {

    private var viewModel: TRPTimelineItineraryViewModel!
    private var repository: SilentSyncTimelineRepository!
    private var stepRepository: RecordingStepRepository!
    private var spy: SilentSyncDelegateSpy!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "TimelineSilentSyncTests-\(UUID().uuidString)"
        repository = SilentSyncTimelineRepository()
        spy = SilentSyncDelegateSpy()
        stepRepository = RecordingStepRepository(recorder: CallRecorder())
    }

    override func tearDown() {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        viewModel = nil
        repository = nil
        stepRepository = nil
        spy = nil
        super.tearDown()
    }

    private func install(_ viewModel: TRPTimelineItineraryViewModel) {
        viewModel.currentDate = { Date(timeIntervalSince1970: 1_764_547_200) }
        viewModel.timelineRepository = repository
        viewModel.timelineModeUseCases = TRPTimelineModeUseCases(
            timelineRepository: repository,
            planRepository: MockTimelinePlanRepository(),
            stepRepository: stepRepository,
            timelineModelRepository: MockTimelineModelRepository(),
            poiRepository: MockPoiRepository()
        )
        viewModel.removedActivityExclusionDefaults = UserDefaults(suiteName: suiteName)!
        self.viewModel = viewModel
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        viewModel.delegate = spy
    }

    private func spin(timeout: TimeInterval = 3, until condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    private func city(_ id: Int = 1) -> TRPCity {
        TRPCity(id: id, name: "City\(id)", coordinate: TRPLocation(lat: 1, lon: 2))
    }

    private func hostItem(_ activityId: String, start: String = "2026-07-02 09:00", end: String = "2026-07-02 10:00") -> TRPSegmentActivityItem {
        TRPSegmentActivityItem(activityId: activityId, bookingId: nil, title: "Tour \(activityId)", imageUrl: nil,
                               description: nil, startDatetime: start, endDatetime: end,
                               coordinate: TRPLocation(lat: 1, lon: 2), cancellation: nil,
                               adultCount: 2, childCount: 0, cityId: 1, lineId: nil)
    }

    private func bookedSegment(_ activityId: String, start: String = "2026-07-02 09:00", end: String = "2026-07-02 10:00") -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = .bookedActivity
        segment.cityId = 1
        segment.city = city()
        segment.title = "Tour \(activityId)"
        segment.startDate = start
        segment.endDate = end
        segment.additionalData = hostItem(activityId, start: start, end: end)
        return segment
    }

    private func timeline(_ segments: [TRPTimelineSegment]) -> TRPTimeline {
        let profile = TRPTimelineProfile()
        profile.segments = segments
        return TRPTimeline(id: 1, tripHash: "hash-1", tripProfile: profile, city: city(), plans: [], segments: nil)
    }

    private func itinerary(hostActivityIds: [String]) -> TRPItineraryWithActivities {
        TRPItineraryWithActivities(
            tripName: nil, startDatetime: "2026-07-01 00:00", endDatetime: "2026-07-10 23:59",
            uniqueId: "", tripianHash: nil,
            destinationItems: [TRPSegmentDestinationItem(title: "City1", coordinate: "1,2", cityId: 1, dates: nil)],
            favouriteItems: nil, tripItems: hostActivityIds.map { hostItem($0) })
    }

    private func makeChainViewModel(segments: [TRPTimelineSegment], hostActivityIds: [String]) -> (TRPTimelineItineraryViewModel, TRPItineraryWithActivities) {
        let model = TRPTimelineItineraryViewModel(timeline: timeline(segments))
        let itinerary = itinerary(hostActivityIds: hostActivityIds)
        model.itineraryModel = itinerary
        install(model)
        return (model, itinerary)
    }

    private func runChain(_ model: TRPTimelineItineraryViewModel, _ itinerary: TRPItineraryWithActivities) {
        model.startSyncChain(itineraryModel: itinerary)
        spin { !model.syncGate.isSyncing }
        XCTAssertFalse(model.syncGate.isSyncing, "sync chain did not end")
    }

    private func makeStepViewModel() -> TRPTimelineItineraryViewModel {
        let model = TRPTimelineItineraryViewModel(timeline: TRPTimelineMockData.getMockTimeline())
        repository.fetchResult = .success(model.timeline!)
        install(model)
        return model
    }

    private func allSteps(_ model: TRPTimelineItineraryViewModel) -> [TRPTimelineStep] {
        (model.timeline?.plans ?? []).flatMap { $0.steps }
    }

    // MARK: - Silent chain

    func testSyncChainShowsAndHidesNoLoader() {
        let (model, itinerary) = makeChainViewModel(segments: [bookedSegment("A"), bookedSegment("Z")], hostActivityIds: ["A"])

        runChain(model, itinerary)

        XCTAssertEqual(repository.deletedIndexes, [1], "the cancelled booking must be deleted so the chain really changed something")
        XCTAssertEqual(spy.loaderCallCount, 0, "shown \(spy.shownLottie) hidden \(spy.hiddenLottie)")
    }

    func testSyncChainPreservesSelectedDayIndex() {
        let (model, itinerary) = makeChainViewModel(segments: [bookedSegment("A"), bookedSegment("Z")], hostActivityIds: ["A"])
        repository.fetchResult = .success(timeline([bookedSegment("A")]))
        model.selectedDayIndex = 3

        runChain(model, itinerary)

        XCTAssertEqual(repository.fetchCount, 1)
        XCTAssertEqual(model.selectedDayIndex, 3)
    }

    func testSyncChainThatChangedNothingNeitherRefetchesNorUpdatesTheScreen() {
        let (model, itinerary) = makeChainViewModel(segments: [bookedSegment("A")], hostActivityIds: ["A"])

        runChain(model, itinerary)

        XCTAssertEqual(repository.fetchCount, 0)
        XCTAssertEqual(repository.deletedIndexes, [])
        XCTAssertEqual(repository.createEditCount, 0)
        XCTAssertEqual(spy.updateCount, 0)
        XCTAssertEqual(spy.silentUpdateCount, 0)
        XCTAssertFalse(model.syncGate.isBusy)
    }

    func testSyncChainRefetchesOnceAndRedrawsSilentlyWhenItChangedTheServer() {
        let (model, itinerary) = makeChainViewModel(segments: [bookedSegment("A"), bookedSegment("Z")], hostActivityIds: ["A"])
        repository.fetchResult = .success(timeline([bookedSegment("A")]))

        runChain(model, itinerary)

        XCTAssertEqual(repository.fetchCount, 1)
        XCTAssertGreaterThanOrEqual(spy.silentUpdateCount, 1)
        XCTAssertEqual(spy.updateCount, 0, "the chain must redraw through the silent delegate call only")
        XCTAssertEqual(model.timeline?.tripProfile?.segments.count, 1)
        XCTAssertFalse(model.hasUnrefreshedSyncChanges)
        XCTAssertFalse(model.syncGate.isBusy)
    }

    func testFailedServerWriteShowsNoErrorUIAndOpensTheGate() {
        let (model, itinerary) = makeChainViewModel(segments: [bookedSegment("A"), bookedSegment("Z")], hostActivityIds: ["A"])
        repository.deleteResult = .failure(GeneralError.customMessage("boom"))

        runChain(model, itinerary)

        XCTAssertEqual(repository.deletedIndexes, [1])
        XCTAssertFalse(spy.hasErrorUI, "errors \(spy.errors) messages \(spy.messages)")
        XCTAssertEqual(spy.loaderCallCount, 0)
        XCTAssertEqual(repository.fetchCount, 1, "a failed delete is refetched before any index-based write")
        XCTAssertTrue(model.timelineStaleness.isStale)
        XCTAssertFalse(model.syncGate.isBusy)
    }

    func testFailedSilentRefreshShowsNoErrorUIKeepsTheTimelineAndOpensTheGate() {
        let (model, itinerary) = makeChainViewModel(segments: [bookedSegment("A"), bookedSegment("Z")], hostActivityIds: ["A"])
        repository.fetchResult = .failure(GeneralError.customMessage("offline"))

        runChain(model, itinerary)

        XCTAssertEqual(repository.fetchCount, 1)
        XCTAssertFalse(spy.hasErrorUI)
        XCTAssertEqual(spy.loaderCallCount, 0)
        XCTAssertEqual(model.timeline?.tripProfile?.segments.count, 1)
        XCTAssertFalse(model.hasUnrefreshedSyncChanges)
        XCTAssertFalse(model.syncGate.isBusy)
    }

    func testGenerationWaitFailureEndsTheChainSilentlyAndOpensTheGate() {
        let (model, itinerary) = makeChainViewModel(segments: [bookedSegment("A")], hostActivityIds: ["A", "B"])
        repository.fetchResult = .failure(GeneralError.customMessage("generation poll failed"))

        runChain(model, itinerary)

        XCTAssertEqual(repository.createEditCount, 1, "the missing booked activity must be added")
        XCTAssertFalse(spy.hasErrorUI)
        XCTAssertEqual(spy.loaderCallCount, 0)
        XCTAssertFalse(model.syncGate.isBusy)
    }

    func testChainHoldsAWriteIssuedMidSyncAndRunsItAgainstTheCurrentIndexAfterwards() {
        let (model, itinerary) = makeChainViewModel(segments: [bookedSegment("A"), bookedSegment("Z")], hostActivityIds: ["A"])
        repository.holdDeletes = true
        let refreshed = [bookedSegment("X", start: "2026-07-01 08:00", end: "2026-07-01 09:00"), bookedSegment("A")]
        repository.fetchResult = .success(timeline(refreshed))
        let target = model.timeline!.tripProfile!.segments[0]
        var result: Result<Bool, Error>?

        model.startSyncChain(itineraryModel: itinerary)
        XCTAssertTrue(model.syncGate.isSyncing)
        XCTAssertEqual(repository.deletedIndexes, [1])

        model.removeSegment(target) { result = $0 }
        XCTAssertEqual(spy.shownLottie, [.bottomSheet])
        XCTAssertEqual(repository.deletedIndexes, [1], "the held write must not reach the server while the chain runs")

        repository.holdDeletes = false
        repository.releaseParkedDeletes()
        spin { result != nil }

        XCTAssertEqual(repository.deletedIndexes, [1, 1], "target moved to index 1 after the refresh; the tap-time index 0 must not be used")
        XCTAssertNotNil(result)
        if case .success = result { } else { XCTFail("expected the held removal to succeed, got \(String(describing: result))") }
        XCTAssertFalse(spy.hasErrorUI)
        XCTAssertFalse(model.syncGate.isBusy)
    }

    // MARK: - Write gate

    func testRemoveStepRunsImmediatelyWhenNothingIsSyncing() {
        let model = makeStepViewModel()
        let step = allSteps(model)[0]
        var result: Result<Bool, Error>?

        model.removeStep(step) { result = $0 }
        spin { result != nil }

        XCTAssertEqual(stepRepository.deletedStepIds, [step.id])
    }

    func testRemoveStepIssuedDuringSyncWaitsForTheGateAndThenDeletesTheCurrentStep() {
        let model = makeStepViewModel()
        let step = allSteps(model)[0]
        var result: Result<Bool, Error>?
        model.syncGate.syncStarted()

        model.removeStep(step) { result = $0 }

        XCTAssertEqual(spy.shownLottie, [.bottomSheet])
        XCTAssertEqual(stepRepository.deletedStepIds, [])
        XCTAssertEqual(model.syncGate.pendingCount, 1)

        model.syncGate.syncFinished()
        spin { result != nil }

        XCTAssertEqual(stepRepository.deletedStepIds, [step.id])
        XCTAssertFalse(spy.hasErrorUI)
        XCTAssertFalse(model.syncGate.isBusy)
    }

    func testRemoveStepWhoseTargetIsGoneAfterSyncIsDroppedSilently() {
        let model = makeStepViewModel()
        let step = allSteps(model)[0]
        var result: Result<Bool, Error>?
        model.syncGate.syncStarted()
        model.removeStep(step) { result = $0 }

        model.removeStepFromTimeline(step)
        model.syncGate.syncFinished()

        XCTAssertEqual(stepRepository.deletedStepIds, [])
        XCTAssertEqual(spy.hiddenLottie, [.bottomSheet])
        XCTAssertFalse(spy.hasErrorUI)
        if case .failure(let error)? = result {
            XCTAssertTrue(error is TimelineWriteDroppedError)
        } else {
            XCTFail("expected TimelineWriteDroppedError, got \(String(describing: result))")
        }
        XCTAssertFalse(model.syncGate.isBusy)
    }

    func testRemoveSegmentWhoseTargetIsGoneAfterSyncIsDroppedSilently() {
        let model = TRPTimelineItineraryViewModel(timeline: timeline([bookedSegment("A"), bookedSegment("Z")]))
        install(model)
        let target = model.timeline!.tripProfile!.segments[1]
        var result: Result<Bool, Error>?
        model.syncGate.syncStarted()
        model.removeSegment(target) { result = $0 }

        model.timeline = timeline([bookedSegment("A")])
        model.syncGate.syncFinished()

        XCTAssertEqual(repository.deletedIndexes, [])
        XCTAssertEqual(spy.shownLottie, [.bottomSheet])
        XCTAssertEqual(spy.hiddenLottie, [.bottomSheet])
        XCTAssertFalse(spy.hasErrorUI)
        if case .failure(let error)? = result {
            XCTAssertTrue(error is TimelineWriteDroppedError)
        } else {
            XCTFail("expected TimelineWriteDroppedError, got \(String(describing: result))")
        }
    }

    func testRemoveSegmentPresentAfterSyncDeletesAtTheCurrentIndex() {
        let model = TRPTimelineItineraryViewModel(timeline: timeline([bookedSegment("A"), bookedSegment("Z")]))
        install(model)
        repository.fetchResult = .success(timeline([bookedSegment("A")]))
        let target = model.timeline!.tripProfile!.segments[1]
        var result: Result<Bool, Error>?
        model.syncGate.syncStarted()
        model.removeSegment(target) { result = $0 }

        model.timeline = timeline([bookedSegment("W", start: "2026-07-01 07:00", end: "2026-07-01 08:00"),
                                   bookedSegment("A"), bookedSegment("Z")])
        model.syncGate.syncFinished()
        spin { result != nil }

        XCTAssertEqual(repository.deletedIndexes, [2])
        XCTAssertFalse(spy.hasErrorUI)
    }

    func testRemoveSegmentRunsImmediatelyWhenNothingIsSyncing() {
        let model = TRPTimelineItineraryViewModel(timeline: timeline([bookedSegment("A"), bookedSegment("Z")]))
        install(model)
        repository.fetchResult = .success(timeline([bookedSegment("A")]))
        let target = model.timeline!.tripProfile!.segments[1]
        var result: Result<Bool, Error>?

        model.removeSegment(target) { result = $0 }
        spin { result != nil }

        XCTAssertEqual(repository.deletedIndexes, [1])
    }

    func testHeldWritesRunInTapOrderOneAtATime() {
        let model = makeStepViewModel()
        let steps = allSteps(model)
        XCTAssertGreaterThanOrEqual(steps.count, 2)
        var results = 0
        model.syncGate.syncStarted()

        model.removeStep(steps[0]) { _ in results += 1 }
        model.removeStep(steps[1]) { _ in results += 1 }
        XCTAssertEqual(stepRepository.deletedStepIds, [])

        model.syncGate.syncFinished()
        spin { results == 2 }

        XCTAssertEqual(stepRepository.deletedStepIds, [steps[0].id, steps[1].id])
    }

    func testTimelineScreenDidCloseDropsHeldWritesAndReturnsTheCount() {
        let model = makeStepViewModel()
        let steps = allSteps(model)
        var completions = 0
        model.syncGate.syncStarted()
        model.removeStep(steps[0]) { _ in completions += 1 }
        model.removeStep(steps[1]) { _ in completions += 1 }

        let dropped = model.timelineScreenDidClose()

        XCTAssertEqual(dropped, 2)
        XCTAssertEqual(spy.hiddenLottie, [.bottomSheet, .bottomSheet])
        XCTAssertEqual(model.syncGate.pendingCount, 0)
        XCTAssertNil(model.delegate)

        model.syncGate.syncFinished()
        XCTAssertEqual(stepRepository.deletedStepIds, [])
        XCTAssertFalse(model.syncGate.isBusy)
    }

    func testTimelineScreenDidCloseWithNothingHeldReturnsZero() {
        let model = makeStepViewModel()
        XCTAssertEqual(model.timelineScreenDidClose(), 0)
        XCTAssertNil(model.delegate)
    }

    func testChainEndingAfterTheScreenClosedMakesNoUICall() {
        let (model, itinerary) = makeChainViewModel(segments: [bookedSegment("A"), bookedSegment("Z")], hostActivityIds: ["A"])
        repository.holdDeletes = true
        repository.fetchResult = .success(timeline([bookedSegment("A")]))

        model.startSyncChain(itineraryModel: itinerary)
        let uiCallsBeforeClose = spy.silentUpdateCount + spy.updateCount
        _ = model.timelineScreenDidClose()
        repository.holdDeletes = false
        repository.releaseParkedDeletes()
        spin { !model.syncGate.isSyncing }

        XCTAssertFalse(model.syncGate.isBusy)
        XCTAssertEqual(spy.silentUpdateCount + spy.updateCount, uiCallsBeforeClose)
        XCTAssertEqual(spy.loaderCallCount, 0)
        XCTAssertFalse(spy.hasErrorUI)
    }
}
