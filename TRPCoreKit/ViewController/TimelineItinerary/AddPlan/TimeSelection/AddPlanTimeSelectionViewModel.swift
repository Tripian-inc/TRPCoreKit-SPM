//
//  AddPlanTimeSelectionViewModel.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 29.12.2024.
//  Copyright © 2024 Tripian Inc. All rights reserved.
//

import Foundation
import TRPFoundationKit
import TRPRestKit

public typealias TimeSlot = TRPTourScheduleSlot

/// UI-level slot model wrapping the schedule slot to carry an `isDisabled` placeholder for a previously-saved time no longer in the response.
public struct DisplayTimeSlot: Equatable {
    public let time: String
    public let price: Double?
    public let isDisabled: Bool

    public init(time: String, price: Double?, isDisabled: Bool) {
        self.time = time
        self.price = price
        self.isDisabled = isDisabled
    }
}

public protocol AddPlanTimeSelectionViewModelDelegate: ViewModelDelegate {
    func timeSlotsDidLoad()
    func segmentCreationDidSucceed()
    func segmentUpdateDidSucceed()
    func stepUpdateDidSucceed()
    /// Called with the live schedule warning for the current selection, or nil to hide it. Add flow only.
    func scheduleWarningDidChange(_ text: String?)
}

public extension AddPlanTimeSelectionViewModelDelegate {
    func scheduleWarningDidChange(_ text: String?) {}
}

/// Saves a step's new "HH:mm" times, widening the owning segment first when they fall outside it; reports on the main queue.
protocol AddPlanStepTimeSubmitting: AnyObject {
    func submitStepTimeEdit(step: TRPTimelineStep, startTime: String, endTime: String?, completion: @escaping (Result<TRPTimelineStep, Error>) -> Void)
}

public class AddPlanTimeSelectionViewModel {

    // MARK: - Properties
    public var delegate: AddPlanTimeSelectionViewModelDelegate?

    internal let tour: TRPTourProduct
    internal let planData: AddPlanData
    private let tourRepository: TourRepository

    private var allTimeSlots: [Date: [TimeSlot]] = [:]
    /// Days where the activity is flexible (valid any time). A mixed day with any timed slot is NOT flexible — timed grid wins.
    private var flexibleDays: Set<Date> = []
    private var selectedDate: Date?
    private var selectedTimeSlot: TimeSlot?
    private var hasPreloadedSlots: Bool = false
    private var dayNotice: AddPlanDayNotice?

    private let collapsedSlotThreshold: Int = 8
    private let collapsedSlotCount: Int = 7

    private(set) public var isTimeSlotsExpanded: Bool = false

    /// Held strongly so it isn't deallocated mid-poll; cleared once the cycle finishes.
    private var checkAllPlanUseCase: TRPTimelineCheckAllPlanUseCases?

    /// Called with the range and day just written, once the create call succeeds and before the timeline refresh is announced.
    var onTimeSlotScheduled: ((PlannedTimeSlot, Date) -> Void)?

    private var segment: TRPTimelineSegment?
    private var step: TRPTimelineStep?

    /// Saves the step edit made in step edit mode; without it `updateActivityStep()` sends nothing and shows the generic error.
    weak var stepTimeSubmitter: AddPlanStepTimeSubmitting?

    public var isEditMode: Bool { segment != nil || step != nil }
    public var isStepEditMode: Bool { step != nil }

    /// "HH:mm" of the activity being edited; when absent from the schedule response the grid injects a disabled placeholder.
    private var editingTimeString: String?

    /// "yyyy-MM-dd" the edited activity is saved on; the placeholder for a missing editing time shows only on that day.
    private var editingDayYMD: String?

    /// Clock the past-slot, past-day and auto-shift decisions read.
    internal var currentDate: () -> Date = { Date() }

    /// "yyyy-MM-dd" → activity ids that day already holds. Add flow only — edit modes pass none so the
    /// activity's own day stays selectable and its update doesn't exclude itself.
    private let plannedActivityIdsByDay: [String: [String]]

    /// "yyyy-MM-dd" → the day's timed items the new activity is checked against. Add flow only.
    private let plannedTimeSlotsByDay: [String: [PlannedTimeSlot]]

    private lazy var scheduleWarningEvaluator: AddPlanScheduleWarningEvaluator = {
        let evaluator = AddPlanScheduleWarningEvaluator(coordinate: tour.coordinate)
        evaluator.onWarningTextChange = { [weak self] text in
            self?.delegate?.scheduleWarningDidChange(text)
        }
        return evaluator
    }()

    /// Backing store of `TRPRemovedActivityExclusionStorage`; a re-added activity is dropped from it.
    internal var removedActivityExclusionDefaults: UserDefaults = .standard

    /// Backing store of `TRPActivityCatalogIdStorage`, read when excluded ids are sent.
    internal var catalogIdDefaults: UserDefaults = .standard

    // MARK: - Initialization
    public init(tour: TRPTourProduct,
                planData: AddPlanData,
                plannedActivityIdsByDay: [String: [String]] = [:],
                plannedTimeSlotsByDay: [String: [PlannedTimeSlot]] = [:],
                tourRepository: TourRepository = TRPTourRepository()) {
        self.tour = tour
        self.planData = planData
        self.plannedActivityIdsByDay = plannedActivityIdsByDay
        self.plannedTimeSlotsByDay = plannedTimeSlotsByDay
        self.tourRepository = tourRepository
        self.selectedDate = planData.selectedDay

        // Empty preloaded slots mean the search field was present but empty — fall back to per-day schedule instead of locking into an empty state.
        if let preloaded = tour.slots, !preloaded.isEmpty {
            prefillCacheFromPreloadedSlots(preloaded)
            hasPreloadedSlots = true
        }
    }

    /// Edit mode initializer - creates TRPTourProduct from segment's additionalData
    public init(segment: TRPTimelineSegment, planData: AddPlanData, tourRepository: TourRepository = TRPTourRepository()) {
        self.segment = segment
        self.planData = planData
        self.plannedActivityIdsByDay = [:]
        self.plannedTimeSlotsByDay = [:]
        self.tourRepository = tourRepository
        let savedYMD = TRPDateHelper.extractDateOnly(from: segment.startDate)
        self.editingDayYMD = savedYMD
        self.selectedDate = CityDayClock.tripDay(matchingYMD: savedYMD, in: planData.availableDays)
            ?? planData.selectedDay
        self.editingTimeString = TRPDateHelper.extractHourMinute(from: segment.startDate)

        guard let additionalData = segment.additionalData else {
            fatalError("Reserved activity segment must have additionalData")
        }

        let activityId = additionalData.activityId ?? ""
        let cityId = segment.city?.id ?? 0
        let formattedProductId = TRPActivityIdFormat.normalized(activityId, cityId: cityId)

        let tourImage: TRPImage? = additionalData.imageUrl != nil
            ? TRPImage(url: additionalData.imageUrl!, imageOwner: nil, width: nil, height: nil)
            : nil

        self.tour = TRPTourProduct(
            id: formattedProductId,
            productId: formattedProductId,
            cityId: cityId,
            name: additionalData.title ?? "",
            image: tourImage,
            gallery: nil,
            duration: additionalData.duration != nil ? Int(additionalData.duration!) : nil,
            price: additionalData.price?.value,
            rating: nil,
            ratingCount: nil,
            description: additionalData.description,
            webUrl: nil,
            phone: nil,
            hours: nil,
            address: nil,
            icon: "",
            coordinate: additionalData.coordinate,
            categories: [],
            tags: [],
            distance: nil,
            status: true,
            offers: [],
            additionalData: nil
        )
    }

    /// Step edit mode initializer - for changing time of activity steps in recommendations
    public init(step: TRPTimelineStep, planData: AddPlanData, tourRepository: TourRepository = TRPTourRepository()) {
        self.step = step
        self.planData = planData
        self.plannedActivityIdsByDay = [:]
        self.plannedTimeSlotsByDay = [:]
        self.tourRepository = tourRepository
        let savedYMD = TRPDateHelper.extractDateOnly(from: step.startDateTimes)
        self.editingDayYMD = savedYMD
        self.selectedDate = CityDayClock.tripDay(matchingYMD: savedYMD, in: planData.availableDays)
            ?? planData.selectedDay
        self.editingTimeString = TRPDateHelper.extractHourMinute(from: step.startDateTimes)

        guard let poi = step.poi else {
            fatalError("Activity step must have POI")
        }

        let productId: String
        if let additionalProductId = poi.additionalData?.productId {
            productId = additionalProductId
        } else if let bookingProduct = poi.bookings?.first?.firstProduct() {
            productId = bookingProduct.id
        } else {
            productId = poi.id
        }

        let cityId = poi.cityId
        let formattedProductId = TRPActivityIdFormat.normalized(productId, cityId: cityId)

        self.tour = TRPTourProduct(
            id: formattedProductId,
            productId: formattedProductId,
            cityId: cityId,
            name: poi.name,
            image: poi.image,
            gallery: poi.gallery,
            duration: poi.duration,
            // `poi.price` is a dollar-sign tier (1-4), not money — real price lives in `additionalData.price`.
            price: poi.additionalData?.price,
            rating: poi.rating,
            ratingCount: poi.ratingCount,
            description: poi.description,
            webUrl: poi.webUrl,
            phone: poi.phone,
            hours: poi.hours,
            address: poi.address,
            icon: poi.icon ?? "",
            coordinate: poi.coordinate,
            categories: poi.categories,
            tags: poi.tags,
            distance: poi.distance,
            status: poi.status,
            offers: poi.offers,
            additionalData: nil
        )
    }

    // MARK: - Public Methods

    public func getAvailableDays() -> [Date] {
        return planData.availableDays
    }

    public func getSelectedDayIndex() -> Int {
        guard let selectedDate = selectedDate else { return 0 }
        let days = getAvailableDays()
        return days.firstIndex(where: { CityDayClock.dayCalendar.isDate($0, inSameDayAs: selectedDate) }) ?? 0
    }

    public func getSelectedDate() -> Date? {
        return selectedDate
    }

    /// Schedule cache is populated up-front for the whole trip range, so day switches are instant (no per-day fetch).
    public func selectDay(at index: Int) {
        let days = getAvailableDays()
        guard index < days.count else { return }
        let newDate = days[index]

        let hadNotice = dayNotice != nil
        dayNotice = nil

        if selectedDate != newDate {
            selectedDate = newDate
            selectedTimeSlot = nil
            isTimeSlotsExpanded = false
            updateScheduleWarning()
            delegate?.timeSlotsDidLoad()
        } else if hadNotice {
            delegate?.timeSlotsDidLoad()
        }
    }

    /// Handles a tap on a day the filter refused to select; an already-planned day raises its notice.
    public func didTapUnselectableDay(at index: Int) {
        let days = getAvailableDays()
        guard index >= 0, index < days.count else { return }
        guard let notice = AddPlanDayNotice.afterTap(on: dayAvailability(days[index])) else { return }
        dayNotice = notice
        delegate?.timeSlotsDidLoad()
    }

    /// Copy for the per-day notice banner; nil when there is no notice or the all-days banner takes over.
    public func dayNoticeText() -> String? {
        guard let notice = dayNotice, !allDaysUnavailable() else { return nil }
        return AddPlanLocalizationKeys.localized(notice.localizationKey)
    }

    /// Service slots for the selected day, deduplicated by time. Slots already past on the city's clock are kept here
    /// and only rendered disabled by the display list.
    public func getTimeSlots() -> [TimeSlot] {
        guard let selectedDate = selectedDate else { return [] }
        let slots = timedSlots(for: selectedDate)
        return deduplicateSlotsByTime(slots)
    }

    /// Merged display list: schedule slots, disabled when already past on the city's clock, plus, in edit mode on the
    /// activity's own day, a disabled placeholder for a missing editing time.
    private func getAllDisplayTimeSlots() -> [DisplayTimeSlot] {
        let baseSlots = getTimeSlots()
        let base = baseSlots.map {
            DisplayTimeSlot(time: $0.time ?? "", price: $0.price, isDisabled: isSlotInPast($0.time))
        }

        guard let editingTime = missingEditingTime(in: base) else {
            return base
        }

        var merged = base
        merged.append(DisplayTimeSlot(time: editingTime, price: nil, isDisabled: true))
        // "HH:mm" sorts lexicographically == chronologically.
        merged.sort { $0.time < $1.time }
        return merged
    }

    /// Slots shown right now, honouring collapsed/expanded state.
    public func getDisplayedTimeSlots() -> [DisplayTimeSlot] {
        let all = getAllDisplayTimeSlots()
        guard !isTimeSlotsExpanded, all.count > collapsedSlotThreshold else { return all }
        return Array(all.prefix(collapsedSlotCount))
    }

    /// Drives whether the "Show more" link is visible.
    public func hasMoreTimeSlotsToShow() -> Bool {
        return !isTimeSlotsExpanded && getAllDisplayTimeSlots().count > collapsedSlotThreshold
    }

    /// True when the saved editing time is missing from the schedule (sold out / past) — drives the sold-out warning banner.
    public var shouldShowSoldOutWarning: Bool {
        let base = getTimeSlots().map { DisplayTimeSlot(time: $0.time ?? "", price: $0.price, isDisabled: false) }
        return missingEditingTime(in: base) != nil
    }

    /// The edit-mode saved time when it is absent from `base` on the activity's own day; nil otherwise.
    private func missingEditingTime(in base: [DisplayTimeSlot]) -> String? {
        guard isEditMode,
              let editingTime = editingTimeString,
              let currentDay = selectedDate,
              CityDayClock.isTripDay(currentDay, ymd: editingDayYMD),
              !base.contains(where: { $0.time == editingTime })
        else {
            return nil
        }
        return editingTime
    }

    /// The city whose clock drives past-time decisions, the first one carrying a timezone of: the edited segment's
    /// city, the plan's selected city, the tour's cached city. Without any timezone the plan's selected city (or the
    /// segment's) is returned and the device zone applies.
    func timeReferenceCity() -> TRPCity? {
        let tourCity = tour.cityId > 0 ? TRPCityCache.shared.getCity(byId: tour.cityId) : nil
        let candidates = [segment?.city, planData.selectedCity, tourCity].compactMap { $0 }
        if let city = candidates.first(where: { $0.resolvedTimezone() != nil }) {
            return city
        }
        return planData.selectedCity ?? segment?.city
    }

    private var cityTimeZone: TimeZone {
        return TimePickerBounds.cityTimeZone(of: timeReferenceCity())
    }

    /// True when the "HH:mm" `time` on the selected day is already behind the city's clock.
    private func isSlotInPast(_ time: String?) -> Bool {
        guard let selectedDate = selectedDate else { return false }
        return CityDayClock.isTimeSlotInPast(time, on: selectedDate, cityTimeZone: cityTimeZone, now: currentDate())
    }

    /// True when the current pick on `date` can no longer start: its slot is behind the city's clock, or, without a
    /// slot (flexible day), the whole day is past. `now` defaults to `currentDate()`.
    func isSelectionInPast(on date: Date, now: Date? = nil) -> Bool {
        let now = now ?? currentDate()
        if let time = selectedTimeSlot?.time {
            return CityDayClock.isTimeSlotInPast(time, on: date, cityTimeZone: cityTimeZone, now: now)
        }
        return CityDayClock.isPastDay(date, cityTimeZone: cityTimeZone, now: now)
    }

    public func expandTimeSlots() {
        guard !isTimeSlotsExpanded else { return }
        isTimeSlotsExpanded = true
    }

    /// Cached service slots for `date`; nothing is dropped here, past slots are only disabled in the display list.
    private func timedSlots(for date: Date) -> [TimeSlot] {
        return allTimeSlots[date] ?? []
    }

    /// Dedup by time, keeping lowest price. Flexible (nil-time) slots are skipped — they live in `flexibleDays`.
    private func deduplicateSlotsByTime(_ slots: [TimeSlot]) -> [TimeSlot] {
        var slotsByTime: [String: TimeSlot] = [:]

        for slot in slots {
            guard let timeKey = slot.time else { continue }
            if let existingSlot = slotsByTime[timeKey] {
                let existingPrice = existingSlot.price ?? Double.greatestFiniteMagnitude
                let newPrice = slot.price ?? Double.greatestFiniteMagnitude
                if newPrice < existingPrice {
                    slotsByTime[timeKey] = slot
                }
            } else {
                slotsByTime[timeKey] = slot
            }
        }

        return slotsByTime.values.sorted { slot1, slot2 in
            (slot1.time ?? "") < (slot2.time ?? "")
        }
    }

    /// No-op for disabled placeholder slots — defense against paths bypassing `shouldSelectItemAt`.
    public func selectTimeSlot(_ displaySlot: DisplayTimeSlot) {
        guard !displaySlot.isDisabled else { return }
        selectedTimeSlot = TimeSlot(time: displaySlot.time, price: displaySlot.price)
        updateScheduleWarning()
    }

    public func getSelectedTimeSlot() -> TimeSlot? {
        return selectedTimeSlot
    }

    /// Mixed-day rule: a day with any timed slot is NOT flexible.
    public func isSelectedDayFlexible() -> Bool {
        guard let selectedDate = selectedDate else { return false }
        let hasTimedSlot = !(allTimeSlots[selectedDate] ?? []).isEmpty
        return !hasTimedSlot && flexibleDays.contains(selectedDate)
    }

    /// Flexible days don't need a slot selection.
    public func canContinue() -> Bool {
        guard selectedDate != nil else { return false }
        return selectedTimeSlot != nil || isSelectedDayFlexible()
    }

    /// Day can't be picked: the service returned nothing for it, or the activity is already on it.
    /// Past days are handled separately on the city's clock.
    public func isDayUnavailable(_ date: Date) -> Bool {
        return !dayAvailability(date).isSelectable
    }

    func dayAvailability(_ date: Date) -> AddPlanDayAvailability {
        return AddPlanDayAvailability.classify(
            isAlreadyPlanned: isDayAlreadyAdded(date),
            hasTimedSlot: !timedSlots(for: date).isEmpty,
            isFlexible: flexibleDays.contains(date)
        )
    }

    private func isDayAlreadyAdded(_ date: Date) -> Bool {
        let target = tour.productId.trp_activityMatchKey()
        return plannedActivityIds(on: date).contains { $0.trp_activityMatchKey() == target }
    }

    /// Ids the day already holds — sent as `excludedActivityIds` so the server knows what's booked there.
    private func plannedActivityIds(on date: Date) -> [String] {
        return plannedActivityIdsByDay[CityDayClock.dayKey(date)] ?? []
    }

    /// Copy for the "no day can take this" banner — distinguishes sold out from already planned.
    public func unavailableBannerText() -> String {
        let allAlreadyAdded = !plannedActivityIdsByDay.isEmpty
            && !planData.availableDays.isEmpty
            && planData.availableDays.allSatisfy { isDayAlreadyAdded($0) }

        let key = allAlreadyAdded
            ? AddPlanLocalizationKeys.activityAlreadyAddedEveryDay
            : AddPlanLocalizationKeys.activityNotAvailableForTrip
        return AddPlanLocalizationKeys.localized(key)
    }

    /// Indices the day filter renders as disabled (same UX as past dates).
    public func unavailableDayIndices() -> Set<Int> {
        var result: Set<Int> = []
        for (index, day) in planData.availableDays.enumerated() where isDayUnavailable(day) {
            result.insert(index)
        }
        return result
    }

    /// True when the day filter is shown and at least one of its days renders grey (past on the city's clock or unselectable).
    public func hasUnselectableDays() -> Bool {
        guard !isStepEditMode else { return false }
        return planData.availableDays.contains { day in
            CityDayClock.isPastDay(day, cityTimeZone: cityTimeZone, now: currentDate()) || isDayUnavailable(day)
        }
    }

    /// True when no day of the trip has availability (every day is past on the city's clock or empty). Day-granular.
    public func allDaysUnavailable() -> Bool {
        guard !planData.availableDays.isEmpty else { return false }
        return planData.availableDays.allSatisfy { day in
            CityDayClock.isPastDay(day, cityTimeZone: cityTimeZone, now: currentDate()) || isDayUnavailable(day)
        }
    }

    /// Fetch slots for the whole trip range in a single call (or skip when `tour.slots` already covers it). Day switches use the cache.
    public func fetchTimeSlots() {
        guard !planData.availableDays.isEmpty else {
            delegate?.viewModel(error: makeLocalizedError(code: -1, key: AddPlanLocalizationKeys.errorNoDateSelected))
            return
        }

        if hasPreloadedSlots {
            DispatchQueue.main.async { [weak self] in
                self?.applyEditingTimeSlotIfNeeded()
                self?.updateScheduleWarning()
                self?.delegate?.timeSlotsDidLoad()
            }
            return
        }

        // Embed the loader inline — TimeSelectionVC is already a sheet, so we don't stack a second one.
        let loadingText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.loadingTimeSlots)
        delegate?.viewModel(showLottie: .inView, textMode: .single(loadingText))

        let sortedDays = planData.availableDays.sorted()
        let fromDate = CityDayClock.dayKey(sortedDays.first ?? selectedDate ?? Date())
        let toDate = CityDayClock.dayKey(sortedDays.last ?? selectedDate ?? Date())

        let currency = TRPClient.getCurrency()
        let lang = TRPClient.getLanguage()

        tourRepository.getTourSchedule(
            productId: tour.id,
            date: fromDate,
            to: toDate,
            currency: currency,
            lang: lang
        ) { [weak self] result in
            guard let self = self else { return }

            DispatchQueue.main.async {
                self.delegate?.viewModel(hideLottie: .inView)

                switch result {
                case .success(let schedule):
                    self.applyScheduleResponse(schedule)
                    self.applyEditingTimeSlotIfNeeded()
                    self.updateScheduleWarning()
                    self.delegate?.timeSlotsDidLoad()

                case .failure(let error):
                    self.delegate?.viewModel(error: error)
                }
            }
        }
    }

    /// Bucket the schedule response into the per-day cache (timed → `allTimeSlots`, flexible → `flexibleDays`), dropping trip-range outliers.
    private func applyScheduleResponse(_ schedule: TRPTourSchedule) {
        var dateByString: [String: Date] = [:]
        for day in planData.availableDays {
            dateByString[CityDayClock.dayKey(day)] = day
        }

        // Pre-fill empty buckets so day switches treat each trip day as loaded.
        for day in planData.availableDays where allTimeSlots[day] == nil {
            allTimeSlots[day] = []
        }

        for scheduleDay in schedule.dates {
            guard let canonicalDay = dateByString[scheduleDay.date] else { continue }
            var timed: [TRPTourScheduleSlot] = []
            var hasFlexible = false
            for slot in scheduleDay.slots {
                if slot.time != nil {
                    timed.append(slot)
                } else {
                    hasFlexible = true
                }
            }
            allTimeSlots[canonicalDay] = (allTimeSlots[canonicalDay] ?? []) + timed
            if hasFlexible {
                flexibleDays.insert(canonicalDay)
            }
        }

        // Add flow only: jump to the first available day. Edit mode keeps the activity's own day so its saved time can show as a sold-out placeholder.
        if shiftToFirstAvailableDayIfNeeded() {
            selectedTimeSlot = nil
        }
    }

    /// Add flow only: moves off an unselectable viewed day to the first available one and records the moved notice when the viewed day was already planned.
    @discardableResult
    private func shiftToFirstAvailableDayIfNeeded() -> Bool {
        guard !isEditMode, let current = selectedDate else { return false }
        let viewedAvailability = dayAvailability(current)
        guard !viewedAvailability.isSelectable,
              let firstAvailable = planData.availableDays.first(where: {
                  !CityDayClock.isPastDay($0, cityTimeZone: cityTimeZone, now: currentDate()) && !isDayUnavailable($0)
              }) else { return false }
        selectedDate = firstAvailable
        dayNotice = AddPlanDayNotice.afterAutoShift(viewedDay: viewedAvailability, moved: true)
        return true
    }

    /// Bucket preloaded search-response slots into the per-day cache, keyed on canonical `availableDays` Date instances.
    private func prefillCacheFromPreloadedSlots(_ slots: [TRPTourSlot]) {
        var dateByString: [String: Date] = [:]
        for day in planData.availableDays {
            dateByString[CityDayClock.dayKey(day)] = day
        }

        // Pre-create empty buckets so a cache miss never triggers a fetch.
        for day in planData.availableDays where allTimeSlots[day] == nil {
            allTimeSlots[day] = []
        }

        for slot in slots {
            guard let canonicalDay = dateByString[slot.date] else { continue }
            if slot.time != nil {
                allTimeSlots[canonicalDay]?.append(TRPTourScheduleSlot(time: slot.time, price: slot.price))
            } else {
                flexibleDays.insert(canonicalDay)
            }
        }

        shiftToFirstAvailableDayIfNeeded()
    }

    public func createReservedActivitySegment() {
        guard let tripHash = planData.tripHash else {
            delegate?.viewModel(error: makeLocalizedError(code: -1, key: AddPlanLocalizationKeys.errorTimelineNotFound))
            return
        }

        let tourCoordinate = tour.coordinate.flatMap { $0.isMissingOrZero ? nil : $0 }
        let isNoLocationActivity = tourCoordinate == nil

        guard let selectedDate = selectedDate else {
            delegate?.viewModel(error: makeLocalizedError(code: -3, key: AddPlanLocalizationKeys.errorSelectDate))
            return
        }

        let isFlexible = isSelectedDayFlexible()
        guard isFlexible || selectedTimeSlot != nil else {
            delegate?.viewModel(error: makeLocalizedError(code: -3, key: AddPlanLocalizationKeys.errorSelectTimeSlot))
            return
        }

        guard !isSelectionInPast(on: selectedDate) else {
            delegate?.viewModel(error: AddPlanStartInPastError())
            return
        }

        guard case let (startDateString, endDateString, startDatetimeString, endDatetimeString)? = calculateSegmentTimes(
            selectedDate: selectedDate,
            selectedTimeSlot: selectedTimeSlot
        ) else {
            delegate?.viewModel(error: invalidTimeFormatError())
            return
        }

        // Flexible activities use the sentinel duration `-1` so the read flow can identify them.
        let durationValue: Double?
        if isFlexible {
            durationValue = -1
        } else {
            durationValue = tour.duration != nil ? Double(tour.duration!) : nil
        }

        let activityPrice = resolveActivityPrice()

        let activityItem = TRPSegmentActivityItem(
            activityId: tour.productId,
            bookingId: nil,
            title: tour.name,
            imageUrl: tour.image?.url,
            description: nil,
            startDatetime: startDatetimeString,
            endDatetime: endDatetimeString,
            coordinate: tourCoordinate ?? TRPLocation(lat: 0, lon: 0),
            cancellation: nil,
            adultCount: planData.travelers,
            childCount: 0,
            duration: durationValue,
            price: activityPrice,
            isFlexible: isFlexible ? true : nil,
            rating: tour.rating,
            ratingCount: tour.ratingCount,
            isNoLocation: isNoLocationActivity
        )

        let profile = TRPCreateEditTimelineSegmentProfile(tripHash: tripHash)
        profile.segmentType = .reservedActivity
        profile.available = false
        profile.distinctPlan = true
        profile.title = tour.name
        profile.startDate = startDateString
        profile.endDate = endDateString
        profile.coordinate = tourCoordinate
        profile.city = planData.selectedCity
        profile.adults = planData.travelers
        profile.children = 0
        profile.pets = 0
        profile.additionalData = activityItem

        let excludedActivityIds = TRPActivityIdFormat.excludedIdsForRequest(plannedActivityIds(on: selectedDate)) {
            TRPActivityCatalogIdStorage.typedCode(providerId: $0, productCode: $1, defaults: catalogIdDefaults)
        }
        if !excludedActivityIds.isEmpty {
            profile.excludedActivityIds = excludedActivityIds
        }

        let loadingText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.addingToItinerary)
        delegate?.viewModel(showLottie: .inView, textMode: .single(loadingText))

        let scheduledSlot = scheduledTimeSlot()
        let sendCreate: TimelineSyncGate.Action = { [weak self] finished in
            guard self != nil else {
                finished()
                return
            }
            let repository = TRPTimelineRepository()
            repository.createEditTimelineSegment(profile: profile) { [weak self] result in
                guard let self = self else {
                    finished()
                    return
                }

                DispatchQueue.main.async {
                    defer { finished() }
                    switch result {
                    case .success(let success):
                        if success {
                            self.planData.writeGate?.markTimelineStale()
                            TRPRemovedActivityExclusionStorage.removeExcludedActivity(matching: self.tour.productId,
                                                                                      tripHash: tripHash,
                                                                                      defaults: self.removedActivityExclusionDefaults)
                            if let scheduledSlot = scheduledSlot {
                                self.onTimeSlotScheduled?(scheduledSlot, selectedDate)
                            }
                            self.waitForTimelineRefreshAfterCreation(tripHash: tripHash)
                        } else {
                            self.delegate?.viewModel(hideLottie: .inView)
                            let error = self.makeLocalizedError(code: -4, key: AddPlanLocalizationKeys.errorCreateReservationFailed)
                            self.delegate?.viewModel(error: error)
                        }

                    case .failure(let error):
                        self.delegate?.viewModel(hideLottie: .inView)
                        self.delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
                    }
                }
            }
        }
        runTimelineWrite(sendCreate)
    }

    /// Runs `write` now, or behind the timeline's sync chain when the timeline holds writes; a dropped write only hides the
    /// loader, and a failed stale-timeline refetch hides it and shows the error without sending the write.
    private func runTimelineWrite(_ write: @escaping TimelineSyncGate.Action) {
        guard let gate = planData.writeGate, gate.isTimelineWriteDeferred else {
            write {}
            return
        }
        gate.enqueueTimelineWrite(write, onDrop: { [weak self] in
            self?.delegate?.viewModel(hideLottie: .inView)
        }, onRefreshFailure: { [weak self] error in
            self?.showUnsentWriteFailure(error)
        })
    }

    private func showUnsentWriteFailure(_ error: Error) {
        delegate?.viewModel(hideLottie: .inView)
        delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
    }

    /// Poll for generation after a create; loader stays visible, then emit shared refresh state, hide loader, signal success.
    private func waitForTimelineRefreshAfterCreation(tripHash: String) {
        TRPTimelineRefreshState.shared.setRefreshing()

        let timelineRepository = TRPTimelineRepository()
        let modelRepository = TRPTimelineModelRepository()
        checkAllPlanUseCase = TRPTimelineCheckAllPlanUseCases(
            timelineRepository: timelineRepository,
            timelineModelRepository: modelRepository
        )

        checkAllPlanUseCase?.allSegmentGenerated.addObserver(self) { [weak self] isGenerated in
            guard let self = self, isGenerated else { return }
            DispatchQueue.main.async {
                TRPTimelineRefreshState.shared.setCompleted()
                self.checkAllPlanUseCase = nil
                self.delegate?.viewModel(hideLottie: .inView)
                self.delegate?.segmentCreationDidSucceed()
            }
        }

        checkAllPlanUseCase?.executeFetchTimelineCheckAllPlanGenerate(tripHash: tripHash) { [weak self] result in
            guard let self = self else { return }
            if case .failure(let error) = result {
                DispatchQueue.main.async {
                    TRPTimelineRefreshState.shared.setFailed(error)
                    self.checkAllPlanUseCase = nil
                    self.delegate?.viewModel(hideLottie: .inView)
                    self.delegate?.viewModel(error: error)
                }
            }
        }
    }

    /// Update existing reserved activity segment (edit mode)
    public func updateReservedActivitySegment() {
        guard let tripHash = planData.tripHash else {
            delegate?.viewModel(error: makeLocalizedError(code: -1, key: AddPlanLocalizationKeys.errorTimelineNotFound))
            return
        }

        guard let segmentIndex = planData.segmentIndex,
              let segment = segment else {
            delegate?.viewModel(error: makeLocalizedError(code: -2, key: AddPlanLocalizationKeys.errorSegmentNotFound))
            return
        }

        guard let selectedDate = selectedDate else {
            delegate?.viewModel(error: makeLocalizedError(code: -3, key: AddPlanLocalizationKeys.errorSelectDate))
            return
        }

        let isFlexible = isSelectedDayFlexible()
        guard isFlexible || selectedTimeSlot != nil else {
            delegate?.viewModel(error: makeLocalizedError(code: -3, key: AddPlanLocalizationKeys.errorSelectTimeSlot))
            return
        }

        guard !isSelectionInPast(on: selectedDate) else {
            delegate?.viewModel(error: AddPlanStartInPastError())
            return
        }

        guard case let (startDateString, endDateString, startDatetimeString, endDatetimeString)? = calculateSegmentTimes(
            selectedDate: selectedDate,
            selectedTimeSlot: selectedTimeSlot
        ) else {
            delegate?.viewModel(error: invalidTimeFormatError())
            return
        }

        let price = resolveActivityPrice()
        let makeProfile = { (target: TRPTimelineSegment, targetIndex: Int) -> TRPCreateEditTimelineSegmentProfile in
            var updatedAdditionalData = target.additionalData
            updatedAdditionalData?.startDatetime = startDatetimeString
            updatedAdditionalData?.endDatetime = endDatetimeString
            updatedAdditionalData?.isFlexible = isFlexible ? true : nil
            updatedAdditionalData?.price = price

            let profile = TRPCreateEditTimelineSegmentProfile(from: target, tripHash: tripHash, segmentIndex: targetIndex)
            profile.startDate = startDateString
            profile.endDate = endDateString
            profile.additionalData = updatedAdditionalData
            return profile
        }

        // Inline loader stays through the edit API and the host refresh; host dismisses the sheet (tearing down the loader) after.
        let changingTimeText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.changingTime)
        delegate?.viewModel(showLottie: .inView, textMode: .single(changingTimeText))

        guard let gate = planData.writeGate, gate.isTimelineWriteDeferred else {
            sendSegmentUpdate(makeProfile(segment, segmentIndex), finished: {})
            return
        }
        let key = TimelineSegmentKey(segment)
        gate.enqueueTimelineWrite({ [weak self, weak gate] finished in
            guard let self = self else {
                finished()
                return
            }
            guard let live = gate?.currentSegment(matching: segment, key: key) else {
                self.delegate?.viewModel(hideLottie: .inView)
                finished()
                return
            }
            self.sendSegmentUpdate(makeProfile(live.segment, live.index), finished: finished)
        }, onDrop: { [weak self] in
            self?.delegate?.viewModel(hideLottie: .inView)
        }, onRefreshFailure: { [weak self] error in
            self?.showUnsentWriteFailure(error)
        })
    }

    /// Sends the reserved-activity segment edit; `finished` runs once the response has been handled on the main queue.
    private func sendSegmentUpdate(_ profile: TRPCreateEditTimelineSegmentProfile, finished: @escaping () -> Void) {
        let repository = TRPTimelineRepository()
        repository.createEditTimelineSegment(profile: profile) { [weak self] result in
            guard let self = self else {
                finished()
                return
            }

            DispatchQueue.main.async {
                defer { finished() }
                switch result {
                case .success(let success):
                    if success {
                        self.planData.writeGate?.markTimelineStale()
                        self.delegate?.segmentUpdateDidSucceed()
                    } else {
                        self.delegate?.viewModel(hideLottie: .inView)
                        let error = self.makeLocalizedError(code: -4, key: AddPlanLocalizationKeys.errorUpdateTimeFailed)
                        self.delegate?.viewModel(error: error)
                    }

                case .failure(let error):
                    self.delegate?.viewModel(hideLottie: .inView)
                    self.delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
                }
            }
        }
    }

    /// Update activity step time (step edit mode)
    public func updateActivityStep() {
        guard let step = step else {
            delegate?.viewModel(error: makeLocalizedError(code: -1, key: AddPlanLocalizationKeys.errorStepNotFound))
            return
        }

        guard let selectedTimeSlot = selectedTimeSlot,
              let timeString = selectedTimeSlot.time else {
            // Step edit requires a concrete time — flexible entries aren't editable here.
            delegate?.viewModel(error: makeLocalizedError(code: -2, key: AddPlanLocalizationKeys.errorSelectTimeSlot))
            return
        }

        guard let startMinute = TRPDateHelper.minuteOfDay(timeString) else {
            delegate?.viewModel(error: invalidTimeFormatError())
            return
        }
        let startTime = String(format: "%02d:%02d", startMinute / 60, startMinute % 60)

        if let day = selectedDate, isSelectionInPast(on: day) {
            delegate?.viewModel(error: AddPlanStartInPastError())
            return
        }

        let endTime = stepEndTime(forStart: startTime)

        guard let submitter = stepTimeSubmitter else {
            delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: NSError(domain: "Timeline", code: -1)))
            return
        }

        let changingTimeText = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.changingTime)
        delegate?.viewModel(showLottie: .inView, textMode: .single(changingTimeText))

        submitter.submitStepTimeEdit(step: step, startTime: startTime, endTime: endTime) { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success:
                self.delegate?.stepUpdateDidSucceed()
            case .failure(let error) where error is TimelineWriteDroppedError:
                self.delegate?.viewModel(hideLottie: .inView)
            case .failure(let error):
                self.delegate?.viewModel(hideLottie: .inView)
                self.delegate?.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
            }
        }
    }

    // MARK: - Private Methods

    /// In edit mode, pre-select the slot matching `editingTimeString`. Disabled placeholders are excluded so Continue stays gated.
    private func applyEditingTimeSlotIfNeeded() {
        guard isEditMode,
              selectedTimeSlot == nil,
              let editingTime = editingTimeString,
              let displaySlot = getAllDisplayTimeSlots().first(where: {
                  $0.time == editingTime && !$0.isDisabled
              })
        else { return }
        selectedTimeSlot = TimeSlot(time: displaySlot.time, price: displaySlot.price)
    }

    /// Record this favourite as removed for the current timeline (persisted, per tripHash)
    /// and return its base activity id for the host-delegate callback.
    @discardableResult
    public func excludeFavouriteFromTimeline() -> String {
        let baseId = tour.productId.cleanedAsActivityId()
        if let tripHash = planData.tripHash {
            TRPFavouriteExclusionStorage.addExcludedActivityId(baseId, tripHash: tripHash)
        }
        return baseId
    }

    private func makeLocalizedError(code: Int, key: String) -> NSError {
        let message = AddPlanLocalizationKeys.localized(key)
        return NSError(domain: AddPlanFailureMessage.validationErrorDomain, code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// The error reported when the selected slot's time cannot be read.
    private func invalidTimeFormatError() -> NSError {
        makeLocalizedError(code: -3, key: AddPlanLocalizationKeys.errorInvalidTimeFormat)
    }

    /// Prefer the selected slot's price; fall back to `tour.price` (which, in edit mode,
    /// holds the segment's existing price so a slot without a price keeps it unchanged).
    private func resolveActivityPrice() -> TRPSegmentActivityPrice? {
        if let slotPrice = selectedTimeSlot?.price, slotPrice > 0 {
            return TRPSegmentActivityPrice(currency: TRPClient.getCurrency(), value: slotPrice)
        }
        if let priceValue = tour.price, priceValue > 0 {
            let currency = tour.offers.first?.currency.rawValue
                ?? tour.currency
                ?? TRPClient.getCurrency()
            return TRPSegmentActivityPrice(currency: currency, value: priceValue)
        }
        return nil
    }

    // MARK: - Schedule Check

    /// The range `createReservedActivitySegment()` would write for the current selection, or nil when it is not
    /// a timed add (edit modes, flexible days, no selection, or a range the timeline overlap rule ignores).
    /// Without a known duration the slot is a point in time (end equals start).
    func scheduledTimeSlot() -> PlannedTimeSlot? {
        guard !isEditMode, let selectedDate = selectedDate, let selectedTimeSlot = selectedTimeSlot,
              !isSelectedDayFlexible() else { return nil }

        guard let times = calculateSegmentTimes(selectedDate: selectedDate, selectedTimeSlot: selectedTimeSlot),
              let start = TRPDateHelper.parseDateTime(times.startDatetimeString) else { return nil }
        let end = TRPDateHelper.parseDateTime(times.endDatetimeString) ?? start
        guard AddPlanScheduleChecker.isCheckable(start: start, end: end) else { return nil }

        return PlannedTimeSlot(id: tour.productId,
                               title: tour.name,
                               start: start,
                               end: end,
                               coordinate: tour.coordinate.flatMap { $0.isMissingOrZero ? nil : $0 })
    }

    /// Re-evaluates the live schedule warning for the current selection and reports changes through
    /// `scheduleWarningDidChange(_:)`. Does nothing when the screen was opened without the day plans (edit modes).
    func updateScheduleWarning() {
        guard !plannedTimeSlotsByDay.isEmpty else { return }
        guard let candidate = scheduledTimeSlot(),
              let selectedDate = selectedDate,
              let daySlots = plannedTimeSlotsByDay[CityDayClock.dayKey(selectedDate)],
              !daySlots.isEmpty else {
            scheduleWarningEvaluator.clear()
            return
        }

        scheduleWarningEvaluator.evaluate(start: candidate.start, end: candidate.end, daySlots: daySlots)
    }

    /// Settles the schedule warning for the current selection without waiting and calls back on the main thread
    /// with the text to ask about before adding, or nil when the add can go ahead. Always nil without the day plans.
    func resolveScheduleWarning(completion: @escaping (String?) -> Void) {
        guard !plannedTimeSlotsByDay.isEmpty else {
            completion(nil)
            return
        }
        scheduleWarningEvaluator.resolveWarningText(completion: completion)
    }

    // MARK: - Segment Time Calculation

    /// Resolve the four segment date strings. Flexible days pin to a single instant; timed days add the tour duration
    /// up to 23:59 of the same day, ending at the start when the duration is unknown (see `TRPUnknownDurationRule`).
    /// Nil on a timed day whose slot time is missing or unreadable; callers report `errorInvalidTimeFormat`.
    func calculateSegmentTimes(
        selectedDate: Date,
        selectedTimeSlot: TimeSlot?
    ) -> (startDateString: String, endDateString: String, startDatetimeString: String, endDatetimeString: String)? {

        if selectedTimeSlot?.time == nil && isSelectedDayFlexible() {
            return flexibleSegmentTimes(for: selectedDate)
        }

        guard let startMinute = TRPDateHelper.minuteOfDay(selectedTimeSlot?.time) else { return nil }
        return timedSegmentTimes(selectedDate: selectedDate, startMinute: startMinute)
    }

    /// Flexible activity pins start == end to 00:00, or 23:59 when today so the server doesn't reject a past 00:00. No duration added.
    /// Built from the trip day's year-month-day text, so the device time zone never shifts it.
    private func flexibleSegmentTimes(for selectedDate: Date) -> (String, String, String, String) {
        let day = CityDayClock.ymd(of: selectedDate)
        let isToday = CityDayClock.isToday(selectedDate, cityTimeZone: cityTimeZone, now: currentDate())
        let time = isToday ? "23:59" : "00:00"
        return (
            "\(day) \(time)",
            "\(day) \(time)",
            "\(day) \(time):00",
            "\(day) \(time):00"
        )
    }

    /// Timed activity on the trip day of `selectedDate`, starting at `startMinute` and ending at
    /// min(start + tour duration, 23:59) on the same day; without a known duration it ends at its start.
    /// Built from wall-clock digits, so the device time zone, calendar and DST never shift it.
    private func timedSegmentTimes(selectedDate: Date, startMinute: Int) -> (String, String, String, String) {
        let day = CityDayClock.ymd(of: selectedDate)
        let startTime = String(format: "%02d:%02d", startMinute / 60, startMinute % 60)
        let endTime = TRPUnknownDurationRule.submittedEnd(start: startTime, end: stepEndTime(forStart: startTime))
        return (
            "\(day) \(startTime)",
            "\(day) \(endTime)",
            "\(day) \(startTime):00",
            "\(day) \(endTime):00"
        )
    }

    /// The tour's duration in minutes, or nil when it is missing or not positive.
    private var knownDurationMinutes: Int? {
        guard let duration = tour.duration, duration > 0 else { return nil }
        return duration
    }

    /// End ("HH:mm") sent with a step edit starting at `startTime`; nil when the duration is unknown, so the step keeps
    /// its current length (see `TRPUnknownDurationRule.endKeepingDuration`).
    func stepEndTime(forStart startTime: String) -> String? {
        return knownDurationMinutes.flatMap { TRPDateHelper.addMinutes(toTime: startTime, minutes: $0) }
    }

}
