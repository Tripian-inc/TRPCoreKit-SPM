//
//  TRPTimelineItineraryViewModel+SyncGate.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

// MARK: - Silent Sync Chain

extension TRPTimelineItineraryViewModel {

    /// Runs the post-load sync (reconcile, booked times, missing booked activities) without loaders or error UI,
    /// holding user writes until it ends and refetching once, silently, when it changed the server timeline.
    internal func startSyncChain(itineraryModel: TRPItineraryWithActivities) {
        syncGate.syncStarted()
        reconcileSegmentsWithItinerary { [weak self] in
            guard let self = self else { return }
            print("🔁 [Reconcile] Cascade completed, syncing booked activity times")
            self.syncBookedActivityTimesThenAddMissing(from: itineraryModel) { [weak self] in
                self?.finishSyncChain()
            }
        }
    }

    private func finishSyncChain() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.finishSyncChain() }
            return
        }
        guard hasUnrefreshedSyncChanges else {
            syncGate.syncFinished()
            return
        }
        silentlyRefreshTimeline { [weak self] _ in
            self?.syncGate.syncFinished()
        }
    }

    /// Refetches the timeline and redraws it in place, showing and hiding no loader. A failed fetch keeps the shown
    /// timeline and marks it stale; a successful one clears the stale mark unless a newer change set it. `completion`
    /// runs on the main queue.
    internal func silentlyRefreshTimeline(completion: @escaping (Result<Void, Error>) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.silentlyRefreshTimeline(completion: completion) }
            return
        }
        guard let tripHash = timeline?.tripHash else {
            DispatchQueue.main.async { [weak self] in
                self?.hasUnrefreshedSyncChanges = false
                self?.timelineStaleness.markStale()
                completion(.failure(TimelineRefreshUnavailableError()))
            }
            return
        }

        let ticket = timelineStaleness.fetchTicket()
        timelineRepository.fetchTimeline(tripHash: tripHash) { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success(var updatedTimeline):
                updatedTimeline.favouriteItems = self.timeline?.favouriteItems
                self.populateCitiesInSegments(&updatedTimeline)
                self.timeline = updatedTimeline

                self.resolveFavouriteItemCities { [weak self] in
                    guard let self = self else { return }
                    DispatchQueue.main.async {
                        self.hasUnrefreshedSyncChanges = false
                        self.timelineStaleness.fetchSucceeded(ticket: ticket)
                        self.addPlanAddedTimeSlots.settle(after: TRPTimelineRefreshState.shared.status.value)
                        self.processTimelineData()
                        self.delegate?.timelineItineraryViewModel(didSilentlyUpdateTimeline: true)
                        completion(.success(()))
                    }
                }

            case .failure(let error):
                print("🔁 [Sync] Silent refresh failed: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.hasUnrefreshedSyncChanges = false
                    self.timelineStaleness.markStale()
                    completion(.failure(error))
                }
            }
        }
    }

    /// Succeeds at once when the timeline is not stale; otherwise refetches it silently first. Main queue only.
    internal func refreshTimelineIfStale(completion: @escaping (Result<Void, Error>) -> Void) {
        guard timelineStaleness.isStale else {
            completion(.success(()))
            return
        }
        silentlyRefreshTimeline(completion: completion)
    }

    /// Called when the timeline screen closes: drops held writes (their loaders are hidden by `onDrop`) and detaches the
    /// delegate so the still-running chain makes no further UI calls. Returns how many held writes were dropped, the
    /// running one included; when it is above zero the caller hides the window loader that write may have left.
    @discardableResult
    public func timelineScreenDidClose() -> Int {
        let dropped = syncGate.dropAll()
        delegate = nil
        return dropped
    }

    /// Runs `write` now when nothing is syncing or held and the timeline is not stale, otherwise behind the chain and
    /// earlier held writes, after a silent refetch when the timeline is stale; a failed refetch calls `onRefreshFailure`
    /// instead of `write`. The write must call its `finished` closure exactly once when its server work and refresh are done.
    internal func runGatedWrite(onDrop: @escaping () -> Void,
                                onRefreshFailure: @escaping (Error) -> Void,
                                _ write: @escaping (_ finished: @escaping () -> Void) -> Void) {
        guard isTimelineWriteDeferred else {
            write {}
            return
        }
        enqueueTimelineWrite(write, onDrop: onDrop, onRefreshFailure: onRefreshFailure)
    }
}

// MARK: - TimelineWriteGating

extension TRPTimelineItineraryViewModel: TimelineWriteGating {

    var isTimelineWriteDeferred: Bool {
        return syncGate.isBusy || timelineStaleness.isStale
    }

    func enqueueTimelineWrite(_ action: @escaping TimelineSyncGate.Action,
                              onDrop: @escaping () -> Void,
                              onRefreshFailure: @escaping (Error) -> Void) {
        syncGate.enqueue({ [weak self] finished in
            guard let self = self else { return finished() }
            let runToken = self.syncGate.runToken
            self.refreshTimelineIfStale { [weak self] result in
                guard let self = self, runToken == self.syncGate.runToken else {
                    onDrop()
                    return finished()
                }
                switch result {
                case .success:
                    action(finished)
                case .failure(let error):
                    onRefreshFailure(error)
                    finished()
                }
            }
        }, onDrop: onDrop)
    }

    func markTimelineStale() {
        timelineStaleness.markStale()
    }

    func currentSegment(matching segment: TRPTimelineSegment, key: TimelineSegmentKey) -> (index: Int, segment: TRPTimelineSegment)? {
        guard let segments = timeline?.tripProfile?.segments else { return nil }
        if let index = segments.firstIndex(where: { $0 === segment }) {
            return (index, segments[index])
        }
        guard let index = key.resolvedIndex(in: segments) else { return nil }
        return (index, segments[index])
    }

    func currentTimelineStep(withId id: Int) -> TRPTimelineStep? {
        for plan in timeline?.plans ?? [] {
            if let step = plan.steps.first(where: { $0.id == id }) {
                return step
            }
        }
        return nil
    }
}
