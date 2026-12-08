import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

private final class PoiListingDelegateSpy: AddPlanPOIListingViewModelDelegate {
    var errors: [Error] = []
    var createdCount = 0
    var preloaderCalls = 0

    func poisDidLoad() {}
    func segmentCreatedSuccessfully() { createdCount += 1 }
    func viewModel(dataLoaded: Bool) {}
    func viewModel(error: Error) { errors.append(error) }
    func viewModel(showPreloader: Bool) { preloaderCalls += 1 }
    func viewModel(showMessage: String, type: EvrAlertLevel) {}
}

/// The POI time-sheet refuses a start that is already past on the selected city's clock, before any request is made.
/// Only a clearly past day is used because the view model reads the real clock.
final class AddPlanPOIListingPastStartTests: XCTestCase {

    private func makeViewModel(day: Date?, hash: String? = "hash") -> (AddPlanPOIListingViewModel, PoiListingDelegateSpy) {
        var city = TRPCity(id: 0, name: "Bogota", coordinate: TRPLocation(lat: 4.7, lon: -74.1))
        city.timezone = "America/Bogota"
        var data = AddPlanData()
        data.selectedCity = city
        data.selectedDay = day
        data.tripHash = hash
        let viewModel = AddPlanPOIListingViewModel(planData: data, categoryType: .placesOfInterest)
        let spy = PoiListingDelegateSpy()
        viewModel.delegate = spy
        return (viewModel, spy)
    }

    private func samplePoi() -> TRPPoi {
        TRPTimelineMockData.getMockTimeline().plans!.flatMap { $0.steps }.first { $0.poi != nil }!.poi!
    }

    func testStartOnAPastCityDayIsRejectedWithStartInPast() {
        let (viewModel, spy) = makeViewModel(day: CityDayClock.tripDay(fromYMD: "2020-01-01"))

        viewModel.createManualPoiSegment(poi: samplePoi(), startTime: Date(), endTime: Date().addingTimeInterval(3600))

        XCTAssertEqual(spy.errors.count, 1)
        XCTAssertTrue(spy.errors.first is AddPlanStartInPastError)
        XCTAssertEqual(spy.createdCount, 0)
        XCTAssertEqual(spy.preloaderCalls, 0)
    }

    func testMissingTripHashStillReportsMissingDataBeforeTheTimeCheck() {
        let (viewModel, spy) = makeViewModel(day: CityDayClock.tripDay(fromYMD: "2020-01-01"), hash: nil)

        viewModel.createManualPoiSegment(poi: samplePoi(), startTime: Date(), endTime: Date().addingTimeInterval(3600))

        XCTAssertEqual(spy.errors.count, 1)
        XCTAssertFalse(spy.errors.first is AddPlanStartInPastError)
    }

    func testMissingSelectedDayReportsMissingData() {
        let (viewModel, spy) = makeViewModel(day: nil)

        viewModel.createManualPoiSegment(poi: samplePoi(), startTime: Date(), endTime: Date().addingTimeInterval(3600))

        XCTAssertEqual(spy.errors.count, 1)
        XCTAssertFalse(spy.errors.first is AddPlanStartInPastError)
    }
}
