//
//  TRPTimelineItineraryViewModel.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 02.12.2024.
//  Copyright © 2024 Tripian Inc. All rights reserved.
//

import Foundation
import TRPRestKit
import TRPFoundationKit
import MapboxDirections

// MARK: - ViewModel Delegate

public protocol TRPTimelineItineraryViewModelDelegate: ViewModelDelegate {
    func timelineItineraryViewModel(didUpdateTimeline: Bool)
    func timelineItineraryViewModel(noCitiesAvailable: Bool)
    func timelineItineraryViewModel(someCitiesUnavailable cityNames: [String])
    /// `textMode` controls what's rendered next to the animation: `.none`, `.single(text)`, or `.rotating([texts])`.
    func timelineItineraryViewModel(showLottieLoading: Bool, textMode: LottieLoadingTextMode)
    /// The background sync changed the timeline; redraw in place without loaders, scrolling or camera moves.
    func timelineItineraryViewModel(didSilentlyUpdateTimeline: Bool)
}

// MARK: - Default Implementations
extension TRPTimelineItineraryViewModelDelegate {
    /// Falls back to a regular update when the conformer has no in-place redraw.
    public func timelineItineraryViewModel(didSilentlyUpdateTimeline: Bool) {
        timelineItineraryViewModel(didUpdateTimeline: didSilentlyUpdateTimeline)
    }

    /// Falls back to the standard preloader when the conformer has no Lottie-aware override.
    public func timelineItineraryViewModel(showLottieLoading: Bool, textMode: LottieLoadingTextMode) {
        viewModel(showPreloader: showLottieLoading)
    }

    public func timelineItineraryViewModel(showLottieLoading: Bool) {
        timelineItineraryViewModel(showLottieLoading: showLottieLoading, textMode: .defaultRotating)
    }
}

// MARK: - Type Aliases for backward compatibility
public typealias MapDisplayItem = TRPMapDisplayItem

public class TRPTimelineItineraryViewModel {

    // MARK: - Properties
    public weak var delegate: TRPTimelineItineraryViewModelDelegate? {
        didSet {
            // Lazy install so cross-screen refresh triggers propagate into a local `refreshTimeline()` without per-callsite wiring.
            ensureRefreshStateObserverInstalled()
        }
    }
    private var hasObservedRefreshState: Bool = false

    internal var timeline: TRPTimeline?
    internal var itineraryModel: TRPItineraryWithActivities?

    /// Date-grouped timeline — SINGLE SOURCE OF TRUTH.
    internal var mergedTimeline: TRPDateGroupedTimeline?

    /// Items for the currently selected day, grouped by city for section display.
    internal var displayItems: [TRPTimelineCityGroup] = []

    /// `sectionIndex_segmentIndex -> starting order`; resets to 1 per city. Itinerary steps use startingOrder + stepIndex.
    internal var unifiedOrderMap: [String: Int] = [:]

    /// All trip dates start→end (continuous, for day filter display).
    internal var allTripDates: [Date] = []

    public var selectedDayIndex: Int = 0

    /// True when the selected day is strictly before today on the clock of the city planned for it.
    public var isSelectedDayPast: Bool {
        guard selectedDayIndex >= 0, selectedDayIndex < allTripDates.count else { return false }
        let day = allTripDates[selectedDayIndex]
        return day.isPastDay(in: plannedCity(on: day))
    }

    /// The city whose clock decides whether `day` is past or today: the first city mapped to `day`, else the first trip city.
    func plannedCity(on day: Date) -> TRPCity? {
        return TripDayCityResolver.plannedCity(on: day, destinationItems: destinationItems, cities: getCities())
    }

    /// Clock the past-start checks of time edits read; the real clock unless a test replaces it.
    internal var currentDate: () -> Date = { Date() }

    /// Trip day of a "yyyy-MM-dd HH:mm" server datetime: the matching trip day, else that day built from its year-month-day.
    func tripDay(ofDateTime dateTime: String?) -> Date? {
        let ymd = TRPDateHelper.extractDateOnly(from: dateTime)
        return CityDayClock.tripDay(matchingYMD: ymd, in: getDayDates()) ?? CityDayClock.tripDay(fromYMD: ymd)
    }

    /// City whose clock times an item on `day`: `preferred` when its timezone is known, else the city planned
    /// for `day`, else the first trip city. Only when all of them are missing does the caller fall back to the device zone.
    func timeReferenceCity(preferred: TRPCity?, on day: Date?) -> TRPCity? {
        if let preferred = preferred, preferred.resolvedTimezone() != nil {
            return preferred
        }
        let fallback = day.flatMap { plannedCity(on: $0) } ?? getCities().first
        return fallback ?? preferred
    }

    /// The trip city with `id`; nil when `id` is nil or unknown.
    func tripCity(withId id: Int?) -> TRPCity? {
        guard let id = id else { return nil }
        return getCities().first { $0.id == id }
    }

    /// Pending day index to navigate to after segment creation/refresh.
    internal var pendingNavigationDayIndex: Int?

    /// Excludes items already in the plan (booked, reserved or recommended) and hand-removed ones.
    internal var filteredFavoriteItems: [TRPSegmentFavoriteItem] = []

    internal var destinationItems: [TRPSegmentDestinationItem] = []

    /// Slots added from AddPlan screens that the loaded timeline does not hold yet.
    internal let addPlanAddedTimeSlots = AddPlanAddedTimeSlots()

    /// Prevents showing the empty state during loading.
    internal var hasLoadedData: Bool = false

    public var showNoCityStateOnLoad: Bool = false

    // MARK: - Availability Check (post-load sweep)
    /// One-shot gate; the sweep runs once after the first successful processing, not on refreshes/edits.
    internal var hasRunInitialAvailabilityCheck: Bool = false
    /// Monotonic cancellation token; in-flight per-day responses bail if it has moved on.
    internal var availabilityCheckGeneration: Int = 0
    /// Re-applied synchronously on every `processTimelineData()` so a "Not available" badge survives refreshes without re-hitting the network (`isAvailabilityExpired` is transient).
    internal var expiredAvailabilityKeys: Set<String> = []
    /// Slot prices read from the availability sweep, keyed like `expiredAvailabilityKeys`. Re-applied on every `processTimelineData()` so a refresh doesn't fall back to the timeline's stale price.
    internal var refreshedActivityPrices: [String: TRPSegmentActivityPrice] = [:]

    // MARK: - Public Methods

    public func getTripHash() -> String? {
        return timeline?.tripHash
    }

    /// Matches segment by startDate and activityId.
    public func getSegmentIndex(for segment: TRPTimelineSegment) -> Int? {
        guard let timeline = timeline,
              let tripProfile = timeline.tripProfile else { return nil }
        return tripProfile.segments.firstIndex { s in
            s.startDate == segment.startDate &&
            s.additionalData?.activityId == segment.additionalData?.activityId
        }
    }

    /// section index -> isExpanded.
    internal var sectionCollapseStates: [Int: Bool] = [:]

    /// Retained to prevent deallocation during async operations.
    internal var checkAllPlanUseCase: TRPTimelineCheckAllPlanUseCases?

    /// Holds user writes back while the post-load sync chain runs.
    internal let syncGate = TimelineSyncGate()

    /// Set when a sync step changed the server timeline; the chain then refetches once, silently, when it ends.
    internal var hasUnrefreshedSyncChanges: Bool = false

    /// Set when a server change was not refetched; the next gated write refetches silently before it runs.
    internal var timelineStaleness = TimelineStaleness()

    /// Numbers full timeline fetches so a response older than the latest started fetch is not applied.
    internal var timelineFetchSequencer = TimelineFetchSequencer()

    /// True while the sync chain broadcasts its own generation result, so this view model's observer skips the loud refresh.
    internal var isBroadcastingOwnGeneration: Bool = false

    /// Settles the current generation wait once; replaced (and settled with `false`) when a newer wait starts.
    internal var pendingGenerationSettle: ((Bool) -> Void)?
    internal var generationWaitToken: Int = 0

    /// Mapbox route requests for the timeline route separators and map.
    internal let routeRequester = TRPMapboxRouteRequester()

    /// Flat timeline (`TripianProvider.usesFlatTimeline`): the selected day's rows per city section.
    internal var flatSections: [TimelineFlatSection] = []

    /// Route legs per `TimelineFlatRouteChain.key`, and the chain keys with a request in flight.
    internal var flatRouteCache: [String: [TRPStepRouteInfo]] = [:]
    internal var flatRouteRequestsInFlight: Set<String> = []

    /// Plans already reported as generated without places, so each alerts once.
    internal var reportedEmptyPlanIds: Set<String> = []

    internal var usesFlatTimeline: Bool {
        return TRPCoreKit.shared.provider.usesFlatTimeline
    }

    internal lazy var timelineModeUseCases: TRPTimelineModeUseCases = TRPTimelineModeUseCases()

    internal lazy var timelineRepository: TimelineRepository = TRPTimelineRepository()

    /// Backing store of `TRPRemovedActivityExclusionStorage` for this timeline.
    internal var removedActivityExclusionDefaults: UserDefaults = .standard

    /// Backing store of `TRPActivityCatalogIdStorage`, read when excluded ids are sent.
    internal var catalogIdDefaults: UserDefaults = .standard

    /// Set via `init(tripHash:)`; consumed once by `loadInitialTimelineIfNeeded()`.
    internal var pendingInitialTripHash: String?

    /// Profile whose segments/favourites the create flow merges into the fetched timeline on first load.
    internal var pendingMergeProfile: TRPTimelineProfile?

    /// Timeline of `pendingInitialTripHash` the caller already fetched; consumed by `loadInitialTimelineIfNeeded()` instead of a GET.
    internal var pendingPrefetchedTimeline: TRPTimeline?

    // MARK: - Initialization

    /// Trip-hash-only init; timeline is fetched on first VC load with the Lottie loader shown by the VC.
    /// A `prefetchedTimeline` of the same trip is shown on first load without fetching it again.
    public init(tripHash: String, mergeProfile: TRPTimelineProfile? = nil, prefetchedTimeline: TRPTimeline? = nil) {
        print("🟣 [ViewModel Init] init(tripHash:) called")
        self.timeline = nil
        self.pendingInitialTripHash = tripHash
        self.pendingMergeProfile = mergeProfile
        self.pendingPrefetchedTimeline = prefetchedTimeline
    }

    public init(timeline: TRPTimeline?) {
        print("🟡 [ViewModel Init] init(timeline:) called")
        if var mutableTimeline = timeline {
            // Do NOT sync segments — tripProfile.segments is the single source of truth.
            populateCitiesInSegments(&mutableTimeline)
            self.timeline = mutableTimeline
        } else {
            self.timeline = timeline
        }

        processTimelineData()

        resolveFavouriteItemCities { [weak self] in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.filterFavoriteItems()
                self.delegate?.timelineItineraryViewModel(didUpdateTimeline: true)
            }
        }
    }

    /// Checks for missing booked activities and adds them via API.
    public init(timeline: TRPTimeline, itineraryModel: TRPItineraryWithActivities) {
        print("🔵 [ViewModel Init] init(timeline:itinerary:) called")
        var mutableTimeline = timeline

        self.destinationItems = itineraryModel.destinationItems

        mutableTimeline.favouriteItems = itineraryModel.favouriteItems

        // Do NOT sync segments — tripProfile.segments is the single source of truth.
        populateCitiesInSegments(&mutableTimeline)

        self.timeline = mutableTimeline
        self.itineraryModel = itineraryModel

        processTimelineData()

        startSyncChain(itineraryModel: itineraryModel)

        resolveFavouriteItemCities { [weak self] in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.filterFavoriteItems()
                self.delegate?.timelineItineraryViewModel(didUpdateTimeline: true)
            }
        }
    }

    /// Creates or fetches the timeline from the itinerary model. A `prefetchedTimeline` of `tripHash` is applied
    /// without fetching it again.
    public init(itineraryModel: TRPItineraryWithActivities, tripHash: String? = nil, prefetchedTimeline: TRPTimeline? = nil) {
        print("🟢 [ViewModel Init] init(itineraryModel:tripHash:) called with tripHash: \(tripHash ?? "nil")")
        self.destinationItems = itineraryModel.destinationItems

        // Deferred so the delegate can be set up first.
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }

            let initialLoadText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.gettingYourItineraryPlan)
            self.delegate?.timelineItineraryViewModel(showLottieLoading: true, textMode: .single(initialLoadText))

            // Resolve ALL cityIds first (both create and fetch paths).
            self.resolveMissingCityIds(in: itineraryModel) { [weak self] resolvedItinerary in
                guard let self = self else { return }

                self.destinationItems = resolvedItinerary.destinationItems

                let invalidItems = resolvedItinerary.destinationItems.filter { item in
                    guard let cityId = item.cityId else { return true }
                    return cityId <= 0
                }

                let validItems = resolvedItinerary.destinationItems.filter { item in
                    guard let cityId = item.cityId else { return false }
                    return cityId > 0
                }

                if validItems.isEmpty {
                    DispatchQueue.main.async {
                        self.delegate?.timelineItineraryViewModel(showLottieLoading: false)
                        self.delegate?.timelineItineraryViewModel(noCitiesAvailable: true)
                    }
                    return
                }

                if !invalidItems.isEmpty {
                    let unavailableCityNames = invalidItems.map { $0.title }

                    var filteredItinerary = resolvedItinerary
                    filteredItinerary.destinationItems = validItems

                    self.destinationItems = validItems

                    // Non-blocking, fire and forget.
                    DispatchQueue.main.async {
                        self.delegate?.timelineItineraryViewModel(someCitiesUnavailable: unavailableCityNames)
                    }

                    self.loadTimeline(tripHash: tripHash, prefetchedTimeline: prefetchedTimeline,
                                      itineraryModel: filteredItinerary)
                    return
                }

                self.loadTimeline(tripHash: tripHash, prefetchedTimeline: prefetchedTimeline,
                                  itineraryModel: resolvedItinerary)
            }
        }
    }

    // MARK: - Public Methods
    public func updateTimeline(_ timeline: TRPTimeline) {
        var mutableTimeline = timeline

        // Do NOT sync segments — tripProfile.segments is the single source of truth.
        populateCitiesInSegments(&mutableTimeline)

        self.timeline = mutableTimeline
        processTimelineData()

        resolveFavouriteItemCities { [weak self] in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.filterFavoriteItems()
                self.delegate?.timelineItineraryViewModel(didUpdateTimeline: true)
            }
        }
    }
    
    public func selectDay(at index: Int) {
        selectedDayIndex = index
        sectionCollapseStates.removeAll()

        updateDisplayItems()
    }

    /// Drives the "Time Overlap" banner shown above the timeline list.
    public func hasConflictOnSelectedDay() -> Bool {
        for cityGroup in displayItems {
            for item in cityGroup.items {
                if item.hasConflict { return true }
            }
        }
        return false
    }

    // MARK: - Collapse State Management

    public func getSectionCollapseState(for section: Int) -> Bool {
        return sectionCollapseStates[section] ?? true
    }

    public func setSectionCollapseState(for section: Int, isExpanded: Bool) {
        sectionCollapseStates[section] = isExpanded
    }

    public func getDays() -> [String] {
        guard let boundaries = getTimelineDateBoundaries() else { return [] }

        // Zero-hour dates for accurate day counting.
        let startDay = boundaries.startDate.getDateWithZeroHour()
        let endDay = boundaries.endDate.getDateWithZeroHour()
        var numberOfDays = startDay.numberOfDaysBetween(endDay)

        // Same-day activities yield 0; show at least 1.
        if numberOfDays == 0 {
            numberOfDays = 1
        }

        var days: [String] = []

        let locale = Locale(identifier: TRPClient.getLanguage())
        for dayIndex in 0..<numberOfDays {
            if let currentDate = boundaries.startDate.addDay(dayIndex) {
                days.append(CityDayClock.dayLabel(currentDate, locale: locale))
            }
        }

        return days
    }
    
    /// All days from the min to max segment date (inclusive).
    public func getDayDates() -> [Date] {
        guard let boundaries = getTimelineDateBoundaries() else { return [] }

        let numberOfDays = boundaries.startDate.numberOfDaysBetween(boundaries.endDate)

        var dates: [Date] = []
        for dayIndex in 0..<numberOfDays {
            if let currentDate = boundaries.startDate.addDay(dayIndex) {
                dates.append(currentDate)
            }
        }

        return dates
    }
    
    public func getTripDateRange() -> (start: Date, end: Date)? {
        guard let boundaries = getTimelineDateBoundaries() else { return nil }
        return (start: boundaries.startDate, end: boundaries.endDate)
    }

    public func getCities() -> [TRPCity] {
        var cities: [TRPCity] = []
        var cityIds = Set<Int>()
        var cityNames = Set<String>()

        if let timelineCity = timeline?.city, timelineCity.id > 0 {
            cities.append(timelineCity)
            cityIds.insert(timelineCity.id)
            cityNames.insert(timelineCity.name.lowercased())
        }

        if let plans = timeline?.plans {
            for plan in plans {
                if let city = plan.city, city.id > 0 {
                    let normalizedName = city.name.lowercased()
                    if cityNames.contains(normalizedName) {
                        continue
                    }
                    cities.append(city)
                    cityIds.insert(city.id)
                    cityNames.insert(normalizedName)
                }
            }
        }

        if let segments = timeline?.segments {
            for segment in segments {
                if let city = segment.city, city.id > 0 {
                    let normalizedName = city.name.lowercased()
                    if cityNames.contains(normalizedName) {
                        continue
                    }
                    cities.append(city)
                    cityIds.insert(city.id)
                    cityNames.insert(normalizedName)
                }
            }
        }

        for item in destinationItems {
            let coordinate = parseCoordinate(from: item.coordinate)

            if let cityId = item.cityId, cityId > 0 {
                if cityIds.contains(cityId) { continue }
                if let city = TRPCityCache.shared.getCity(byId: cityId) {
                    if !cityNames.contains(city.name.lowercased()) {
                        cities.append(city)
                        cityIds.insert(city.id)
                        cityNames.insert(city.name.lowercased())
                    }
                    continue
                }
            }

            if let city = TRPCityCache.shared.getCityByCoordinate(coordinate) {
                if cityIds.contains(city.id) { continue }
                if cityNames.contains(city.name.lowercased()) { continue }
                cities.append(city)
                cityIds.insert(city.id)
                cityNames.insert(city.name.lowercased())
            }
        }

        // Constrain to the host's CURRENT destinations: a removed city's plan can linger in `timeline.plans` and reappear as selectable. `destinationItems` is the up-to-date source of truth. Guarded so create-flow keeps the full list.
        guard !destinationItems.isEmpty else { return cities }

        var allowedCityIds = Set<Int>()
        var allowedCityNames = Set<String>()
        for item in destinationItems {
            if let cityId = item.cityId, cityId > 0 {
                allowedCityIds.insert(cityId)
                if let cachedCity = TRPCityCache.shared.getCity(byId: cityId) {
                    allowedCityNames.insert(cachedCity.name.lowercased())
                }
            }
            let coordinate = parseCoordinate(from: item.coordinate)
            if let city = TRPCityCache.shared.getCityByCoordinate(coordinate) {
                allowedCityIds.insert(city.id)
                allowedCityNames.insert(city.name.lowercased())
            }
        }

        return cities.filter {
            allowedCityIds.contains($0.id) || allowedCityNames.contains($0.name.lowercased())
        }
    }

    /// Parse a "lat,lon" string to TRPLocation.
    internal func parseCoordinate(from coordinateString: String) -> TRPLocation {
        let parts = coordinateString.components(separatedBy: ",")
        guard parts.count >= 2,
              let lat = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let lon = Double(parts[1].trimmingCharacters(in: .whitespaces)) else {
            return TRPLocation(lat: 0, lon: 0)
        }
        return TRPLocation(lat: lat, lon: lon)
    }

    /// One-time subscribe to `TRPTimelineRefreshState`: on `.completed` from any flow, apply pending day navigation and refresh local data.
    private func ensureRefreshStateObserverInstalled() {
        guard !hasObservedRefreshState else { return }
        hasObservedRefreshState = true
        TRPTimelineRefreshState.shared.status.addObserver(self, getDefaultValues: false) { [weak self] status in
            guard let self = self, case .completed = status, !self.isBroadcastingOwnGeneration else { return }
            DispatchQueue.main.async {
                if let dayIndex = self.pendingNavigationDayIndex {
                    self.selectedDayIndex = dayIndex
                    self.pendingNavigationDayIndex = nil
                }
                self.refreshTimeline()
            }
        }
    }
}
