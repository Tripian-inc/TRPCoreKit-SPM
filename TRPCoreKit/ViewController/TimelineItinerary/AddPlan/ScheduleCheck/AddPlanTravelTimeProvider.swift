//
//  AddPlanTravelTimeProvider.swift
//  TRPCoreKit
//

import Foundation
import TRPFoundationKit

/// Travel time between consecutive locations for the add-plan schedule check.
protocol AddPlanTravelTimeProviding: AnyObject {
    /// Seconds for each consecutive pair (`[i]` is `locations[i]` → `locations[i+1]`), or nil on failure. Completes on the main thread.
    func travelSeconds(between locations: [TRPLocation], completion: @escaping ([TimeInterval]?) -> Void)
    func cancel()
}

/// Travel times from the same Mapbox routing the timeline route separators use (walking, car from 1.5 km).
final class AddPlanMapboxTravelTimeProvider: AddPlanTravelTimeProviding {

    private let routeRequester = TRPMapboxRouteRequester()

    func travelSeconds(between locations: [TRPLocation], completion: @escaping ([TimeInterval]?) -> Void) {
        routeRequester.calculateStepRoutes(for: locations) { routes in
            completion(routes?.map { $0.travelSeconds })
        }
    }

    func cancel() {
        routeRequester.cancelAll()
    }
}
