import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private func assertNonZeroArea(_ box: (southWest: TRPLocation, northEast: TRPLocation)) {
    #expect(box.southWest.lat < box.northEast.lat)
    #expect(box.southWest.lon != box.northEast.lon)
}

@Suite("Place Search Area Default Padding Tests")
struct TRPPlaceSearchAreaDefaultPaddingTests {

    private let center = TRPLocation(lat: 41.0, lon: 29.0)
    private let radiusDegrees = TRPPlaceSearchArea.centerFallbackRadiusKm / TRPPlaceSearchArea.kmPerDegree

    @Test func defaultPaddingIsZero() {
        #expect(TRPPlaceSearchArea.paddingKm == 0)
        #expect(TRPPlaceSearchArea.centerFallbackRadiusKm == 50)
    }

    @Test func validBoxIsReturnedUnchanged() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 40, lon: 28), northEast: TRPLocation(lat: 42, lon: 30), center: center))
        #expect(box.southWest.lat == 40 && box.southWest.lon == 28)
        #expect(box.northEast.lat == 42 && box.northEast.lon == 30)
        assertNonZeroArea(box)
    }

    @Test func swappedCornersAreNormalizedWithoutPadding() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 42, lon: 30), northEast: TRPLocation(lat: 40, lon: 28), center: nil))
        #expect(box.southWest.lat == 40 && box.northEast.lat == 42)
        #expect(box.southWest.lon == 28 && box.northEast.lon == 30)
    }

    @Test func boxCrossingTheAntimeridianKeepsItsLongitudeSpan() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: -20, lon: 170), northEast: TRPLocation(lat: -10, lon: -170), center: nil))
        #expect(box.southWest.lon == 170 && box.northEast.lon == -170)
        assertNonZeroArea(box)
    }

    @Test func fullWorldLongitudeBoxIsNotCollapsed() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 40, lon: -180), northEast: TRPLocation(lat: 41, lon: 180), center: center))
        #expect(box.southWest.lon == -180 && box.northEast.lon == 180)
        #expect(box.southWest.lat == 40 && box.northEast.lat == 41)
    }

    @Test func missingBoxFallsBackToCenterPlusMinusRadius() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(southWest: nil, northEast: nil, center: center))
        #expect(abs(box.southWest.lat - (center.lat - radiusDegrees)) < 1e-9)
        #expect(abs(box.northEast.lat - (center.lat + radiusDegrees)) < 1e-9)
        let lonPad = radiusDegrees / cos(center.lat * .pi / 180)
        #expect(abs(box.southWest.lon - (center.lon - lonPad)) < 1e-9)
        #expect(abs(box.northEast.lon - (center.lon + lonPad)) < 1e-9)
        assertNonZeroArea(box)
    }

    @Test func boxWithOnlyOneCornerFallsBackToCenter() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 40, lon: 28), northEast: nil, center: center))
        #expect(abs(box.southWest.lat - (center.lat - radiusDegrees)) < 1e-9)
        assertNonZeroArea(box)
    }

    @Test func collapsedLatitudeBoxWithCenterFallsBackToCenter() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 40, lon: 28), northEast: TRPLocation(lat: 40, lon: 30), center: center))
        #expect(abs(box.southWest.lat - (center.lat - radiusDegrees)) < 1e-9)
        #expect(abs(box.northEast.lat - (center.lat + radiusDegrees)) < 1e-9)
        assertNonZeroArea(box)
    }

    @Test func collapsedLongitudeBoxWithCenterFallsBackToCenter() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 40, lon: 29), northEast: TRPLocation(lat: 42, lon: 29), center: center))
        #expect(abs(box.southWest.lat - (center.lat - radiusDegrees)) < 1e-9)
        assertNonZeroArea(box)
    }

    @Test func collapsedLatitudeBoxWithoutCenterIsGrownByTheRadius() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 40, lon: 28), northEast: TRPLocation(lat: 40, lon: 30), center: nil))
        #expect(abs(box.southWest.lat - (40 - radiusDegrees)) < 1e-9)
        #expect(abs(box.northEast.lat - (40 + radiusDegrees)) < 1e-9)
        #expect(box.southWest.lon < 28 && box.northEast.lon > 30)
        assertNonZeroArea(box)
    }

    @Test func collapsedLongitudeBoxWithoutCenterIsGrownByTheRadius() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 40, lon: 29), northEast: TRPLocation(lat: 42, lon: 29), center: nil))
        #expect(box.southWest.lon < 29 && box.northEast.lon > 29)
        #expect(box.southWest.lat < 40 && box.northEast.lat > 42)
        assertNonZeroArea(box)
    }

    @Test func singlePointBoxWithoutCenterIsGrownIntoAnArea() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 40, lon: 29), northEast: TRPLocation(lat: 40, lon: 29), center: nil))
        assertNonZeroArea(box)
    }

    @Test func missingBoxAndMissingCenterReturnsNil() {
        #expect(TRPPlaceSearchArea.expandedBox(southWest: nil, northEast: nil, center: nil) == nil)
    }

    @Test func missingBoxAndInvalidCenterReturnsNil() {
        let invalid = TRPLocation(lat: 95, lon: 29)
        #expect(TRPPlaceSearchArea.expandedBox(southWest: nil, northEast: nil, center: invalid) == nil)
    }
}
