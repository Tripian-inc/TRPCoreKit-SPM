import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private let latPad = 50.0 / 111.0

@Suite("Place Search Area Tests")
struct TRPPlaceSearchAreaTests {

    @Test func equatorBoxIsPaddedSymmetrically() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: -1, lon: 10), northEast: TRPLocation(lat: 1, lon: 12), center: nil, paddingKm: 50))
        #expect(abs(box.southWest.lat - (-1 - latPad)) < 1e-9)
        #expect(abs(box.northEast.lat - (1 + latPad)) < 1e-9)
        #expect(abs(box.southWest.lon - (10 - latPad)) < 1e-9)
        #expect(abs(box.northEast.lon - (12 + latPad)) < 1e-9)
    }

    @Test func highLatitudeWidensLongitudePad() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 69, lon: 10), northEast: TRPLocation(lat: 71, lon: 12), center: nil, paddingKm: 50))
        let expectedLngPad = 50.0 / (111.0 * cos(70.0 * .pi / 180))
        #expect(abs(box.southWest.lon - (10 - expectedLngPad)) < 1e-9)
        #expect(abs(box.northEast.lon - (12 + expectedLngPad)) < 1e-9)
        #expect(expectedLngPad > latPad * 2)
    }

    @Test func latitudeIsClampedNearPoles() throws {
        let north = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 89.9, lon: 0), northEast: TRPLocation(lat: 89.99, lon: 1), center: nil, paddingKm: 50))
        #expect(north.northEast.lat == 90)
        let south = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: -89.99, lon: 0), northEast: TRPLocation(lat: -89.9, lon: 1), center: nil, paddingKm: 50))
        #expect(south.southWest.lat == -90)
    }

    @Test func nearPoleCrossingBoxWrapsWithCosineFloorPad() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 89.9, lon: -179.9), northEast: TRPLocation(lat: 90, lon: 179.9), center: nil, paddingKm: 50))
        #expect(abs(box.southWest.lat - 89.44954954954955) < 1e-9)
        #expect(box.northEast.lat == 90)
        #expect(abs(box.southWest.lon - 134.85495495495496) < 1e-9)
        #expect(abs(box.northEast.lon - (-134.85495495495496)) < 1e-9)
    }

    @Test func centerOnlyBuildsBoxAroundCenter() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: nil, northEast: nil, center: TRPLocation(lat: 0, lon: 20)))
        #expect(abs(box.southWest.lat + latPad) < 1e-9)
        #expect(abs(box.northEast.lat - latPad) < 1e-9)
        #expect(abs(box.southWest.lon - (20 - latPad)) < 1e-9)
        #expect(abs(box.northEast.lon - (20 + latPad)) < 1e-9)
    }

    @Test func partialBoxFallsBackToCenter() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 0, lon: 0), northEast: nil, center: TRPLocation(lat: 0, lon: 20)))
        #expect(abs(box.southWest.lon - (20 - latPad)) < 1e-9)
    }

    @Test func partialBoxWithoutCenterIsNil() {
        #expect(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 0, lon: 0), northEast: nil, center: nil, paddingKm: 50) == nil)
    }

    @Test func nothingGivenIsNil() {
        #expect(TRPPlaceSearchArea.expandedBox(southWest: nil, northEast: nil, center: nil, paddingKm: 50) == nil)
    }

    @Test func invertedCityMapperCornersGiveSameBoxAsCorrectCorners() throws {
        let correct = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 41.0, lon: 28.8), northEast: TRPLocation(lat: 41.2, lon: 29.1), center: nil, paddingKm: 50))
        let inverted = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 41.2, lon: 29.1), northEast: TRPLocation(lat: 41.0, lon: 28.8), center: nil, paddingKm: 50))
        #expect(correct.southWest.lat == inverted.southWest.lat)
        #expect(correct.southWest.lon == inverted.southWest.lon)
        #expect(correct.northEast.lat == inverted.northEast.lat)
        #expect(correct.northEast.lon == inverted.northEast.lon)
        #expect(inverted.southWest.lat < 41.0 && inverted.northEast.lat > 41.2)
        #expect(inverted.southWest.lon < 28.8 && inverted.northEast.lon > 29.1)
    }

    @Test func mixedCornerOrderIsNormalizedPerAxis() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 1, lon: 10), northEast: TRPLocation(lat: -1, lon: 12), center: nil, paddingKm: 50))
        #expect(abs(box.southWest.lat - (-1 - latPad)) < 1e-9)
        #expect(abs(box.northEast.lat - (1 + latPad)) < 1e-9)
        #expect(abs(box.southWest.lon - (10 - latPad)) < 1e-9)
        #expect(abs(box.northEast.lon - (12 + latPad)) < 1e-9)
    }

    private func lonPad(middleLatitude: Double) -> Double {
        return 50.0 / (111.0 * max(cos(middleLatitude * .pi / 180), 0.01))
    }

    private func boxes(_ a: TRPLocation, _ b: TRPLocation) throws -> [(southWest: TRPLocation, northEast: TRPLocation)] {
        let forward = try #require(TRPPlaceSearchArea.expandedBox(southWest: a, northEast: b, center: nil, paddingKm: 50))
        let backward = try #require(TRPPlaceSearchArea.expandedBox(southWest: b, northEast: a, center: nil, paddingKm: 50))
        return [forward, backward]
    }

    @Test func meridianCrossingBoxKeepsWestGreaterThanEastForEveryCornerAssignment() throws {
        let pad = lonPad(middleLatitude: -16.5)
        let trueSouthWest = TRPLocation(lat: -17, lon: 177)
        let trueNorthEast = TRPLocation(lat: -16, lon: -178)
        let cityMapperSouthWest = TRPLocation(lat: -16, lon: -178)
        let cityMapperNorthEast = TRPLocation(lat: -17, lon: 177)
        let results = try boxes(trueSouthWest, trueNorthEast) + boxes(cityMapperSouthWest, cityMapperNorthEast)
        #expect(results.count == 4)
        for box in results {
            #expect(abs(box.southWest.lat - (-17 - latPad)) < 1e-9)
            #expect(abs(box.northEast.lat - (-16 + latPad)) < 1e-9)
            #expect(abs(box.southWest.lon - (177 - pad)) < 1e-9)
            #expect(abs(box.northEast.lon - (-178 + pad)) < 1e-9)
            #expect(box.southWest.lon > box.northEast.lon)
        }
    }

    @Test func reversedOrderCancunBoundaryGivesOrderedPaddedBox() throws {
        let boundary = [21.00333, 21.22368, -86.97879, -86.71992]
        let labelledSouthWest = TRPLocation(lat: boundary[1], lon: boundary[3])
        let labelledNorthEast = TRPLocation(lat: boundary[0], lon: boundary[2])
        let pad = lonPad(middleLatitude: (boundary[0] + boundary[1]) / 2)
        for box in try boxes(labelledSouthWest, labelledNorthEast) {
            #expect(box.southWest.lat < box.northEast.lat)
            #expect(box.southWest.lon < box.northEast.lon)
            #expect(abs(box.southWest.lat - (boundary[0] - latPad)) < 1e-9)
            #expect(abs(box.northEast.lat - (boundary[1] + latPad)) < 1e-9)
            #expect(abs(box.southWest.lon - (boundary[2] - pad)) < 1e-9)
            #expect(abs(box.northEast.lon - (boundary[3] + pad)) < 1e-9)
        }
    }

    @Test func halfWorldArcKeepsSouthernCornerAsWestInEitherArgumentOrder() {
        let a = TRPLocation(lat: 10, lon: 0)
        let b = TRPLocation(lat: 11, lon: 180)
        for span in [TRPPlaceSearchArea.longitudeSpan(a, b), TRPPlaceSearchArea.longitudeSpan(b, a)] {
            #expect(span.west == 0)
            #expect(span.east == -180)
        }
        let c = TRPLocation(lat: 10, lon: 180)
        let d = TRPLocation(lat: 11, lon: 0)
        for span in [TRPPlaceSearchArea.longitudeSpan(c, d), TRPPlaceSearchArea.longitudeSpan(d, c)] {
            #expect(span.west == -180)
            #expect(span.east == 0)
        }
    }

    @Test func equalLatitudesPickSmallerLongitudeAsWestInEitherArgumentOrder() {
        let a = TRPLocation(lat: 10, lon: 90)
        let b = TRPLocation(lat: 10, lon: -90)
        for span in [TRPPlaceSearchArea.longitudeSpan(a, b), TRPPlaceSearchArea.longitudeSpan(b, a)] {
            #expect(span.west == -90)
            #expect(span.east == 90)
        }
    }

    @Test func halfWorldBoxesAreIdenticalWhenArgumentsAreSwapped() throws {
        let pairs = [(TRPLocation(lat: 10, lon: 0), TRPLocation(lat: 11, lon: 180)),
                     (TRPLocation(lat: 10, lon: 180), TRPLocation(lat: 11, lon: 0)),
                     (TRPLocation(lat: 10, lon: 90), TRPLocation(lat: 10, lon: -90))]
        for (a, b) in pairs {
            let results = try boxes(a, b)
            #expect(results[0].southWest.lat == results[1].southWest.lat)
            #expect(results[0].southWest.lon == results[1].southWest.lon)
            #expect(results[0].northEast.lat == results[1].northEast.lat)
            #expect(results[0].northEast.lon == results[1].northEast.lon)
        }
    }

    @Test func nonCrossingBoxNearMeridianWrapsEastPadToNegativeLongitude() throws {
        let pad = lonPad(middleLatitude: 10.5)
        for box in try boxes(TRPLocation(lat: 10, lon: 179.8), TRPLocation(lat: 11, lon: 179.9)) {
            #expect(abs(box.southWest.lon - (179.8 - pad)) < 1e-9)
            #expect(abs(box.northEast.lon - (179.9 + pad - 360)) < 1e-9)
            #expect(box.northEast.lon < 0)
        }
    }

    @Test func wideHighLatitudeBoxHitsCosineFloorAndBecomesFullWorld() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 89.9, lon: 0), northEast: TRPLocation(lat: 89.95, lon: 179), center: nil, paddingKm: 50))
        #expect(abs(box.southWest.lat - 89.44954954954955) < 1e-9)
        #expect(box.northEast.lat == 90)
        #expect(box.southWest.lon == -180)
        #expect(box.northEast.lon == 180)
    }

    @Test func eastwardDistanceHandlesMeridianCases() {
        #expect(TRPPlaceSearchArea.eastwardDistance(from: -180, to: 180) == 0)
        #expect(TRPPlaceSearchArea.eastwardDistance(from: 177, to: -178) == 5)
        #expect(TRPPlaceSearchArea.eastwardDistance(from: 0, to: 180) == 180)
        #expect(TRPPlaceSearchArea.eastwardDistance(from: 10, to: 5) == 355)
    }

    @Test func halfWorldBoxAtHighLatitudeBecomesFullWorldAfterPadding() throws {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: 89.9, lon: 0), northEast: TRPLocation(lat: 89.95, lon: 180), center: nil, paddingKm: 50))
        #expect(box.southWest.lon == -180)
        #expect(box.northEast.lon == 180)
    }

    @Test func invalidCornersCountAsMissingAndFallBackToCenter() throws {
        let valid = TRPLocation(lat: 5, lon: 5)
        let center = TRPLocation(lat: 0, lon: 20)
        let invalid = [TRPLocation(lat: .nan, lon: 0),
                       TRPLocation(lat: 0, lon: .nan),
                       TRPLocation(lat: .infinity, lon: 0),
                       TRPLocation(lat: 0, lon: -.infinity),
                       TRPLocation(lat: 90.5, lon: 0),
                       TRPLocation(lat: 0, lon: 180.5),
                       TRPLocation(lat: 0, lon: -181)]
        for bad in invalid {
            for (southWest, northEast) in [(bad, valid), (valid, bad), (bad, bad)] {
                let box = try #require(TRPPlaceSearchArea.expandedBox(southWest: southWest, northEast: northEast, center: center))
                #expect(abs(box.southWest.lat + latPad) < 1e-9)
                #expect(abs(box.northEast.lat - latPad) < 1e-9)
                #expect(abs(box.southWest.lon - (20 - latPad)) < 1e-9)
                #expect(abs(box.northEast.lon - (20 + latPad)) < 1e-9)
                #expect(TRPPlaceSearchArea.expandedBox(southWest: southWest, northEast: northEast, center: nil, paddingKm: 50) == nil)
            }
        }
    }

    @Test func invalidCenterAloneIsNil() {
        let invalid = [TRPLocation(lat: .nan, lon: 0), TRPLocation(lat: 0, lon: .infinity),
                       TRPLocation(lat: 91, lon: 0), TRPLocation(lat: 0, lon: 181)]
        for center in invalid {
            #expect(TRPPlaceSearchArea.expandedBox(southWest: nil, northEast: nil, center: center) == nil)
        }
    }

    @Test func invalidCornerAndInvalidCenterIsNil() {
        #expect(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: .nan, lon: 0), northEast: TRPLocation(lat: 1, lon: 1),
            center: TRPLocation(lat: 95, lon: 0)) == nil)
    }

    @Test func extremeButValidValuesAreAccepted() {
        #expect(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: -90, lon: -180), northEast: TRPLocation(lat: 90, lon: 180), center: nil, paddingKm: 50) != nil)
        #expect(TRPPlaceSearchArea.expandedBox(
            southWest: nil, northEast: nil, center: TRPLocation(lat: 90, lon: 180)) != nil)
        #expect(TRPPlaceSearchArea.expandedBox(
            southWest: nil, northEast: nil, center: TRPLocation(lat: -90, lon: -180)) != nil)
    }

    @Test func boxEndingOnTheMeridianTreatsItAsMinusOneEighty() {
        let a = TRPLocation(lat: 10, lon: 170)
        let b = TRPLocation(lat: 11, lon: 180)
        for span in [TRPPlaceSearchArea.longitudeSpan(a, b), TRPPlaceSearchArea.longitudeSpan(b, a)] {
            #expect(span.west == 170)
            #expect(span.east == -180)
        }
    }

    @Test func sameLongitudeTwiceGivesZeroWidth() {
        let a = TRPLocation(lat: 10, lon: 30)
        let b = TRPLocation(lat: 11, lon: 30)
        for span in [TRPPlaceSearchArea.longitudeSpan(a, b), TRPPlaceSearchArea.longitudeSpan(b, a)] {
            #expect(span.west == 30)
            #expect(span.east == 30)
        }
    }

    @Test func minusAndPlusOneEightyPairIsFullWorldInEitherOrder() throws {
        let a = TRPLocation(lat: 10, lon: -180)
        let b = TRPLocation(lat: 11, lon: 180)
        for span in [TRPPlaceSearchArea.longitudeSpan(a, b), TRPPlaceSearchArea.longitudeSpan(b, a)] {
            #expect(span.west == -180)
            #expect(span.east == 180)
        }
        for box in try boxes(a, b) {
            #expect(box.southWest.lon == -180)
            #expect(box.northEast.lon == 180)
            #expect(abs(box.southWest.lat - 9.54954954954955) < 1e-9)
            #expect(abs(box.northEast.lat - 11.45045045045045) < 1e-9)
        }
    }

    @Test func paddedWidthJustUnderHalfTheWorldKeepsTheBox() throws {
        for box in try boxes(TRPLocation(lat: -1, lon: 0), TRPLocation(lat: 1, lon: 179)) {
            #expect(abs(box.southWest.lon - (-0.45045045045045046)) < 1e-9)
            #expect(abs(box.northEast.lon - 179.45045045045045) < 1e-9)
            #expect(abs(box.southWest.lat - (-1.4504504504504505)) < 1e-9)
            #expect(abs(box.northEast.lat - 1.4504504504504505) < 1e-9)
        }
    }

    @Test func paddedWidthJustOverHalfTheWorldBecomesFullWorld() throws {
        for box in try boxes(TRPLocation(lat: -1, lon: 0), TRPLocation(lat: 1, lon: 179.2)) {
            #expect(box.southWest.lon == -180)
            #expect(box.northEast.lon == 180)
            #expect(abs(box.southWest.lat - (-1.4504504504504505)) < 1e-9)
            #expect(abs(box.northEast.lat - 1.4504504504504505) < 1e-9)
        }
    }

    @Test func exactlyHalfWorldBoundaryArraysGiveFullWorldAfterPadding() throws {
        let arrays: [[Double]] = [[11, 10, 0, 180], [11, 10, 180, 0], [10, 10, 90, -90]]
        let expectedSouth = [9.54954954954955, 9.54954954954955, 9.54954954954955]
        let expectedNorth = [11.45045045045045, 11.45045045045045, 10.45045045045045]
        for (index, boundary) in arrays.enumerated() {
            let box = try #require(TRPPlaceSearchArea.expandedBox(
                southWest: TRPLocation(lat: boundary[1], lon: boundary[3]),
                northEast: TRPLocation(lat: boundary[0], lon: boundary[2]),
                center: nil, paddingKm: 50))
            #expect(box.southWest.lon == -180)
            #expect(box.northEast.lon == 180)
            #expect(abs(box.southWest.lat - expectedSouth[index]) < 1e-9)
            #expect(abs(box.northEast.lat - expectedNorth[index]) < 1e-9)
        }
    }

    @Test func longitudesOneUlpApartSpanTheirTinyArcInEitherCornerOrder() {
        let x = 10.0
        let y = x.nextDown
        let a = TRPLocation(lat: 10, lon: x)
        let b = TRPLocation(lat: 11, lon: y)
        let c = TRPLocation(lat: 10, lon: y)
        let d = TRPLocation(lat: 11, lon: x)
        for span in [TRPPlaceSearchArea.longitudeSpan(a, b), TRPPlaceSearchArea.longitudeSpan(b, a),
                     TRPPlaceSearchArea.longitudeSpan(c, d), TRPPlaceSearchArea.longitudeSpan(d, c)] {
            #expect(span.west == y)
            #expect(span.east == x)
        }
    }

    @Test func eastwardDistanceToAnOneUlpWesterlyLongitudeIsAFullTurn() {
        let x = 10.0
        #expect(TRPPlaceSearchArea.eastwardDistance(from: x, to: x.nextDown) == 360)
        #expect(TRPPlaceSearchArea.eastwardDistance(from: x.nextDown, to: x) < 1e-9)
    }
}
