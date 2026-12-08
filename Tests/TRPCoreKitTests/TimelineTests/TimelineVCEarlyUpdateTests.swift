import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// Timeline screen behaviour when the view model reports content before UIKit loaded the view, and the gate count when the view model is released after close.
final class TimelineVCEarlyUpdateTests: XCTestCase {

    private var log: StaleWriteEventLog!
    private var repository: StaleWriteRepository!
    private var stepRepository: StaleWriteStepRepository!
    private var suiteName: String!
    private var viewModel: TRPTimelineItineraryViewModel?
    private var viewController: TRPTimelineItineraryVC?

    override func setUp() {
        super.setUp()
        suiteName = "TimelineVCEarlyUpdateTests-\(UUID().uuidString)"
        log = StaleWriteEventLog()
        repository = StaleWriteRepository(log: log)
        stepRepository = StaleWriteStepRepository(log: log)
    }

    override func tearDown() {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        viewController = nil
        viewModel = nil
        repository = nil
        stepRepository = nil
        log = nil
        super.tearDown()
    }

    private func city() -> TRPCity {
        TRPCity(id: 1, name: "City1", coordinate: TRPLocation(lat: 1, lon: 2))
    }

    private func segment(_ activityId: String, start: String, end: String) -> TRPTimelineSegment {
        let item = TRPSegmentActivityItem(activityId: activityId, bookingId: nil, title: "Tour \(activityId)", imageUrl: nil,
                                          description: nil, startDatetime: start, endDatetime: end,
                                          coordinate: TRPLocation(lat: 1, lon: 2), cancellation: nil,
                                          adultCount: 2, childCount: 0, cityId: 1, lineId: nil)
        let segment = TRPTimelineSegment()
        segment.segmentType = .bookedActivity
        segment.cityId = 1
        segment.city = city()
        segment.title = "Tour \(activityId)"
        segment.startDate = start
        segment.endDate = end
        segment.additionalData = item
        return segment
    }

    private func timeline() -> TRPTimeline {
        let profile = TRPTimelineProfile()
        profile.segments = [segment("A", start: "2026-07-02 09:00", end: "2026-07-02 10:00"),
                            segment("Z", start: "2026-07-03 09:00", end: "2026-07-03 10:00")]
        return TRPTimeline(id: 1, tripHash: "hash-1", tripProfile: profile, city: city(), plans: [], segments: nil)
    }

    private func makeViewModel() -> TRPTimelineItineraryViewModel {
        let model = TRPTimelineItineraryViewModel(timeline: timeline())
        model.currentDate = { Date(timeIntervalSince1970: 1_764_547_200) }
        model.timelineRepository = repository
        model.timelineModeUseCases = TRPTimelineModeUseCases(
            timelineRepository: repository,
            planRepository: MockTimelinePlanRepository(),
            stepRepository: stepRepository,
            timelineModelRepository: MockTimelineModelRepository(),
            poiRepository: MockPoiRepository()
        )
        model.removedActivityExclusionDefaults = UserDefaults(suiteName: suiteName)!
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        return model
    }

    private func spin(timeout: TimeInterval = 3, until condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    private func makeController() -> TRPTimelineItineraryVC {
        let model = makeViewModel()
        viewModel = model
        let controller = TRPTimelineItineraryVC(viewModel: model)
        viewController = controller
        return controller
    }

    func testLoudUpdateBeforeViewLoadIsDeferredWithoutCrash() {
        let controller = makeController()

        controller.timelineItineraryViewModel(didUpdateTimeline: true)

        XCTAssertFalse(controller.isViewLoaded)
        XCTAssertTrue(controller.hasTimelineUpdateBeforeViewLoaded)
    }

    func testSilentUpdateBeforeViewLoadIsDeferredWithoutCrash() {
        let controller = makeController()

        controller.timelineItineraryViewModel(didSilentlyUpdateTimeline: true)

        XCTAssertFalse(controller.isViewLoaded)
        XCTAssertTrue(controller.hasTimelineUpdateBeforeViewLoaded)
    }

    func testViewLoadAfterAnEarlyUpdateDrawsTheDayFilter() {
        let controller = makeController()
        controller.timelineItineraryViewModel(didUpdateTimeline: true)
        controller.timelineItineraryViewModel(didSilentlyUpdateTimeline: true)

        controller.loadViewIfNeeded()

        XCTAssertTrue(controller.isViewLoaded)
        XCTAssertEqual(controller.dayFilterDates, viewModel!.getAvailableDates())
        XCTAssertFalse(controller.dayFilterDates.isEmpty)
    }

    func testEarlyUpdateDoesNotOpenAddPlanDuringViewLoad() {
        let controller = makeController()
        controller.opensAddPlanWhenReady = true
        controller.timelineItineraryViewModel(didUpdateTimeline: true)

        controller.loadViewIfNeeded()

        XCTAssertTrue(controller.opensAddPlanWhenReady)
    }

    func testUpdateAfterViewLoadWithoutEarlyUpdateOpensAddPlan() {
        let controller = makeController()
        controller.opensAddPlanWhenReady = true
        controller.loadViewIfNeeded()
        XCTAssertTrue(controller.opensAddPlanWhenReady)

        controller.timelineItineraryViewModel(didUpdateTimeline: true)

        XCTAssertFalse(controller.hasTimelineUpdateBeforeViewLoaded)
        XCTAssertFalse(controller.opensAddPlanWhenReady)
    }

    func testEarlyUpdateOpensAddPlanWhenTheViewAppears() {
        let controller = makeController()
        controller.opensAddPlanWhenReady = true
        controller.timelineItineraryViewModel(didUpdateTimeline: true)
        controller.loadViewIfNeeded()
        XCTAssertTrue(controller.opensAddPlanWhenReady)
        XCTAssertTrue(controller.hasTimelineUpdateBeforeViewLoaded)

        controller.viewDidAppear(false)

        XCTAssertFalse(controller.opensAddPlanWhenReady)
        XCTAssertFalse(controller.hasTimelineUpdateBeforeViewLoaded)
    }

    func testEarlyUpdateWithoutAnAddPlanRequestDoesNotOpenItWhenTheViewAppears() {
        let controller = makeController()
        controller.timelineItineraryViewModel(didUpdateTimeline: true)
        controller.loadViewIfNeeded()

        controller.viewDidAppear(false)

        XCTAssertFalse(controller.opensAddPlanWhenReady)
        XCTAssertFalse(controller.hasTimelineUpdateBeforeViewLoaded)
    }

    private func startRunningPreRefreshWrite(on model: TRPTimelineItineraryViewModel) {
        repository.holdFetches = true
        repository.fetchResult = .success(timeline())
        model.markTimelineStale()
        model.enqueueTimelineWrite({ finished in finished() }, onDrop: {}, onRefreshFailure: { _ in })
        XCTAssertTrue(model.syncGate.isRunning)
    }

    private func closeAndCollectLoaderHides(_ controller: TRPTimelineItineraryVC) -> [Int] {
        var hidden: [Int] = []
        controller.hideOwnWindowLoader = { hidden.append($0) }
        controller.closeTimelineScreen()
        var mainQueueDrained = false
        DispatchQueue.main.async { mainQueueDrained = true }
        spin { mainQueueDrained }
        XCTAssertTrue(mainQueueDrained)
        repository.holdFetches = false
        repository.releaseParkedFetches()
        return hidden
    }

    func testClosingWithDroppedWritesHidesOnlyTheLoaderGenerationTheScreenShowed() {
        let controller = makeController()
        startRunningPreRefreshWrite(on: viewModel!)
        controller.shownWindowLoaderGeneration = 7

        XCTAssertEqual(closeAndCollectLoaderHides(controller), [7])
    }

    func testClosingWithDroppedWritesLeavesTheLoaderAloneWhenTheScreenNeverShowedIt() {
        let controller = makeController()
        startRunningPreRefreshWrite(on: viewModel!)

        XCTAssertEqual(closeAndCollectLoaderHides(controller), [])
    }

    func testClosingWithoutDroppedWritesLeavesTheLoaderAlone() {
        let controller = makeController()
        controller.shownWindowLoaderGeneration = 7

        XCTAssertEqual(closeAndCollectLoaderHides(controller), [])
    }

    func testClosingTheScreenWithARunningPreRefreshWriteCountsItAndNeverRunsItAfterTheViewModelIsReleased() {
        weak var weakModel: TRPTimelineItineraryViewModel?
        var dropped = 0
        var ran = 0
        var closeCount = 0
        autoreleasepool {
            let model = makeViewModel()
            weakModel = model
            repository.holdFetches = true
            repository.fetchResult = .success(timeline())
            model.markTimelineStale()
            model.enqueueTimelineWrite({ finished in ran += 1; finished() },
                                       onDrop: { dropped += 1 },
                                       onRefreshFailure: { _ in })
            XCTAssertEqual(log.events, ["fetch"])
            XCTAssertTrue(model.syncGate.isRunning)

            closeCount = model.timelineScreenDidClose()
        }

        XCTAssertEqual(closeCount, 1)
        XCTAssertNil(weakModel, "view model must be released")

        repository.holdFetches = false
        repository.releaseParkedFetches()
        spin(timeout: 1) { false }

        XCTAssertEqual(ran, 0)
        XCTAssertEqual(dropped, 0)
        XCTAssertEqual(log.events.filter { $0 != "fetch" }, [])
    }
}
