//
//  AddPlanContainerViewModel.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 22.12.2025.
//  Copyright © 2025 Tripian Inc. All rights reserved.
//

import Foundation
import TRPFoundationKit

public protocol AddPlanContainerViewModelDelegate: AnyObject {
    func stepChanged()
    func planCompleted(data: AddPlanData)
}

public class AddPlanContainerViewModel {

    // MARK: - Properties
    public weak var delegate: AddPlanContainerViewModelDelegate?
    private var currentStep: AddPlanSteps = .selectDayAndCity
    public var planData = AddPlanData()

    private let availableDays: [Date]
    private let availableCities: [TRPCity]
    private let selectedDayIndex: Int
    private let bookedActivities: [TRPTimelineSegment]
    private let destinationItems: [TRPSegmentDestinationItem]
    private let favouriteItems: [TRPSegmentFavoriteItem]
    /// Party size the flow starts with and falls back to when the travelers step is cleared.
    public let defaultTravelers: Int

    // MARK: - Initialization
    public init(days: [Date], cities: [TRPCity], selectedDayIndex: Int, bookedActivities: [TRPTimelineSegment] = [], destinationItems: [TRPSegmentDestinationItem] = [], favouriteItems: [TRPSegmentFavoriteItem] = [], defaultTravelers: Int = 1) {
        self.availableDays = days
        self.availableCities = cities
        self.selectedDayIndex = selectedDayIndex
        self.bookedActivities = bookedActivities
        self.destinationItems = destinationItems
        self.favouriteItems = favouriteItems
        self.defaultTravelers = max(defaultTravelers, 1)
        self.planData.travelers = self.defaultTravelers

        // If selectedDayIndex points at a past day, jump forward so AddPlan never opens on an unplannable day.
        if selectedDayIndex < days.count {
            let candidate = days[selectedDayIndex]
            if candidate.isPastDay(in: plannedCity(on: candidate)) {
                if let todayIdx = days.firstIndex(where: { $0.isToday(in: plannedCity(on: $0)) }) {
                    self.planData.selectedDay = days[todayIdx]
                } else if let firstFuture = days.first(where: { !$0.isPastDay(in: plannedCity(on: $0)) }) {
                    self.planData.selectedDay = firstFuture
                } else {
                    self.planData.selectedDay = days.last
                }
            } else {
                self.planData.selectedDay = candidate
            }
        }
        self.planData.selectedCity = cities.first
        self.planData.availableDays = days
    }
    
    // MARK: - Public Methods
    public func start() {
        currentStep = .selectDayAndCity
        delegate?.stepChanged()
    }
    
    public func goNextStep() {
        if let nextStep = currentStep.getNextStep() {
            currentStep = nextStep
            delegate?.stepChanged()
        } else {
            delegate?.planCompleted(data: planData)
        }
    }
    
    public func backStepAction() {
        if let previousStep = currentStep.getPreviousStep() {
            currentStep = previousStep
            delegate?.stepChanged()
        }
    }
    
    public func getCurrentStep() -> AddPlanSteps {
        return currentStep
    }
    
    public func getButtonTitle() -> String {
        return TRPLanguagesController.shared.getContinueBtnText()
    }
    
    public func getAvailableDays() -> [Date] {
        return availableDays
    }
    
    public func getAvailableCities() -> [TRPCity] {
        return availableCities
    }
    
    public func getSelectedDayIndex() -> Int {
        return selectedDayIndex
    }

    public func getBookedActivities() -> [TRPTimelineSegment] {
        return bookedActivities
    }

    public func getFavouriteItems() -> [TRPSegmentFavoriteItem] {
        return favouriteItems
    }

    // MARK: - Date-City Mapping

    /// The city whose clock decides whether `day` is past or today: the first city mapped to `day`, else the first trip city.
    func plannedCity(on day: Date) -> TRPCity? {
        return TripDayCityResolver.plannedCity(on: day, destinationItems: destinationItems, cities: availableCities)
    }

    /// Returns (mapped: cities mapped to this date, other: remaining cities).
    public func getCitiesForDate(_ date: Date) -> (mapped: [TRPCity], other: [TRPCity]) {
        return TripDayCityResolver.cities(on: date, destinationItems: destinationItems, cities: availableCities)
    }

    public func hasDateCityMapping() -> Bool {
        return destinationItems.contains { $0.dates != nil && !($0.dates?.isEmpty ?? true) }
    }
}
