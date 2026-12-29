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
        guard var parts = components(of: storedId), parts[1] == String(legacyFallbackProviderId) else { return storedId }
        parts[1] = String(defaultProviderId)
        return TRPCoreKit.shared.provider.activityIdPrefix + parts.joined(separator: "_")
    }

    /// `id` with its product code replaced by the typed code `typedCode` returns for it
    /// (`J_4695_7_141` → `J_4695¬TKT_7_141`). Ids that already carry a product type, belong to another
    /// provider, are not shaped `{prefix}{productId}_{providerId}[_{cityId}]`, or have no typed code
    /// are returned untouched.
    static func replacingBareCode(in id: String, typedCode: (String) -> String?) -> String {
        guard var parts = components(of: id),
              parts[1] == String(defaultProviderId),
              !parts[0].contains(productTypeSeparator),
              let typed = typedCode(parts[0]) else { return id }
        parts[0] = typed
        return TRPCoreKit.shared.provider.activityIdPrefix + parts.joined(separator: "_")
    }

    /// `activityIds` in the form sent as `excludedActivityIds`: bare codes of the active provider take the
    /// typed code `typedCode` returns for them, duplicates are dropped and the order is kept.
    static func excludedIdsForRequest(_ activityIds: [String],
                                      typedCode: (_ providerId: Int, _ productCode: String) -> String?) -> [String] {
        let providerId = defaultProviderId
        let typedIds = activityIds.map { id in
            replacingBareCode(in: id) { typedCode(providerId, $0) }
        }
        return TRPRemovedActivityExclusion.union([], typedIds)
    }

    /// Typed product code (`218169¬CVT`) a catalogue product carries for `requestedCode`, read from its
    /// `productId`, or from its `id` when that one has no type, without surrounding whitespace. Nil when
    /// neither is typed or the typed code belongs to another product.
    static func typedCode(for requestedCode: String, productId: String, id: String) -> String? {
        let requested = requestedCode.trp_activityMatchKey()
        guard !requested.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let typed = [productId, id].map(trimmedCode(of:)).first(where: hasProductType),
              typed.trp_activityMatchKey() == requested else { return nil }
        return typed
    }

    private static let productTypeSeparator = "¬"

    private static func hasProductType(_ code: String) -> Bool {
        guard let separator = code.range(of: productTypeSeparator) else { return false }
        return !code[separator.upperBound...].isEmpty
    }

    private static func trimmedCode(of activityId: String) -> String {
        return activityId.trimmingCharacters(in: .whitespacesAndNewlines)
            .cleanedAsActivityId()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Product code, provider number and, when present, city number of an id in the active provider's
    /// API form; nil for any other shape.
    private static func components(of storedId: String) -> [String]? {
        let prefix = TRPCoreKit.shared.provider.activityIdPrefix
        guard storedId.hasPrefix(prefix) else { return nil }

        let parts = storedId.dropFirst(prefix.count)
            .split(separator: "_", omittingEmptySubsequences: false)
            .map(String.init)
        guard (2...3).contains(parts.count),
              !parts[0].isEmpty,
              parts.dropFirst().allSatisfy({ Int($0) != nil }) else { return nil }
        return parts
    }
}
