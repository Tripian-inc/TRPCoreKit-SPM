//
//  AddPlanPOIListingViewModel.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 30.12.2024.
//  Copyright © 2024 Tripian Inc. All rights reserved.
//

import Foundation
import TRPFoundationKit

public protocol AddPlanPOIListingViewModelDelegate: ViewModelDelegate {
    func poisDidLoad()
    func segmentCreatedSuccessfully()
    /// Fired after a place was added to `day`, the day picked in the time sheet; defaults to `segmentCreatedSuccessfully()`.
    func segmentCreatedSuccessfully(on day: Date?)
    /// Fired when `loadingStyle` changes so the VC can swap loading UIs without a full reload.
    func poiLoadingStateDidChange()
}

public extension AddPlanPOIListingViewModelDelegate {
    func poiLoadingStateDidChange() {}
    func segmentCreatedSuccessfully(on day: Date?) {
        segmentCreatedSuccessfully()
    }
}

public class AddPlanPOIListingViewModel {

    // MARK: - Properties
    public let planData: AddPlanData
    public let categoryType: POIListingCategoryType
    public weak var delegate: AddPlanPOIListingViewModelDelegate?

    public var searchText: String = ""
    public var selectedSortOption: SortOption = .popularity
    public var filterData: POIFilterData = POIFilterData()

    private var allPois: [TRPPoi] = []
    private var filteredPois: [TRPPoi] = []
    private var categoryIds: [Int] = []
    private var allCategoryIds: [Int] = []

    private var poiUseCases: TRPPoiUseCases
    var timelineRepository: TimelineRepository
    private var isLoadingMore: Bool = false
    private var currentPage: Int = 1
    private var totalPages: Int = 1
    private var totalPoiCount: Int = 0
    private var hasMorePages: Bool = false

    /// Drives the listing's loading UI: `.lottie` for first open / heavy refetches, `.skeleton` for inline refetches, `.none` when idle.
    private(set) public var loadingStyle: AddPlanLoadingStyle = .none

    /// Held during the post-add regeneration poll; cleared when `allSegmentGenerated` fires so it doesn't leak across adds.
    private var checkAllPlanUseCase: TRPTimelineCheckAllPlanUseCases?

    /// "yyyy-MM-dd" → POI ids that day already holds. Seeded from the timeline this screen was
    /// opened with and kept up to date locally as places are added.
    public var poiIdsByDay: [String: [String]] = [:]

    /// "yyyy-MM-dd" → the day's timed items a new place is checked against. Seeded from the timeline
    /// this screen was opened with and kept up to date locally as places are added.
    public var timeSlotsByDay: [String: [PlannedTimeSlot]] = [:]

    /// Receives every slot added here so add screens opened later from the same timeline see it.
    public var addedTimeSlots: AddPlanAddedTimeSlots?

    /// City whose clock decides whether a trip day is already past in the time sheet's day row; nil falls back to the selected city.
    var plannedCityForDay: ((Date) -> TRPCity?)?

    /// Waits for the trip's segments to finish generating after an add, then calls back; replaceable in tests.
    lazy var awaitSegmentGeneration: (_ tripHash: String, _ onGenerated: @escaping () -> Void) -> Void = { [weak self] tripHash, onGenerated in
        self?.waitForTimelineRefreshAfterCreation(tripHash: tripHash, onGenerated: onGenerated)
    }

    // MARK: - Initialization
    public init(planData: AddPlanData, categoryType: POIListingCategoryType) {
        self.planData = planData
        self.categoryType = categoryType
        self.poiUseCases = TRPPoiUseCases.shared
        self.timelineRepository = TRPTimelineRepository()

        if let cityId = planData.selectedCity?.id {
            self.poiUseCases.cityId = cityId
        }
    }

    // MARK: - Public Methods

    /// True when the chosen day already holds `poi`, so it must not be added again.
    public func isPlannedOnSelectedDay(_ poi: TRPPoi) -> Bool {
        guard let day = planData.selectedDay else { return false }
        return isPlanned(poi, on: day)
    }

    /// True when `day` already holds `poi`.
    public func isPlanned(_ poi: TRPPoi, on day: Date) -> Bool {
        return poiIdsByDay[CityDayClock.dayKey(day)]?.contains(poi.id) ?? false
    }

    /// The city whose clock greys out past days in the time sheet's day row.
    func cityForDayPicker(on day: Date) -> TRPCity? {
        return plannedCityForDay?(day) ?? planData.selectedCity
    }

    /// True when `poi` is already planned on any trip day; drives the listing's "Added" tag.
    public func isPlannedOnAnyDay(_ poi: TRPPoi) -> Bool {
        return AddPlanListingAddedMatcher.isPoiPlanned(poiId: poi.id, in: poiIdsByDay)
    }

    private func markPoiAdded(_ poi: TRPPoi, on targetDay: Date) {
        let day = CityDayClock.dayKey(targetDay)
        guard !(poiIdsByDay[day]?.contains(poi.id) ?? false) else { return }
        poiIdsByDay[day, default: []].append(poi.id)
    }

    private func markTimeSlotAdded(_ slot: PlannedTimeSlot?, on targetDay: Date) {
        guard let slot = slot else { return }
        let day = CityDayClock.dayKey(targetDay)
        timeSlotsByDay[day, default: []].append(slot)
        addedTimeSlots?.record(slot, dayKey: day)
    }

    /// The range `createManualPoiSegment` would write for `poi` on `targetDay`, or nil when it is not a usable timed range.
    private func scheduledTimeSlot(poi: TRPPoi, startTime: Date, endTime: Date, on targetDay: Date) -> PlannedTimeSlot? {
        let range = combinedDates(on: targetDay, startTime: startTime, endTime: endTime)
        guard AddPlanScheduleChecker.isCheckable(start: range.start, end: range.end) else { return nil }

        return PlannedTimeSlot(id: poi.id,
                               title: poi.name,
                               start: range.start,
                               end: range.end,
                               coordinate: poi.coordinate.flatMap { $0.isMissingOrZero ? nil : $0 })
    }

    /// The live schedule warning for adding `poi` on `day` (the selected day when nil), or nil when that day has no timed plans.
    func makeScheduleWarningSource(for poi: TRPPoi, on day: Date? = nil) -> TRPTimeRangeScheduleWarningSource? {
        guard let selectedDay = day ?? planData.selectedDay,
              let daySlots = timeSlotsByDay[CityDayClock.dayKey(selectedDay)], !daySlots.isEmpty else {
            return nil
        }

        return AddPlanPOIScheduleWarningSource(
            evaluator: AddPlanScheduleWarningEvaluator(coordinate: poi.coordinate),
            daySlots: daySlots,
            rangeOnPlanDay: { [weak self] startTime, endTime in
                self?.combinedDates(on: selectedDay, startTime: startTime, endTime: endTime) ?? (startTime, endTime)
            }
        )
    }

    public func getTitle() -> String {
        switch categoryType {
        case .placesOfInterest:
            return AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.categoryPlacesOfInterest)
                .replacingOccurrences(of: "\n", with: " ")
        case .eatAndDrink:
            return AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.categoryEatAndDrink)
                .replacingOccurrences(of: "\n", with: " ")
        }
    }

    // MARK: - Plan Data Accessors
    public func getSelectedDay() -> Date? {
        return planData.selectedDay
    }

    public func getSelectedCity() -> TRPCity? {
        return planData.selectedCity
    }

    public func getPois() -> [TRPPoi] {
        return filteredPois
    }

    public func getPoiAt(index: Int) -> TRPPoi? {
        guard index >= 0 && index < filteredPois.count else { return nil }
        return filteredPois[index]
    }

    public func getPoiCount() -> Int {
        return filteredPois.count
    }

    public func hasMorePoisAvailable() -> Bool {
        return hasMorePages
    }

    public func getTotalPoiCount() -> Int {
        return totalPoiCount
    }

    public func getPoiCountDisplayString() -> String {
        let count = totalPoiCount > 0 ? totalPoiCount : filteredPois.count
        let placeText = count == 1
            ? AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.place)
            : AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.places)

        return "\(count) \(placeText)"
    }

    /// The search bar debounces typing; an empty query reloads the full list.
    public func updateSearchText(_ text: String) {
        searchText = text
        performSearch()
    }

    public func updateSortOption(_ option: SortOption) {
        selectedSortOption = option

        // Sort is server-side: reset pagination and refetch from page 1 (re-sorting the loaded subset would break pagination).
        currentPage = 1
        totalPages = 1
        totalPoiCount = 0
        hasMorePages = false
        allPois = []
        filteredPois = []

        loadingStyle = .skeleton
        delegate?.poiLoadingStateDidChange()
        delegate?.poisDidLoad()
        fetchPois()
    }

    public func updateFilterData(_ newFilterData: POIFilterData) {
        filterData = newFilterData

        if filterData.selectedCategoryIds.isEmpty {
            categoryIds = allCategoryIds
        } else {
            categoryIds = Array(filterData.selectedCategoryIds)
        }

        currentPage = 1
        totalPages = 1
        totalPoiCount = 0
        hasMorePages = false
        allPois = []
        filteredPois = []

        loadingStyle = .skeleton
        delegate?.poiLoadingStateDidChange()
        delegate?.poisDidLoad()
        fetchPois()
    }

    // MARK: - Data Fetching
    public func performInitialFetch() {
        fetchCategoriesAndPois()
    }

    private func fetchCategoriesAndPois() {
        currentPage = 1
        totalPages = 1
        totalPoiCount = 0
        hasMorePages = false

        loadingStyle = .lottie
        delegate?.poiLoadingStateDidChange()

        poiUseCases.fetchCategoryIdsIfNeeded(type: categoryType) { [weak self] ids in
            guard let self = self else { return }
            self.allCategoryIds = ids
            self.categoryIds = ids
            self.fetchPois()
        }
    }

    private func fetchPois(page: Int = 1) {
        guard let cityId = planData.selectedCity?.id else {
            // No city to fetch for — clear the loading style so the UI isn't stranded in skeleton/lottie.
            loadingStyle = .none
            delegate?.poiLoadingStateDidChange()
            delegate?.viewModel(error: GeneralError.customMessage("City not selected"))
            return
        }

        poiUseCases.executeSearchPoi(
            text: searchText,
            categories: categoryIds,
            cityId: cityId,
            page: page,
            sort: selectedSortOption.poiSortQuery
        ) { [weak self] result, pagination in
            self?.handleSearchResult(result: result, pagination: pagination, isLoadMore: page > 1, requestedPage: page)
        }
    }

    private func performSearch() {
        guard let cityId = planData.selectedCity?.id else {
            delegate?.viewModel(error: GeneralError.customMessage("City not selected"))
            return
        }

        currentPage = 1
        totalPages = 1
        totalPoiCount = 0
        hasMorePages = false
        filteredPois = []

        loadingStyle = .skeleton
        delegate?.poiLoadingStateDidChange()
        delegate?.poisDidLoad()

        poiUseCases.executeSearchPoi(
            text: searchText,
            categories: categoryIds,
            cityId: cityId,
            page: 1,
            sort: selectedSortOption.poiSortQuery
        ) { [weak self] result, pagination in
            self?.handleSearchResult(result: result, pagination: pagination, isLoadMore: false, requestedPage: 1)
        }
    }

    private func handleSearchResult(result: Result<[TRPPoi], Error>, pagination: TRPPagination?, isLoadMore: Bool = false, requestedPage: Int = 1) {
        loadingStyle = .none
        delegate?.poiLoadingStateDidChange()
        isLoadingMore = false

        switch result {
        case .success(let pois):
            if isLoadMore {
                allPois.append(contentsOf: pois)
            } else {
                allPois = pois
            }

            // loadMore already increments currentPage.
            if !isLoadMore {
                currentPage = requestedPage
            }

            if let pagination = pagination {
                switch pagination {
                case .completed:
                    totalPages = currentPage
                    hasMorePages = false
                    if !isLoadMore {
                        totalPoiCount = pois.count
                    }
                case .continues(let paginationInfo):
                    totalPages = paginationInfo.totalPages
                    totalPoiCount = paginationInfo.total
                    hasMorePages = paginationInfo.hasMore
                }
            } else {
                hasMorePages = false
                totalPoiCount = pois.count
            }

            filterPois()
            delegate?.poisDidLoad()
        case .failure(let error):
            // Reload so the table flips out of skeleton mode and renders the previous state behind the alert.
            delegate?.poisDidLoad()
            delegate?.viewModel(error: error)
        }
    }

    // MARK: - Pagination
    public func hasMorePois() -> Bool {
        return hasMorePages
    }

    public func loadMorePois() {
        guard !isLoadingMore, hasMorePois() else { return }

        isLoadingMore = true
        currentPage += 1

        fetchPois(page: currentPage)
    }

    private func filterPois() {
//        if searchText.isEmpty {
            filteredPois = allPois
//        } else {
//            filteredPois = allPois.filter { poi in
//                poi.name.localizedCaseInsensitiveContains(searchText)
//            }
//        }
    }

    // MARK: - Segment Creation
    /// Adds `poi` on `day`, the day picked in the time sheet, or on the selected day when nil.
    public func createManualPoiSegment(poi: TRPPoi, startTime: Date, endTime: Date, on day: Date? = nil) {
        guard let tripHash = planData.tripHash,
              let selectedDay = day ?? planData.selectedDay,
              let selectedCity = planData.selectedCity else {
            delegate?.viewModel(error: GeneralError.customMessage(
                AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.errorMissingData)
            ))
            return
        }
        guard !CityDayClock.isStartMinuteInPast(CityDayClock.minute(of: startTime),
                                                on: selectedDay,
                                                cityTimeZone: TimePickerBounds.cityTimeZone(of: selectedCity)) else {
            delegate?.viewModel(error: AddPlanStartInPastError())
            return
        }

        let segment = TRPCreateEditTimelineSegmentProfile(tripHash: tripHash)
        segment.segmentType = .manualPoi
        segment.available = false
        segment.title = poi.name
        segment.poiId = poi.id
        segment.city = selectedCity

        // Prefer the POI coordinate; fall back to the city's via `resolvedCoordinate()` (which consults TRPCityCache, since the in-memory city coord can be a (0,0) placeholder).
        if let poiCoordinate = poi.coordinate, !poiCoordinate.isMissingOrZero {
            segment.coordinate = poiCoordinate
        } else if let cityCoordinate = selectedCity.resolvedCoordinate() {
            segment.coordinate = cityCoordinate
        } else {
            segment.coordinate = poi.coordinate
        }

        segment.includePoiIds = [poi.id]

        let (combinedStartDate, combinedEndDate) = combinedDates(on: selectedDay, startTime: startTime, endTime: endTime)
        let addedSlot = scheduledTimeSlot(poi: poi, startTime: startTime, endTime: endTime, on: selectedDay)

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm"
        segment.startDate = dateFormatter.string(from: combinedStartDate)
        segment.endDate = dateFormatter.string(from: combinedEndDate)

        let sendCreate: TimelineSyncGate.Action = { [weak self] finished in
            guard let self = self else { return finished() }
            self.timelineRepository.createEditTimelineSegment(profile: segment) { [weak self] result in
                guard let self = self else { return finished() }

                DispatchQueue.main.async {
                    defer { finished() }
                    switch result {
                    case .success:
                        self.planData.writeGate?.markTimelineStale()
                        self.markPoiAdded(poi, on: selectedDay)
                        self.markTimeSlotAdded(addedSlot, on: selectedDay)
                        self.awaitSegmentGeneration(tripHash) { [weak delegate = self.delegate] in
                            delegate?.segmentCreatedSuccessfully(on: selectedDay)
                        }
                    case .failure(let error):
                        self.delegate?.viewModel(error: error)
                    }
                }
            }
        }
        runTimelineWrite(sendCreate)
    }

    /// Runs `write` now, or behind the timeline's sync chain when the timeline holds writes; a dropped write only hides
    /// the bottom-sheet loader the screen showed for it, and a failed stale-timeline refetch reports its error unsent.
    private func runTimelineWrite(_ write: @escaping TimelineSyncGate.Action) {
        guard let gate = planData.writeGate, gate.isTimelineWriteDeferred else {
            write {}
            return
        }
        gate.enqueueTimelineWrite(write, onDrop: { [weak self] in
            self?.delegate?.viewModel(hideLottie: .bottomSheet)
        }, onRefreshFailure: { [weak self] error in
            self?.delegate?.viewModel(error: error)
        })
    }

    /// `selectedDay`'s trip day (read in UTC) combined with the hour and minute of the picked start and end times.
    private func combinedDates(on selectedDay: Date, startTime: Date, endTime: Date) -> (start: Date, end: Date) {
        let calendar = Calendar.current

        let dayComponents = CityDayClock.dayCalendar.dateComponents([.year, .month, .day], from: selectedDay)
        let startTimeComponents = calendar.dateComponents([.hour, .minute], from: startTime)
        let endTimeComponents = calendar.dateComponents([.hour, .minute], from: endTime)

        var startDateComponents = DateComponents()
        startDateComponents.year = dayComponents.year
        startDateComponents.month = dayComponents.month
        startDateComponents.day = dayComponents.day
        startDateComponents.hour = startTimeComponents.hour
        startDateComponents.minute = startTimeComponents.minute

        var endDateComponents = DateComponents()
        endDateComponents.year = dayComponents.year
        endDateComponents.month = dayComponents.month
        endDateComponents.day = dayComponents.day
        endDateComponents.hour = endTimeComponents.hour
        endDateComponents.minute = endTimeComponents.minute

        let start = calendar.date(from: startDateComponents) ?? selectedDay
        let end = calendar.date(from: endDateComponents) ?? selectedDay
        return (start, end)
    }

    /// Polls for segment-generation completion so the host's `TRPTimelineRefreshState` observer drives a silent refresh.
    private func waitForTimelineRefreshAfterCreation(tripHash: String, onGenerated: @escaping () -> Void) {
        TRPTimelineRefreshState.shared.setRefreshing()

        let timelineRepo = TRPTimelineRepository()
        let modelRepo = TRPTimelineModelRepository()
        checkAllPlanUseCase = TRPTimelineCheckAllPlanUseCases(
            timelineRepository: timelineRepo,
            timelineModelRepository: modelRepo
        )

        checkAllPlanUseCase?.allSegmentGenerated.addObserver(self) { [weak self] isGenerated in
            guard let self = self, isGenerated else { return }
            DispatchQueue.main.async {
                TRPTimelineRefreshState.shared.setCompleted()
                self.checkAllPlanUseCase = nil
                onGenerated()
            }
        }

        checkAllPlanUseCase?.executeFetchTimelineCheckAllPlanGenerate(tripHash: tripHash) { [weak self] result in
            guard let self = self else { return }
            if case .failure(let error) = result {
                DispatchQueue.main.async {
                    TRPTimelineRefreshState.shared.setFailed(error)
                    self.checkAllPlanUseCase = nil
                    self.delegate?.viewModel(error: error)
                }
            }
        }
    }
}
