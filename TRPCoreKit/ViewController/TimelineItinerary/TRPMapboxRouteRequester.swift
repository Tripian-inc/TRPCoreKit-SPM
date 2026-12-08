//
//  TRPMapboxRouteRequester.swift
//  TRPCoreKit
//

import Foundation
import TRPFoundationKit
import MapboxDirections

/// Mapbox directions requests shared by the timeline route separators and the add-plan schedule check.
/// Keeps every in-flight calculator alive until its completion runs; completions are always delivered on the main thread.
final class TRPMapboxRouteRequester {

    private var activeCalculators: [TRPRouteCalculator] = []

    func requestRoute(for locations: [TRPLocation],
                      profile: TRPRouteCalculator.DirectionProfile = .walking,
                      completion: @escaping (Route?, Error?) -> Void) {
        guard locations.count > 1 else {
            completion(nil, nil)
            return
        }

        guard let accessToken = TRPApiKeyController.getKey(TRPApiKeys.mglMapboxAccessToken) else {
            completion(nil, NSError(domain: "MapBox", code: -1, userInfo: [NSLocalizedDescriptionKey: "MapBox access token not found"]))
            return
        }

        let calculator = TRPRouteCalculator(providerApiKey: accessToken, wayPoints: locations, dailyPlanId: 0, profile: profile)
        activeCalculators.append(calculator)
        calculator.calculateRoute { [weak self] route, error, _, _ in
            DispatchQueue.main.async {
                self?.activeCalculators.removeAll { $0 === calculator }
                completion(route, error)
            }
        }
    }

    /// Routes each consecutive pair in `locations`: every pair is walked first, and pairs whose walking
    /// distance reaches `TRPStepRouteInfo.walkingThresholdMeters` are re-routed by car in a second request.
    /// Completes on the main thread with one entry per pair (`legs[i]` is `locations[i]` → `locations[i+1]`),
    /// or nil when the walking request fails.
    func calculateStepRoutes(for locations: [TRPLocation], completion: @escaping ([TRPStepRouteInfo]?) -> Void) {
        requestRoute(for: locations, profile: .walking) { [weak self] walkingRoute, _ in
            guard let self = self, let walkingLegs = walkingRoute?.legs else {
                completion(nil)
                return
            }

            let needsDriving = walkingLegs.contains { $0.distance >= TRPStepRouteInfo.walkingThresholdMeters }
            guard needsDriving else {
                completion(walkingLegs.map { TRPStepRouteInfo(leg: $0, isWalking: true) })
                return
            }

            self.requestRoute(for: locations, profile: .automobile) { drivingRoute, _ in
                let routes = walkingLegs.enumerated().map { index, walkingLeg -> TRPStepRouteInfo in
                    guard walkingLeg.distance >= TRPStepRouteInfo.walkingThresholdMeters else {
                        return TRPStepRouteInfo(leg: walkingLeg, isWalking: true)
                    }
                    guard let drivingLeg = drivingRoute?.legs[safe: index] else {
                        return TRPStepRouteInfo.estimatedDriving(from: walkingLeg)
                    }
                    return TRPStepRouteInfo(leg: drivingLeg, isWalking: false)
                }
                completion(routes)
            }
        }
    }

    /// Drops every in-flight calculator so their results are never delivered.
    func cancelAll() {
        activeCalculators.removeAll()
    }
}
