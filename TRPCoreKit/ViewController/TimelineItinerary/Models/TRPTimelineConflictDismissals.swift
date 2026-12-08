//
//  TRPTimelineConflictDismissals.swift
//  TRPCoreKit
//

import Foundation

/// One conflicting time range on a day, identified by its timeline item (or plan step) id and exact times.
struct TRPTimelineConflictEntry: Hashable {
    let id: String
    let start: Date
    let end: Date
}

/// Order-independent identity of the conflicting items on one day; empty when the day has no conflict.
typealias TRPTimelineConflictSignature = Set<TRPTimelineConflictEntry>

/// Remembers, per day, which conflict configuration the user dismissed the overlap banner for.
/// A dismissal only holds while the day's conflict signature stays the same; days are independent.
struct TRPTimelineConflictDismissals {

    private var dismissedSignatureByDay: [String: TRPTimelineConflictSignature] = [:]

    var dismissedDayKeys: Set<String> {
        return Set(dismissedSignatureByDay.keys)
    }

    mutating func dismiss(dayKey: String, signature: TRPTimelineConflictSignature) {
        guard !signature.isEmpty else { return }
        dismissedSignatureByDay[dayKey] = signature
    }

    func isDismissed(dayKey: String, signature: TRPTimelineConflictSignature) -> Bool {
        guard !signature.isEmpty, let dismissed = dismissedSignatureByDay[dayKey] else { return false }
        return dismissed == signature
    }

    /// Drops the day's record once its conflict is gone or no longer matches what was dismissed.
    mutating func reconcile(dayKey: String, signature: TRPTimelineConflictSignature) {
        guard let dismissed = dismissedSignatureByDay[dayKey] else { return }
        if signature.isEmpty || dismissed != signature {
            dismissedSignatureByDay[dayKey] = nil
        }
    }

    /// Reconciles every recorded day against fresh signatures; days missing from `signaturesByDay` count as conflict-free.
    mutating func reconcile(with signaturesByDay: [String: TRPTimelineConflictSignature]) {
        for dayKey in dismissedSignatureByDay.keys {
            reconcile(dayKey: dayKey, signature: signaturesByDay[dayKey] ?? [])
        }
    }

    /// Reconciles the day, then tells whether its banner should be visible.
    mutating func shouldShowBanner(dayKey: String, signature: TRPTimelineConflictSignature) -> Bool {
        reconcile(dayKey: dayKey, signature: signature)
        return !signature.isEmpty && !isDismissed(dayKey: dayKey, signature: signature)
    }
}
