import Foundation
import Testing
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

private let cancunBoundary = [21.00333, 21.22368, -86.97879, -86.71992]

private func cancunCity() throws -> TRPCity {
    let json = "{\"id\":1,\"name\":\"Cancun\",\"boundary\":[21.00333,21.22368,-86.97879,-86.71992]}"
    let model = try JSONDecoder().decode(TRPCityInfoModel.self, from: Data(json.utf8))
    return CityMapper().map(model)
}

@Suite("City Boundary Order Tests")
struct TRPCityBoundaryOrderTests {

    /// These fields must change together with the RestKit TRPGoogleAutoComplete locationrestriction string.
    @Test func cityMapperKeepsCrossLabelledCornersForLegacyAutocomplete() throws {
        let city = try cancunCity()
        let southWestField = try #require(city.boundarySouthWest)
        let northEastField = try #require(city.boundaryNorthEast)
        #expect(southWestField.lat == cancunBoundary[1])
        #expect(southWestField.lon == cancunBoundary[3])
        #expect(northEastField.lat == cancunBoundary[0])
        #expect(northEastField.lon == cancunBoundary[2])
    }

    @Test func cityBoundaryGivesGeographicallyCorrectSearchArea() throws {
        let city = try cancunCity()
        let box = try #require(TRPPlaceSearchArea.expandedBox(southWest: city.boundarySouthWest,
                                                              northEast: city.boundaryNorthEast,
                                                              center: nil))
        let latPad = TRPPlaceSearchArea.paddingKm / TRPPlaceSearchArea.kmPerDegree
        let middleLatitude = (cancunBoundary[0] + cancunBoundary[1]) / 2
        let lonPad = TRPPlaceSearchArea.paddingKm / (TRPPlaceSearchArea.kmPerDegree * cos(middleLatitude * .pi / 180))

        #expect(box.southWest.lat < box.northEast.lat)
        #expect(box.southWest.lon < box.northEast.lon)
        #expect(abs(box.southWest.lat - (cancunBoundary[0] - latPad)) < 1e-9)
        #expect(abs(box.northEast.lat - (cancunBoundary[1] + latPad)) < 1e-9)
        #expect(abs(box.southWest.lon - (cancunBoundary[2] - lonPad)) < 1e-9)
        #expect(abs(box.northEast.lon - (cancunBoundary[3] + lonPad)) < 1e-9)
    }
}
