import XCTest
@testable import TRPCoreKit

/// Unit tests of the sync write gate that holds user writes behind the post-load sync chain.
final class TimelineSyncGateTests: XCTestCase {

    private var gate: TimelineSyncGate!
    private var log: [String] = []
    private var finishers: [String: () -> Void] = [:]

    override func setUp() {
        super.setUp()
        gate = TimelineSyncGate()
        log = []
        finishers = [:]
    }

    override func tearDown() {
        gate = nil
        finishers = [:]
        super.tearDown()
    }

    private func enqueue(_ name: String) {
        gate.enqueue({ [weak self] finished in
            self?.log.append("run:\(name)")
            self?.finishers[name] = finished
        }, onDrop: { [weak self] in
            self?.log.append("drop:\(name)")
        })
    }

    func testIdleGateIsNotBusy() {
        XCTAssertFalse(gate.isBusy)
        XCTAssertFalse(gate.isSyncing)
        XCTAssertEqual(gate.pendingCount, 0)
    }

    func testActionRunsImmediatelyWhenNothingIsSyncing() {
        enqueue("a")
        XCTAssertEqual(log, ["run:a"])
        XCTAssertTrue(gate.isBusy)
        finishers["a"]?()
        XCTAssertFalse(gate.isBusy)
    }

    func testActionsAreHeldWhileSyncing() {
        gate.syncStarted()
        XCTAssertTrue(gate.isBusy)
        enqueue("a")
        enqueue("b")
        XCTAssertEqual(log, [])
        XCTAssertEqual(gate.pendingCount, 2)
    }

    func testHeldActionsRunFirstInFirstOutOneAtATimeAfterSyncEnds() {
        gate.syncStarted()
        enqueue("a")
        enqueue("b")
        enqueue("c")

        gate.syncFinished()
        XCTAssertEqual(log, ["run:a"])

        finishers["a"]?()
        XCTAssertEqual(log, ["run:a", "run:b"])

        finishers["b"]?()
        XCTAssertEqual(log, ["run:a", "run:b", "run:c"])

        finishers["c"]?()
        XCTAssertFalse(gate.isBusy)
    }

    func testSecondActionDoesNotStartUntilTheFirstFinishes() {
        enqueue("a")
        enqueue("b")
        XCTAssertEqual(log, ["run:a"])
        XCTAssertTrue(gate.isBusy)
        XCTAssertEqual(gate.pendingCount, 1)
    }

    func testNewActionQueuesBehindARunningHeldAction() {
        gate.syncStarted()
        enqueue("a")
        gate.syncFinished()
        XCTAssertEqual(log, ["run:a"])
        XCTAssertTrue(gate.isBusy)

        enqueue("b")
        XCTAssertEqual(log, ["run:a"])
        finishers["a"]?()
        XCTAssertEqual(log, ["run:a", "run:b"])
    }

    func testDoubleFinishedIsHarmless() {
        gate.syncStarted()
        enqueue("a")
        enqueue("b")
        enqueue("c")
        gate.syncFinished()

        finishers["a"]?()
        finishers["a"]?()
        XCTAssertEqual(log, ["run:a", "run:b"])
        XCTAssertTrue(gate.isRunning)

        finishers["b"]?()
        XCTAssertEqual(log, ["run:a", "run:b", "run:c"])
    }

    func testGateOpensAfterSyncEndsWithNothingHeld() {
        gate.syncStarted()
        XCTAssertTrue(gate.isBusy)
        gate.syncFinished()
        XCTAssertFalse(gate.isBusy)
        XCTAssertFalse(gate.isSyncing)
    }

    func testSyncFinishedTwiceIsHarmless() {
        gate.syncStarted()
        enqueue("a")
        gate.syncFinished()
        gate.syncFinished()
        XCTAssertEqual(log, ["run:a"])
    }

    func testFinishedFromBackgroundThreadAdvancesOnTheMainThread() {
        gate.syncStarted()
        enqueue("a")
        enqueue("b")
        gate.syncFinished()

        let finished = XCTestExpectation(description: "finished called off main")
        DispatchQueue.global().async { [finishers] in
            finishers["a"]?()
            finished.fulfill()
        }
        wait(for: [finished], timeout: 2)
        let advanced = expectation(description: "b ran")
        DispatchQueue.main.async { advanced.fulfill() }
        wait(for: [advanced], timeout: 2)
        XCTAssertEqual(log, ["run:a", "run:b"])
    }

    func testDropAllCallsEachOnDropOnceAndEmptiesTheQueue() {
        gate.syncStarted()
        enqueue("a")
        enqueue("b")

        let dropped = gate.dropAll()

        XCTAssertEqual(dropped, 2)
        XCTAssertEqual(log, ["drop:a", "drop:b"])
        XCTAssertEqual(gate.pendingCount, 0)
        gate.syncFinished()
        XCTAssertEqual(log, ["drop:a", "drop:b"])
        XCTAssertFalse(gate.isBusy)
    }

    func testDropAllCountsARunningWriteAlongsideTheQueuedOnes() {
        enqueue("a")
        enqueue("b")
        XCTAssertEqual(gate.dropAll(), 2)
    }

    func testDropAllCountsARunningWriteWithNothingQueued() {
        enqueue("a")
        XCTAssertEqual(gate.dropAll(), 1)
        XCTAssertEqual(log, ["run:a"])
        XCTAssertFalse(gate.isBusy)
    }

    func testDropAllOnAnEmptyGateDropsNothing() {
        XCTAssertEqual(gate.dropAll(), 0)
        XCTAssertEqual(log, [])
    }

    func testLateFinishedFromADroppedRunningActionStartsNothing() {
        enqueue("a")
        enqueue("b")
        XCTAssertEqual(log, ["run:a"])

        let dropped = gate.dropAll()
        XCTAssertEqual(dropped, 2)
        XCTAssertEqual(log, ["run:a", "drop:b"])

        enqueue("c")
        XCTAssertEqual(log, ["run:a", "drop:b", "run:c"])

        finishers["a"]?()
        XCTAssertTrue(gate.isRunning)
        XCTAssertEqual(log, ["run:a", "drop:b", "run:c"])

        finishers["c"]?()
        XCTAssertFalse(gate.isBusy)
    }

    func testLateFinishedAfterDropAllWithNothingQueuedDoesNotCrashOrStartAnything() {
        gate.syncStarted()
        enqueue("a")
        gate.syncFinished()
        enqueue("b")
        gate.dropAll()
        finishers["a"]?()
        XCTAssertEqual(log, ["run:a", "drop:b"])
        XCTAssertFalse(gate.isBusy)
    }

    func testSegmentKeyMatchesAnEquivalentSegmentAndRejectsADifferentOne() {
        func segment(title: String, start: String) -> TRPTimelineSegment {
            let s = TRPTimelineSegment()
            s.segmentType = .bookedActivity
            s.title = title
            s.startDate = start
            s.cityId = 3
            return s
        }
        let original = TimelineSegmentKey(segment(title: "Tour", start: "2026-07-02 09:00"))
        XCTAssertEqual(original, TimelineSegmentKey(segment(title: "Tour", start: "2026-07-02 09:00")))
        XCTAssertNotEqual(original, TimelineSegmentKey(segment(title: "Tour", start: "2026-07-02 10:00")))
        XCTAssertNotEqual(original, TimelineSegmentKey(segment(title: "Other", start: "2026-07-02 09:00")))
    }
}
