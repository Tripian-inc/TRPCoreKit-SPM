//
//  TRPActivityIdFormat.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Single builder for the API's activity id form. Counterpart to `String.cleanedAsActivityId()`
/// and `String.trp_parsedProviderId()`, which take the same string apart.
internal enum TRPActivityIdFormat {

    /// Provider id for activities whose own provider is unknown: the active provider's.
    static var defaultProviderId: Int { TRPCoreKit.shared.provider.id }

    /// Fixed provider number present in some stored ids; it does not identify the activity's own provider.
    private static let legacyFallbackProviderId = TripianProvider.civitatis.id

    /// `{prefix}{productId}_{providerId}`, plus `_{cityId}` when known; prefix and default provider
    /// id come from the active `TRPCoreKit.shared.provider` (Civitatis `C_`/15, Nexus `J_`/7).
    /// `activityId` may be plain or already prefixed — it is reduced to its bare product id either way.
    static func make(_ activityId: String,
                     providerId: Int = defaultProviderId,
                     cityId: Int? = nil) -> String {
        var id = "\(TRPCoreKit.shared.provider.activityIdPrefix)\(activityId.cleanedAsActivityId())_\(providerId)"
        if let cityId = cityId {
            id += "_\(cityId)"
        }
        return id
    }

    /// Passes `activityId` through untouched when it already carries the active provider's
    /// prefix — including its own provider/city suffixes — and wraps it via `make` otherwise.
    static func normalized(_ activityId: String, cityId: Int? = nil) -> String {
        guard !activityId.hasPrefix(TRPCoreKit.shared.provider.activityIdPrefix) else {
            return activityId
        }
        return make(activityId, cityId: cityId)
    }

    /// `storedId` with `legacyFallbackProviderId` replaced by the active provider's number when it carries
    /// the active prefix. Ids with any other number, or not shaped
    /// `{prefix}{productId}_{providerId}[_{cityId}]`, are returned untouched.
    static func replacingLegacyFallbackProvider(in storedId: String) -> String {
        let provider = TRPCoreKit.shared.provider
        guard storedId.hasPrefix(provider.activityIdPrefix) else { return storedId }

        var parts = storedId.dropFirst(provider.activityIdPrefix.count)
            .split(separator: "_", omittingEmptySubsequences: false)
            .map(String.init)
        guard (2...3).contains(parts.count),
              !parts[0].isEmpty,
              parts[1] == String(legacyFallbackProviderId),
              parts.dropFirst(2).allSatisfy({ Int($0) != nil }) else { return storedId }

        parts[1] = String(defaultProviderId)
        return provider.activityIdPrefix + parts.joined(separator: "_")
    }
}
