//
//  TRPPlaceSearchArea.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation
import TRPFoundationKit

/// The box a place autocomplete search is restricted to: the city box grown by `paddingKm` on every
/// side, or a box of `centerFallbackRadiusKm` around the city center when the city box is unusable.
enum TRPPlaceSearchArea {

    static let paddingKm = 0.0
    static let centerFallbackRadiusKm = 50.0
    static let kmPerDegree = 111.0
    static let minimumLatitudeCosine = 0.01

    /// Grows a usable city box by `paddingKm`. When the box is missing, invalid or collapsed (zero area),
    /// builds one of `centerFallbackRadiusKm` around `center`; a collapsed box without a usable center is
    /// grown by that radius instead, so a zero-area box is never returned. Returns nil when neither a
    /// box nor a usable center is known.
    /// The two corners may be given in either order and their names are not trusted: latitudes are
    /// ordered by value and longitudes follow `longitudeSpan`. A corner with a non-finite or
    /// out-of-range value counts as missing. In the result west may be greater than east, meaning the
    /// box crosses the 180th meridian; a box wider than 180 degrees after padding spans -180 to 180.
    static func expandedBox(southWest: TRPLocation?,
                            northEast: TRPLocation?,
                            center: TRPLocation?,
                            paddingKm: Double = TRPPlaceSearchArea.paddingKm) -> (southWest: TRPLocation, northEast: TRPLocation)? {
        var collapsedBox: (south: Double, west: Double, north: Double, east: Double)?
        if let first = southWest, let second = northEast, isValid(first), isValid(second) {
            let span = longitudeSpan(first, second)
            let south = min(first.lat, second.lat)
            let north = max(first.lat, second.lat)
            if !isCollapsed(south: south, west: span.west, north: north, east: span.east) {
                return padded(south: south, west: span.west, north: north, east: span.east, padKm: paddingKm)
            }
            collapsedBox = (south, span.west, north, span.east)
        }
        if let center = center, isValid(center) {
            return padded(south: center.lat, west: center.lon, north: center.lat, east: center.lon,
                          padKm: centerFallbackRadiusKm)
        }
        if let box = collapsedBox {
            return padded(south: box.south, west: box.west, north: box.north, east: box.east,
                          padKm: centerFallbackRadiusKm)
        }
        return nil
    }

    /// West and east edge of the shorter arc between the longitudes of two opposite corners.
    /// A -180/180 pair spans every longitude (-180, 180); otherwise 180 is the same meridian as -180.
    /// The longitude of the southern corner is the west candidate (the smaller longitude when both
    /// latitudes are equal); an arc of exactly 180 degrees keeps that candidate as west.
    static func longitudeSpan(_ first: TRPLocation, _ second: TRPLocation) -> (west: Double, east: Double) {
        if isFullLongitudePair(first.lon, second.lon) {
            return (-180, 180)
        }
        let firstLongitude = sameMeridian(first.lon)
        let secondLongitude = sameMeridian(second.lon)
        let firstIsSouthern = first.lat < second.lat || (first.lat == second.lat && firstLongitude <= secondLongitude)
        let westCandidate = firstIsSouthern ? firstLongitude : secondLongitude
        let eastCandidate = firstIsSouthern ? secondLongitude : firstLongitude
        if eastwardDistance(from: westCandidate, to: eastCandidate) <= 180 {
            return (westCandidate, eastCandidate)
        }
        return (eastCandidate, westCandidate)
    }

    /// Degrees travelled eastward from `west` to reach `east`, in [0, 360]. The result is 360 only when
    /// `east` is a few ulps west of `west`, so the shorter arc between them runs the other way.
    static func eastwardDistance(from west: Double, to east: Double) -> Double {
        let distance = (east - west).truncatingRemainder(dividingBy: 360)
        return distance < 0 ? distance + 360 : distance
    }

    private static func isFullLongitudePair(_ first: Double, _ second: Double) -> Bool {
        return (first == -180 && second == 180) || (first == 180 && second == -180)
    }

    private static func sameMeridian(_ longitude: Double) -> Double {
        return longitude == 180 ? -180 : longitude
    }

    private static func isValid(_ location: TRPLocation) -> Bool {
        return location.lat.isFinite && location.lon.isFinite
            && (-90...90).contains(location.lat) && (-180...180).contains(location.lon)
    }

    /// True when the box has no height or no width, so it would restrict a search to nothing.
    private static func isCollapsed(south: Double, west: Double, north: Double, east: Double) -> Bool {
        return south == north || (!isFullLongitudePair(west, east) && eastwardDistance(from: west, to: east) == 0)
    }

    private static func padded(south: Double,
                               west: Double,
                               north: Double,
                               east: Double,
                               padKm: Double) -> (southWest: TRPLocation, northEast: TRPLocation) {
        let latitudePad = padKm / kmPerDegree
        let middleLatitude = (south + north) / 2
        let latitudeCosine = max(cos(middleLatitude * .pi / 180), minimumLatitudeCosine)
        let longitudePad = padKm / (kmPerDegree * latitudeCosine)
        let paddedSouth = clamp(south - latitudePad, limit: 90)
        let paddedNorth = clamp(north + latitudePad, limit: 90)
        let paddedWest = wrapLongitude(west - longitudePad)
        let paddedEast = wrapLongitude(east + longitudePad)
        if isFullLongitudePair(west, east)
            || eastwardDistance(from: west, to: east) + 2 * longitudePad > 180
            || eastwardDistance(from: paddedWest, to: paddedEast) > 180 {
            return (TRPLocation(lat: paddedSouth, lon: -180), TRPLocation(lat: paddedNorth, lon: 180))
        }
        return (TRPLocation(lat: paddedSouth, lon: paddedWest),
                TRPLocation(lat: paddedNorth, lon: paddedEast))
    }

    private static func clamp(_ value: Double, limit: Double) -> Double {
        return min(max(value, -limit), limit)
    }

    private static func wrapLongitude(_ value: Double) -> Double {
        if (-180...180).contains(value) {
            return value
        }
        let shifted = (value + 180).truncatingRemainder(dividingBy: 360)
        return (shifted < 0 ? shifted + 360 : shifted) - 180
    }
}
