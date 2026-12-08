import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// I6: same-time, partial-overlap and adjacent selections against the planned slots of a day, and the confirm gate.
final class Finding57ConflictWarningTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ minutes: Int) -> Date { base.addingTimeInterval(TimeInterval(minutes * 60)) }

    private func slot(_ id: String, _ start: Int, _ end: Int) -> PlannedTimeSlot {
        PlannedTimeSlot(id: id, title: id, start: at(start), end: at(end), coordinate: nil)
    }

    func testSelectionAtExactlyTheSameTimeOverlapsTheSlot() {
        let conflict = AddPlanScheduleChecker.overlapConflict(start: at(60), end: at(180), in: [slot("a", 60, 180)])

        XCTAssertEqual(conflict?.overlaps.map { $0.id }, ["a"])
    }

    func testPartialOverlapAtTheStartAndAtTheEndIsFlagged() {
        let slots = [slot("a", 60, 120)]

        XCTAssertNotNil(AddPlanScheduleChecker.overlapConflict(start: at(30), end: at(90), in: slots))
        XCTAssertNotNil(AddPlanScheduleChecker.overlapConflict(start: at(90), end: at(150), in: slots))
    }

    func testAdjacentSelectionsOnBothSidesAreNotFlagged() {
        let slots = [slot("a", 60, 120)]

        XCTAssertNil(AddPlanScheduleChecker.overlapConflict(start: at(0), end: at(60), in: slots))
        XCTAssertNil(AddPlanScheduleChecker.overlapConflict(start: at(120), end: at(180), in: slots))
    }

    func testSelectionOverlappingTwoAddedSlotsReportsBoth() {
        let slots = [slot("a", 60, 120), slot("b", 100, 160)]

        let conflict = AddPlanScheduleChecker.overlapConflict(start: at(110), end: at(130), in: slots)

        XCTAssertEqual(Set(conflict?.overlaps.map { $0.id } ?? []), ["a", "b"])
    }

    func testTwoSlotsWithTheSameIdAreBothReported() {
        let slots = [slot("a", 60, 120), slot("a", 60, 120)]

        XCTAssertEqual(AddPlanScheduleChecker.overlappingSlots(start: at(70), end: at(80), in: slots).count, 2)
    }

    func testSecondConfirmWhileTheFirstIsResolvingIsSwallowed() {
        let gate = AddPlanScheduleConfirmGate()
        var decisions: [AddPlanScheduleConfirmGate.Decision] = []
        var settle: ((String?) -> Void)?

        let first = gate.confirm(resolveWarningText: { settle = $0 }, completion: { decisions.append($0) })
        let second = gate.confirm(resolveWarningText: { $0(nil) }, completion: { decisions.append($0) })

        XCTAssertTrue(first)
        XCTAssertFalse(second)
        settle?(nil)
        XCTAssertEqual(decisions, [.add])
    }

    func testConfirmAfterAnAskStaysBlockedUntilTheQuestionCloses() {
        let gate = AddPlanScheduleConfirmGate()
        var decisions: [AddPlanScheduleConfirmGate.Decision] = []
        gate.confirm(resolveWarningText: { $0("Overlaps A") }, completion: { decisions.append($0) })

        let whileAsking = gate.confirm(resolveWarningText: { $0(nil) }, completion: { decisions.append($0) })
        gate.questionClosed()
        let afterClose = gate.confirm(resolveWarningText: { $0(nil) }, completion: { decisions.append($0) })

        XCTAssertFalse(whileAsking)
        XCTAssertTrue(afterClose)
        XCTAssertEqual(decisions, [.ask(message: "Overlaps A"), .add])
    }

    func testStaleSelectionIsDroppedInsteadOfAdded() {
        let gate = AddPlanScheduleConfirmGate()
        var decisions: [AddPlanScheduleConfirmGate.Decision] = []

        gate.confirm(resolveWarningText: { $0(nil) }, isCurrent: { false }, completion: { decisions.append($0) })

        XCTAssertEqual(decisions, [.dropped])
    }
}
