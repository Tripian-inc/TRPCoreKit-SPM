//
//  AddPlanListingAddedMatcher.swift
//  TRPCoreKit
//

import Foundation

/// Decides whether a listing row is already planned on any trip day, from the "yyyy-MM-dd" → ids maps the listings hold.
enum AddPlanListingAddedMatcher {

    /// Activities match on `trp_activityMatchKey()`, so provider/city prefixes do not matter.
    static func isActivityPlanned(productId: String, in idsByDay: [String: [String]]) -> Bool {
        let target = productId.trp_activityMatchKey()
        return idsByDay.values.contains { ids in
            ids.contains { $0.trp_activityMatchKey() == target }
        }
    }

    static func isPoiPlanned(poiId: String, in idsByDay: [String: [String]]) -> Bool {
        return idsByDay.values.contains { $0.contains(poiId) }
    }
}
