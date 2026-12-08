//
//  TRPTimelineItineraryViewModel+StepOperations.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 20.01.2025.
//  Copyright © 2025 Tripian Inc. All rights reserved.
//
//  SOLID: SRP - Step and segment time operations extracted from main ViewModel
//

import Foundation
import TRPFoundationKit

// MARK: - Step Time Update

extension TRPTimelineItineraryViewModel {

    internal func logStepEvent(_ event: String, step: TRPTimelineStep, _ params: [String: Any?] = [:]) {
        var merged: [String: Any?] = [
            TRPAnalyticsParam.tripHash: timeline?.tripHash,
            TRPAnalyticsParam.dayIndex: selectedDayIndex,
            TRPAnalyticsParam.itemId: step.poi?.id,
            TRPAnalyticsParam.itemType: step.stepType == "poi" ? TRPAnalyticsItemType.poi : TRPAnalyticsItemType.activity,
            TRPAnalyticsParam.itemName: step.poi?.name
        ]
        params.forEach { merged[$0.key] = $0.value }
        TRPAnalytics.log(event, merged)
    }

    internal func logSegmentEvent(_ event: String, segment: TRPTimelineSegment, _ params: [String: Any?] = [:]) {
        var merged: [String: Any?] = [
            TRPAnalyticsParam.tripHash: timeline?.tripHash,
            TRPAnalyticsParam.dayIndex: selectedDayIndex,
            TRPAnalyticsParam.itemId: segment.additionalData?.activityId ?? segment.additionalData?.bookingId,
            TRPAnalyticsParam.itemType: segment.segmentType == .bookedActivity ? TRPAnalyticsItemType.bookedActivity : (segment.segmentType == .manualPoi ? TRPAnalyticsItemType.poi : TRPAnalyticsItemType.activity),
            TRPAnalyticsParam.itemName: segment.title
        ]
        params.forEach { merged[$0.key] = $0.value }
        TRPAnalytics.log(event, merged)
    }

    /// Updates a step's start/end times (format "HH:mm"), first widening the owning segment when the new times fall outside it.
    /// A nil `endTime` keeps the step's current length, or sends the end equal to the start when that length is unknown
    /// (see `TRPUnknownDurationRule`).
    public func updateStepTime(step: TRPTimelineStep, startTime: String, endTime: String?, completion: @escaping (Result<TRPTimelineStep, Error>) -> Void) {
        if shouldRejectEditedStart(startTime, savedDateTime: step.startDateTimes, preferredCity: tripCity(withId: step.poi?.cityId)) {
            rejectPastStart(completion: completion)
            return
        }

        let changingTimeText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.changingTime)
        delegate?.viewModel(showLottie: .bottomSheet, textMode: .single(changingTimeText))

        let isDeferred = isTimelineWriteDeferred
        runGatedWrite(onDrop: { [weak self] in self?.hideBottomSheetLottieForDroppedWrite() },
                      onRefreshFailure: { [weak self] error in
                          self?.hideBottomSheetLottie(thenShow: error)
                          completion(.failure(error))
                      }) { [weak self] finished in
            guard let self = self else { return finished() }
            guard let targetStep = isDeferred ? self.currentTimelineStep(withId: step.id) : step else {
                return self.dropStaleWrite(completion: completion, finished: finished)
            }

            self.sendStepTimeEdit(step: targetStep, startTime: startTime, endTime: endTime) { [weak self] result in
                guard let self = self else { return finished() }

                switch result {
                case .success(let updatedStep):
                    self.logStepEvent(TRPAnalyticsEvent.stepTimeChanged, step: targetStep, [TRPAnalyticsParam.time: Self.analyticsTimeText(startTime: startTime, endTime: endTime)])
                    self.fetchAndRefreshTimeline { _ in
                        completion(.success(updatedStep))
                        finished()
                    }
                case .failure(let error):
                    self.hideBottomSheetLottie(thenShow: error)
                    completion(.failure(error))
                    finished()
                }
            }
        }
    }

    /// Step time edit for callers outside the timeline screen; see `sendStepTimeEdit`. While the sync chain runs, or the
    /// timeline is stale, the edit waits and is sent to the step with the same id, or reported as `TimelineWriteDroppedError`
    /// when that step is gone or the screen closes first. A failed stale refetch is reported as its error, unsent.
    func submitStepTimeEdit(step: TRPTimelineStep, startTime: String, endTime: String?, completion: @escaping (Result<TRPTimelineStep, Error>) -> Void) {
        guard isTimelineWriteDeferred else {
            sendStepTimeEdit(step: step, startTime: startTime, endTime: endTime, completion: completion)
            return
        }

        enqueueTimelineWrite({ [weak self] finished in
            guard let self = self else { return finished() }
            guard let targetStep = self.currentTimelineStep(withId: step.id) else {
                completion(.failure(TimelineWriteDroppedError()))
                return finished()
            }
            self.sendStepTimeEdit(step: targetStep, startTime: startTime, endTime: endTime) { result in
                completion(result)
                finished()
            }
        }, onDrop: {
            completion(.failure(TimelineWriteDroppedError()))
        }, onRefreshFailure: { error in
            completion(.failure(error))
        })
    }

    /// Sends a step time edit, first widening the owning segment when the new times fall outside it; reports on the main queue.
    /// A failed widening skips the step edit. Shows no loader or error and does not refresh on success; after a failed
    /// step edit that followed a widening, the timeline is refreshed so the widened segment shows.
    /// A nil or empty `endTime` keeps the step's current length, or is sent as the start when that length is unknown
    /// (see `TRPUnknownDurationRule`).
    private func sendStepTimeEdit(step: TRPTimelineStep, startTime: String, endTime: String?, completion: @escaping (Result<TRPTimelineStep, Error>) -> Void) {
        let endTime = endTime.flatMap { $0.isEmpty ? nil : $0 }
            ?? TRPUnknownDurationRule.endKeepingDuration(newStart: startTime,
                                                         currentStart: step.startDateTimes,
                                                         currentEnd: step.endDateTimes)
        guard let widenedSegmentProfile = widenedSegmentProfile(for: step, startTime: startTime, endTime: endTime) else {
            editStepHour(step: step, startTime: startTime, endTime: endTime, segmentWasWidened: false, completion: completion)
            return
        }

        submitSegmentEdit(widenedSegmentProfile) { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success:
                self.editStepHour(step: step, startTime: startTime, endTime: endTime, segmentWasWidened: true, completion: completion)
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    private func editStepHour(step: TRPTimelineStep, startTime: String, endTime: String, segmentWasWidened: Bool, completion: @escaping (Result<TRPTimelineStep, Error>) -> Void) {
        timelineModeUseCases.executeEditStepHour(id: step.id, startTime: startTime, endTime: endTime) { [weak self] result in
            guard let self = self else { return }

            DispatchQueue.main.async {
                switch result {
                case .success(let updatedStep):
                    self.markTimelineStale()
                    completion(.success(updatedStep))
                case .failure(let error):
                    if segmentWasWidened {
                        self.fetchAndRefreshTimeline(completion: nil)
                    }
                    completion(.failure(error))
                }
            }
        }
    }

    /// Edit profile that grows the step's owning segment to cover the new step times; a segment without an end counts as
    /// ending at its start. `nil` when no widening is needed or the segment cannot be resolved.
    private func widenedSegmentProfile(for step: TRPTimelineStep, startTime: String, endTime: String) -> TRPCreateEditTimelineSegmentProfile? {
        guard let segment = mergedItem(containing: step)?.segment,
              let segmentStart = TRPDateHelper.parseDateTime(segment.startDate) else { return nil }
        let segmentEnd = TRPUnknownDurationRule.submittedEnd(start: segmentStart, end: TRPDateHelper.parseDateTime(segment.endDate))
        guard let stepRange = TRPSegmentTimeRangeAdjustment.stepRange(onDayOf: step.startDateTimes, startTime: startTime, endTime: endTime),
              let widenedRange = TRPSegmentTimeRangeAdjustment.widenedRange(segmentStart: segmentStart,
                                                                             segmentEnd: segmentEnd,
                                                                             stepStart: stepRange.start,
                                                                             stepEnd: stepRange.end),
              case .success(let profile) = makeSegmentEditProfile(for: segment) else {
            return nil
        }

        profile.startDate = TRPDateHelper.formatDateTime(widenedRange.start)
        profile.endDate = TRPDateHelper.formatDateTime(widenedRange.end)
        return profile
    }

    internal func updateStepInTimeline(_ updatedStep: TRPTimelineStep) {
        guard var timeline = timeline, var plans = timeline.plans else { return }

        for (planIndex, plan) in plans.enumerated() {
            if let stepIndex = plan.steps.firstIndex(where: { $0.id == updatedStep.id }) {
                plans[planIndex].steps[stepIndex] = updatedStep
                break
            }
        }

        timeline.plans = plans
        self.timeline = timeline

        processTimelineData()
    }

    // MARK: - Step Removal

    /// Deletes a step the user chose to remove and records it as excluded for future recommendations
    /// when it is an activity. `completion` runs on the main queue once the timeline has refreshed.
    public func removeStep(_ step: TRPTimelineStep, completion: ((Result<Bool, Error>) -> Void)? = nil) {
        let removingText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.removingFromPlan)
        delegate?.viewModel(showLottie: .bottomSheet, textMode: .single(removingText))

        let isDeferred = isTimelineWriteDeferred
        runGatedWrite(onDrop: { [weak self] in self?.hideBottomSheetLottieForDroppedWrite() },
                      onRefreshFailure: { [weak self] error in
                          self?.hideBottomSheetLottie(thenShow: error)
                          completion?(.failure(error))
                      }) { [weak self] finished in
            guard let self = self else { return finished() }
            guard let targetStep = isDeferred ? self.currentTimelineStep(withId: step.id) : step else {
                return self.dropStaleWrite(completion: completion, finished: finished)
            }
            self.deleteStep(targetStep, completion: completion, finished: finished)
        }
    }

    /// The keep-the-loader-through-the-refresh step deletion behind `removeStep`; `finished` runs after `completion`.
    private func deleteStep(_ step: TRPTimelineStep, completion: ((Result<Bool, Error>) -> Void)?, finished: @escaping () -> Void) {
        let tripHash = timeline?.tripHash
        let owningPlan = timeline?.plans?.first { plan in plan.steps.contains { $0.id == step.id } }
        let removedActivityIds = TRPRemovedActivityExclusion.activityIds(removing: step, cityId: owningPlan?.city?.id)

        timelineModeUseCases.executeDeleteStep(id: step.id) { [weak self] result in
            guard let self = self else { return finished() }

            DispatchQueue.main.async {
                switch result {
                case .success:
                    self.markTimelineStale()
                    self.logStepEvent(TRPAnalyticsEvent.stepRemoved, step: step)
                    if let tripHash = tripHash {
                        TRPRemovedActivityExclusionStorage.addExcludedActivityIds(removedActivityIds,
                                                                                 tripHash: tripHash,
                                                                                 defaults: self.removedActivityExclusionDefaults)
                    }
                    self.fetchAndRefreshTimeline { _ in
                        self.delegate?.viewModel(hideLottie: .bottomSheet)
                        completion?(.success(true))
                        finished()
                    }

                case .failure(let error):
                    self.hideBottomSheetLottie(thenShow: error)
                    completion?(.failure(error))
                    finished()
                }
            }
        }
    }

    /// Ends a held write whose target is gone after the sync: hides its bottom-sheet loader and reports
    /// `TimelineWriteDroppedError` without any error UI.
    internal func dropStaleWrite<Success>(completion: ((Result<Success, Error>) -> Void)?, finished: () -> Void) {
        delegate?.viewModel(hideLottie: .bottomSheet)
        completion?(.failure(TimelineWriteDroppedError()))
        finished()
    }

    internal func hideBottomSheetLottieForDroppedWrite() {
        delegate?.viewModel(hideLottie: .bottomSheet)
    }

    internal func removeStepFromTimeline(_ step: TRPTimelineStep) {
        guard var timeline = timeline, var plans = timeline.plans else { return }

        for (planIndex, plan) in plans.enumerated() {
            if let stepIndex = plan.steps.firstIndex(where: { $0.id == step.id }) {
                plans[planIndex].steps.remove(at: stepIndex)
                break
            }
        }

        timeline.plans = plans
        self.timeline = timeline

        processTimelineData()
    }

    // MARK: - Segment Time Update

    /// Updates a segment's start/end times (format "HH:mm"); a nil `endTime` sends the end equal to the start, for a segment
    /// of unknown duration (see `TRPUnknownDurationRule`).
    public func updateSegmentTime(segment: TRPTimelineSegment, startTime: String, endTime: String?, completion: @escaping (Result<Bool, Error>) -> Void) {
        if shouldRejectEditedStart(startTime, savedDateTime: segment.startDate, preferredCity: segment.city) {
            rejectPastStart(completion: completion)
            return
        }

        guard isTimelineWriteDeferred else {
            editSegmentTime(segment: segment, startTime: startTime, endTime: endTime, isLoaderShown: false, completion: completion, finished: {})
            return
        }

        let changingTimeText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.changingTime)
        delegate?.viewModel(showLottie: .bottomSheet, textMode: .single(changingTimeText))

        let key = TimelineSegmentKey(segment)
        enqueueTimelineWrite({ [weak self] finished in
            guard let self = self else { return finished() }
            guard let targetSegment = self.currentSegment(matching: segment, key: key)?.segment else {
                return self.dropStaleWrite(completion: completion, finished: finished)
            }
            self.editSegmentTime(segment: targetSegment, startTime: startTime, endTime: endTime, isLoaderShown: true, completion: completion, finished: finished)
        }, onDrop: { [weak self] in
            self?.hideBottomSheetLottieForDroppedWrite()
        }, onRefreshFailure: { [weak self] error in
            self?.hideBottomSheetLottie(thenShow: error)
            completion(.failure(error))
        })
    }

    /// Sends the segment time edit behind `updateSegmentTime` and refreshes the timeline; `finished` runs after `completion`.
    private func editSegmentTime(segment: TRPTimelineSegment,
                                 startTime: String,
                                 endTime: String?,
                                 isLoaderShown: Bool,
                                 completion: @escaping (Result<Bool, Error>) -> Void,
                                 finished: @escaping () -> Void) {
        let profile: TRPCreateEditTimelineSegmentProfile
        switch makeSegmentEditProfile(for: segment) {
        case .success(let segmentProfile):
            profile = segmentProfile
        case .failure(let error):
            hideBottomSheetLottie(thenShow: error)
            completion(.failure(error))
            finished()
            return
        }

        guard let existingStartDate = segment.startDate,
              let datePart = extractDatePart(from: existingStartDate) else {
            let error = NSError(domain: "Timeline", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid segment date"])
            hideBottomSheetLottie(thenShow: error)
            completion(.failure(error))
            finished()
            return
        }

        profile.startDate = "\(datePart) \(startTime)"
        profile.endDate = "\(datePart) \(TRPUnknownDurationRule.submittedEnd(start: startTime, end: endTime))"

        if !isLoaderShown {
            let changingTimeText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.changingTime)
            delegate?.viewModel(showLottie: .bottomSheet, textMode: .single(changingTimeText))
        }

        submitSegmentEdit(profile) { [weak self] result in
            guard let self = self else { return finished() }

            switch result {
            case .success:
                self.logSegmentEvent(TRPAnalyticsEvent.stepTimeChanged, segment: segment, [TRPAnalyticsParam.time: Self.analyticsTimeText(startTime: startTime, endTime: endTime)])
                self.fetchAndRefreshTimeline { _ in
                    completion(.success(true))
                    finished()
                }
            case .failure(let error):
                self.hideBottomSheetLottie(thenShow: error)
                completion(.failure(error))
                finished()
            }
        }
    }

    /// "start-end" for the time-changed analytics event, or the start alone when there is no end.
    static func analyticsTimeText(startTime: String, endTime: String?) -> String {
        guard let endTime = endTime else { return startTime }
        return "\(startTime)-\(endTime)"
    }

    /// Edit profile for `segment` at its index in `tripProfile.segments`, carrying over all of its current values.
    private func makeSegmentEditProfile(for segment: TRPTimelineSegment) -> Result<TRPCreateEditTimelineSegmentProfile, Error> {
        guard let timeline = timeline,
              let segments = timeline.tripProfile?.segments else {
            return .failure(NSError(domain: "Timeline", code: -1, userInfo: [NSLocalizedDescriptionKey: "Timeline not available"]))
        }

        guard let segmentIndex = segments.firstIndex(where: { $0 === segment }) else {
            return .failure(NSError(domain: "Timeline", code: -1, userInfo: [NSLocalizedDescriptionKey: "Segment not found"]))
        }

        return .success(TRPCreateEditTimelineSegmentProfile(from: segment, tripHash: timeline.tripHash, segmentIndex: segmentIndex))
    }

    /// Sends the segment edit and reports on the main queue; an `updated: false` answer is reported as a failure.
    private func submitSegmentEdit(_ profile: TRPCreateEditTimelineSegmentProfile, completion: @escaping (Result<Void, Error>) -> Void) {
        timelineRepository.createEditTimelineSegment(profile: profile) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(true):
                    self?.markTimelineStale()
                    completion(.success(()))
                case .success(false):
                    completion(.failure(NSError(domain: "Timeline", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to update segment time"])))
                case .failure(let error):
                    completion(.failure(error))
                }
            }
        }
    }

    /// True when an edit must be rejected for its start: the start was changed from the saved one (see `EditedItemStartRule`)
    /// and `isEditedStartInPast(_:savedDateTime:preferredCity:)` holds.
    func shouldRejectEditedStart(_ startTime: String, savedDateTime: String?, preferredCity: TRPCity?) -> Bool {
        EditedItemStartRule.requiresPastStartCheck(editedStartMinute: TRPDateHelper.minuteOfDay(startTime),
                                                   savedStartMinute: EditedItemStartRule.savedStartMinute(of: savedDateTime))
            && isEditedStartInPast(startTime, savedDateTime: savedDateTime, preferredCity: preferredCity)
    }

    /// True when the edited "HH:mm" `startTime`, kept on the day of `savedDateTime`, is already behind the clock of the
    /// item's city (see `timeReferenceCity(preferred:on:)`). Every start on a day that is already past counts as past.
    func isEditedStartInPast(_ startTime: String, savedDateTime: String?, preferredCity: TRPCity?) -> Bool {
        guard let day = tripDay(ofDateTime: savedDateTime),
              let minute = TRPDateHelper.minuteOfDay(startTime) else { return false }
        let city = timeReferenceCity(preferred: preferredCity, on: day)
        return CityDayClock.isStartMinuteInPast(minute,
                                                on: day,
                                                cityTimeZone: TimePickerBounds.cityTimeZone(of: city),
                                                now: currentDate())
    }

    /// Reports `AddPlanStartInPastError` without sending anything.
    private func rejectPastStart<Success>(completion: (Result<Success, Error>) -> Void) {
        let error = AddPlanStartInPastError()
        delegate?.viewModel(error: error)
        completion(.failure(error))
    }

    /// Shows `error`, mapped by `AddPlanFailureMessage.presentableError(for:)`, only once the bottom-sheet loader has finished
    /// dismissing, so the banner is not attached to the closing sheet.
    internal func hideBottomSheetLottie(thenShow error: Error) {
        let presentable = AddPlanFailureMessage.presentableError(for: error)
        delegate?.viewModel(hideLottie: .bottomSheet) { [weak self] in
            self?.delegate?.viewModel(error: presentable)
        }
    }

    /// Extracts the "yyyy-MM-dd" date part from a datetime string.
    internal func extractDatePart(from dateTimeString: String) -> String? {
        let components = dateTimeString.components(separatedBy: " ")
        return components.first
    }
}

extension TRPTimelineItineraryViewModel: AddPlanStepTimeSubmitting {}

// MARK: - Date-City Mapping

extension TRPTimelineItineraryViewModel {

    public func getDestinationItems() -> [TRPSegmentDestinationItem] {
        return destinationItems
    }

    /// Returns (cities mapped to `date`, remaining cities).
    public func getCitiesForDate(_ date: Date) -> (mapped: [TRPCity], other: [TRPCity]) {
        return TripDayCityResolver.cities(on: date, destinationItems: destinationItems, cities: getCities())
    }

    public func hasDateCityMapping() -> Bool {
        return destinationItems.contains { $0.dates != nil && !($0.dates?.isEmpty ?? true) }
    }
}
