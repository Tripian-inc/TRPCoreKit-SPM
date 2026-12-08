//
//  TimelineSyncGate.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Holds user timeline writes back while the post-load sync chain runs, then runs them one at a time in tap order.
/// Main-thread confined. When neither the chain nor an earlier held write is running, callers write directly.
final class TimelineSyncGate {

    /// A held write; it must call the given closure exactly once when its server work has finished.
    typealias Action = (@escaping () -> Void) -> Void

    private struct HeldWrite {
        let action: Action
        let onDrop: () -> Void
    }

    private(set) var isSyncing = false
    private(set) var isRunning = false
    private var queue: [HeldWrite] = []
    /// Changes when `dropAll` forgets the running write; a running write that sees a different value was dropped.
    private(set) var runToken = 0

    /// True while the chain runs, a held write runs, or writes are waiting; a new write must then be enqueued.
    var isBusy: Bool {
        return isSyncing || isRunning || !queue.isEmpty
    }

    var pendingCount: Int {
        return queue.count
    }

    func syncStarted() {
        isSyncing = true
    }

    /// Opens the gate after the chain ends; safe to call more than once.
    func syncFinished() {
        guard isSyncing else { return }
        isSyncing = false
        drain()
    }

    /// Queues `action` behind the chain and earlier held writes. `onDrop` runs instead when the screen closes first.
    func enqueue(_ action: @escaping Action, onDrop: @escaping () -> Void) {
        queue.append(HeldWrite(action: action, onDrop: onDrop))
        drain()
    }

    /// Discards every waiting write, calling its `onDrop`, and forgets the running one. Returns how many were dropped,
    /// the forgotten running write included, since its own `onDrop` may never run once its owner is gone.
    @discardableResult
    func dropAll() -> Int {
        let dropped = queue
        let droppedRunning = isRunning ? 1 : 0
        queue.removeAll()
        runToken += 1
        isRunning = false
        dropped.forEach { $0.onDrop() }
        return dropped.count + droppedRunning
    }

    private func drain() {
        guard !isSyncing, !isRunning, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        isRunning = true
        let token = runToken
        var hasFinished = false
        next.action { [weak self] in
            let finish = {
                guard let self = self, !hasFinished else { return }
                hasFinished = true
                guard token == self.runToken else { return }
                self.isRunning = false
                self.drain()
            }
            if Thread.isMainThread {
                finish()
            } else {
                DispatchQueue.main.async(execute: finish)
            }
        }
    }
}

/// Captured fields of a timeline segment used to find a held write's target again after a refetch.
/// With an activity or booking id the segment type and those ids are its identity and the times, title, city and POI
/// only break ties; without either id every captured field is identity.
struct TimelineSegmentKey: Equatable {
    let segmentType: TRPTimelineSegmentType
    let startDate: String?
    let endDate: String?
    let title: String?
    let poiId: String?
    let activityId: String?
    let bookingId: String?
    let cityId: Int?

    init(_ segment: TRPTimelineSegment) {
        segmentType = segment.segmentType
        startDate = segment.startDate
        endDate = segment.endDate
        title = segment.title
        poiId = segment.poiId
        activityId = segment.additionalData?.activityId
        bookingId = segment.additionalData?.bookingId
        cityId = segment.city?.id ?? segment.cityId
    }

    private var hasExternalId: Bool {
        return !(activityId ?? "").isEmpty || !(bookingId ?? "").isEmpty
    }

    private func hasSameIdentity(as other: TimelineSegmentKey) -> Bool {
        guard hasExternalId else { return self == other }
        return segmentType == other.segmentType && activityId == other.activityId && bookingId == other.bookingId
    }

    private func hasSameTiebreakers(as other: TimelineSegmentKey) -> Bool {
        return startDate == other.startDate
            && endDate == other.endDate
            && title == other.title
            && cityId == other.cityId
            && poiId == other.poiId
    }

    /// Index of the one segment in `segments` this key identifies: the single identity match, or among several the single
    /// one whose tie-breaking fields all match. Nil when nothing matches or the match stays ambiguous.
    func resolvedIndex(in segments: [TRPTimelineSegment]) -> Int? {
        let candidates = segments.indices.filter { hasSameIdentity(as: TimelineSegmentKey(segments[$0])) }
        if candidates.count == 1 {
            return candidates[0]
        }
        let exact = candidates.filter { hasSameTiebreakers(as: TimelineSegmentKey(segments[$0])) }
        return exact.count == 1 ? exact[0] : nil
    }
}

/// Tracks whether the shown timeline may differ from the server's because a server change was not refetched.
/// A fetch clears it only when nothing marked it stale after that fetch started. Main-thread confined.
struct TimelineStaleness {
    private(set) var isStale = false
    private var markCount = 0

    mutating func markStale() {
        isStale = true
        markCount += 1
    }

    /// Taken when a full fetch starts and handed back to `fetchSucceeded(ticket:)`.
    func fetchTicket() -> Int {
        return markCount
    }

    mutating func fetchSucceeded(ticket: Int) {
        guard ticket == markCount else { return }
        isStale = false
    }
}

/// Orders full timeline fetches: each fetch takes a number when it starts, and its response may be applied only while
/// no later fetch has started. Main-thread confined.
struct TimelineFetchSequencer {
    private(set) var latestStarted = 0

    mutating func fetchStarted() -> Int {
        latestStarted += 1
        return latestStarted
    }

    /// True when no fetch started after the one that took `number`.
    func isLatest(_ number: Int) -> Bool {
        return number == latestStarted
    }
}

/// Reported by a silent refresh whose response was not applied because a later fetch started before it arrived.
struct TimelineRefreshSupersededError: Error {}

/// Reported to a held write's caller when its target no longer exists after the sync; callers hide their loader and show nothing.
struct TimelineWriteDroppedError: Error {}

/// Reported when a stale timeline cannot be refetched because it has no trip hash.
struct TimelineRefreshUnavailableError: Error {}

/// Lets screens outside the timeline view model hold their writes behind its sync chain.
protocol TimelineWriteGating: AnyObject {
    /// True when a new write must wait behind the sync chain or earlier held writes, or must first refetch a stale timeline.
    var isTimelineWriteDeferred: Bool { get }
    /// Queues `action`; it runs after a silent refetch when the timeline is stale by then. When that refetch fails the
    /// action does not run and `onRefreshFailure` gets the error instead.
    func enqueueTimelineWrite(_ action: @escaping TimelineSyncGate.Action,
                              onDrop: @escaping () -> Void,
                              onRefreshFailure: @escaping (Error) -> Void)
    /// Records that a write changed the server timeline, so the next write refetches it first unless a refetch happens before.
    func markTimelineStale()
    /// The live segment for a write captured at tap time: the same object when still present, else the one `key` resolves to.
    func currentSegment(matching segment: TRPTimelineSegment, key: TimelineSegmentKey) -> (index: Int, segment: TRPTimelineSegment)?
    func currentTimelineStep(withId id: Int) -> TRPTimelineStep?
}
