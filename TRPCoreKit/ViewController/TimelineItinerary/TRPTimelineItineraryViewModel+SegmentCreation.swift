//
//  TRPTimelineItineraryViewModel+SegmentCreation.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 20.01.2025.
//  Copyright © 2025 Tripian Inc. All rights reserved.
//
//  SOLID: SRP - Smart recommendations segment creation methods extracted from main ViewModel
//

import Foundation
import TRPFoundationKit

// MARK: - Smart Recommendations Segment Creation

extension TRPTimelineItineraryViewModel {

    /// True when `location` matches the city center within a small floating-point tolerance.
    internal func isCityCenterLocation(_ location: TRPLocation, city: TRPCity) -> Bool {
        let cityCenter = city.coordinate
        let tolerance = 0.0001

        let latMatch = abs(location.lat - cityCenter.lat) < tolerance
        let lonMatch = abs(location.lon - cityCenter.lon) < tolerance

        return latMatch && lonMatch
    }

    /// Activity ids the engine must not suggest: booked/reserved activities anywhere in the trip,
    /// activity steps already planned on `date`, favourites the user removed from the timeline,
    /// and activities the user deleted from the timeline (`TRPRemovedActivityExclusionStorage`).
    /// Bare codes carry their catalogue type when it is known (`TRPActivityCatalogIdStorage`).
    /// - Parameter date: "yyyy-MM-dd" or "yyyy-MM-dd HH:mm"; only the day part is compared.
    internal func collectExcludedActivityIds(for city: TRPCity, on date: String) -> [String] {
        guard let timeline = timeline else { return [] }

        let targetDay = String(date.prefix(10))
        var ids: [String] = []
        var seen = Set<String>()

        func append(_ id: String) {
            guard seen.insert(id).inserted else { return }
            ids.append(id)
        }

        for activity in plannedActivities() where activity.source == .booking || activity.day == targetDay {
            append(TRPActivityIdFormat.make(activity.productId,
                                            providerId: activity.providerId,
                                            cityId: activity.cityId ?? city.id))
        }

        for baseId in TRPFavouriteExclusionStorage.excludedActivityIds(tripHash: timeline.tripHash) {
            let favouriteCityId = timeline.favouriteItems?.first(where: {
                $0.activityId?.cleanedAsActivityId() == baseId
            })?.cityId
            append(TRPActivityIdFormat.make(baseId, cityId: favouriteCityId ?? city.id))
        }

        let removedIds = TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: timeline.tripHash,
                                                                                defaults: removedActivityExclusionDefaults)
        return TRPActivityIdFormat.excludedIdsForRequest(ids + removedIds) {
            TRPActivityCatalogIdStorage.typedCode(providerId: $0, productCode: $1, defaults: catalogIdDefaults)
        }
    }

    /// Favourite activities of `city` to ask the engine for, in API form, minus the ones the user
    /// removed from the timeline (`TRPRemovedActivityExclusionStorage`).
    internal func recommendationIncludedActivityIds(for city: TRPCity) -> [String] {
        let cityId = city.id
        let favouriteIds: [String] = filteredFavoriteItems.compactMap { item in
            guard let activityId = item.activityId else { return nil }
            guard item.cityId == cityId else { return nil }
            return TRPActivityIdFormat.make(activityId, cityId: cityId)
        }
        guard let tripHash = timeline?.tripHash else { return favouriteIds }
        return TRPRemovedActivityExclusion.filteringRemoved(
            favouriteIds,
            removed: TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: tripHash,
                                                                           defaults: removedActivityExclusionDefaults)
        )
    }

    /// "Recommendations", "Recommendations 2", … unique per day/city. Only applies to `.itinerary` segments.
    internal func generateSegmentTitle(for city: TRPCity, on startDate: String) -> String {
        guard let timeline = timeline else {
            return "Recommendations"
        }

        var allSegments: [TRPTimelineSegment] = []
        var addedSegmentIds = Set<String>()

        if let segments = timeline.segments {
            for segment in segments {
                let segmentId = getSegmentUniqueId(segment)
                if !addedSegmentIds.contains(segmentId) {
                    allSegments.append(segment)
                    addedSegmentIds.insert(segmentId)
                }
            }
        }

        if let profileSegments = timeline.tripProfile?.segments {
            for segment in profileSegments {
                let segmentId = getSegmentUniqueId(segment)
                if !addedSegmentIds.contains(segmentId) {
                    allSegments.append(segment)
                    addedSegmentIds.insert(segmentId)
                }
            }
        }

        let targetDate = String(startDate.prefix(10))

        var existingNumbers: [Int] = []

        for segment in allSegments {
            if isDateBoundarySegment(segment) { continue }

            guard segment.segmentType == .itinerary else { continue }

            guard segment.city?.id == city.id else { continue }

            guard let segmentStartDate = segment.startDate,
                  String(segmentStartDate.prefix(10)) == targetDate else { continue }

            guard let title = segment.title else { continue }

            if title == "Recommendations" {
                existingNumbers.append(1)
            } else if title.hasPrefix("Recommendations ") {
                let numberPart = title.replacingOccurrences(of: "Recommendations ", with: "")
                if let number = Int(numberPart) {
                    existingNumbers.append(number)
                }
            }
        }

        if existingNumbers.isEmpty {
            return "Recommendations"
        }

        let maxNumber = existingNumbers.max() ?? 0
        let nextNumber = maxNumber + 1

        return "Recommendations \(nextNumber)"
    }

    public func createSmartRecommendationSegment(from data: AddPlanData) {
        guard let timeline = timeline,
              let city = data.selectedCity,
              let startTime = data.startTime,
              let endTime = data.endTime,
              let startingPointLocation = data.startingPointLocation else {

            delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: NSError(
                domain: "TRPTimelineItinerary",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Missing required data for segment creation"]
            )))
            return
        }

        if let selectedDay = data.selectedDay,
           AddPlanTimeRangeRule.isStartInPast(startTime, on: selectedDay, cityTimeZone: TimePickerBounds.cityTimeZone(of: city)) {
            delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: AddPlanStartInPastError()))
            return
        }

        guard isTimelineWriteDeferred else {
            setPendingNavigationDay(for: data)
            delegate?.timelineItineraryViewModel(showLottieLoading: true)
            sendSmartRecommendationSegment(data: data,
                                           tripHash: timeline.tripHash,
                                           city: city,
                                           startTime: startTime,
                                           endTime: endTime,
                                           startingPointLocation: startingPointLocation,
                                           finished: {})
            return
        }

        delegate?.timelineItineraryViewModel(showLottieLoading: true)
        enqueueTimelineWrite({ [weak self] finished in
            guard let self = self else {
                finished()
                return
            }
            guard let tripHash = self.timeline?.tripHash else {
                self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                finished()
                return
            }
            self.setPendingNavigationDay(for: data)
            self.sendSmartRecommendationSegment(data: data,
                                                tripHash: tripHash,
                                                city: city,
                                                startTime: startTime,
                                                endTime: endTime,
                                                startingPointLocation: startingPointLocation,
                                                finished: finished)
        }, onDrop: { [weak self] in
            self?.delegate?.timelineItineraryViewModel(showLottieLoading: false)
        }, onRefreshFailure: { [weak self] error in
            self?.delegate?.timelineItineraryViewModel(showLottieLoading: false)
            self?.delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
        })
    }

    private func setPendingNavigationDay(for data: AddPlanData) {
        if let selectedDay = data.selectedDay,
           let index = data.availableDays.firstIndex(where: { CityDayClock.dayCalendar.isDate($0, inSameDayAs: selectedDay) }) {
            pendingNavigationDayIndex = index
        }
    }

    /// Builds and sends the smart recommendation segment, then waits for its generation; `finished` runs when the PUT returns.
    private func sendSmartRecommendationSegment(data: AddPlanData,
                                                tripHash: String,
                                                city: TRPCity,
                                                startTime: Date,
                                                endTime: Date,
                                                startingPointLocation: TRPLocation,
                                                finished: @escaping () -> Void) {
        let profile = TRPCreateEditTimelineSegmentProfile(tripHash: tripHash)

        profile.segmentType = .itinerary
        profile.distinctPlan = true
        profile.smartRecommendation = true
        profile.city = city
        profile.adults = data.travelers
        profile.children = 0
        profile.pets = 0

        let isCityCenter = isCityCenterLocation(startingPointLocation, city: city)

        // Send coordinate/accommodation only for a non-city-center, usable starting point; otherwise the server uses the city.
        if !isCityCenter && !startingPointLocation.isMissingOrZero {
            profile.coordinate = startingPointLocation

            if let startingPointName = data.startingPointName {
                let accommodation = TRPAccommodation(
                    name: startingPointName,
                    referanceId: nil,
                    address: startingPointName,
                    coordinate: startingPointLocation
                )
                profile.accommodation = accommodation
            }
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm"
        profile.startDate = dateFormatter.string(from: startTime)
        profile.endDate = dateFormatter.string(from: endTime)

        profile.title = generateSegmentTitle(for: city, on: profile.startDate ?? "")

        if !data.selectedCategories.isEmpty {
            profile.activityFreeText = data.selectedCategories.joined(separator: ",")
        }

        if !filteredFavoriteItems.isEmpty {
            profile.activityIds = recommendationIncludedActivityIds(for: city)
        }

        let excludedActivityIds = collectExcludedActivityIds(for: city, on: profile.startDate ?? "")
        if !excludedActivityIds.isEmpty {
            profile.excludedActivityIds = excludedActivityIds
        }

        let profileSegments = timeline?.tripProfile?.segments ?? []
        let anchors = TRPTimelineAnchorCollector.anchors(
            in: profileSegments.isEmpty ? timeline?.segments ?? [] : profileSegments,
            targetDay: String((profile.startDate ?? "").prefix(10)),
            targetCityId: city.id
        )
        if !anchors.isEmpty {
            profile.anchors = anchors
        }

        timelineRepository.createEditTimelineSegment(profile: profile) { [weak self] result in
            guard let self = self else {
                finished()
                return
            }

            DispatchQueue.main.async {
                defer { finished() }
                switch result {
                case .success(let success):
                    if success {
                        TRPAnalytics.log(TRPAnalyticsEvent.stepAdded, [
                            TRPAnalyticsParam.tripHash: tripHash,
                            TRPAnalyticsParam.dayIndex: self.selectedDayIndex,
                            TRPAnalyticsParam.itemType: TRPAnalyticsItemType.smartRecommendation,
                            TRPAnalyticsParam.categories: data.selectedCategories,
                            TRPAnalyticsParam.cityId: city.id,
                            TRPAnalyticsParam.time: "\(startTime)-\(endTime)"
                        ])
                        self.markTimelineStale()
                        self.waitForSegmentGeneration(tripHash: tripHash)
                    } else {
                        self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                        self.delegate?.viewModel(error: NSError(
                            domain: "TRPTimelineItinerary",
                            code: -2,
                            userInfo: [NSLocalizedDescriptionKey: TimelineLocalizationKeys.localized(TimelineLocalizationKeys.errorSomethingWentWrong)]
                        ))
                    }

                case .failure(let error):
                    self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                    self.delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
                }
            }
        }
    }

    /// Polls until `generatedStatus != 0`. When `silent`, the window loader and error alert are suppressed but refresh state is still broadcast.
    public func waitForSegmentGeneration(tripHash: String, silent: Bool = false) {
        waitForSegmentGeneration(tripHash: tripHash, silent: silent, onSettled: nil)
    }

    /// `waitForSegmentGeneration(tripHash:silent:)` that reports its end to `onSettled` (true when generated) exactly once.
    /// With `onSettled`, this view model's own refresh on completion is skipped so the caller refreshes. A newer wait
    /// settles an older pending one with `false`, and failures of a superseded wait are not broadcast.
    internal func waitForSegmentGeneration(tripHash: String, silent: Bool, onSettled: ((Bool) -> Void)?) {
        generationWaitToken += 1
        let token = generationWaitToken
        let supersededSettle = pendingGenerationSettle
        pendingGenerationSettle = onSettled
        supersededSettle?(false)

        if !silent {
            delegate?.timelineItineraryViewModel(showLottieLoading: true)
        }
        TRPTimelineRefreshState.shared.setRefreshing()

        let modelRepository = TRPTimelineModelRepository()

        // Stored as instance var to prevent deallocation mid-poll.
        checkAllPlanUseCase = TRPTimelineCheckAllPlanUseCases(
            timelineRepository: timelineRepository,
            timelineModelRepository: modelRepository
        )

        checkAllPlanUseCase?.allSegmentGenerated.addObserver(self) { [weak self] isGenerated in
            guard let self = self else { return }
            guard isGenerated else { return }

            DispatchQueue.main.async {
                let isCurrentWait = token == self.generationWaitToken
                if isCurrentWait {
                    self.checkAllPlanUseCase = nil
                }

                guard isCurrentWait, let settle = self.pendingGenerationSettle else {
                    TRPTimelineRefreshState.shared.setCompleted()
                    return
                }
                self.pendingGenerationSettle = nil
                self.isBroadcastingOwnGeneration = true
                TRPTimelineRefreshState.shared.setCompleted()
                self.isBroadcastingOwnGeneration = false
                settle(true)
            }
        }

        checkAllPlanUseCase?.executeFetchTimelineCheckAllPlanGenerate(tripHash: tripHash) { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success:
                break

            case .failure(let error):
                DispatchQueue.main.async {
                    if !silent {
                        self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                        self.delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
                    }
                    guard token == self.generationWaitToken else { return }
                    self.checkAllPlanUseCase = nil

                    // Broadcast regardless of silent — subscribers decide UX.
                    TRPTimelineRefreshState.shared.setFailed(error)
                    let settle = self.pendingGenerationSettle
                    self.pendingGenerationSettle = nil
                    settle?(false)
                }
            }
        }
    }

    // MARK: - Remove Segment

    /// Deletes a segment the user chose to remove and records its recommended activities as excluded
    /// for future recommendations. `completion` runs on the main queue once the timeline has refreshed.
    public func removeSegment(_ segment: TRPTimelineSegment, completion: ((Result<Bool, Error>) -> Void)? = nil) {
        guard let timeline = timeline,
              let segments = timeline.tripProfile?.segments else { return }

        guard isTimelineWriteDeferred else {
            guard let segmentIndex = segments.firstIndex(where: { $0 === segment }) else {
                let error = NSError(domain: "Timeline", code: -1, userInfo: [NSLocalizedDescriptionKey: "Segment not found"])
                delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
                completion?(.failure(error))
                return
            }
            deleteSegment(segment, at: segmentIndex, in: timeline, isLoaderShown: false, completion: completion, finished: {})
            return
        }

        let removingText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.removingFromPlan)
        delegate?.viewModel(showLottie: .bottomSheet, textMode: .single(removingText))

        let key = TimelineSegmentKey(segment)
        enqueueTimelineWrite({ [weak self] finished in
            guard let self = self else { return finished() }
            guard let currentTimeline = self.timeline,
                  let target = self.currentSegment(matching: segment, key: key) else {
                return self.dropStaleWrite(completion: completion, finished: finished)
            }
            self.deleteSegment(target.segment, at: target.index, in: currentTimeline, isLoaderShown: true, completion: completion, finished: finished)
        }, onDrop: { [weak self] in
            self?.hideBottomSheetLottieForDroppedWrite()
        }, onRefreshFailure: { [weak self] error in
            self?.hideBottomSheetLottie(thenShow: error)
            completion?(.failure(error))
        })
    }

    /// Sends the segment deletion behind `removeSegment`, keeping the bottom-sheet loader up through the refresh;
    /// `finished` runs after `completion`.
    private func deleteSegment(_ segment: TRPTimelineSegment,
                               at segmentIndex: Int,
                               in timeline: TRPTimeline,
                               isLoaderShown: Bool,
                               completion: ((Result<Bool, Error>) -> Void)?,
                               finished: @escaping () -> Void) {
        let tripHash = timeline.tripHash
        let removedActivityIds = TRPRemovedActivityExclusion.activityIds(
            removing: segment,
            plan: findMatchingPlan(for: segment, in: timeline.plans ?? [])
        )

        if !isLoaderShown {
            let removingText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.removingFromPlan)
            delegate?.viewModel(showLottie: .bottomSheet, textMode: .single(removingText))
        }

        timelineRepository.deleteTimelineSegment(tripHash: tripHash, segmentIndex: segmentIndex) { [weak self] result in
            guard let self = self else { return finished() }

            DispatchQueue.main.async {
                switch result {
                case .success(let success):
                    if success {
                        self.markTimelineStale()
                        self.logSegmentEvent(TRPAnalyticsEvent.stepRemoved, segment: segment)
                        self.clearCachedAvailability(for: segment)
                        TRPRemovedActivityExclusionStorage.addExcludedActivityIds(removedActivityIds,
                                                                                 tripHash: tripHash,
                                                                                 defaults: self.removedActivityExclusionDefaults)
                        self.fetchAndRefreshTimeline { _ in
                            self.delegate?.viewModel(hideLottie: .bottomSheet)
                            completion?(.success(true))
                            finished()
                        }
                    } else {
                        let error = NSError(domain: "Timeline", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to remove segment"])
                        self.hideBottomSheetLottie(thenShow: error)
                        completion?(.failure(error))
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
}
