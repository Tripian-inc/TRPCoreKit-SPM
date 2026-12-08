import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// Ordered log of the server calls made by the stale-write test doubles.
final class StaleWriteEventLog {
    var events: [String] = []
}

/// Timeline repository double that logs calls in order and can park fetches until released.
final class StaleWriteRepository: TimelineRepository {
    let log: StaleWriteEventLog
    var fetchResult: TimelineResultValue = .failure(GeneralError.customMessage("offline"))
    var deleteResult: TimelineResultStatus = .success(true)
    var createEditResult: TimelineResultStatus = .success(true)
    var holdFetches = false
    private var parkedFetches: [() -> Void] = []

    init(log: StaleWriteEventLog) {
        self.log = log
    }

    func releaseParkedFetches() {
        let parked = parkedFetches
        parkedFetches = []
        parked.forEach { $0() }
    }

    func fetchTimeline(tripHash: String, completion: @escaping (TimelineResultValue) -> Void) {
        log.events.append("fetch")
        let result = fetchResult
        if holdFetches {
            parkedFetches.append { completion(result) }
        } else {
            completion(result)
        }
    }

    func createTimeline(profile: TRPTimelineProfile, completion: @escaping (TimelineResultValue) -> Void) {
        completion(.failure(GeneralError.customMessage("unsupported")))
    }

    func createEditTimelineSegment(profile: TRPCreateEditTimelineSegmentProfile, completion: @escaping (TimelineResultStatus) -> Void) {
        log.events.append("createEdit")
        completion(createEditResult)
    }

    func deleteTimeline(tripHash: String, completion: @escaping (TimelineResultStatus) -> Void) { completion(.success(true)) }

    func deleteTimelineSegment(tripHash: String, segmentIndex: Int, completion: @escaping (TimelineResultStatus) -> Void) {
        log.events.append("deleteSegment:\(segmentIndex)")
        completion(deleteResult)
    }

    func fetchLocalTimeline(tripHash: String, completion: @escaping (TimelineResultValue) -> Void) { completion(.failure(GeneralError.customMessage("unsupported"))) }
    func saveTimeline(tripHash: String, data: TRPTimeline) {}
}

/// Step repository double that logs deletes and edits in the shared order log.
final class StaleWriteStepRepository: TimelineStepRepository {
    let log: StaleWriteEventLog
    var editResult: TimelineStepResultValue = .failure(GeneralError.customMessage("no step"))

    init(log: StaleWriteEventLog) {
        self.log = log
    }

    func addStep(step: TRPTimelineStepCreate, completion: @escaping (TimelineStepResultValue) -> Void) {
        completion(.failure(GeneralError.customMessage("unsupported")))
    }

    func deleteStep(id: Int, completion: @escaping (TimelineStepStatusValue) -> Void) {
        log.events.append("deleteStep:\(id)")
        completion(.success(true))
    }

    func editStep(step: TRPTimelineStepEdit, completion: @escaping (TimelineStepResultValue) -> Void) {
        log.events.append("editStep")
        completion(editResult)
    }
}

/// Behaviour of the stale-timeline pre-refresh in front of timeline writes, and of the segment key and staleness helpers.
final class TimelineStaleWriteTests: XCTestCase {

    private var log: StaleWriteEventLog!
    private var repository: StaleWriteRepository!
    private var stepRepository: StaleWriteStepRepository!
    private var spy: SilentSyncDelegateSpy!
    private var suiteName: String!
    private var model: TRPTimelineItineraryViewModel!

    override func setUp() {
        super.setUp()
        suiteName = "TimelineStaleWriteTests-\(UUID().uuidString)"
        log = StaleWriteEventLog()
        repository = StaleWriteRepository(log: log)
        stepRepository = StaleWriteStepRepository(log: log)
        spy = SilentSyncDelegateSpy()
    }

    override func tearDown() {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        model = nil
        repository = nil
        stepRepository = nil
        spy = nil
        log = nil
        super.tearDown()
    }

    // MARK: - Fixtures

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
        model = viewModel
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

    private func hostItem(_ activityId: String, start: String, end: String) -> TRPSegmentActivityItem {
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

    private func plainSegment(title: String, start: String, end: String) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = .itinerary
        segment.cityId = 1
        segment.city = city()
        segment.title = title
        segment.startDate = start
        segment.endDate = end
        return segment
    }

    private func timeline(_ segments: [TRPTimelineSegment]) -> TRPTimeline {
        let profile = TRPTimelineProfile()
        profile.segments = segments
        return TRPTimeline(id: 1, tripHash: "hash-1", tripProfile: profile, city: city(), plans: [], segments: nil)
    }

    private func makeSegmentModel(_ segments: [TRPTimelineSegment]) -> TRPTimelineItineraryViewModel {
        let viewModel = TRPTimelineItineraryViewModel(timeline: timeline(segments))
        install(viewModel)
        return viewModel
    }

    private func makeStepModel() -> TRPTimelineItineraryViewModel {
        let viewModel = TRPTimelineItineraryViewModel(timeline: TRPTimelineMockData.getMockTimeline())
        repository.fetchResult = .success(viewModel.timeline!)
        install(viewModel)
        return viewModel
    }

    private func wideRangeStep(in viewModel: TRPTimelineItineraryViewModel) -> TRPTimelineStep {
        viewModel.timeline!.plans!.first { $0.id == "25459" }!.steps.first { $0.id == 126396 }!
    }

    private func otherStep(in viewModel: TRPTimelineItineraryViewModel) -> TRPTimelineStep {
        viewModel.timeline!.plans!.flatMap { $0.steps }.first { $0.id != 126396 }!
    }

    private func gothicSegment(in viewModel: TRPTimelineItineraryViewModel) -> TRPTimelineSegment {
        viewModel.timeline!.tripProfile!.segments.first { $0.title == "Gothic Quarter Deep Dive" }!
    }

    private func smartCreateData() -> AddPlanData {
        var data = AddPlanData()
        data.selectedCity = city()
        data.startTime = Date(timeIntervalSince1970: 1_765_000_000)
        data.endTime = Date(timeIntervalSince1970: 1_765_010_000)
        data.startingPointLocation = TRPLocation(lat: 1, lon: 2)
        data.travelers = 2
        return data
    }

    private var writeEvents: [String] {
        log.events.filter { $0 != "fetch" }
    }

    private func assertFailedRefreshBlockedTheWrite(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(writeEvents, [], "no write may reach the server", file: file, line: line)
        XCTAssertEqual(spy.errors.count, 1, file: file, line: line)
        XCTAssertEqual(spy.hiddenLottie, [.bottomSheet], file: file, line: line)
        XCTAssertTrue(model.timelineStaleness.isStale, file: file, line: line)
        XCTAssertFalse(model.syncGate.isBusy, file: file, line: line)
    }

    // MARK: - TimelineStaleness

    func testFetchWithoutNewMarkClearsStaleness() {
        var staleness = TimelineStaleness()
        staleness.markStale()
        let ticket = staleness.fetchTicket()

        staleness.fetchSucceeded(ticket: ticket)

        XCTAssertFalse(staleness.isStale)
    }

    func testMarkAfterFetchStartedSurvivesThatFetch() {
        var staleness = TimelineStaleness()
        staleness.markStale()
        let ticket = staleness.fetchTicket()
        staleness.markStale()

        staleness.fetchSucceeded(ticket: ticket)

        XCTAssertTrue(staleness.isStale)
    }

    func testFreshStalenessIsNotStale() {
        XCTAssertFalse(TimelineStaleness().isStale)
    }

    // MARK: - TimelineSegmentKey.resolvedIndex

    func testResolvedIndexFindsTheSameActivityWhenItsStartTimeChanged() {
        let target = bookedSegment("A", start: "2026-07-02 09:00", end: "2026-07-02 10:00")
        let key = TimelineSegmentKey(target)
        let refreshed = [bookedSegment("X"), bookedSegment("A", start: "2026-07-02 11:00", end: "2026-07-02 12:00")]

        XCTAssertEqual(key.resolvedIndex(in: refreshed), 1)
    }

    func testResolvedIndexIsNilWhenSameActivityTwiceAndTiebreakersSingleNoneOut() {
        let key = TimelineSegmentKey(bookedSegment("A", start: "2026-07-02 09:00", end: "2026-07-02 10:00"))
        let refreshed = [bookedSegment("A", start: "2026-07-02 11:00", end: "2026-07-02 12:00"),
                         bookedSegment("A", start: "2026-07-02 13:00", end: "2026-07-02 14:00")]

        XCTAssertNil(key.resolvedIndex(in: refreshed))
    }

    func testResolvedIndexUsesTiebreakersToPickTheExactOneAmongSameActivityCandidates() {
        let key = TimelineSegmentKey(bookedSegment("A", start: "2026-07-02 13:00", end: "2026-07-02 14:00"))
        let refreshed = [bookedSegment("A", start: "2026-07-02 11:00", end: "2026-07-02 12:00"),
                         bookedSegment("A", start: "2026-07-02 13:00", end: "2026-07-02 14:00")]

        XCTAssertEqual(key.resolvedIndex(in: refreshed), 1)
    }

    func testResolvedIndexIsNilWhenTheActivityIsGone() {
        let key = TimelineSegmentKey(bookedSegment("A"))

        XCTAssertNil(key.resolvedIndex(in: [bookedSegment("B")]))
    }

    func testResolvedIndexWithoutIdsTreatsEveryFieldAsIdentity() {
        let key = TimelineSegmentKey(plainSegment(title: "Plan", start: "2026-07-02 09:00", end: "2026-07-02 10:00"))
        let refreshed = [plainSegment(title: "Plan", start: "2026-07-02 11:00", end: "2026-07-02 12:00"),
                         plainSegment(title: "Plan", start: "2026-07-02 09:00", end: "2026-07-02 10:00")]

        XCTAssertEqual(key.resolvedIndex(in: refreshed), 1)
        XCTAssertNil(key.resolvedIndex(in: [refreshed[0]]))
    }

    // MARK: - Stale and refresh fails

    func testRemoveSegmentWhileStaleAndRefreshFailsWritesNothingAndShowsTheErrorOnce() {
        let viewModel = makeSegmentModel([bookedSegment("A"), bookedSegment("Z")])
        viewModel.markTimelineStale()
        var result: Result<Bool, Error>?

        viewModel.removeSegment(viewModel.timeline!.tripProfile!.segments[1]) { result = $0 }
        spin { result != nil }

        assertFailedRefreshBlockedTheWrite()
        XCTAssertEqual(log.events, ["fetch"])
        if case .failure? = result { } else { XCTFail("expected failure, got \(String(describing: result))") }
    }

    func testRemoveStepWhileStaleAndRefreshFailsWritesNothingAndShowsTheErrorOnce() {
        let viewModel = makeStepModel()
        repository.fetchResult = .failure(GeneralError.customMessage("offline"))
        viewModel.markTimelineStale()
        var result: Result<Bool, Error>?

        viewModel.removeStep(wideRangeStep(in: viewModel)) { result = $0 }
        spin { result != nil }

        assertFailedRefreshBlockedTheWrite()
        if case .failure? = result { } else { XCTFail("expected failure, got \(String(describing: result))") }
    }

    func testUpdateStepTimeWhileStaleAndRefreshFailsWritesNothingAndShowsTheErrorOnce() {
        let viewModel = makeStepModel()
        repository.fetchResult = .failure(GeneralError.customMessage("offline"))
        viewModel.markTimelineStale()
        var result: Result<TRPTimelineStep, Error>?

        viewModel.updateStepTime(step: wideRangeStep(in: viewModel), startTime: "16:00", endTime: "18:00") { result = $0 }
        spin { result != nil }

        assertFailedRefreshBlockedTheWrite()
        if case .failure? = result { } else { XCTFail("expected failure, got \(String(describing: result))") }
    }

    func testUpdateSegmentTimeWhileStaleAndRefreshFailsWritesNothingAndShowsTheErrorOnce() {
        let viewModel = makeStepModel()
        repository.fetchResult = .failure(GeneralError.customMessage("offline"))
        viewModel.markTimelineStale()
        var result: Result<Bool, Error>?

        viewModel.updateSegmentTime(segment: gothicSegment(in: viewModel), startTime: "09:00", endTime: "22:00") { result = $0 }
        spin { result != nil }

        assertFailedRefreshBlockedTheWrite()
        if case .failure? = result { } else { XCTFail("expected failure, got \(String(describing: result))") }
    }

    func testSubmitStepTimeEditWhileStaleAndRefreshFailsReportsTheErrorUnsentAndShowsNoUI() {
        let viewModel = makeStepModel()
        repository.fetchResult = .failure(GeneralError.customMessage("offline"))
        viewModel.markTimelineStale()
        var result: Result<TRPTimelineStep, Error>?

        viewModel.submitStepTimeEdit(step: wideRangeStep(in: viewModel), startTime: "16:00", endTime: "18:00") { result = $0 }
        spin { result != nil }

        XCTAssertEqual(writeEvents, [])
        XCTAssertTrue(spy.errors.isEmpty)
        XCTAssertTrue(viewModel.timelineStaleness.isStale)
        if case .failure? = result { } else { XCTFail("expected failure, got \(String(describing: result))") }
    }

    func testSmartSegmentCreateWhileStaleAndRefreshFailsWritesNothingHidesTheLoaderAndShowsTheErrorOnce() {
        let viewModel = makeSegmentModel([bookedSegment("A")])
        viewModel.markTimelineStale()

        viewModel.createSmartRecommendationSegment(from: smartCreateData())
        spin { !spy.errors.isEmpty }

        XCTAssertEqual(writeEvents, [])
        XCTAssertEqual(spy.errors.count, 1)
        XCTAssertEqual(spy.timelineLoaderCalls, [true, false])
        XCTAssertTrue(viewModel.timelineStaleness.isStale)
    }

    func testEnqueueTimelineWriteReportsTheRefreshErrorOnceAndDoesNotRunTheAction() {
        let viewModel = makeSegmentModel([bookedSegment("A")])
        viewModel.markTimelineStale()
        var ran = 0
        var dropped = 0
        var failures: [Error] = []

        viewModel.enqueueTimelineWrite({ finished in ran += 1; finished() },
                                       onDrop: { dropped += 1 },
                                       onRefreshFailure: { failures.append($0) })
        spin { !failures.isEmpty }

        XCTAssertEqual(ran, 0)
        XCTAssertEqual(dropped, 0)
        XCTAssertEqual(failures.count, 1)
        XCTAssertTrue(viewModel.timelineStaleness.isStale)
        XCTAssertFalse(viewModel.syncGate.isBusy)
    }

    // MARK: - Stale and refresh succeeds

    func testRemoveSegmentWhileStaleTargetsTheShiftedIndexAfterTheRefresh() {
        let viewModel = makeSegmentModel([bookedSegment("A"), bookedSegment("Z")])
        repository.fetchResult = .success(timeline([bookedSegment("W", start: "2026-07-01 07:00", end: "2026-07-01 08:00"),
                                                    bookedSegment("A"), bookedSegment("Z")]))
        viewModel.markTimelineStale()
        var result: Result<Bool, Error>?

        viewModel.removeSegment(viewModel.timeline!.tripProfile!.segments[1]) { result = $0 }
        spin { result != nil }

        XCTAssertEqual(Array(log.events.prefix(2)), ["fetch", "deleteSegment:2"])
        XCTAssertTrue(spy.errors.isEmpty)
        if case .success? = result { } else { XCTFail("expected success, got \(String(describing: result))") }
    }

    func testUpdateSegmentTimeWhileStaleEditsTheRefetchedSegmentAfterTheRefresh() {
        let viewModel = makeStepModel()
        viewModel.markTimelineStale()
        var result: Result<Bool, Error>?

        viewModel.updateSegmentTime(segment: gothicSegment(in: viewModel), startTime: "09:00", endTime: "22:00") { result = $0 }
        spin { result != nil }

        XCTAssertEqual(Array(log.events.prefix(2)), ["fetch", "createEdit"])
    }

    func testRemoveSegmentWhileStaleAndTargetGoneAfterRefreshIsDroppedSilently() {
        let viewModel = makeSegmentModel([bookedSegment("A"), bookedSegment("Z")])
        repository.fetchResult = .success(timeline([bookedSegment("A")]))
        viewModel.markTimelineStale()
        var result: Result<Bool, Error>?

        viewModel.removeSegment(viewModel.timeline!.tripProfile!.segments[1]) { result = $0 }
        spin { result != nil }

        XCTAssertEqual(writeEvents, [])
        XCTAssertEqual(spy.hiddenLottie, [.bottomSheet])
        XCTAssertTrue(spy.errors.isEmpty)
        XCTAssertTrue(spy.messages.isEmpty)
        XCTAssertFalse(viewModel.timelineStaleness.isStale)
        if case .failure(let error)? = result {
            XCTAssertTrue(error is TimelineWriteDroppedError)
        } else {
            XCTFail("expected TimelineWriteDroppedError, got \(String(describing: result))")
        }
    }

    func testRemoveStepWhileStaleAndStepGoneAfterRefreshIsDroppedSilently() {
        let viewModel = makeStepModel()
        let step = wideRangeStep(in: viewModel)
        var refreshed = viewModel.timeline!
        for index in refreshed.plans!.indices {
            refreshed.plans![index].steps.removeAll { $0.id == step.id }
        }
        repository.fetchResult = .success(refreshed)
        viewModel.markTimelineStale()
        var result: Result<Bool, Error>?

        viewModel.removeStep(step) { result = $0 }
        spin { result != nil }

        XCTAssertEqual(writeEvents, [])
        XCTAssertEqual(spy.hiddenLottie, [.bottomSheet])
        XCTAssertTrue(spy.errors.isEmpty)
        if case .failure(let error)? = result {
            XCTAssertTrue(error is TimelineWriteDroppedError)
        } else {
            XCTFail("expected TimelineWriteDroppedError, got \(String(describing: result))")
        }
    }

    // MARK: - Sync chain failure

    func testSilentRefetchFailureAloneShowsNoErrorNoLoaderAndLeavesTheTimelineStale() {
        let viewModel = makeSegmentModel([bookedSegment("A")])
        var outcome: Result<Void, Error>?

        viewModel.silentlyRefreshTimeline { outcome = $0 }
        spin { outcome != nil }

        if case .failure? = outcome { } else { XCTFail("expected failure, got \(String(describing: outcome))") }
        XCTAssertFalse(spy.hasErrorUI)
        XCTAssertEqual(spy.loaderCallCount, 0)
        XCTAssertTrue(viewModel.timelineStaleness.isStale)
    }

    func testSuccessfulSilentRefreshRedrawsSilentlyWithoutHidingAWaitingWritesLoader() {
        let viewModel = makeSegmentModel([bookedSegment("A"), bookedSegment("Z")])
        repository.fetchResult = .success(timeline([bookedSegment("A"), bookedSegment("Z")]))
        viewModel.syncGate.syncStarted()
        viewModel.removeSegment(viewModel.timeline!.tripProfile!.segments[1])
        XCTAssertEqual(spy.shownLottie, [.bottomSheet])
        var outcome: Result<Void, Error>?

        viewModel.silentlyRefreshTimeline { outcome = $0 }
        spin { outcome != nil }

        XCTAssertGreaterThanOrEqual(spy.silentUpdateCount, 1)
        XCTAssertEqual(spy.updateCount, 0)
        XCTAssertEqual(spy.hiddenLottie, [])
    }

    // MARK: - Writes mark the timeline stale

    func testNextWriteRefetchesBeforeWritingAfterAStepTimeEditWhoseRefreshFailed() {
        let viewModel = makeStepModel()
        let step = wideRangeStep(in: viewModel)
        stepRepository.editResult = .success(step)
        repository.fetchResult = .failure(GeneralError.customMessage("offline"))
        var edited: Result<TRPTimelineStep, Error>?

        viewModel.updateStepTime(step: step, startTime: "16:00", endTime: "18:00") { edited = $0 }
        spin { edited != nil }
        XCTAssertTrue(viewModel.timelineStaleness.isStale)
        log.events = []
        repository.fetchResult = .success(viewModel.timeline!)
        var removed: Result<Bool, Error>?

        viewModel.removeStep(otherStep(in: viewModel)) { removed = $0 }
        spin { removed != nil }

        XCTAssertEqual(log.events.first, "fetch")
        XCTAssertTrue(log.events.dropFirst().first?.hasPrefix("deleteStep:") ?? false, "\(log.events)")
    }

    func testNextWriteRefetchesBeforeWritingAfterASegmentTimeEditWhoseRefreshFailed() {
        let viewModel = makeStepModel()
        repository.fetchResult = .failure(GeneralError.customMessage("offline"))
        var edited: Result<Bool, Error>?

        viewModel.updateSegmentTime(segment: gothicSegment(in: viewModel), startTime: "09:00", endTime: "22:00") { edited = $0 }
        spin { edited != nil }
        XCTAssertTrue(viewModel.timelineStaleness.isStale)
        log.events = []
        repository.fetchResult = .success(viewModel.timeline!)
        var removed: Result<Bool, Error>?

        viewModel.removeStep(wideRangeStep(in: viewModel)) { removed = $0 }
        spin { removed != nil }

        XCTAssertEqual(log.events.first, "fetch")
        XCTAssertTrue(log.events.dropFirst().first?.hasPrefix("deleteStep:") ?? false, "\(log.events)")
    }

    func testNextWriteRefetchesBeforeWritingAfterAStepDeleteWhoseRefreshFailed() {
        let viewModel = makeStepModel()
        repository.fetchResult = .failure(GeneralError.customMessage("offline"))
        var removed: Result<Bool, Error>?

        viewModel.removeStep(wideRangeStep(in: viewModel)) { removed = $0 }
        spin { removed != nil }
        XCTAssertTrue(viewModel.timelineStaleness.isStale)
        log.events = []
        repository.fetchResult = .success(viewModel.timeline!)
        var next: Result<Bool, Error>?

        viewModel.removeStep(otherStep(in: viewModel)) { next = $0 }
        spin { next != nil }

        XCTAssertEqual(log.events.first, "fetch")
        XCTAssertTrue(log.events.dropFirst().first?.hasPrefix("deleteStep:") ?? false, "\(log.events)")
    }

    func testNextWriteRefetchesBeforeWritingAfterASegmentDeleteWhoseRefreshFailed() {
        let viewModel = makeSegmentModel([bookedSegment("A"), bookedSegment("Z")])
        var removed: Result<Bool, Error>?

        viewModel.removeSegment(viewModel.timeline!.tripProfile!.segments[1]) { removed = $0 }
        spin { removed != nil }
        XCTAssertEqual(writeEvents, ["deleteSegment:1"])
        XCTAssertTrue(viewModel.timelineStaleness.isStale)
        log.events = []
        repository.fetchResult = .success(timeline([bookedSegment("A")]))
        var next: Result<Bool, Error>?

        viewModel.removeSegment(viewModel.timeline!.tripProfile!.segments[0]) { next = $0 }
        spin { next != nil }

        XCTAssertEqual(log.events, ["fetch", "deleteSegment:0", "fetch"])
    }

    func testNextWriteRefetchesBeforeWritingAfterASmartSegmentCreateWhoseRefreshFailed() {
        let viewModel = makeSegmentModel([bookedSegment("A"), bookedSegment("Z")])

        viewModel.createSmartRecommendationSegment(from: smartCreateData())
        spin { viewModel.timelineStaleness.isStale }
        XCTAssertTrue(log.events.contains("createEdit"))
        XCTAssertTrue(viewModel.timelineStaleness.isStale)
        spin(timeout: 1) { false }
        log.events = []
        repository.fetchResult = .success(timeline([bookedSegment("A"), bookedSegment("Z")]))
        var next: Result<Bool, Error>?

        viewModel.removeSegment(viewModel.timeline!.tripProfile!.segments[1]) { next = $0 }
        spin { next != nil }

        let firstDelete = log.events.firstIndex(of: "deleteSegment:1")
        XCTAssertNotNil(firstDelete, "\(log.events)")
        XCTAssertTrue(log.events.prefix(firstDelete ?? 0).contains("fetch"), "\(log.events)")
    }

    func testSuccessfulRefetchAfterAWriteClearsStaleness() {
        let viewModel = makeStepModel()
        var removed: Result<Bool, Error>?

        viewModel.removeStep(wideRangeStep(in: viewModel)) { removed = $0 }
        spin { removed != nil }

        XCTAssertEqual(log.events, ["deleteStep:126396", "fetch"])
        XCTAssertFalse(viewModel.timelineStaleness.isStale)
    }

    // MARK: - Cancel

    func testScreenClosingWhilePreRefreshIsInFlightDropsTheWriteWithoutWriteOrError() {
        let viewModel = makeSegmentModel([bookedSegment("A"), bookedSegment("Z")])
        repository.holdFetches = true
        repository.fetchResult = .success(timeline([bookedSegment("A"), bookedSegment("Z")]))
        viewModel.markTimelineStale()
        var dropped = 0
        var ran = 0
        var failures = 0

        viewModel.enqueueTimelineWrite({ finished in ran += 1; finished() },
                                       onDrop: { dropped += 1 },
                                       onRefreshFailure: { _ in failures += 1 })
        viewModel.removeSegment(viewModel.timeline!.tripProfile!.segments[1])
        XCTAssertEqual(log.events, ["fetch"])

        _ = viewModel.timelineScreenDidClose()
        repository.holdFetches = false
        repository.releaseParkedFetches()
        spin { dropped >= 1 }

        XCTAssertEqual(dropped, 1)
        XCTAssertEqual(ran, 0)
        XCTAssertEqual(failures, 0)
        XCTAssertEqual(writeEvents, [])
        XCTAssertTrue(spy.errors.isEmpty)
    }

    func testScreenClosingWhilePreRefreshIsInFlightDoesNotWriteTheHeldRemoval() {
        let viewModel = makeSegmentModel([bookedSegment("A"), bookedSegment("Z")])
        repository.holdFetches = true
        repository.fetchResult = .success(timeline([bookedSegment("A"), bookedSegment("Z")]))
        viewModel.markTimelineStale()
        var result: Result<Bool, Error>?

        viewModel.removeSegment(viewModel.timeline!.tripProfile!.segments[1]) { result = $0 }
        _ = viewModel.timelineScreenDidClose()
        repository.holdFetches = false
        repository.releaseParkedFetches()
        spin(timeout: 1) { false }

        XCTAssertEqual(writeEvents, [])
        XCTAssertTrue(spy.errors.isEmpty)
        XCTAssertNil(result)
        XCTAssertFalse(viewModel.syncGate.isBusy)
    }
}
