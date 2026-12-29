//
//  TRPRemovedActivityExclusionStorage.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Per-tripHash list of activity ids, in API form (`TRPActivityIdFormat`), that the user removed
/// from the timeline. They are sent as excluded ids when recommendations are generated, so a removed
/// activity is not suggested again; an id is dropped once the user adds that activity back.
/// Kept apart from `TRPFavouriteExclusionStorage`, which also hides items from Saved Plans.
struct TRPRemovedActivityExclusionStorage {

    private static let keyPrefix = "trp_removed_activity_excluded_"

    static func key(for tripHash: String) -> String {
        return keyPrefix + tripHash
    }

    /// Stored ids with a legacy fallback provider replaced by the active one, without duplicates.
    static func excludedActivityIds(tripHash: String, defaults: UserDefaults = .standard) -> [String] {
        let stored = defaults.stringArray(forKey: key(for: tripHash)) ?? []
        return TRPRemovedActivityExclusion.union([], stored.map(TRPActivityIdFormat.replacingLegacyFallbackProvider(in:)))
    }

    static func addExcludedActivityIds(_ activityIds: [String], tripHash: String, defaults: UserDefaults = .standard) {
        let current = excludedActivityIds(tripHash: tripHash, defaults: defaults)
        let updated = TRPRemovedActivityExclusion.union(current, activityIds)
        guard updated != current else { return }
        defaults.set(updated, forKey: key(for: tripHash))
    }

    /// Drops every stored id that refers to the same product as `activityId` (plain or API form).
    static func removeExcludedActivity(matching activityId: String, tripHash: String, defaults: UserDefaults = .standard) {
        let current = excludedActivityIds(tripHash: tripHash, defaults: defaults)
        let updated = TRPRemovedActivityExclusion.removing(activityId, from: current)
        guard updated != current else { return }
        if updated.isEmpty {
            defaults.removeObject(forKey: key(for: tripHash))
        } else {
            defaults.set(updated, forKey: key(for: tripHash))
        }
    }
}
