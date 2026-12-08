//
//  TripDayCityResolver.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation
import TRPFoundationKit

/// Resolves which trip cities a trip day belongs to from the trip's destination items.
/// Shared by the timeline and the add-plan flow so both read a day's city from the same source.
enum TripDayCityResolver {

    /// Cities whose destination item lists `day`, then the remaining cities. Without any mapping for `day`,
    /// every city is returned in `other`.
    static func cities(on day: Date,
                       destinationItems: [TRPSegmentDestinationItem],
                       cities: [TRPCity]) -> (mapped: [TRPCity], other: [TRPCity]) {
        guard !destinationItems.isEmpty else {
            return (mapped: [], other: cities)
        }

        let dayString = CityDayClock.dayKey(day)
        var mappedCityIds = Set<Int>()
        for item in destinationItems {
            guard let dates = item.dates, dates.contains(dayString) else { continue }

            if let cityId = item.cityId, cityId > 0 {
                mappedCityIds.insert(cityId)
                continue
            }

            if let city = TRPCityCache.shared.getCityByCoordinate(coordinate(from: item.coordinate)) {
                mappedCityIds.insert(city.id)
            }
        }

        guard !mappedCityIds.isEmpty else {
            return (mapped: [], other: cities)
        }

        var mapped: [TRPCity] = []
        var other: [TRPCity] = []
        for city in cities {
            if mappedCityIds.contains(city.id) {
                mapped.append(city)
            } else {
                other.append(city)
            }
        }
        return (mapped: mapped, other: other)
    }

    /// The city whose clock decides `day`: the first city mapped to `day`, else the first trip city.
    static func plannedCity(on day: Date,
                            destinationItems: [TRPSegmentDestinationItem],
                            cities: [TRPCity]) -> TRPCity? {
        return self.cities(on: day, destinationItems: destinationItems, cities: cities).mapped.first ?? cities.first
    }

    /// "lat,lon" → location; (0, 0) when malformed.
    static func coordinate(from coordinateString: String) -> TRPLocation {
        let parts = coordinateString.components(separatedBy: ",")
        guard parts.count >= 2,
              let lat = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let lon = Double(parts[1].trimmingCharacters(in: .whitespaces)) else {
            return TRPLocation(lat: 0, lon: 0)
        }
        return TRPLocation(lat: lat, lon: lon)
    }
}
