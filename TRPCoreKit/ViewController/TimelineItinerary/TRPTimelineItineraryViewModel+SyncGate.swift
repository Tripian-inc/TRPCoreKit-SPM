//
//  TRPTimelineItineraryViewModel+SyncGate.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Fetches a superseded silent refresh may take in total before it gives up.
private let supersededRefreshAttemptLimit = 3

// MARK: - Silent Sync Chain

extension TRPTimelineItineraryViewModel {

    /// Runs the post-load sync (date range, reconcile, booked times, missing booked activities) one step after the
    /// other without loaders or error UI, holding user writes until it ends and refetching once, silently, when it
    /// changed the server timeline. A `dateRangeEdit` is sent first and, whatever its outcome, the timeline is
    /// refetched so the later index-based writes address the server's current order. A failed DELETE makes the chain
    /// refetch again before the booked re-times. When such a refetch fails, or is still superseded after
    /// `supersededRefreshAttemptLimit` fetches, the chain marks the timeline stale and ends without the writes after it.
    /// A `dateRangeEdit` the server does not confirm leaves the timeline stale when the chain ends.
    internal func startSyncChain(itineraryModel: TRPItineraryWithActivities,
                                 dateRangeEdit: TRPCreateEditTimelineSegmentProfile? = nil) {
        syncGate.syncStarted()
        guard let dateRangeEdit else {
            reconcileAndSyncBookedActivities(itineraryModel: itineraryModel)
            return
        }
        timelineRepository.createEditTimelineSegment(profile: dateRangeEdit) { [weak self] result in
            guard let self = self else { return }
            let rangeConfirmed: Bool
            if case .success(true) = result {
                rangeConfirmed = true
                print("📅 [Sync] TimelineDate updated, refetching before reconcile")
            } else {
                rangeConfirmed = false
                print("📅 [Sync] TimelineDate update failed, refetching before reconcile")
            }
            self.refetchBeforeIndexedWrites { [weak self] in
                self?.reconcileAndSyncBookedActivities(itineraryModel: itineraryModel, leavingTimelineStale: !rangeConfirmed)
            }
        }
    }

    private func reconcileAndSyncBookedActivities(itineraryModel: TRPItineraryWithActivities,
                                                  leavingTimelineStale: Bool = false) {
        reconcileSegmentsWithItinerary { [weak self] outcome in
            guard let self = self else { return }
            let syncBookedTimes = { [weak self] (serverSegments: [TRPTimelineSegment]) in
                self?.syncBookedActivityTimesThenAddMissing(from: itineraryModel, serverSegments: serverSegments) { [weak self] in
                    self?.finishSyncChain(leavingTimelineStale: leavingTimelineStale)
                }
            }
            guard outcome.hadFailedDelete else {
                print("🔁 [Reconcile] Cascade completed, syncing booked activity times")
                syncBookedTimes(outcome.serverSegments)
                return
            }
            print("🔁 [Reconcile] A delete failed, refetching before syncing booked activity times")
            self.refetchBeforeIndexedWrites { [weak self] in
                syncBookedTimes(self?.timeline?.tripProfile?.segments ?? [])
            }
        }
    }

    /// Refetches the timeline silently, retrying while superseded, and runs `writes` on the fresh timeline. When the
    /// refetch fails or stays superseded, marks the timeline stale and ends the chain without running `writes`.
    private func refetchBeforeIndexedWrites(_ writes: @escaping () -> Void) {
        silentlyRefreshTimelineRetryingSuperseded { [weak self] result in
            guard let self = self else { return }
            guard case .success = result else {
                print("📅 [Sync] Refetch before index-based writes failed, ending sync without them")
                self.hasUnrefreshedSyncChanges = false
                self.timelineStaleness.markStale()
                self.finishSyncChain()
                return
            }
            writes()
        }
    }

    /// `silentlyRefreshTimeline`, started again while its response is superseded, up to `supersededRefreshAttemptLimit`
    /// fetches in total; the last result is passed on. `completion` runs on the main queue.
    private func silentlyRefreshTimelineRetryingSuperseded(attempt: Int = 1,
                                                           completion: @escaping (Result<Void, Error>) -> Void) {
        silentlyRefreshTimeline { [weak self] result in
            guard let self = self else { return }
            if case .failure(let error) = result, error is TimelineRefreshSupersededError,
               attempt < supersededRefreshAttemptLimit {
                self.silentlyRefreshTimelineRetryingSuperseded(attempt: attempt + 1, completion: completion)
                return
            }
            completion(result)
        }
    }

    /// Refreshes the timeline when the chain changed it, then releases held writes. `leavingTimelineStale` marks the
    /// timeline stale after that refresh so the next held or user write refetches first.
    private func finishSyncChain(leavingTimelineStale: Bool = false) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.finishSyncChain(leavingTimelineStale: leavingTimelineStale) }
            return
        }
        let release = { [weak self] in
            guard let self = self else { return }
            if leavingTimelineStale {
                self.timelineStaleness.markStale()
            }
            self.syncGate.syncFinished()
        }
        guard hasUnrefreshedSyncChanges else {
            release()
            return
        }
        silentlyRefreshTimeline { _ in
            release()
        }
    }

    /// Refetches the timeline and redraws it in place, showing and hiding no loader. A failed fetch keeps the shown
    /// timeline and marks it stale; a successful one clears the stale mark unless a newer change set it. A response that
    /// arrives after a later timeline fetch has started is dropped and reported as `TimelineRefreshSupersededError`,
    /// leaving the stale mark to that later fetch. `completion` runs on the main queue.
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
        let fetchNumber = timelineFetchSequencer.fetchStarted()
        timelineRepository.fetchTimeline(tripHash: tripHash) { [weak self] result in
            guard let self = self else { return }

            guard self.timelineFetchSequencer.isLatest(fetchNumber) else {
                print("🔁 [Sync] Silent refresh superseded by a newer fetch, response dropped")
                DispatchQueue.main.async { completion(.failure(TimelineRefreshSupersededError())) }
                return
            }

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

    /// Succeeds at once when the timeline is not stale; otherwise refetches it silently first, checking again when that
    /// refetch is superseded by a newer one. After `supersededRefreshAttemptLimit` superseded fetches it fails with
    /// `TimelineRefreshSupersededError` and leaves the timeline stale. Main queue only.
    internal func refreshTimelineIfStale(completion: @escaping (Result<Void, Error>) -> Void) {
        refreshTimelineIfStale(attempt: 1, completion: completion)
    }

    private func refreshTimelineIfStale(attempt: Int, completion: @escaping (Result<Void, Error>) -> Void) {
        guard timelineStaleness.isStale else {
            completion(.success(()))
            return
        }
        silentlyRefreshTimeline { [weak self] result in
            guard let self = self else { return }
            if case .failure(let error) = result, error is TimelineRefreshSupersededError,
               attempt < supersededRefreshAttemptLimit {
                self.refreshTimelineIfStale(attempt: attempt + 1, completion: completion)
                return
            }
            completion(result)
        }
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
