//
//  AddPlanScheduleConfirmGate.swift
//  TRPCoreKit
//

import Foundation

/// Decides what a confirm tap in a manual add flow does: add at once, or ask first when the picked time has a
/// schedule warning. A pending warning is settled before deciding, and only one confirmation runs at a time:
/// taps are ignored while the warning resolves or while the question is open. Main thread only.
final class AddPlanScheduleConfirmGate {

    enum Decision: Equatable {
        case add
        /// Ask before adding; `message` is the schedule warning text shown inline.
        case ask(message: String)
        /// The selection changed while the warning resolved; nothing is added and the gate is idle again.
        case dropped
    }

    private enum State {
        case idle
        case resolving
        case asking
    }

    /// Called with true when the decision has to wait for the warning to settle, and with false once it has.
    var onResolvingChange: ((Bool) -> Void)?

    private var state: State = .idle
    private var isResolvingAnnounced = false

    var isBusy: Bool { state != .idle }
    var isResolving: Bool { state == .resolving }

    static func decision(forWarningText text: String?) -> Decision {
        guard let text = text, !text.isEmpty else { return .add }
        return .ask(message: text)
    }

    /// Starts a confirmation unless one is already running.
    /// - Parameters:
    ///   - resolveWarningText: Settles the current warning and calls back with its text, or nil for no issue.
    ///   - isCurrent: Checked once when the warning settles; false means the confirmed selection is stale and
    ///     the decision is `.dropped`.
    ///   - completion: Receives the decision once. After `.ask` the gate stays busy until `questionClosed()`.
    /// - Returns: False when the tap was ignored because a confirmation is already running.
    @discardableResult
    func confirm(resolveWarningText: (@escaping (String?) -> Void) -> Void,
                 isCurrent: @escaping () -> Bool = { true },
                 completion: @escaping (Decision) -> Void) -> Bool {
        guard state == .idle else { return false }
        state = .resolving
        var hasSettled = false

        resolveWarningText { [weak self] text in
            guard let self = self, !hasSettled, self.state == .resolving else { return }
            hasSettled = true
            let decision = isCurrent() ? Self.decision(forWarningText: text) : .dropped
            if case .ask = decision {
                self.state = .asking
            } else {
                self.state = .idle
            }
            if self.isResolvingAnnounced {
                self.isResolvingAnnounced = false
                self.onResolvingChange?(false)
            }
            completion(decision)
        }

        if !hasSettled {
            isResolvingAnnounced = true
            onResolvingChange?(true)
        }
        return true
    }

    /// Releases the gate after the question for an `.ask` decision closed in any way; no effect otherwise.
    func questionClosed() {
        guard state == .asking else { return }
        state = .idle
    }
}
