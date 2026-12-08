//
//  AddPlanScheduleConflict.swift
//  TRPCoreKit
//

import Foundation

/// Problems found for a new plan's time range: the day's slots it overlaps, or the neighbours it cannot be reached from or to.
struct AddPlanScheduleConflict {

    /// A neighbour whose travel time is longer than the free minutes between it and the new plan.
    struct TravelShortfall {
        let slot: PlannedTimeSlot
        let travelMinutes: Int
        let gapMinutes: Int
    }

    let overlaps: [PlannedTimeSlot]
    let travelFromPrevious: TravelShortfall?
    let travelToNext: TravelShortfall?

    init(overlaps: [PlannedTimeSlot] = [], travelFromPrevious: TravelShortfall? = nil, travelToNext: TravelShortfall? = nil) {
        self.overlaps = overlaps
        self.travelFromPrevious = travelFromPrevious
        self.travelToNext = travelToNext
    }

    var hasIssue: Bool {
        return !overlaps.isEmpty || travelFromPrevious != nil || travelToNext != nil
    }

    /// The issue sentences joined by a single space: the overlap sentence, or the travel sentence for each unreachable neighbour.
    func message(localize: (String) -> String = AddPlanLocalizationKeys.localized) -> String {
        var sentences: [String] = []

        if overlaps.count == 1, let slot = overlaps.first {
            sentences.append(Self.fill(localize(AddPlanLocalizationKeys.conflictOverlapSingle), numbers: [:], name: (1, slot.title)))
        } else if overlaps.count > 1 {
            sentences.append(Self.fill(localize(AddPlanLocalizationKeys.conflictOverlapMultiple), numbers: [1: overlaps.count], name: nil))
        }

        if let shortfall = travelFromPrevious {
            sentences.append(Self.travelSentence(localize(AddPlanLocalizationKeys.conflictTravelFromPrevious), shortfall))
        }

        if let shortfall = travelToNext {
            sentences.append(Self.travelSentence(localize(AddPlanLocalizationKeys.conflictTravelToNext), shortfall))
        }

        return sentences.joined(separator: " ")
    }

    private static func travelSentence(_ template: String, _ shortfall: TravelShortfall) -> String {
        return fill(template,
                    numbers: [1: shortfall.travelMinutes, 3: shortfall.gapMinutes],
                    name: (2, shortfall.slot.title))
    }

    /// Replaces the `%n$@` markers literally, without interpreting the template as a format string.
    /// The plan name goes in last so a `%` marker inside it is never replaced; unknown markers are left as they are.
    static func fill(_ template: String, numbers: [Int: Int], name: (position: Int, value: String)?) -> String {
        var result = template
        for (position, value) in numbers.sorted(by: { $0.key < $1.key }) {
            result = result.replacingOccurrences(of: "%\(position)$@", with: String(value))
        }
        if let name = name {
            result = result.replacingOccurrences(of: "%\(name.position)$@", with: name.value)
        }
        return result
    }
}
