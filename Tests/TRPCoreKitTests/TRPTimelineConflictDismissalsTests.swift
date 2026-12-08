import Foundation
import Testing
@testable import TRPCoreKit

private let base = Date(timeIntervalSince1970: 1_800_000_000)

private func entry(_ id: String, _ startMin: Int, _ endMin: Int) -> TRPTimelineConflictEntry {
    TRPTimelineConflictEntry(id: id, start: base.addingTimeInterval(TimeInterval(startMin * 60)), end: base.addingTimeInterval(TimeInterval(endMin * 60)))
}

@Suite("Timeline Conflict Dismissals Tests")
struct TRPTimelineConflictDismissalsTests {

    private let conflict: TRPTimelineConflictSignature = [entry("a", 0, 60), entry("b", 30, 90)]

    @Test func conflictShowsBannerUntilDismissed() {
        var dismissals = TRPTimelineConflictDismissals()
        let shown1 = dismissals.shouldShowBanner(dayKey: "2027-01-15", signature: conflict)
        #expect(shown1)
        dismissals.dismiss(dayKey: "2027-01-15", signature: conflict)
        let shown3 = dismissals.shouldShowBanner(dayKey: "2027-01-15", signature: conflict)
        #expect(!shown3)
        #expect(dismissals.isDismissed(dayKey: "2027-01-15", signature: conflict))
    }

    @Test func emptySignatureNeverShowsBanner() {
        var dismissals = TRPTimelineConflictDismissals()
        let shown5 = dismissals.shouldShowBanner(dayKey: "d", signature: [])
        #expect(!shown5)
    }

    @Test func dismissingEmptySignatureIsIgnored() {
        var dismissals = TRPTimelineConflictDismissals()
        dismissals.dismiss(dayKey: "d", signature: [])
        #expect(dismissals.dismissedDayKeys.isEmpty)
        #expect(!dismissals.isDismissed(dayKey: "d", signature: []))
    }

    @Test func daysAreIndependent() {
        var dismissals = TRPTimelineConflictDismissals()
        dismissals.dismiss(dayKey: "A", signature: conflict)
        let shown7 = dismissals.shouldShowBanner(dayKey: "B", signature: conflict)
        #expect(shown7)
        let shown9 = dismissals.shouldShowBanner(dayKey: "A", signature: conflict)
        #expect(!shown9)
    }

    @Test func addedEntryReshowsBanner() {
        var dismissals = TRPTimelineConflictDismissals()
        dismissals.dismiss(dayKey: "A", signature: conflict)
        var grown = conflict
        grown.insert(entry("c", 45, 100))
        let shown11 = dismissals.shouldShowBanner(dayKey: "A", signature: grown)
        #expect(shown11)
    }

    @Test func changedTimeReshowsBanner() {
        var dismissals = TRPTimelineConflictDismissals()
        dismissals.dismiss(dayKey: "A", signature: conflict)
        let shifted: TRPTimelineConflictSignature = [entry("a", 0, 60), entry("b", 31, 90)]
        let shown13 = dismissals.shouldShowBanner(dayKey: "A", signature: shifted)
        #expect(shown13)
    }

    @Test func resolvedConflictRemovesRecordAndReturningConflictShowsBannerAgain() {
        var dismissals = TRPTimelineConflictDismissals()
        dismissals.dismiss(dayKey: "A", signature: conflict)
        let shown15 = dismissals.shouldShowBanner(dayKey: "A", signature: [])
        #expect(!shown15)
        #expect(dismissals.dismissedDayKeys.isEmpty)
        let shown17 = dismissals.shouldShowBanner(dayKey: "A", signature: conflict)
        #expect(shown17)
    }

    @Test func signatureIsOrderIndependent() {
        let first: TRPTimelineConflictSignature = Set([entry("a", 0, 60), entry("b", 30, 90)])
        let second: TRPTimelineConflictSignature = Set([entry("b", 30, 90), entry("a", 0, 60)])
        var dismissals = TRPTimelineConflictDismissals()
        dismissals.dismiss(dayKey: "A", signature: first)
        #expect(dismissals.isDismissed(dayKey: "A", signature: second))
    }

    @Test func reconcileDayKeepsMatchingRecordAndDropsDifferentOne() {
        var dismissals = TRPTimelineConflictDismissals()
        dismissals.dismiss(dayKey: "A", signature: conflict)
        dismissals.reconcile(dayKey: "A", signature: conflict)
        #expect(dismissals.dismissedDayKeys == ["A"])
        dismissals.reconcile(dayKey: "A", signature: [entry("z", 1, 2)])
        #expect(dismissals.dismissedDayKeys.isEmpty)
    }

    @Test func bulkReconcileDropsAbsentAndChangedDaysAndKeepsUnchanged() {
        var dismissals = TRPTimelineConflictDismissals()
        dismissals.dismiss(dayKey: "keep", signature: conflict)
        dismissals.dismiss(dayKey: "gone", signature: conflict)
        dismissals.dismiss(dayKey: "changed", signature: conflict)
        dismissals.reconcile(with: ["keep": conflict, "changed": [entry("x", 0, 5)]])
        #expect(dismissals.dismissedDayKeys == ["keep"])
    }
}
