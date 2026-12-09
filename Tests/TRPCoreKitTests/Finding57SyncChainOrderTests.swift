import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// The open-time sync runs one request after the other: the date-range PUT, a fresh GET, the deletes, the booked
/// re-times. Every indexed write addresses the server's order; a superseded GET is retried, and a failed GET or one
/// superseded three times stops the indexed writes.
final class Finding57SyncChainOrderTests: XCTestCase {

    private var repository: F57ParkingRepository!
    private var model: TRPTimelineItineraryViewModel!
    private var suite: String!
    private var savedProvider: TripianProvider!

    override func setUp() {
        super.setUp()
        savedProvider = TRPCoreKit.shared.provider
        TRPCoreKit.shared.provider = .nexus
        suite = "Finding57Chain-\(UUID().uuidString)"
        repository = F57ParkingRepository()
    }

    override func tearDown() {
        TRPTimelineRefreshState.shared.setIdle()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        TRPCoreKit.shared.provider = savedProvider
        model = nil
        repository = nil
        super.tearDown()
    }

    private func wideHost() -> TRPItineraryWithActivities {
        F57.itinerary(start: "2026-07-01 00:00", end: "2026-07-06 23:59", hostItems: [F57.hostItem("A")])
    }

    private func sameRangeHost() -> TRPItineraryWithActivities {
        F57.itinerary(hostItems: [F57.hostItem("A")])
    }

    private func bookedA(inSync: Bool) -> TRPTimelineSegment {
        guard inSync else { return F57.bookedActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00") }
        let segment = F57.bookedActivity("A", start: "2026-07-02 09:00", end: "2026-07-02 10:00")
        segment.additionalData?.duration = nil
        return segment
    }

    private func bookedXInRemovedCity() -> TRPTimelineSegment {
        F57.bookedActivity("X", start: "2026-07-03 10:00", end: "2026-07-03 12:00", cityId: 2)
    }

    private func serverTimeline(_ segments: [TRPTimelineSegment], end: String = "2026-07-06 23:59") -> TRPTimeline {
        F57.timeline([F57.sentinel(end: end)] + segments, withSentinel: false)
    }

    private func open(_ shown: [TRPTimelineSegment], host: TRPItineraryWithActivities) {
        model = F57.makeViewModel(F57.timeline([]), repository: repository, defaultsSuite: suite)
        model.applyFetchedTimeline(F57.timeline(shown), itineraryModel: host)
    }

    private func waitForParkedFetches(_ count: Int) {
        F57.spin { repository.parkedFetchCount >= count }
        XCTAssertEqual(repository.parkedFetchCount, count)
    }

    private func waitForSyncEnd() {
        F57.spin { !model.syncGate.isBusy }
        XCTAssertFalse(model.syncGate.isBusy)
    }

    private var activityIds: [String?] {
        (model.timeline?.tripProfile?.segments ?? []).filter { $0.title != "TimelineDate" }.map { $0.additionalData?.activityId }
    }

    func testDateRangePutIsAwaitedThenRefetchedBeforeDeletesAndBookedPutAddressTheServerOrder() {
        open([bookedA(inSync: false), bookedXInRemovedCity()], host: wideHost())
        waitForParkedFetches(1)
        XCTAssertEqual(repository.events, ["PUT", "GET"])
        XCTAssertEqual(repository.createdProfiles.first?.startDate, "2026-07-01 00:00")
        XCTAssertEqual(repository.createdProfiles.first?.endDate, "2026-07-06 23:59")

        repository.release(0, with: serverTimeline([bookedXInRemovedCity(), bookedA(inSync: false)]))
        waitForParkedFetches(2)
        repository.release(1, with: serverTimeline([bookedA(inSync: true)]))
        waitForSyncEnd()

        XCTAssertEqual(repository.events, ["PUT", "GET", "DELETE 1", "PUT", "GET"])
        XCTAssertEqual(repository.createdProfiles.count, 2)
        XCTAssertEqual(repository.createdProfiles[1].segmentIndex, 1)
        XCTAssertEqual(repository.createdProfiles[1].additionalData?.activityId, "A")
        XCTAssertEqual(repository.createdProfiles[1].startDate, "2026-07-02 09:00")
        XCTAssertEqual(activityIds, ["A"])
    }

    func testWithoutADateRangePutTheChainSendsNoGetBeforeItsWrites() {
        open([bookedA(inSync: true), bookedXInRemovedCity()], host: sameRangeHost())
        waitForParkedFetches(1)

        XCTAssertEqual(repository.events, ["DELETE 2", "GET"])
        XCTAssertEqual(repository.createdProfiles.count, 0)

        repository.release(0, with: F57.timeline([bookedA(inSync: true)]))
        waitForSyncEnd()
        XCTAssertEqual(repository.events, ["DELETE 2", "GET"])
    }

    func testDateRangePutOkAndRefetchFailedSendsNoIndexedWriteAndMarksTheTimelineStale() {
        open([bookedA(inSync: false), bookedXInRemovedCity()], host: wideHost())
        waitForParkedFetches(1)

        repository.fail(0)
        waitForSyncEnd()

        XCTAssertEqual(repository.events, ["PUT", "GET"])
        XCTAssertEqual(repository.deletedIndexes, [])
        XCTAssertEqual(repository.createdProfiles.count, 1)
        XCTAssertTrue(model.timelineStaleness.isStale)
        XCTAssertEqual(activityIds, ["A", "X"])
    }

    func testAFailedDateRangePutIsStillRefetchedBeforeTheIndexedWritesUseTheFreshOrder() {
        repository.createEditResult = .failure(GeneralError.customMessage("put failed"))
        open([bookedXInRemovedCity(), bookedA(inSync: false)], host: wideHost())
        waitForParkedFetches(1)
        XCTAssertEqual(repository.events, ["PUT", "GET"])

        repository.release(0, with: serverTimeline([bookedA(inSync: false), bookedXInRemovedCity()]))
        waitForParkedFetches(2)

        XCTAssertEqual(repository.events, ["PUT", "GET", "DELETE 2", "PUT", "GET"])
        XCTAssertEqual(repository.createdProfiles[1].segmentIndex, 1)

        repository.release(1, with: serverTimeline([bookedA(inSync: false)]))
        waitForSyncEnd()
    }

    func testAFailedDateRangePutAndAFailedRefetchSendNoIndexedWriteAndMarkTheTimelineStale() {
        repository.createEditResult = .failure(GeneralError.customMessage("put failed"))
        open([bookedA(inSync: false), bookedXInRemovedCity()], host: wideHost())
        waitForParkedFetches(1)

        repository.fail(0)
        waitForSyncEnd()

        XCTAssertEqual(repository.events, ["PUT", "GET"])
        XCTAssertEqual(repository.deletedIndexes, [])
        XCTAssertTrue(model.timelineStaleness.isStale)
    }

    func testAFailedDeleteIsFollowedByARefetchAndTheBookedPutResolvesInTheFreshOrder() {
        repository.deleteResult = .failure(GeneralError.customMessage("delete failed"))
        open([bookedXInRemovedCity(), bookedA(inSync: false)], host: sameRangeHost())
        waitForParkedFetches(1)
        XCTAssertEqual(repository.events, ["DELETE 1", "GET"])
        XCTAssertEqual(repository.createdProfiles.count, 0)

        repository.release(0, with: F57.timeline([bookedA(inSync: false)]))
        waitForParkedFetches(2)

        XCTAssertEqual(repository.events, ["DELETE 1", "GET", "PUT", "GET"])
        XCTAssertEqual(repository.createdProfiles.first?.segmentIndex, 1)

        repository.release(1, with: F57.timeline([bookedA(inSync: true)]))
        waitForSyncEnd()
        XCTAssertFalse(model.timelineStaleness.isStale)
    }

    func testAnUnconfirmedDeleteKeepsTheMirrorAndTheBookedPutResolvesInTheRefetchedOrder() {
        repository.deleteResult = .success(false)
        open([bookedXInRemovedCity(), bookedA(inSync: false)], host: sameRangeHost())
        waitForParkedFetches(1)
        XCTAssertEqual(repository.events, ["DELETE 1", "GET"])
        XCTAssertEqual(repository.createdProfiles.count, 0)

        repository.release(0, with: F57.timeline([bookedXInRemovedCity(), bookedA(inSync: false)]))
        waitForParkedFetches(2)

        XCTAssertEqual(repository.events, ["DELETE 1", "GET", "PUT", "GET"])
        XCTAssertEqual(repository.createdProfiles.first?.segmentIndex, 2)
        XCTAssertEqual(repository.createdProfiles.first?.additionalData?.activityId, "A")

        repository.release(1, with: F57.timeline([bookedXInRemovedCity(), bookedA(inSync: true)]))
        waitForSyncEnd()
    }

    func testAFailedDeleteAndAFailedRefetchSendNoBookedPut() {
        repository.deleteResult = .failure(GeneralError.customMessage("delete failed"))
        open([bookedXInRemovedCity(), bookedA(inSync: false)], host: sameRangeHost())
        waitForParkedFetches(1)

        repository.fail(0)
        waitForSyncEnd()

        XCTAssertEqual(repository.events, ["DELETE 1", "GET"])
        XCTAssertEqual(repository.createdProfiles.count, 0)
        XCTAssertTrue(model.timelineStaleness.isStale)
    }

    func testAmbiguousDeleteCandidateIsSkippedAndTheChainStillEndsWithARefetch() {
        open([bookedXInRemovedCity(), bookedXInRemovedCity(), bookedA(inSync: true)], host: sameRangeHost())
        waitForParkedFetches(1)

        XCTAssertEqual(repository.events, ["GET"])
        XCTAssertEqual(repository.deletedIndexes, [])

        repository.release(0, with: F57.timeline([bookedXInRemovedCity(), bookedXInRemovedCity(), bookedA(inSync: true)]))
        waitForSyncEnd()
        XCTAssertEqual(repository.deletedIndexes, [])
    }

    func testBookedPutIsSkippedWhenItsSegmentMatchesNoSingleServerSegment() {
        open([bookedA(inSync: false), bookedA(inSync: false)], host: sameRangeHost())

        XCTAssertFalse(model.syncGate.isBusy)
        XCTAssertEqual(repository.events, [])
        XCTAssertEqual(repository.createdProfiles.count, 0)
    }

    func testAPollDuringTheChainRefetchMakesTheChainRefetchAgainAndRunItsWrites() {
        open([bookedA(inSync: false), bookedXInRemovedCity()], host: wideHost())
        waitForParkedFetches(1)
        model.fetchAndRefreshTimeline(completion: nil)
        XCTAssertEqual(repository.parkedFetchCount, 2)

        repository.release(0, with: serverTimeline([bookedXInRemovedCity(), bookedA(inSync: false)]))
        waitForParkedFetches(3)
        XCTAssertEqual(repository.events, ["PUT", "GET", "GET", "GET"])

        repository.release(1, with: serverTimeline([bookedA(inSync: false)]))
        repository.release(2, with: serverTimeline([bookedXInRemovedCity(), bookedA(inSync: false)]))
        waitForParkedFetches(4)

        XCTAssertEqual(repository.events, ["PUT", "GET", "GET", "GET", "DELETE 1", "PUT", "GET"])
        XCTAssertEqual(repository.createdProfiles[1].segmentIndex, 1)

        repository.release(3, with: serverTimeline([bookedA(inSync: true)]))
        waitForSyncEnd()
        XCTAssertEqual(activityIds, ["A"])
        XCTAssertFalse(model.timelineStaleness.isStale)
    }

    func testAChainRefetchSupersededThreeTimesEndsWithoutIndexedWritesAndLeavesItStale() {
        open([bookedA(inSync: false), bookedXInRemovedCity()], host: wideHost())
        waitForParkedFetches(1)

        for (attempt, chainFetch) in [0, 2, 4].enumerated() {
            model.fetchAndRefreshTimeline(completion: nil)
            repository.release(chainFetch, with: serverTimeline([bookedXInRemovedCity(), bookedA(inSync: false)]))
            if attempt < 2 { waitForParkedFetches(chainFetch + 3) }
        }
        waitForSyncEnd()

        XCTAssertEqual(repository.parkedFetchCount, 6)
        XCTAssertEqual(repository.deletedIndexes, [])
        XCTAssertEqual(repository.createdProfiles.count, 1)
        XCTAssertTrue(model.timelineStaleness.isStale)
    }

    func testAFailedDeleteRefetchSupersededThreeTimesSendsNoBookedPutAndLeavesTheTimelineStale() {
        repository.deleteResult = .failure(GeneralError.customMessage("delete failed"))
        open([bookedXInRemovedCity(), bookedA(inSync: false)], host: sameRangeHost())
        waitForParkedFetches(1)

        for (attempt, chainFetch) in [0, 2, 4].enumerated() {
            model.fetchAndRefreshTimeline(completion: nil)
            repository.release(chainFetch, with: F57.timeline([bookedA(inSync: false)]))
            if attempt < 2 { waitForParkedFetches(chainFetch + 3) }
        }
        waitForSyncEnd()

        XCTAssertEqual(repository.parkedFetchCount, 6)
        XCTAssertEqual(repository.createdProfiles.count, 0)
        XCTAssertTrue(model.timelineStaleness.isStale)
    }

    func testFetchAndRefreshTimelineCalledOffTheMainQueueStartsItsFetchOnTheMainQueue() {
        open([bookedXInRemovedCity(), bookedA(inSync: false)], host: sameRangeHost())
        waitForParkedFetches(1)
        repository.release(0, with: F57.timeline([bookedA(inSync: true)]))
        waitForSyncEnd()
        let before = repository.parkedFetchCount

        DispatchQueue.global().async { [model] in model?.fetchAndRefreshTimeline(completion: nil) }
        F57.spin { repository.parkedFetchCount > before }

        XCTAssertEqual(repository.parkedFetchCount, before + 1)
    }

    func testManualItemsOutsideTheHostScopeWidenTheRangeAndAreNeverDeleted() {
        let host = F57.itinerary(cityIds: [1])
        let late = F57.manualActivity("M", start: "2026-07-08 10:00", end: "2026-07-08 12:00", cityId: 3)
        open([late], host: host)
        waitForParkedFetches(1)

        XCTAssertEqual(repository.createdProfiles.first?.startDate, "2026-07-01 00:00")
        XCTAssertEqual(repository.createdProfiles.first?.endDate, "2026-07-08 23:59")
        XCTAssertEqual(model.destinationItems.map { $0.cityId }, [1, 3])
        XCTAssertEqual(model.itineraryModel?.endDatetime, "2026-07-05 23:59")

        repository.release(0, with: serverTimeline([F57.manualActivity("M", start: "2026-07-08 10:00", end: "2026-07-08 12:00", cityId: 3)],
                                                   end: "2026-07-08 23:59"))
        waitForSyncEnd()

        XCTAssertEqual(repository.events, ["PUT", "GET"])
        XCTAssertEqual(repository.deletedIndexes, [])
        XCTAssertEqual(activityIds, ["M"])
        XCTAssertTrue(F57.dayKeys(model).contains("2026-07-08"))
    }

    private func lateManualItem() -> TRPTimelineSegment {
        F57.manualActivity("M", start: "2026-07-08 10:00", end: "2026-07-08 12:00")
    }

    private func openWithFailedRangePutAndOldServerRange(delegate: TRPTimelineItineraryViewModelDelegate) {
        repository.createEditResult = .failure(GeneralError.customMessage("put failed"))
        model = F57.makeViewModel(F57.timeline([]), repository: repository, defaultsSuite: suite)
        model.delegate = delegate
        model.applyFetchedTimeline(F57.timeline([lateManualItem()]), itineraryModel: F57.itinerary())
        waitForParkedFetches(1)
        XCTAssertEqual(repository.createdProfiles.first?.endDate, "2026-07-08 23:59")

        repository.release(0, with: serverTimeline([lateManualItem()], end: "2026-07-05 23:59"))
        waitForSyncEnd()
    }

    func testAFailedRangePutWithASuccessfulRefetchStillListsTheDayOfAManualItemOutsideTheServerRange() {
        let spy = SilentSyncDelegateSpy()
        openWithFailedRangePutAndOldServerRange(delegate: spy)

        XCTAssertEqual(repository.events, ["PUT", "GET"])
        XCTAssertEqual(model.timeline?.tripProfile?.segments.first?.endDate, "2026-07-05 23:59")
        XCTAssertEqual(F57.dayKeys(model), ["2026-07-01", "2026-07-02", "2026-07-03", "2026-07-04",
                                            "2026-07-05", "2026-07-06", "2026-07-07", "2026-07-08"])
        F57.selectDay("2026-07-08", in: model)
        XCTAssertEqual(F57.listedItems(model).compactMap { $0.title }, ["Tour M"])
        XCTAssertFalse(spy.hasErrorUI, "errors \(spy.errors) messages \(spy.messages)")
        XCTAssertTrue(model.timelineStaleness.isStale)
    }

    func testAfterAFailedRangePutTheNextUserWriteRefetchesFirstAndTheManualDayStaysListed() {
        let spy = SilentSyncDelegateSpy()
        openWithFailedRangePutAndOldServerRange(delegate: spy)

        var wrote = false
        model.runGatedWrite(onDrop: {}, onRefreshFailure: { _ in }) { finished in
            wrote = true
            finished()
        }
        XCTAssertFalse(wrote)
        waitForParkedFetches(2)
        guard repository.parkedFetchCount == 2 else { return }

        repository.release(1, with: serverTimeline([lateManualItem()], end: "2026-07-05 23:59"))
        F57.spin { wrote }

        XCTAssertTrue(wrote)
        XCTAssertEqual(repository.events, ["PUT", "GET", "GET"])
        XCTAssertTrue(F57.dayKeys(model).contains("2026-07-08"))
        XCTAssertFalse(model.timelineStaleness.isStale)
        XCTAssertFalse(spy.hasErrorUI, "errors \(spy.errors) messages \(spy.messages)")
    }

    func testASupersededSilentRefreshIsDroppedAndReportedAsSuperseded() {
        model = F57.makeViewModel(F57.timeline([bookedA(inSync: true)]), repository: repository, defaultsSuite: suite)
        var outcome: Result<Void, Error>?
        model.silentlyRefreshTimeline { outcome = $0 }
        model.fetchAndRefreshTimeline(completion: nil)
        XCTAssertEqual(repository.parkedFetchCount, 2)

        repository.release(0, with: F57.timeline([bookedA(inSync: true), bookedXInRemovedCity()]))
        F57.spin { outcome != nil }

        guard case .failure(let error)? = outcome else { return XCTFail("expected a superseded failure") }
        XCTAssertTrue(error is TimelineRefreshSupersededError)
        XCTAssertFalse(model.timelineStaleness.isStale)
        XCTAssertEqual(activityIds, ["A"])
    }

    func testRefreshIfStaleRefetchesAgainWhenItsRefreshIsSuperseded() {
        model = F57.makeViewModel(F57.timeline([bookedA(inSync: true)]), repository: repository, defaultsSuite: suite)
        model.timelineStaleness.markStale()
        var outcome: Result<Void, Error>?
        model.refreshTimelineIfStale { outcome = $0 }
        model.fetchAndRefreshTimeline(completion: nil)

        repository.release(0, with: F57.timeline([bookedA(inSync: true)]))
        waitForParkedFetches(3)
        XCTAssertNil(outcome)

        repository.release(1, with: F57.timeline([bookedA(inSync: true)]))
        repository.release(2, with: F57.timeline([bookedA(inSync: true), bookedXInRemovedCity()]))
        F57.spin { outcome != nil }

        guard case .success? = outcome else { return XCTFail("expected the retried refresh to succeed") }
        XCTAssertFalse(model.timelineStaleness.isStale)
        XCTAssertEqual(activityIds, ["A", "X"])
    }

    func testRefreshIfStaleGivesUpAfterThreeSupersededRefetchesAndStaysStale() {
        model = F57.makeViewModel(F57.timeline([bookedA(inSync: true)]), repository: repository, defaultsSuite: suite)
        model.timelineStaleness.markStale()
        var outcome: Result<Void, Error>?
        model.refreshTimelineIfStale { outcome = $0 }

        for (attempt, refreshFetch) in [0, 2, 4].enumerated() {
            model.fetchAndRefreshTimeline(completion: nil)
            repository.release(refreshFetch, with: F57.timeline([bookedA(inSync: true)]))
            if attempt < 2 { waitForParkedFetches(refreshFetch + 3) }
        }
        F57.spin { outcome != nil }

        guard case .failure(let error)? = outcome else { return XCTFail("expected the refresh to give up") }
        XCTAssertTrue(error is TimelineRefreshSupersededError)
        XCTAssertEqual(repository.parkedFetchCount, 6)
        XCTAssertTrue(model.timelineStaleness.isStale)
    }

    func testFetchSequencerTreatsOnlyTheLatestStartedFetchAsCurrent() {
        var sequencer = TimelineFetchSequencer()
        let first = sequencer.fetchStarted()
        XCTAssertTrue(sequencer.isLatest(first))

        let second = sequencer.fetchStarted()

        XCTAssertFalse(sequencer.isLatest(first))
        XCTAssertTrue(sequencer.isLatest(second))
    }
}
