//
//  AddPlanAddedTimeSlots.swift
//  TRPCoreKit
//

import Foundation

/// Time slots added from the AddPlan screens that the timeline has not reloaded yet.
/// Shared by every add screen opened from the same timeline, so a slot taken in one listing is
/// checked against in any listing opened afterwards, until a settled timeline refresh contains it.
public final class AddPlanAddedTimeSlots {

    private(set) var slotsByDay: [String: [PlannedTimeSlot]] = [:]

    public init() {}

    /// Records `slot` under the "yyyy-MM-dd" key `dayKey`.
    public func record(_ slot: PlannedTimeSlot, dayKey: String) {
        slotsByDay[dayKey, default: []].append(slot)
    }

    /// `base` with the recorded slots appended to their day; a recorded slot whose start and end
    /// match a slot already in `base` for that day is left out, as the timeline already holds it.
    public func merged(into base: [String: [PlannedTimeSlot]]) -> [String: [PlannedTimeSlot]] {
        var result = base
        for (dayKey, slots) in slotsByDay {
            let daySlots = base[dayKey] ?? []
            let missing = slots.filter { slot in
                !daySlots.contains { $0.start == slot.start && $0.end == slot.end }
            }
            guard !missing.isEmpty else { continue }
            result[dayKey, default: []].append(contentsOf: missing)
        }
        return result
    }

    /// Forgets the recorded slots once a timeline reload lands while no add is still being generated.
    public func settle(after status: TRPTimelineRefreshStatus?) {
        if case .refreshing = status { return }
        slotsByDay.removeAll()
    }
}
