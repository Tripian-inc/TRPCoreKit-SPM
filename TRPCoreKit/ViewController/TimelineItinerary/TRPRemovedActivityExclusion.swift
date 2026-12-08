//
//  TRPRemovedActivityExclusion.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Pure rules for the activities a user removal adds to `TRPRemovedActivityExclusionStorage`.
/// Ids use the same API form as `plannedActivities()` feeding `collectExcludedActivityIds`.
internal enum TRPRemovedActivityExclusion {

    static let fallbackProviderId = 15

    /// Activity id recorded when the user removes `step`; empty for non-activity steps.
    static func activityIds(removing step: TRPTimelineStep, cityId: Int?) -> [String] {
        guard step.stepType == "activity",
              let productId = step.poi?.additionalData?.productId,
              !productId.isEmpty else { return [] }
        return [TRPActivityIdFormat.make(productId.cleanedAsActivityId(),
                                         providerId: step.poi?.additionalData?.providerId ?? fallbackProviderId,
                                         cityId: cityId)]
    }

    /// Activity ids recorded when the user removes `segment`: a recommendation segment contributes the
    /// activity steps of its `plan`, a reserved activity (added by the user) its own activity id with the
    /// provider it carries. Host bookings and manual places record nothing.
    static func activityIds(removing segment: TRPTimelineSegment, plan: TRPTimelinePlan?) -> [String] {
        switch segment.segmentType {
        case .itinerary:
            guard let plan = plan else { return [] }
            let cityId = plan.city?.id ?? segment.city?.id
            return union([], plan.steps.flatMap { activityIds(removing: $0, cityId: cityId) })
        case .reservedActivity:
            guard let activityId = segment.additionalData?.activityId, !activityId.isEmpty else { return [] }
            return [TRPActivityIdFormat.make(activityId.cleanedAsActivityId(),
                                             providerId: activityId.trp_parsedProviderId() ?? fallbackProviderId,
                                             cityId: segment.city?.id)]
        case .bookedActivity, .manualPoi:
            return []
        }
    }

    /// `includeIds` without the activities the user removed (matched by `trp_activityMatchKey()`),
    /// so a removal outranks an older favourite that would ask for the same activity.
    static func filteringRemoved(_ includeIds: [String], removed: [String]) -> [String] {
        let removedKeys = Set(removed.map { $0.trp_activityMatchKey() }.filter { !$0.isEmpty })
        guard !removedKeys.isEmpty else { return includeIds }
        return includeIds.filter { !removedKeys.contains($0.trp_activityMatchKey()) }
    }

    /// `base` followed by the ids of `additional` it does not already hold, duplicates dropped, order kept.
    static func union(_ base: [String], _ additional: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for id in base + additional where seen.insert(id).inserted {
            result.append(id)
        }
        return result
    }

    /// `stored` without the ids that refer to the same product as `activityId`.
    static func removing(_ activityId: String, from stored: [String]) -> [String] {
        let key = activityId.trp_activityMatchKey()
        guard !key.isEmpty else { return stored }
        return stored.filter { $0.trp_activityMatchKey() != key }
    }
}
