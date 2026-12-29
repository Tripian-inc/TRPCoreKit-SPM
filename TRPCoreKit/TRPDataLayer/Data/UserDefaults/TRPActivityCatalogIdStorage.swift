//
//  TRPActivityCatalogIdStorage.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Typed catalogue code (`218169¬CVT`) of each looked-up product, kept per provider number and bare
/// product code. Every product has its own key, so parallel lookups do not overwrite each other.
struct TRPActivityCatalogIdStorage {

    private static let keyPrefix = "trp_activity_catalog_id_"

    static func key(providerId: Int, productCode: String) -> String {
        return "\(keyPrefix)\(providerId)_\(productCode)"
    }

    static func typedCode(providerId: Int, productCode: String, defaults: UserDefaults = .standard) -> String? {
        return defaults.string(forKey: key(providerId: providerId, productCode: productCode))
    }

    /// Keeps the typed code `product` carries for `requestedCode`; the latest typed answer wins. An answer
    /// without a type, or for another product, leaves the stored code as it is.
    static func store(_ product: TRPTourProduct,
                      requestedCode: String,
                      providerId: Int,
                      defaults: UserDefaults = .standard) {
        guard let typedCode = TRPActivityIdFormat.typedCode(for: requestedCode,
                                                            productId: product.productId,
                                                            id: product.id) else { return }
        defaults.set(typedCode, forKey: key(providerId: providerId, productCode: requestedCode.trp_activityMatchKey()))
    }
}
