import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

/// Which trip cities a trip day belongs to, read from the destination items.
@Suite("Trip Day City Resolver Tests")
struct TripDayCityResolverTests {

    private let barcelona = TRPCity(id: 109, name: "Barcelona", coordinate: TRPLocation(lat: 41.38, lon: 2.17))
    private let madrid = TRPCity(id: 308, name: "Madrid", coordinate: TRPLocation(lat: 40.41, lon: -3.70))
    private let day = CityDayClock.tripDay(fromYMD: "2027-02-10")!

    private func item(cityId: Int?, dates: [String]?) -> TRPSegmentDestinationItem {
        TRPSegmentDestinationItem(title: "City", coordinate: "0,0", cityId: cityId, dates: dates)
    }

    @Test func cityIdMapsTheDayToItsCity() {
        let items = [item(cityId: 308, dates: ["2027-02-10"]), item(cityId: 109, dates: ["2027-02-11"])]
        let result = TripDayCityResolver.cities(on: day, destinationItems: items, cities: [barcelona, madrid])
        #expect(result.mapped.map(\.id) == [308])
        #expect(result.other.map(\.id) == [109])
    }

    @Test func severalItemsOnTheSameDayMapEveryCityInTripOrder() {
        let items = [item(cityId: 308, dates: ["2027-02-10"]), item(cityId: 109, dates: ["2027-02-10"])]
        let result = TripDayCityResolver.cities(on: day, destinationItems: items, cities: [barcelona, madrid])
        #expect(result.mapped.map(\.id) == [109, 308])
        #expect(result.other.isEmpty)
    }

    @Test func noDestinationItemsPutsEveryCityInOther() {
        let result = TripDayCityResolver.cities(on: day, destinationItems: [], cities: [barcelona, madrid])
        #expect(result.mapped.isEmpty)
        #expect(result.other.map(\.id) == [109, 308])
    }

    @Test func noItemListingTheDayPutsEveryCityInOther() {
        let items = [item(cityId: 308, dates: ["2027-02-12"])]
        let result = TripDayCityResolver.cities(on: day, destinationItems: items, cities: [barcelona, madrid])
        #expect(result.mapped.isEmpty)
        #expect(result.other.map(\.id) == [109, 308])
    }

    @Test func itemsWithoutDatesDoNotMapAnyCity() {
        let items = [item(cityId: 308, dates: nil)]
        let result = TripDayCityResolver.cities(on: day, destinationItems: items, cities: [barcelona, madrid])
        #expect(result.mapped.isEmpty)
    }

    @Test func mappedCityIdUnknownToTheTripCitiesMapsNothing() {
        let items = [item(cityId: 999, dates: ["2027-02-10"])]
        let result = TripDayCityResolver.cities(on: day, destinationItems: items, cities: [barcelona, madrid])
        #expect(result.mapped.isEmpty)
        #expect(result.other.map(\.id) == [109, 308])
    }

    @Test func plannedCityIsTheFirstMappedCity() {
        let items = [item(cityId: 308, dates: ["2027-02-10"])]
        let planned = TripDayCityResolver.plannedCity(on: day, destinationItems: items, cities: [barcelona, madrid])
        #expect(planned?.id == 308)
    }

    @Test func plannedCityFallsBackToTheFirstCityWithoutAMapping() {
        let planned = TripDayCityResolver.plannedCity(on: day, destinationItems: [], cities: [barcelona, madrid])
        #expect(planned?.id == 109)
    }

    @Test func plannedCityIsNilWithoutCities() {
        #expect(TripDayCityResolver.plannedCity(on: day, destinationItems: [], cities: []) == nil)
    }

    @Test func coordinateParsesLatLon() {
        let location = TripDayCityResolver.coordinate(from: "41.5, -2.25")
        #expect(location.lat == 41.5)
        #expect(location.lon == -2.25)
    }

    @Test(arguments: ["", "41.5", "a,b", "41.5;2.1"])
    func malformedCoordinateIsZero(_ text: String) {
        let location = TripDayCityResolver.coordinate(from: text)
        #expect(location.lat == 0)
        #expect(location.lon == 0)
    }
}
