//
//  TRPTimelineItineraryViewModel+TimelineOperations.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 20.01.2025.
//  Copyright © 2025 Tripian Inc. All rights reserved.
//

import Foundation
import TRPFoundationKit

/// One item awaiting city resolution: its position in the caller's array, its `product-lookup` keys when the
/// activity id carries them, and its coordinate when it has a real one.
internal struct TRPCityResolutionRequest {
    let index: Int
    let lookupKeys: (productId: String, providerId: Int)?
    let coordinate: TRPLocation?
}

// MARK: - Timeline Creation/Fetch Methods

extension TRPTimelineItineraryViewModel {

    internal func createTimeline(from itineraryModel: TRPItineraryWithActivities) {
        resolveMissingCityIds(in: itineraryModel) { [weak self] resolvedItineraryModel in
            guard let self = self else { return }

            let allCitiesInvalid = resolvedItineraryModel.destinationItems.allSatisfy { item in
                guard let cityId = item.cityId else { return true }
                return cityId <= 0
            }

            if allCitiesInvalid {
                DispatchQueue.main.async {
                    self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                    self.delegate?.timelineItineraryViewModel(noCitiesAvailable: true)
                }
                return
            }

            self.createTimelineInternal(from: resolvedItineraryModel)
        }
    }

    /// Applies `prefetchedTimeline` when it is the timeline of `tripHash`, otherwise fetches `tripHash`, or creates a
    /// timeline when there is no trip hash.
    internal func loadTimeline(tripHash: String?,
                               prefetchedTimeline: TRPTimeline?,
                               itineraryModel: TRPItineraryWithActivities) {
        guard let tripHash else {
            createTimelineInternal(from: itineraryModel)
            return
        }
        if let prefetchedTimeline, prefetchedTimeline.tripHash == tripHash {
            applyFetchedTimeline(prefetchedTimeline, itineraryModel: itineraryModel)
        } else {
            fetchTimeline(tripHash: tripHash, itineraryModel: itineraryModel)
        }
    }

    internal func createTimelineInternal(from itineraryModel: TRPItineraryWithActivities) {
        let profile = itineraryModel.createTimelineProfileFromBookings()
        profile.favouriteItems = itineraryModel.favouriteItems

        let repository = TRPTimelineRepository()
        let createUseCase = TRPCreateTimelineUseCase(repository: repository)

        createUseCase.executeCreateTimeline(profile: profile) { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success(let createdTimeline):
                // Persist for the Nexus flow so the next reservations open can resume
                // this timeline instead of creating a new one (no-op for other hosts).
                NexusTripStore.onTimelineCreated(createdTimeline.tripHash)
                self.waitForTimelineGeneration(tripHash: createdTimeline.tripHash, itineraryModel: itineraryModel)

            case .failure(let error):
                DispatchQueue.main.async {
                    self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                    self.delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
                }
            }
        }
    }

    // MARK: - City Resolution

    /// Resolves cityIds for ALL destination items: API first to validate city support, cache fallback on failure. SDK continues even if some cities don't resolve.
    internal func resolveMissingCityIds(in itineraryModel: TRPItineraryWithActivities,
                                        completion: @escaping (TRPItineraryWithActivities) -> Void) {
        var mutableItinerary = itineraryModel

        let allItems = mutableItinerary.destinationItems.enumerated()
            .map { (index: $0.offset, item: $0.element) }

        // Destinations the host already resolved (cityId > 0 — e.g. Nexus resolves
        // each reservation's destinationId to a cityId up front) keep their cityId;
        // only the rest fall back to coordinate-based cities/resolve.
        let pending = allItems.filter { ($0.item.cityId ?? 0) <= 0 }

        if pending.isEmpty {
            completion(mutableItinerary)
            return
        }

        let coordinates = pending.map { parseCoordinate(from: $0.item.coordinate) }

        let cityRemoteApi = TRPCityRemoteApi()
        cityRemoteApi.resolveCities(coordinates: coordinates) { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success(let cityIds):
                for (i, (index, _)) in pending.enumerated() {
                    if i < cityIds.count && cityIds[i] > 0 {
                        mutableItinerary.destinationItems[index].cityId = cityIds[i]
                    } else {
                        mutableItinerary.destinationItems[index].cityId = 0
                    }
                }
                completion(mutableItinerary)

            case .failure:
                self.resolveCityIdsFromCache(items: pending, itinerary: &mutableItinerary)
                completion(mutableItinerary)
            }
        }
    }

    /// Cache fallback: resolve cities by coordinate proximity.
    private func resolveCityIdsFromCache(items: [(index: Int, item: TRPSegmentDestinationItem)],
                                         itinerary: inout TRPItineraryWithActivities) {
        for (index, item) in items {
            let coordinate = parseCoordinate(from: item.coordinate)
            if let city = TRPCityCache.shared.getCityByCoordinate(coordinate, maxDistanceKm: 100) {
                itinerary.destinationItems[index].cityId = city.id
            }
        }
    }


    internal func logTimelineLoaded() {
        TRPAnalytics.log(TRPAnalyticsEvent.timelineLoaded, [
            TRPAnalyticsParam.tripHash: timeline?.tripHash,
            TRPAnalyticsParam.cityId: timeline?.city.id,
            TRPAnalyticsParam.cityName: timeline?.city.name,
            TRPAnalyticsParam.dayCount: getDayDates().count
        ])
    }

    internal func waitForTimelineGeneration(tripHash: String, itineraryModel: TRPItineraryWithActivities) {
        let repository = TRPTimelineRepository()
        let modelRepository = TRPTimelineModelRepository()
        TRPAnalytics.log(TRPAnalyticsEvent.timelineCreated, [
            TRPAnalyticsParam.tripHash: tripHash,
            TRPAnalyticsParam.startDate: itineraryModel.startDatetime,
            TRPAnalyticsParam.endDate: itineraryModel.endDatetime,
            TRPAnalyticsParam.reservationCount: itineraryModel.tripItems?.count ?? 0
        ])
        TRPCoreKit.shared.delegate?.trpCoreKitDidCreateTimeline(tripHash: tripHash)

        // Held as an instance var to prevent deallocation during the poll.
        checkAllPlanUseCase = TRPTimelineCheckAllPlanUseCases(
            timelineRepository: repository,
            timelineModelRepository: modelRepository
        )

        checkAllPlanUseCase?.allSegmentGenerated.addObserver(self) { [weak self] isGenerated in
            guard let self = self else { return }
            guard isGenerated else { return }

            let generatedTimeline = self.checkAllPlanUseCase?.timeline.value
            self.completeTimelineGeneration(tripHash: tripHash,
                                            itineraryModel: itineraryModel,
                                            generatedTimeline: generatedTimeline)

            self.checkAllPlanUseCase = nil
        }

        checkAllPlanUseCase?.executeFetchTimelineCheckAllPlanGenerate(tripHash: tripHash) { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success:
                break

            case .failure(let error):
                DispatchQueue.main.async {
                    self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                    self.delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
                    self.checkAllPlanUseCase = nil
                }
            }
        }
    }

    /// Shows the timeline the generation poll ended with; fetches it only when the poll left none.
    internal func completeTimelineGeneration(tripHash: String,
                                             itineraryModel: TRPItineraryWithActivities,
                                             generatedTimeline: TRPTimeline?) {
        guard let generatedTimeline else {
            fetchTimeline(tripHash: tripHash, itineraryModel: itineraryModel)
            return
        }
        applyFetchedTimeline(generatedTimeline, itineraryModel: itineraryModel)
    }

    internal func fetchTimeline(tripHash: String, itineraryModel: TRPItineraryWithActivities) {
        let repository = TRPTimelineRepository()
        repository.fetchTimeline(tripHash: tripHash) { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success(let timeline):
                self.applyFetchedTimeline(timeline, itineraryModel: itineraryModel)

            case .failure(let error):
                DispatchQueue.main.async {
                    self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                    self.delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
                }
            }
        }
    }

    /// Shows a fetched timeline merged with the host itinerary, then reconciles it with that itinerary and syncs
    /// booked activities. The single path for fetched, prefetched and freshly generated timelines. The day range and
    /// cities shown are the host's widened to the plan the timeline already holds (see `TimelinePlanScopeMerger`).
    internal func applyFetchedTimeline(_ fetchedTimeline: TRPTimeline, itineraryModel: TRPItineraryWithActivities) {
        var timeline = mergeItineraryData(timeline: fetchedTimeline, itineraryModel: itineraryModel)

        populateCitiesInSegments(&timeline)
        let plan = TimelinePlanScopeMerger.merged(itineraryModel, segments: timeline.tripProfile?.segments ?? [])
        self.timeline = timeline
        self.itineraryModel = itineraryModel
        self.destinationItems = plan.destinationItems

        resolveFavouriteItemCities { [weak self] in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.addPlanAddedTimeSlots.settle(after: TRPTimelineRefreshState.shared.status.value)
                self.processTimelineData()
                let dateRangeEdit = self.applyTimelineDateRange(of: plan)

                self.startSyncChain(itineraryModel: itineraryModel, dateRangeEdit: dateRangeEdit)

                self.logTimelineLoaded()
                NexusPerfTrace.mark("timeline content applied", once: true)
                self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                self.delegate?.timelineItineraryViewModel(didUpdateTimeline: true)
            }
        }
    }

    /// Merges only favouriteItems into the timeline; missing booked activities are added via the API in `addMissingBookedActivities()`.
    internal func mergeItineraryData(timeline: TRPTimeline, itineraryModel: TRPItineraryWithActivities) -> TRPTimeline {
        var updatedTimeline = timeline

        updatedTimeline.favouriteItems = itineraryModel.favouriteItems

        return updatedTimeline
    }

    // MARK: - CityId Resolution

    /// Resolves cityIds for tripItems via `resolveCityIds`; anything left unresolved gets `cityId = 0`.
    /// Items the host already resolved (`cityId > 0` — e.g. Nexus maps the reservation's destinationId
    /// to a cityId up front) are neither looked up nor overwritten.
    internal func resolveTripItemsCityIds(
        tripItems: [TRPSegmentActivityItem],
        completion: @escaping ([TRPSegmentActivityItem]) -> Void
    ) {
        guard !tripItems.isEmpty else {
            completion(tripItems)
            return
        }

        let requests = tripItems.enumerated().compactMap { offset, item -> TRPCityResolutionRequest? in
            guard (item.cityId ?? 0) <= 0 else { return nil }
            return TRPCityResolutionRequest(
                index: offset,
                lookupKeys: item.tourLookupKeys,
                coordinate: item.lacksLocation ? nil : item.coordinate
            )
        }

        resolveCityIds(for: requests) { resolved in
            var updated = tripItems
            for index in updated.indices where (updated[index].cityId ?? 0) <= 0 {
                updated[index].cityId = resolved[index] ?? 0
            }
            completion(updated)
        }
    }

    /// Resolves cityIds with `tour-api/product-lookup` as the primary source — our product records carry the
    /// authoritative cityId — and a single `cities/resolve` batch (then the coordinate cache) only for the items
    /// the lookup couldn't answer. Completes on the main queue with just the indices resolved to a positive cityId.
    internal func resolveCityIds(
        for requests: [TRPCityResolutionRequest],
        completion: @escaping ([Int: Int]) -> Void
    ) {
        guard !requests.isEmpty else {
            DispatchQueue.main.async { completion([:]) }
            return
        }

        let lookupTriples = requests.compactMap { request -> (index: Int, productId: String, providerId: Int)? in
            guard let keys = request.lookupKeys else { return nil }
            return (request.index, keys.productId, keys.providerId)
        }

        lookupCityIds(for: lookupTriples) { [weak self] lookupResults in
            let unresolved = requests.filter { lookupResults[$0.index] == nil }

            guard let self = self, !unresolved.isEmpty else {
                DispatchQueue.main.async { completion(lookupResults) }
                return
            }

            self.resolveCityIdsByCoordinate(for: unresolved) { coordinateResults in
                DispatchQueue.main.async {
                    completion(lookupResults.merging(coordinateResults) { lookup, _ in lookup })
                }
            }
        }
    }

    /// Batched `cities/resolve` for requests carrying a real coordinate, falling back to the local city cache when the request fails.
    private func resolveCityIdsByCoordinate(
        for requests: [TRPCityResolutionRequest],
        completion: @escaping ([Int: Int]) -> Void
    ) {
        let located = requests.compactMap { request -> (index: Int, coordinate: TRPLocation)? in
            guard let coordinate = request.coordinate else { return nil }
            return (request.index, coordinate)
        }

        guard !located.isEmpty else {
            completion([:])
            return
        }

        TRPCityRemoteApi().resolveCities(coordinates: located.map { $0.coordinate }) { result in
            var resolved: [Int: Int] = [:]

            switch result {
            case .success(let cityIds):
                for (offset, entry) in located.enumerated() where offset < cityIds.count && cityIds[offset] > 0 {
                    resolved[entry.index] = cityIds[offset]
                }
                Log.i("resolveCityIds: cities/resolve covered \(resolved.count)/\(located.count) leftovers")
            case .failure(let error):
                Log.e("resolveCityIds: cities/resolve failed — \(error.localizedDescription)")
                for entry in located {
                    if let city = TRPCityCache.shared.getCityByCoordinate(entry.coordinate) {
                        resolved[entry.index] = city.id
                    }
                }
            }

            completion(resolved)
        }
    }

    /// Fans out `lookupTourProduct` and returns cityIds keyed by input index. Indices missing from the result
    /// (lookup failed or `cityId == 0`) are left for the caller's coordinate fallback.
    internal func lookupCityIds(
        for items: [(index: Int, productId: String, providerId: Int)],
        completion: @escaping ([Int: Int]) -> Void
    ) {
        guard !items.isEmpty else { completion([:]); return }

        let group = DispatchGroup()
        let resultsQueue = DispatchQueue(label: "com.tripian.timeline.lookupCity.results")
        var resolved: [Int: Int] = [:]

        for triple in items {
            group.enter()
            TRPTourUseCases().executeLookupTourProduct(
                providerId: triple.providerId,
                productId: triple.productId
            ) { result in
                resultsQueue.async {
                    switch result {
                    case .success(let product) where product.cityId > 0:
                        resolved[triple.index] = product.cityId
                    case .success:
                        Log.i("lookupCityIds: cityId=0 for product \(triple.productId)")
                    case .failure(let error):
                        Log.e("lookupCityIds: failed for product \(triple.productId) — \(error.localizedDescription)")
                    }
                    group.leave()
                }
            }
        }

        group.notify(queue: .main) {
            resultsQueue.sync {
                Log.i("lookupCityIds: resolved \(resolved.count)/\(items.count) items")
                completion(resolved)
            }
        }
    }

    // MARK: - Sync Booked Activity Times

    /// Runs `syncBookedActivityTimes` and, after a silent refresh when something changed, adds the missing booked activities.
    /// Shows no loader; `completion` runs once both steps have ended, whatever their outcome.
    internal func syncBookedActivityTimesThenAddMissing(from itineraryModel: TRPItineraryWithActivities,
                                                        serverSegments: [TRPTimelineSegment],
                                                        completion: @escaping () -> Void) {
        syncBookedActivityTimes(from: itineraryModel, serverSegments: serverSegments) { [weak self] mutated in
            guard let self = self else { return }
            let addMissing = { self.addMissingBookedActivities(from: itineraryModel, completion: completion) }
            if mutated {
                self.silentlyRefreshTimeline { _ in addMissing() }
            } else {
                addMissing()
            }
        }
    }

    /// Re-times stored booked-activity segments whose start/end/duration no longer match the host
    /// reservation they pair with (see `BookedActivityPairing`), e.g. a transfer whose meeting time
    /// was assigned after the segment was created with a pending slot. Only the time fields change;
    /// the segment keeps its payload. Each edit is sent to the index its segment's `TimelineSegmentKey` resolves to in
    /// `serverSegments`, the server-order list; an edit whose segment resolves to no single index is not sent.
    /// Completion receives whether any segment was edited.
    internal func syncBookedActivityTimes(from itineraryModel: TRPItineraryWithActivities,
                                          serverSegments: [TRPTimelineSegment],
                                          completion: @escaping (Bool) -> Void) {
        guard let timeline = timeline else {
            completion(false)
            return
        }
        let profiles = bookedActivityTimeEditsBySegment(in: timeline, itinerary: itineraryModel).compactMap { edit -> TRPCreateEditTimelineSegmentProfile? in
            guard let serverIndex = TimelineSegmentKey(edit.segment).resolvedIndex(in: serverSegments) else {
                print("🔁 [Sync] Booked time edit skipped: no single server segment matches \(edit.segment.title ?? "nil")")
                return nil
            }
            edit.profile.segmentIndex = serverIndex
            return edit.profile
        }
        guard !profiles.isEmpty else {
            completion(false)
            return
        }
        editSegmentProfilesSequentially(profiles, index: 0, mutated: false, completion: completion)
    }

    /// Edit profiles for the stored booked-activity segments whose times differ from the paired host item.
    /// Items whose city resolution is pending are left as stored. Pure: no mutation, no I/O.
    internal func bookedActivityTimeEdits(in timeline: TRPTimeline,
                                          itinerary itineraryModel: TRPItineraryWithActivities) -> [TRPCreateEditTimelineSegmentProfile] {
        return bookedActivityTimeEditsBySegment(in: timeline, itinerary: itineraryModel).map { $0.profile }
    }

    /// `bookedActivityTimeEdits` with the stored segment each edit is for. Pure: no mutation, no I/O.
    private func bookedActivityTimeEditsBySegment(in timeline: TRPTimeline,
                                                  itinerary itineraryModel: TRPItineraryWithActivities)
        -> [(segment: TRPTimelineSegment, profile: TRPCreateEditTimelineSegmentProfile)] {
        guard let segments = timeline.tripProfile?.segments,
              let tripItems = itineraryModel.tripItems, !tripItems.isEmpty else {
            return []
        }

        let pairing = BookedActivityPairing.pairBooked(tripItems: tripItems, segments: segments)

        var edits: [(segment: TRPTimelineSegment, profile: TRPCreateEditTimelineSegmentProfile)] = []
        for pair in pairing.pairs where !tripItems[pair.incomingIndex].isCityResolutionPending {
            let segment = segments[pair.storedIndex]
            let tripItem = tripItems[pair.incomingIndex]
            guard var data = segment.additionalData,
                  let desiredStart = tripItem.startDatetime else { continue }
            let desiredEnd = TRPUnknownDurationRule.submittedEnd(start: desiredStart, end: tripItem.endDatetime)

            let sameStart = TRPDateHelper.parseDateTime(data.startDatetime ?? segment.startDate) == TRPDateHelper.parseDateTime(desiredStart)
            let sameEnd = TRPDateHelper.parseDateTime(data.endDatetime ?? segment.endDate) == TRPDateHelper.parseDateTime(desiredEnd)
            let sameDuration = data.duration == tripItem.duration
            if sameStart && sameEnd && sameDuration { continue }

            data.startDatetime = desiredStart
            data.endDatetime = desiredEnd
            data.duration = tripItem.duration

            let profile = TRPCreateEditTimelineSegmentProfile(from: segment, tripHash: timeline.tripHash, segmentIndex: pair.storedIndex)
            profile.startDate = desiredStart
            profile.endDate = desiredEnd
            profile.additionalData = data
            edits.append((segment, profile))
        }
        return edits
    }

    private func editSegmentProfilesSequentially(_ profiles: [TRPCreateEditTimelineSegmentProfile], index: Int, mutated: Bool, completion: @escaping (Bool) -> Void) {
        guard index < profiles.count else {
            completion(mutated)
            return
        }
        timelineRepository.createEditTimelineSegment(profile: profiles[index]) { [weak self] result in
            guard let self = self else { return }
            let succeeded: Bool
            if case .success = result { succeeded = true } else { succeeded = false }
            if succeeded {
                self.hasUnrefreshedSyncChanges = true
            }
            self.editSegmentProfilesSequentially(profiles, index: index + 1, mutated: mutated || succeeded, completion: completion)
        }
    }

    // MARK: - Add Missing Booked Activities

    /// Adds the tripItems that pair with no stored booked-activity segment (see `BookedActivityPairing`) via the API.
    public func addMissingBookedActivities(from itineraryModel: TRPItineraryWithActivities) {
        guard let timeline = timeline else { return }
        let missingTripItems = missingBookedTripItems(in: timeline, itinerary: itineraryModel)
        guard !missingTripItems.isEmpty else {
            return
        }
        let tripHash = timeline.tripHash

        delegate?.timelineItineraryViewModel(showLottieLoading: true)

        // Resolve cityIds for ALL missing tripItems before sequential addition.
        resolveTripItemsCityIds(tripItems: missingTripItems) { [weak self] resolvedTripItems in
            guard let self = self else { return }

            self.addMissingTripItemsSequentially(tripItems: resolvedTripItems, tripHash: tripHash, index: 0, completion: nil)
        }
    }

    /// Sync-chain variant of `addMissingBookedActivities(from:)`: shows no loader, waits for generation silently and
    /// calls `completion` on every path once the adds and the generation wait have ended.
    internal func addMissingBookedActivities(from itineraryModel: TRPItineraryWithActivities, completion: @escaping () -> Void) {
        guard let timeline = timeline else {
            completion()
            return
        }
        let missingTripItems = missingBookedTripItems(in: timeline, itinerary: itineraryModel)
        guard !missingTripItems.isEmpty else {
            completion()
            return
        }
        let tripHash = timeline.tripHash

        resolveTripItemsCityIds(tripItems: missingTripItems) { [weak self] resolvedTripItems in
            guard let self = self else { return }

            self.addMissingTripItemsSequentially(tripItems: resolvedTripItems, tripHash: tripHash, index: 0, completion: completion)
        }
    }

    /// Trip items no stored booked-activity segment of `timeline` holds, minus the items whose city
    /// resolution is pending (they wait for a later open). Pure: no mutation, no I/O.
    internal func missingBookedTripItems(in timeline: TRPTimeline,
                                         itinerary: TRPItineraryWithActivities) -> [TRPSegmentActivityItem] {
        guard let tripItems = itinerary.tripItems, !tripItems.isEmpty else { return [] }
        var seenSegmentIds = Set<String>()
        let storedSegments = ((timeline.tripProfile?.segments ?? []) + (timeline.segments ?? [])).filter {
            seenSegmentIds.insert(getSegmentUniqueId($0)).inserted
        }
        let pairing = BookedActivityPairing.pairBooked(tripItems: tripItems, segments: storedSegments)
        return pairing.unmatchedIncoming.map { tripItems[$0] }.filter { !$0.isCityResolutionPending }
    }

    /// Adds `tripItems` one by one, then waits for generation: with the window loader when `completion` is nil,
    /// silently and reporting through `completion` otherwise.
    internal func addMissingTripItemsSequentially(tripItems: [TRPSegmentActivityItem], tripHash: String, index: Int, completion: (() -> Void)?) {
        guard index < tripItems.count else {
            if let completion = completion {
                waitForSegmentGeneration(tripHash: tripHash, silent: true) { _ in completion() }
            } else {
                waitForSegmentGeneration(tripHash: tripHash)
            }
            return
        }

        let tripItem = tripItems[index]

        let profile = createSegmentProfileFromTripItem(tripItem, tripHash: tripHash)

        timelineRepository.createEditTimelineSegment(profile: profile) { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success(let success):
                if success {
                    self.hasUnrefreshedSyncChanges = true
                    self.addMissingTripItemsSequentially(tripItems: tripItems, tripHash: tripHash, index: index + 1, completion: completion)
                } else {
                    // Continue anyway to try remaining items.
                    self.addMissingTripItemsSequentially(tripItems: tripItems, tripHash: tripHash, index: index + 1, completion: completion)
                }

            case .failure:
                // Continue anyway to try remaining items.
                self.addMissingTripItemsSequentially(tripItems: tripItems, tripHash: tripHash, index: index + 1, completion: completion)
            }
        }
    }

    internal func createSegmentProfileFromTripItem(_ tripItem: TRPSegmentActivityItem, tripHash: String) -> TRPCreateEditTimelineSegmentProfile {
        let profile = TRPCreateEditTimelineSegmentProfile(tripHash: tripHash)

        profile.segmentType = .bookedActivity

        profile.title = tripItem.title
        profile.available = false
        profile.distinctPlan = true

        profile.startDate = tripItem.startDatetime
        profile.endDate = tripItem.startDatetime.map {
            TRPUnknownDurationRule.submittedEnd(start: $0, end: tripItem.endDatetime)
        } ?? tripItem.endDatetime

        var resolvedCity: TRPCity? = nil
        if let cityId = tripItem.cityId, cityId > 0 {
            if let city = TRPCityCache.shared.getCity(byId: cityId) {
                resolvedCity = city
            } else if !tripItem.coordinate.isMissingOrZero,
                      let cityByCoordinate = TRPCityCache.shared.getCityByCoordinate(tripItem.coordinate) {
                // Use the API's cityId but take the name from the coordinate lookup.
                var city = cityByCoordinate
                city.id = cityId
                resolvedCity = city
            } else {
                // Minimal stub; the server has full city data.
                let city = TRPCity(id: cityId, name: "", coordinate: tripItem.coordinate)
                resolvedCity = city
            }
        }
        profile.city = resolvedCity

        var enrichedTripItem = tripItem
        enrichedTripItem.endDatetime = profile.endDate
        if tripItem.lacksLocation {
            profile.coordinate = nil
            enrichedTripItem.isNoLocation = true
        } else {
            profile.coordinate = tripItem.coordinate
        }

        profile.adults = tripItem.adultCount
        profile.children = tripItem.childCount
        profile.pets = 0

        profile.additionalData = enrichedTripItem

        return profile
    }

    /// Populates segment cities. `tripProfile.segments` resolves via `resolveSegmentCity`; `timeline.segments` then copies from the `tripProfile.segments` entry with the matching unique ID (the two arrays have different order and content).
    internal func populateCitiesInSegments(_ timeline: inout TRPTimeline, destinationItems: [TRPSegmentDestinationItem] = []) {
        let plans = timeline.plans ?? []
        let timelineCity = timeline.city

        if let profileSegments = timeline.tripProfile?.segments, !profileSegments.isEmpty {
            for segment in profileSegments {
                if let existingCity = segment.city, existingCity.id > 0, !existingCity.name.isEmpty {
                    continue
                }

                if let resolved = resolveSegmentCity(segment, plans: plans, timelineCity: timelineCity) {
                    segment.city = resolved
                }
            }
        }

        // timeline.segments: copy city from the tripProfile.segments with the matching unique ID.
        if let segments = timeline.segments, !segments.isEmpty,
           let profileSegments = timeline.tripProfile?.segments, !profileSegments.isEmpty {
            for timelineSegment in segments {
                if let existingCity = timelineSegment.city, existingCity.id > 0, !existingCity.name.isEmpty {
                    continue
                }

                let timelineSegmentId = getSegmentUniqueId(timelineSegment)

                for profileSegment in profileSegments {
                    let profileSegmentId = getSegmentUniqueId(profileSegment)

                    if timelineSegmentId == profileSegmentId {
                        if let profileCity = profileSegment.city, profileCity.id > 0 {
                            timelineSegment.city = profileCity
                        }
                        break
                    }
                }
            }
        }
    }

    /// Resolves a segment's city: `dayIds` → plan first (the only reliable segment↔plan link — booked and reserved activities produce no plan, so the two arrays never line up positionally), then the segment's own `cityId` against the plans, the trip city and the city cache.
    private func resolveSegmentCity(
        _ segment: TRPTimelineSegment,
        plans: [TRPTimelinePlan],
        timelineCity: TRPCity
    ) -> TRPCity? {
        if let planCity = findMatchingPlan(for: segment, in: plans)?.city, planCity.id > 0 {
            return planCity
        }

        guard let cityId = segment.cityId, cityId > 0 else { return nil }

        if let planCity = plans.compactMap({ $0.city }).first(where: { $0.id == cityId }) {
            return planCity
        }
        if timelineCity.id == cityId {
            return timelineCity
        }
        return TRPCityCache.shared.getCity(byId: cityId)
    }

    // MARK: - Initial Load (GetTimeline)

    /// Initial GetTimeline for a ViewModel created with `init(tripHash:)`. Called from `viewDidLoad` so the Lottie loader is presented by the VC, not the coordinator.
    public func loadInitialTimelineIfNeeded() {
        guard let tripHash = pendingInitialTripHash else { return }
        // Consume so we don't refetch on subsequent view appearances.
        pendingInitialTripHash = nil
        let mergeProfile = pendingMergeProfile
        pendingMergeProfile = nil
        let prefetchedTimeline = pendingPrefetchedTimeline
        pendingPrefetchedTimeline = nil

        let initialLoadText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.gettingYourItineraryPlan)
        delegate?.timelineItineraryViewModel(showLottieLoading: true, textMode: .single(initialLoadText))

        if let prefetchedTimeline, prefetchedTimeline.tripHash == tripHash {
            applyInitialTimeline(prefetchedTimeline, mergeProfile: mergeProfile)
            return
        }

        let repository = TRPTimelineRepository()
        repository.fetchTimeline(tripHash: tripHash) { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success(let fetchedTimeline):
                self.applyInitialTimeline(fetchedTimeline, mergeProfile: mergeProfile)

            case .failure(let error):
                DispatchQueue.main.async {
                    self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                    self.delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
                }
            }
        }
    }

    /// Shows the first timeline of a trip-hash-only view model, with `mergeProfile`'s segments and favourites when given.
    internal func applyInitialTimeline(_ initialTimeline: TRPTimeline, mergeProfile: TRPTimelineProfile?) {
        var fetchedTimeline = initialTimeline
        if let profile = mergeProfile {
            if !profile.segments.isEmpty {
                fetchedTimeline.segments = profile.segments
            }
            if let favouriteItems = profile.favouriteItems, !favouriteItems.isEmpty {
                fetchedTimeline.favouriteItems = favouriteItems
            }
        }

        populateCitiesInSegments(&fetchedTimeline)
        self.timeline = fetchedTimeline

        resolveFavouriteItemCities { [weak self] in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.logTimelineLoaded()
                NexusPerfTrace.mark("timeline content applied", once: true)
                self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                self.processTimelineData()
                self.filterFavoriteItems()
                self.delegate?.timelineItineraryViewModel(didUpdateTimeline: true)
            }
        }
    }

    // MARK: - Timeline Refresh (Unified)

    /// Refreshes the timeline from server; use after any operation that may affect ordering.
    public func refreshTimeline() {
        fetchAndRefreshTimeline(completion: nil)
    }

    /// Refetches and redraws the timeline; a successful fetch clears the stale mark unless a newer change set it.
    /// A response is dropped when a later timeline fetch has started meanwhile: it hides the loaders and calls
    /// `completion` but neither redraws nor clears the stale mark. Starts on the main queue.
    internal func fetchAndRefreshTimeline(completion: ((Bool) -> Void)?) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.fetchAndRefreshTimeline(completion: completion) }
            return
        }
        guard let tripHash = timeline?.tripHash else {
            delegate?.viewModel(showPreloader: false)
            delegate?.timelineItineraryViewModel(showLottieLoading: false)
            completion?(true)
            return
        }

        let staleTicket = timelineStaleness.fetchTicket()
        let fetchNumber = timelineFetchSequencer.fetchStarted()
        timelineRepository.fetchTimeline(tripHash: tripHash) { [weak self] result in
            guard let self = self else { return }

            guard self.timelineFetchSequencer.isLatest(fetchNumber) else {
                print("🔄 [Refresh] Dropped a timeline response superseded by a newer fetch")
                DispatchQueue.main.async {
                    self.delegate?.viewModel(showPreloader: false)
                    self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                    completion?(true)
                }
                return
            }

            switch result {
            case .success(var updatedTimeline):
                // API doesn't return favouriteItems — preserve them from the previous timeline.
                updatedTimeline.favouriteItems = self.timeline?.favouriteItems
                self.populateCitiesInSegments(&updatedTimeline)
                self.timeline = updatedTimeline

                self.resolveFavouriteItemCities { [weak self] in
                    guard let self = self else { return }
                    DispatchQueue.main.async {
                        self.timelineStaleness.fetchSucceeded(ticket: staleTicket)
                        self.delegate?.viewModel(showPreloader: false)
                        self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                        self.addPlanAddedTimeSlots.settle(after: TRPTimelineRefreshState.shared.status.value)
                        self.processTimelineData()
                        self.delegate?.timelineItineraryViewModel(didUpdateTimeline: true)
                        completion?(true)
                    }
                }

            case .failure:
                DispatchQueue.main.async {
                    self.delegate?.viewModel(showPreloader: false)
                    self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                    // Refresh failed — reload with local data anyway.
                    self.delegate?.timelineItineraryViewModel(didUpdateTimeline: true)
                    completion?(true)
                }
            }
        }
    }

    // MARK: - Destination Sync

    /// Replaces the time component of a "yyyy-MM-dd HH:mm" string with the given hour/minute.
    private func formatDateWithTime(_ dateString: String, hour: Int, minute: Int) -> String {
        let components = dateString.components(separatedBy: " ")
        guard let datePart = components.first else {
            return dateString
        }

        let hourStr = String(format: "%02d", hour)
        let minuteStr = String(format: "%02d", minute)

        return "\(datePart) \(hourStr):\(minuteStr)"
    }

    /// Sets the TimelineDate segment's range to `itineraryModel`'s days locally and returns the edit that writes it to
    /// the server, or nil when the range already matches or there is nothing to edit. Sends nothing itself.
    internal func applyTimelineDateRange(of itineraryModel: TRPItineraryWithActivities) -> TRPCreateEditTimelineSegmentProfile? {
        print("📅 [Sync] applyTimelineDateRange() called")

        guard let tripHash = getTripHash() else {
            print("📅 [Sync] Early return: tripHash is nil")
            return nil
        }

        guard var segments = timeline?.tripProfile?.segments else {
            print("📅 [Sync] Early return: segments is nil")
            return nil
        }

        guard let timelineDateIndex = segments.firstIndex(where: {
            $0.title == "TimelineDate" && $0.available == false
        }) else {
            print("📅 [Sync] TimelineDate segment not found")
            return nil
        }

        let timelineDateSegment = segments[timelineDateIndex]
        print("📅 [Sync] Found TimelineDate segment at index \(timelineDateIndex)")
        print("📅 [Sync] Current TimelineDate: \(timelineDateSegment.startDate ?? "nil") - \(timelineDateSegment.endDate ?? "nil")")
        print("📅 [Sync] Itinerary dates: \(itineraryModel.startDatetime) - \(itineraryModel.endDatetime)")

        let startDateWithTime = formatDateWithTime(itineraryModel.startDatetime, hour: 0, minute: 0)
        let endDateWithTime = formatDateWithTime(itineraryModel.endDatetime, hour: 23, minute: 59)

        print("📅 [Sync] Formatted dates: \(startDateWithTime) - \(endDateWithTime)")

        let needsUpdate = timelineDateSegment.startDate != startDateWithTime ||
                         timelineDateSegment.endDate != endDateWithTime

        guard needsUpdate else {
            print("📅 [Sync] Dates match, no update needed")
            return nil
        }

        print("📅 [Sync] Dates don't match, updating TimelineDate segment...")

        var updatedSegment = timelineDateSegment
        updatedSegment.startDate = startDateWithTime
        updatedSegment.endDate = endDateWithTime
        segments[timelineDateIndex] = updatedSegment

        if var mutableTimeline = timeline {
            mutableTimeline.tripProfile?.segments = segments
            self.timeline = mutableTimeline

            processTimelineData()
            delegate?.timelineItineraryViewModel(didUpdateTimeline: true)
            print("📅 [Sync] Local TimelineDate updated, UI refreshed")
        }

        let profile = TRPCreateEditTimelineSegmentProfile(from: updatedSegment, tripHash: tripHash, segmentIndex: timelineDateIndex)
        profile.startDate = startDateWithTime
        profile.endDate = endDateWithTime
        return profile
    }

    // MARK: - Unified segment-removal cascade

    /// A segment slated for removal on SDK init. Reason is informational (log only) — the cascade treats every entry the same.
    internal struct SegmentRemovalCandidate {
        let index: Int
        let segment: TRPTimelineSegment
        let reason: Reason

        enum Reason {
            case reservedNowBooked   // reserved activity that host now reports as booked
            case notInHostReservations
            case cityRemoved         // segment's city is not in the incoming destinations
            case outOfDateRange      // segment's day falls outside the new trip range
        }
    }

    /// What the reconcile cascade leaves behind: the server-order mirror after its DELETEs, and whether a DELETE failed,
    /// in which case the server may have applied it anyway and the mirror is not trusted for index-based writes.
    internal struct ReconcileOutcome {
        let serverSegments: [TRPTimelineSegment]
        let hadFailedDelete: Bool
    }

    /// TimelineDate is never removed (its range is EDITed by `applyTimelineDateRange`); only content-carrying segment types are deletable.
    private func isSegmentEligibleForRemoval(_ segment: TRPTimelineSegment) -> Bool {
        if segment.title == "TimelineDate" && segment.available == false { return false }
        let deletable: [TRPTimelineSegmentType] = [.bookedActivity, .reservedActivity, .manualPoi, .itinerary]
        return deletable.contains(segment.segmentType)
    }

    /// Whether a segment is judged against the host's cities and days. Only booked activities come from the host;
    /// everything else belongs to the plan the user built and is never removed for falling outside the host scope.
    private func isRemovableForHostScope(_ segment: TRPTimelineSegment) -> Bool {
        return isSegmentEligibleForRemoval(segment) && segment.segmentType == .bookedActivity
    }

    /// Reserved activities the host now reports as booked in `tripItems`; each reserved segment consumes one
    /// reservation of its product not already held by a booked segment (see `BookedActivityPairing.pairReserved`).
    /// A reserved segment paired with a trip item whose city resolution is pending is kept, since its booked
    /// replacement is not created on this open. Pure: no mutation, no I/O.
    internal func collectReservedNowBookedSegments(
        in segments: [TRPTimelineSegment],
        itinerary: TRPItineraryWithActivities
    ) -> [SegmentRemovalCandidate] {
        guard let tripItems = itinerary.tripItems, !tripItems.isEmpty else { return [] }
        return BookedActivityPairing.pairReserved(tripItems: tripItems, segments: segments).pairs
            .filter { !tripItems[$0.incomingIndex].isCityResolutionPending }
            .map {
                SegmentRemovalCandidate(index: $0.storedIndex, segment: segments[$0.storedIndex], reason: .reservedNowBooked)
            }
    }

    /// Booked activities with an activity id that pair with no host trip item (see `BookedActivityPairing.pairBooked`),
    /// i.e. the booking was cancelled on the host. Skipped entirely when any trip item lacks an activity id. Pure: no mutation, no I/O.
    internal func collectBookedSegmentsMissingFromHost(
        in segments: [TRPTimelineSegment],
        itinerary: TRPItineraryWithActivities
    ) -> [SegmentRemovalCandidate] {
        guard let missing = BookedActivityPairing.bookedSegmentsMissingFromHost(
            tripItems: itinerary.tripItems ?? [],
            segments: segments
        ) else {
            print("🔁 [Reconcile] notInHostReservations skipped: host trip items missing or without activity id")
            return []
        }
        return missing.map {
            SegmentRemovalCandidate(index: $0, segment: segments[$0], reason: .notInHostReservations)
        }
    }

    /// Booked-activity segments whose city is known and no longer in the host's incoming destinations. Pure: no mutation, no I/O.
    ///
    /// A segment with no resolvable city is never a candidate: `populateCitiesInSegments` maps
    /// `tripProfile.segments[i]` onto `plans[i]`, and the two arrays don't line up (booked activities
    /// produce no plan), so every segment past `plans.count` legitimately ends up city-less. An unknown
    /// city is not a removed city — deleting on it destroys valid server data. Skipped entirely while any
    /// trip item's city resolution is pending, since the destination list is then incomplete.
    internal func collectSegmentsForRemovedCities(
        in segments: [TRPTimelineSegment],
        itinerary: TRPItineraryWithActivities
    ) -> [SegmentRemovalCandidate] {
        guard !itinerary.hasPendingCityResolution else {
            print("🔁 [Reconcile] cityRemoved skipped: city resolution pending for some host trip items")
            return []
        }
        let itineraryCityIds = Set(itinerary.destinationItems.compactMap { item -> Int? in
            guard let cityId = item.cityId, cityId > 0 else { return nil }
            return cityId
        })

        // Without a resolved destination list there is nothing to compare against.
        guard !itineraryCityIds.isEmpty else { return [] }

        var out: [SegmentRemovalCandidate] = []
        for (index, segment) in segments.enumerated() {
            guard isRemovableForHostScope(segment) else { continue }
            guard let city = segment.city, city.id > 0 else { continue }

            if !itineraryCityIds.contains(city.id) {
                out.append(.init(index: index, segment: segment, reason: .cityRemoved))
            }
        }
        return out
    }

    /// Booked-activity segments whose day falls outside the incoming `[startDatetime, endDatetime]` range. Compares the `yyyy-MM-dd` prefix lex-wise (the server format sorts correctly under string compare); unparseable dates are left alone. Pure: no mutation, no I/O.
    internal func collectSegmentsOutOfDateRange(
        in segments: [TRPTimelineSegment],
        itinerary: TRPItineraryWithActivities
    ) -> [SegmentRemovalCandidate] {
        let allowedStartDay = String(itinerary.startDatetime.prefix(10))
        let allowedEndDay   = String(itinerary.endDatetime.prefix(10))

        var out: [SegmentRemovalCandidate] = []
        for (index, segment) in segments.enumerated() {
            guard isRemovableForHostScope(segment) else { continue }
            guard let raw = segment.startDate, raw.count >= 10 else { continue }
            let day = String(raw.prefix(10))
            if day < allowedStartDay || day > allowedEndDay {
                out.append(.init(index: index, segment: segment, reason: .outOfDateRange))
            }
        }
        return out
    }

    /// Single-pass reconciliation: union all removal reasons by index, apply one optimistic local remove + one refresh, then run one sequential DELETE cascade. The only segment-deletion entry point in SDK init — parallel cascades would race on the backend's `segmentIndex` and corrupt the descending-delete invariant.
    /// `completion` receives the segments the server holds afterwards, in server order, as far as the deletes tell, and
    /// whether a DELETE failed.
    internal func reconcileSegmentsWithItinerary(completion: @escaping (ReconcileOutcome) -> Void) {
        print("🔁 [Reconcile] reconcileSegmentsWithItinerary() called")

        let serverSegments = timeline?.tripProfile?.segments ?? []
        let unchanged = ReconcileOutcome(serverSegments: serverSegments, hadFailedDelete: false)
        guard let itinerary = itineraryModel else {
            print("🔁 [Reconcile] Early return: itineraryModel is nil")
            completion(unchanged)
            return
        }
        guard var mutableTimeline = timeline,
              var segments = mutableTimeline.tripProfile?.segments else {
            print("🔁 [Reconcile] Early return: timeline or segments is nil")
            completion(unchanged)
            return
        }
        guard let tripHash = getTripHash() else {
            print("🔁 [Reconcile] Early return: tripHash is nil")
            completion(unchanged)
            return
        }

        let reserved = collectReservedNowBookedSegments(in: segments, itinerary: itinerary)
        let cancelled = collectBookedSegmentsMissingFromHost(in: segments, itinerary: itinerary)
        let cities   = collectSegmentsForRemovedCities(in: segments, itinerary: itinerary)
        let dates    = collectSegmentsOutOfDateRange(in: segments, itinerary: itinerary)
        print("🔁 [Reconcile] candidates — reserved→booked: \(reserved.count), notInHostReservations: \(cancelled.count), cityRemoved: \(cities.count), outOfDateRange: \(dates.count)")

        // Union by index (one DELETE per segment even if it matches multiple reasons); first-wins matches source priority above.
        var byIndex: [Int: SegmentRemovalCandidate] = [:]
        for candidate in (reserved + cancelled + cities + dates) where byIndex[candidate.index] == nil {
            byIndex[candidate.index] = candidate
        }
        let unified = byIndex.values.sorted { $0.index > $1.index }   // highest index first

        guard !unified.isEmpty else {
            print("🔁 [Reconcile] No segments to remove, exiting")
            completion(unchanged)
            return
        }
        print("🔁 [Reconcile] Found \(unified.count) unique segments to remove")

        // Descending indices stay valid as we shrink.
        for candidate in unified {
            segments.remove(at: candidate.index)
        }
        mutableTimeline.tripProfile?.segments = segments
        self.timeline = mutableTimeline

        processTimelineData()
        delegate?.timelineItineraryViewModel(didSilentlyUpdateTimeline: true)
        print("🔁 [Reconcile] Local removal applied, UI refreshed")

        deleteSegmentsSequentially(unified, serverSegments: serverSegments, tripHash: tripHash, currentIndex: 0,
                                   hadFailedDelete: false, completion: completion)
    }

    /// DELETEs segments one by one, waiting for each response. Caller must pass them highest-index-first (see `reconcileSegmentsWithItinerary`).
    /// Each index sent is the candidate's `TimelineSegmentKey` resolved in `serverSegments`, the server-order mirror that
    /// drops a segment only once its DELETE returns `.success(true)`; an unconfirmed or failed DELETE leaves the mirror as
    /// is and is reported as `hadFailedDelete`. A candidate that resolves to no single segment is not deleted.
    private func deleteSegmentsSequentially(
        _ sorted: [SegmentRemovalCandidate],
        serverSegments: [TRPTimelineSegment],
        tripHash: String,
        currentIndex: Int,
        hadFailedDelete: Bool,
        completion: @escaping (ReconcileOutcome) -> Void
    ) {
        guard currentIndex < sorted.count else {
            print("🔁 [Background Delete] All segment deletions completed (\(sorted.count) total)")
            completion(ReconcileOutcome(serverSegments: serverSegments, hadFailedDelete: hadFailedDelete))
            return
        }

        let candidate = sorted[currentIndex]
        let reasonTag: String
        switch candidate.reason {
        case .reservedNowBooked: reasonTag = "reservedNowBooked"
        case .notInHostReservations: reasonTag = "notInHostReservations"
        case .cityRemoved:       reasonTag = "cityRemoved"
        case .outOfDateRange:    reasonTag = "outOfDateRange"
        }
        guard let serverIndex = TimelineSegmentKey(candidate.segment).resolvedIndex(in: serverSegments) else {
            print("🔁 [Background Delete] [\(currentIndex + 1)/\(sorted.count)] reason=\(reasonTag) skipped: no single server segment matches")
            hasUnrefreshedSyncChanges = true
            deleteSegmentsSequentially(sorted, serverSegments: serverSegments, tripHash: tripHash,
                                       currentIndex: currentIndex + 1, hadFailedDelete: hadFailedDelete, completion: completion)
            return
        }
        print("🔁 [Background Delete] [\(currentIndex + 1)/\(sorted.count)] reason=\(reasonTag) index=\(serverIndex) title=\(candidate.segment.title ?? "nil")")

        timelineRepository.deleteTimelineSegment(tripHash: tripHash, segmentIndex: serverIndex) { [weak self] result in
            guard let self = self else { return }

            var remaining = serverSegments
            var failed = hadFailedDelete
            switch result {
            case .success(true):
                self.hasUnrefreshedSyncChanges = true
                remaining.remove(at: serverIndex)
                print("🔁 [Background Delete] Success: index \(serverIndex)")
            case .success(false):
                failed = true
                print("🔁 [Background Delete] Not confirmed: index \(serverIndex)")
            case .failure(let error):
                failed = true
                print("🔁 [Background Delete] Failed: index \(serverIndex), error: \(error)")
            }

            self.deleteSegmentsSequentially(sorted, serverSegments: remaining, tripHash: tripHash,
                                            currentIndex: currentIndex + 1, hadFailedDelete: failed, completion: completion)
        }
    }
}
