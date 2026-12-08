import Foundation
import Testing
@testable import TRPCoreKit

/// Listing view model → shared store → timeline `plannedTimeSlotsByDay` → `settle`, wired as the timeline VC wires them.
@Suite("Add Plan Added Time Slots Wiring Tests")
struct AddPlanAddedTimeSlotsWiringTests {

    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    private func makePair() -> (timeline: TRPTimelineItineraryViewModel, listing: AddPlanActivityListingViewModel) {
        let timeline = TRPTimelineItineraryViewModel(timeline: nil)
        let listing = AddPlanActivityListingViewModel(planData: AddPlanData(),
                                                      timeSlotsByDay: timeline.plannedTimeSlotsByDay())
        listing.addedTimeSlots = timeline.addPlanAddedTimeSlots
        return (timeline, listing)
    }

    private func slot(_ id: String) -> PlannedTimeSlot {
        PlannedTimeSlot(id: id, title: id, start: day, end: day.addingTimeInterval(3600), coordinate: nil)
    }

    @Test func slotMarkedInListingIsSeenByTimelineUntilSettled() {
        let (timeline, listing) = makePair()
        let dayKey = CityDayClock.dayKey(day)

        listing.markTimeSlotAdded(slot("a"), on: day)

        #expect(listing.plannedTimeSlotsByDay()[dayKey]?.map(\.id) == ["a"])
        #expect(timeline.plannedTimeSlotsByDay()[dayKey]?.map(\.id) == ["a"])

        timeline.addPlanAddedTimeSlots.settle(after: .refreshing)
        #expect(timeline.plannedTimeSlotsByDay()[dayKey]?.map(\.id) == ["a"])

        timeline.addPlanAddedTimeSlots.settle(after: .completed)
        #expect(timeline.plannedTimeSlotsByDay()[dayKey] == nil)
    }

    @Test func secondListingOpenedLaterSeesSlotFromFirst() {
        let timeline = TRPTimelineItineraryViewModel(timeline: nil)
        let first = AddPlanActivityListingViewModel(planData: AddPlanData())
        first.addedTimeSlots = timeline.addPlanAddedTimeSlots
        first.markTimeSlotAdded(slot("a"), on: day)

        let second = AddPlanActivityListingViewModel(planData: AddPlanData(),
                                                     timeSlotsByDay: timeline.plannedTimeSlotsByDay())
        #expect(second.plannedTimeSlotsByDay()[CityDayClock.dayKey(day)]?.map(\.id) == ["a"])
    }

    @Test func missingSlotOrDayRecordsNothing() {
        let (timeline, listing) = makePair()
        listing.markTimeSlotAdded(nil, on: day)
        listing.markTimeSlotAdded(slot("a"), on: nil)
        #expect(timeline.plannedTimeSlotsByDay().isEmpty)
    }
}
