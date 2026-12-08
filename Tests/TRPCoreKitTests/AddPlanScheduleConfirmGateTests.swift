import Foundation
import Testing
@testable import TRPCoreKit

private final class Recorder {
    var decisions: [AddPlanScheduleConfirmGate.Decision] = []
    var resolving: [Bool] = []
    var events: [String] = []
}

private func makeGate(_ recorder: Recorder) -> AddPlanScheduleConfirmGate {
    let gate = AddPlanScheduleConfirmGate()
    gate.onResolvingChange = { value in
        recorder.resolving.append(value)
        recorder.events.append("resolving:\(value)")
    }
    return gate
}

private func confirmSync(_ gate: AddPlanScheduleConfirmGate, text: String?, _ recorder: Recorder) -> Bool {
    gate.confirm(resolveWarningText: { $0(text) }, completion: {
        recorder.decisions.append($0)
        recorder.events.append("decision")
    })
}

@Suite("Add Plan Schedule Confirm Gate Tests")
struct AddPlanScheduleConfirmGateTests {

    @Test func nilAndEmptyWarningTextDecideToAdd() {
        #expect(AddPlanScheduleConfirmGate.decision(forWarningText: nil) == .add)
        #expect(AddPlanScheduleConfirmGate.decision(forWarningText: "") == .add)
    }

    @Test func warningTextDecidesToAskWithThatMessage() {
        #expect(AddPlanScheduleConfirmGate.decision(forWarningText: "Overlaps X") == .ask(message: "Overlaps X"))
    }

    @Test func synchronousIssueFreeResolveAddsAndStaysIdleWithoutResolvingCallbacks() {
        let r = Recorder()
        let gate = makeGate(r)
        #expect(confirmSync(gate, text: nil, r))
        #expect(r.decisions == [.add])
        #expect(r.resolving.isEmpty)
        #expect(!gate.isBusy)
        #expect(!gate.isResolving)
    }

    @Test func synchronousWarningAsksAndStaysBusyUntilTheQuestionCloses() {
        let r = Recorder()
        let gate = makeGate(r)
        #expect(confirmSync(gate, text: "Overlaps X", r))
        #expect(r.decisions == [.ask(message: "Overlaps X")])
        #expect(gate.isBusy)
        #expect(!gate.isResolving)
        #expect(r.resolving.isEmpty)
    }

    @Test func confirmWhileAskingIsIgnored() {
        let r = Recorder()
        let gate = makeGate(r)
        _ = confirmSync(gate, text: "Overlaps X", r)
        #expect(confirmSync(gate, text: nil, r) == false)
        #expect(r.decisions.count == 1)
    }

    @Test func reConfirmAfterQuestionClosedWorksAndIssueFreeSelectionAdds() {
        let r = Recorder()
        let gate = makeGate(r)
        _ = confirmSync(gate, text: "Overlaps X", r)
        gate.questionClosed()
        #expect(!gate.isBusy)
        #expect(confirmSync(gate, text: nil, r))
        #expect(r.decisions == [.ask(message: "Overlaps X"), .add])
        #expect(!gate.isBusy)
    }

    @Test func questionClosedWhileIdleOrResolvingHasNoEffect() {
        let r = Recorder()
        let gate = makeGate(r)
        gate.questionClosed()
        #expect(!gate.isBusy)

        var pending: ((String?) -> Void)?
        gate.confirm(resolveWarningText: { pending = $0 }, completion: { r.decisions.append($0) })
        gate.questionClosed()
        #expect(gate.isResolving)
        pending?(nil)
        #expect(r.decisions == [.add])
    }

    @Test func asynchronousResolveAnnouncesResolvingBeforeAndAfterTheDecision() {
        let r = Recorder()
        let gate = makeGate(r)
        var pending: ((String?) -> Void)?
        let accepted = gate.confirm(resolveWarningText: { pending = $0 }, completion: {
            r.decisions.append($0)
            r.events.append("decision")
        })
        #expect(accepted)
        #expect(gate.isResolving)
        #expect(gate.isBusy)
        #expect(r.events == ["resolving:true"])

        pending?("Travel too long")
        #expect(r.events == ["resolving:true", "resolving:false", "decision"])
        #expect(r.decisions == [.ask(message: "Travel too long")])
        #expect(!gate.isResolving)
        #expect(gate.isBusy)
    }

    @Test func asynchronousIssueFreeResolveAddsAndReleasesTheGate() {
        let r = Recorder()
        let gate = makeGate(r)
        var pending: ((String?) -> Void)?
        gate.confirm(resolveWarningText: { pending = $0 }, completion: { r.decisions.append($0) })
        pending?(nil)
        #expect(r.decisions == [.add])
        #expect(r.resolving == [true, false])
        #expect(!gate.isBusy)
    }

    @Test func secondConfirmWhileResolvingReturnsFalseAndYieldsOneDecision() {
        let r = Recorder()
        let gate = makeGate(r)
        var pending: ((String?) -> Void)?
        var secondResolverCalled = false
        gate.confirm(resolveWarningText: { pending = $0 }, completion: { r.decisions.append($0) })
        let second = gate.confirm(resolveWarningText: { _ in secondResolverCalled = true }, completion: { r.decisions.append($0) })
        #expect(second == false)
        #expect(!secondResolverCalled)
        pending?(nil)
        #expect(r.decisions == [.add])
        #expect(r.resolving == [true, false])
    }

    @Test func completionIsDeliveredOnceWhenTheResolverCallsBackTwice() {
        let r = Recorder()
        let gate = makeGate(r)
        var pending: ((String?) -> Void)?
        gate.confirm(resolveWarningText: { pending = $0 }, completion: { r.decisions.append($0) })
        pending?("Overlaps X")
        pending?(nil)
        #expect(r.decisions == [.ask(message: "Overlaps X")])
        #expect(r.resolving == [true, false])
    }

    @Test func synchronousDoubleCallbackIsDeliveredOnce() {
        let r = Recorder()
        let gate = makeGate(r)
        gate.confirm(resolveWarningText: { $0("Overlaps X"); $0(nil) }, completion: { r.decisions.append($0) })
        #expect(r.decisions == [.ask(message: "Overlaps X")])
    }

    @Test func conflictAddAnywayHasItsDefaultText() {
        #expect(AddPlanLocalizationKeys.defaultValues[AddPlanLocalizationKeys.conflictAddAnyway] == "Add anyway")
    }

    @Test func currentSelectionSynchronousIssueFreeResolveAdds() {
        let r = Recorder()
        let gate = makeGate(r)
        var checks = 0
        gate.confirm(resolveWarningText: { $0(nil) }, isCurrent: { checks += 1; return true }, completion: { r.decisions.append($0) })
        #expect(r.decisions == [.add])
        #expect(checks == 1)
        #expect(!gate.isBusy)
    }

    @Test func currentSelectionEmptyTextAdds() {
        let r = Recorder()
        let gate = makeGate(r)
        gate.confirm(resolveWarningText: { $0("") }, isCurrent: { true }, completion: { r.decisions.append($0) })
        #expect(r.decisions == [.add])
        #expect(!gate.isBusy)
    }

    @Test func currentSelectionSynchronousWarningAsksAndStaysBusy() {
        let r = Recorder()
        let gate = makeGate(r)
        gate.confirm(resolveWarningText: { $0("Overlaps X") }, isCurrent: { true }, completion: { r.decisions.append($0) })
        #expect(r.decisions == [.ask(message: "Overlaps X")])
        #expect(gate.isBusy)
        gate.questionClosed()
        #expect(!gate.isBusy)
    }

    @Test func currentSelectionDeferredResolveDecidesNormally() {
        let r = Recorder()
        let gate = makeGate(r)
        var pending: ((String?) -> Void)?
        gate.confirm(resolveWarningText: { pending = $0 }, isCurrent: { true }, completion: { r.decisions.append($0) })
        pending?("Travel too long")
        #expect(r.decisions == [.ask(message: "Travel too long")])
        #expect(r.resolving == [true, false])
        #expect(gate.isBusy)
        #expect(!gate.isResolving)
    }

    @Test func currentSelectionDeferredIssueFreeResolveAdds() {
        let r = Recorder()
        let gate = makeGate(r)
        var pending: ((String?) -> Void)?
        gate.confirm(resolveWarningText: { pending = $0 }, isCurrent: { true }, completion: { r.decisions.append($0) })
        pending?(nil)
        #expect(r.decisions == [.add])
        #expect(!gate.isBusy)
    }

    @Test func staleSelectionSynchronousResolveIsDroppedAndGateIsIdle() {
        let r = Recorder()
        let gate = makeGate(r)
        gate.confirm(resolveWarningText: { $0("Overlaps X") }, isCurrent: { false }, completion: { r.decisions.append($0) })
        #expect(r.decisions == [.dropped])
        #expect(!gate.isBusy)
        #expect(!gate.isResolving)
        #expect(r.resolving.isEmpty)
    }

    @Test func confirmIsAcceptedAfterADroppedDecision() {
        let r = Recorder()
        let gate = makeGate(r)
        gate.confirm(resolveWarningText: { $0(nil) }, isCurrent: { false }, completion: { r.decisions.append($0) })
        let accepted = gate.confirm(resolveWarningText: { $0("Overlaps X") }, isCurrent: { true }, completion: { r.decisions.append($0) })
        #expect(accepted)
        #expect(r.decisions == [.dropped, .ask(message: "Overlaps X")])
    }

    @Test func selectionChangingWhileResolvePendingIsDroppedWithResolvingAnnouncedOnce() {
        let r = Recorder()
        let gate = makeGate(r)
        var selectionIsCurrent = true
        var checks = 0
        var pending: ((String?) -> Void)?
        gate.confirm(resolveWarningText: { pending = $0 }, isCurrent: { checks += 1; return selectionIsCurrent }, completion: {
            r.decisions.append($0)
            r.events.append("decision")
        })
        #expect(gate.isResolving)
        #expect(checks == 0)
        selectionIsCurrent = false
        pending?("Overlaps X")
        #expect(r.decisions == [.dropped])
        #expect(r.resolving == [true, false])
        #expect(r.events == ["resolving:true", "resolving:false", "decision"])
        #expect(checks == 1)
        #expect(!gate.isBusy)
        #expect(!gate.isResolving)
    }

    @Test func secondConfirmWhileResolvingIsRejectedAndOnlyOneDroppedDecisionFires() {
        let r = Recorder()
        let gate = makeGate(r)
        var pending: ((String?) -> Void)?
        var secondChecks = 0
        gate.confirm(resolveWarningText: { pending = $0 }, isCurrent: { false }, completion: { r.decisions.append($0) })
        let second = gate.confirm(resolveWarningText: { _ in }, isCurrent: { secondChecks += 1; return true }, completion: { r.decisions.append($0) })
        #expect(second == false)
        pending?(nil)
        #expect(r.decisions == [.dropped])
        #expect(secondChecks == 0)
    }

    @Test func isCurrentIsNotCalledForAnIgnoredConfirm() {
        let r = Recorder()
        let gate = makeGate(r)
        gate.confirm(resolveWarningText: { $0("Overlaps X") }, completion: { r.decisions.append($0) })
        var checks = 0
        var resolverCalled = false
        let accepted = gate.confirm(resolveWarningText: { resolverCalled = true; $0(nil) }, isCurrent: { checks += 1; return true }, completion: { r.decisions.append($0) })
        #expect(accepted == false)
        #expect(checks == 0)
        #expect(!resolverCalled)
        #expect(r.decisions == [.ask(message: "Overlaps X")])
    }

    @Test func isCurrentIsCalledOnceWhenTheResolverCallsBackTwice() {
        let r = Recorder()
        let gate = makeGate(r)
        var checks = 0
        var pending: ((String?) -> Void)?
        gate.confirm(resolveWarningText: { pending = $0 }, isCurrent: { checks += 1; return true }, completion: { r.decisions.append($0) })
        pending?("Overlaps X")
        pending?(nil)
        #expect(checks == 1)
        #expect(r.decisions == [.ask(message: "Overlaps X")])
    }

    @Test func questionClosedAfterDroppedHasNoEffect() {
        let r = Recorder()
        let gate = makeGate(r)
        gate.confirm(resolveWarningText: { $0(nil) }, isCurrent: { false }, completion: { r.decisions.append($0) })
        gate.questionClosed()
        #expect(!gate.isBusy)
        #expect(confirmSync(gate, text: nil, r))
        #expect(r.decisions == [.dropped, .add])
    }
}
