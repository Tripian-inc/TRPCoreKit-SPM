import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// I1: overlapping full GETs of the timeline are ordered; only the response of the newest fetch is applied.
final class Finding57OutOfOrderRefreshTests: XCTestCase {

    private var repository: F57ParkingRepository!
    private var model: TRPTimelineItineraryViewModel!
    private var spy: SilentSyncDelegateSpy!
    private var suite: String!
    private var savedProvider: TripianProvider!
    private var baselineUpdates = 0
    private var baselineHiddenPreloaders = 0

    override func setUp() {
        super.setUp()
        savedProvider = TRPCoreKit.shared.provider
        TRPCoreKit.shared.provider = .nexus
        suite = "Finding57-\(UUID().uuidString)"
        repository = F57ParkingRepository()
        spy = SilentSyncDelegateSpy()
        model = F57.makeViewModel(F57.timeline([a()]), repository: repository, defaultsSuite: suite)
        model.delegate = spy
        F57.spin(timeout: 0.3) { false }
        baselineUpdates = spy.updateCount
        baselineHiddenPreloaders = hiddenPreloaders
    }

    override func tearDown() {
        TRPTimelineRefreshState.shared.setIdle()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        TRPCoreKit.shared.provider = savedProvider
        model = nil
        repository = nil
        spy = nil
        super.tearDown()
    }

    private func a() -> TRPTimelineSegment { F57.manualActivity("A", start: "2026-07-02 10:00", end: "2026-07-02 12:00") }
    private func b() -> TRPTimelineSegment { F57.manualActivity("B", start: "2026-07-02 13:00", end: "2026-07-02 15:00") }
    private func c() -> TRPTimelineSegment { F57.manualActivity("C", start: "2026-07-02 16:00", end: "2026-07-02 18:00") }

    private func dayTwoCount() -> Int {
        F57.selectDay(F57.dayTwo, in: model)
        return F57.listedItems(model).count
    }

    private var hiddenPreloaders: Int { spy.preloaderCalls.filter { !$0 }.count }

    private func finishRefreshes(_ expected: Int) {
        F57.spin { spy.updateCount >= baselineUpdates + expected }
    }

    private func finishHandledResponses(_ expected: Int) {
        F57.spin { hiddenPreloaders >= baselineHiddenPreloaders + expected }
    }

    private func refresh(_ completed: @escaping () -> Void) {
        model.fetchAndRefreshTimeline { _ in completed() }
    }

    func testTwoRefreshesStartedBackToBackAreBothInFlight() {
        model.fetchAndRefreshTimeline(completion: nil)
        model.fetchAndRefreshTimeline(completion: nil)

        XCTAssertEqual(repository.parkedFetchCount, 2, "no in-flight guard: the second GET starts while the first is pending")
    }

    func testOlderResponseArrivingLastIsDroppedAndTheNewestTimelineStays() {
        var completions = 0
        refresh { completions += 1 }
        refresh { completions += 1 }

        repository.release(1, with: F57.timeline([a(), b(), c()]))
        F57.spin { completions >= 1 }
        XCTAssertEqual(dayTwoCount(), 3)

        repository.release(0, with: F57.timeline([a(), b()]))
        F57.spin { completions >= 2 }

        XCTAssertEqual(completions, 2)
        XCTAssertEqual(spy.updateCount, baselineUpdates + 1)
        XCTAssertEqual(model.timeline?.tripProfile?.segments.filter { $0.title != "TimelineDate" }.count, 3)
        XCTAssertEqual(dayTwoCount(), 3)
    }

    func testResponsesArrivingInRequestOrderKeepTheNewestTimeline() {
        var completions = 0
        refresh { completions += 1 }
        refresh { completions += 1 }

        repository.release(0, with: F57.timeline([a(), b()]))
        F57.spin { completions >= 1 }
        repository.release(1, with: F57.timeline([a(), b(), c()]))
        F57.spin { completions >= 2 }

        XCTAssertEqual(completions, 2)
        XCTAssertEqual(spy.updateCount, baselineUpdates + 1)
        XCTAssertEqual(dayTwoCount(), 3)
    }

    func testSupersededResponseDoesNotClearTheStaleMark() {
        var completions = 0
        refresh { completions += 1 }
        model.timelineStaleness.markStale()
        refresh { completions += 1 }

        repository.release(0, with: F57.timeline([a(), b()]))
        F57.spin { completions >= 1 }

        XCTAssertTrue(model.timelineStaleness.isStale)
        XCTAssertEqual(spy.updateCount, baselineUpdates)

        repository.release(1, with: F57.timeline([a(), b(), c()]))
        F57.spin { completions >= 2 }

        XCTAssertFalse(model.timelineStaleness.isStale)
    }

    func testThreeCompletedPollsStartThreeFullGets() {
        for _ in 0..<3 {
            TRPTimelineRefreshState.shared.setRefreshing()
            TRPTimelineRefreshState.shared.setCompleted()
        }
        F57.spin { repository.fetchCount >= 3 }

        XCTAssertEqual(repository.fetchCount, 3, "each completed poll triggers its own refreshTimeline GET")
        XCTAssertEqual(repository.parkedFetchCount, 3)
    }

    func testThreeParkedGetsReleasedNewestFirstKeepTheNewestResponseOnScreen() {
        for _ in 0..<3 {
            TRPTimelineRefreshState.shared.setRefreshing()
            TRPTimelineRefreshState.shared.setCompleted()
        }
        F57.spin { repository.parkedFetchCount >= 3 }
        XCTAssertEqual(repository.parkedFetchCount, 3)

        repository.release(2, with: F57.timeline([a(), b(), c()]))
        repository.release(1, with: F57.timeline([a(), b()]))
        repository.release(0, with: F57.timeline([a()]))
        finishHandledResponses(3)

        XCTAssertEqual(spy.updateCount, baselineUpdates + 1)
        XCTAssertEqual(dayTwoCount(), 3)
    }

    func testRefreshWithoutTripHashDoesNotStartAGet() {
        let other = F57.makeViewModel(F57.timeline([]), repository: repository, defaultsSuite: suite)
        other.timeline = nil

        other.fetchAndRefreshTimeline(completion: nil)

        XCTAssertEqual(repository.fetchCount, 0)
    }
}
