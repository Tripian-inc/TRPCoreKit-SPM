import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// I7: a held edit or delete must resolve to the right segment even when manual items look alike.
final class Finding57SegmentKeyTests: XCTestCase {

    private func manual(_ id: String, _ start: String, _ end: String, title: String? = nil) -> TRPTimelineSegment {
        F57.manualActivity(id, start: start, end: end, title: title)
    }

    func testTwoManualItemsAtTheSameTimeWithDifferentActivitiesResolveToTheirOwnIndex() {
        let list = [manual("A", "2026-07-02 10:00", "2026-07-02 12:00"), manual("B", "2026-07-02 10:00", "2026-07-02 12:00")]

        XCTAssertEqual(TimelineSegmentKey(list[0]).resolvedIndex(in: list), 0)
        XCTAssertEqual(TimelineSegmentKey(list[1]).resolvedIndex(in: list), 1)
    }

    func testTwoIdenticalCopiesOfOneActivityAreAmbiguousAndResolveToNothing() {
        let list = [manual("A", "2026-07-02 10:00", "2026-07-02 12:00"), manual("A", "2026-07-02 10:00", "2026-07-02 12:00")]

        XCTAssertNil(TimelineSegmentKey(list[0]).resolvedIndex(in: list))
    }

    func testTwoCopiesOfOneActivityAtDifferentTimesAreToldApartByTheirTimes() {
        let list = [manual("A", "2026-07-02 10:00", "2026-07-02 12:00"), manual("A", "2026-07-03 10:00", "2026-07-03 12:00")]

        XCTAssertEqual(TimelineSegmentKey(list[0]).resolvedIndex(in: list), 0)
        XCTAssertEqual(TimelineSegmentKey(list[1]).resolvedIndex(in: list), 1)
    }

    func testKeyOfARemovedItemDoesNotResolveToANeighbour() {
        let removed = manual("A", "2026-07-02 10:00", "2026-07-02 12:00")
        let remaining = [manual("B", "2026-07-02 10:00", "2026-07-02 12:00")]

        XCTAssertNil(TimelineSegmentKey(removed).resolvedIndex(in: remaining))
    }

    func testKeyStillResolvesAfterAnotherItemIsInsertedBeforeIt() {
        let a = manual("A", "2026-07-02 10:00", "2026-07-02 12:00")
        let key = TimelineSegmentKey(a)
        let after = [manual("B", "2026-07-02 08:00", "2026-07-02 09:00"), a]

        XCTAssertEqual(key.resolvedIndex(in: after), 1)
    }

    func testSegmentsWithoutExternalIdsAndEqualFieldsAreAmbiguous() {
        let first = TRPTimelineSegment()
        first.segmentType = .manualPoi
        first.title = "Pier"
        first.startDate = "2026-07-02 10:00"
        first.endDate = "2026-07-02 11:00"
        let second = TRPTimelineSegment()
        second.segmentType = .manualPoi
        second.title = "Pier"
        second.startDate = "2026-07-02 10:00"
        second.endDate = "2026-07-02 11:00"

        XCTAssertNil(TimelineSegmentKey(first).resolvedIndex(in: [first, second]))
    }

    func testGateRunsThreeQueuedWritesInOrderAfterTheSyncFinishes() {
        let gate = TimelineSyncGate()
        var ran: [Int] = []
        gate.syncStarted()

        for number in 1...3 {
            gate.enqueue({ done in ran.append(number); done() }, onDrop: {})
        }

        XCTAssertEqual(gate.pendingCount, 3)
        gate.syncFinished()
        XCTAssertEqual(ran, [1, 2, 3])
        XCTAssertFalse(gate.isBusy)
    }

    func testGateHoldsASecondWriteUntilTheFirstOneFinishes() {
        let gate = TimelineSyncGate()
        var ran: [Int] = []
        var finishFirst: (() -> Void)?

        gate.enqueue({ done in ran.append(1); finishFirst = done }, onDrop: {})
        gate.enqueue({ done in ran.append(2); done() }, onDrop: {})

        XCTAssertEqual(ran, [1])
        finishFirst?()
        XCTAssertEqual(ran, [1, 2])
    }

    func testDropAllCallsEveryWaitingOnDropAndCountsTheRunningWrite() {
        let gate = TimelineSyncGate()
        var dropped = 0
        gate.syncStarted()
        gate.enqueue({ _ in }, onDrop: { dropped += 1 })
        gate.enqueue({ _ in }, onDrop: { dropped += 1 })

        let count = gate.dropAll()

        XCTAssertEqual(dropped, 2)
        XCTAssertEqual(count, 2)
    }

    func testStalenessIsClearedOnlyByAFetchStartedAfterTheLastMark() {
        var staleness = TimelineStaleness()
        staleness.markStale()
        let early = staleness.fetchTicket()
        staleness.markStale()

        staleness.fetchSucceeded(ticket: early)
        XCTAssertTrue(staleness.isStale)
        staleness.fetchSucceeded(ticket: staleness.fetchTicket())
        XCTAssertFalse(staleness.isStale)
    }
}
