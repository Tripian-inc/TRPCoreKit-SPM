import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private final class RecordingRequests {
    struct Call {
        let southWest: TRPLocation?
        let northEast: TRPLocation?
        let completion: (Any?, NSError?) -> Void
    }
    var calls: [Call] = []

    var request: TRPLodgingFirstPlaceSearch.AutocompleteRequest {
        return { [self] _, _, southWest, northEast, _, completion in
            calls.append(Call(southWest: southWest, northEast: northEast, completion: completion))
        }
    }
}

private final class PreloaderSpy: StayAddressVMDelegate {
    var preloaderStates: [Bool] = []

    func viewModel(showPreloader: Bool) {
        preloaderStates.append(showPreloader)
    }

    func stayAddressVMSelectedPlace(id: String, location: TRPLocation, hotelAddress: String, name: String?) {}
}

private func drainMain() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.main.async { continuation.resume() }
    }
}

@Suite("Stay Address ViewModel Tests", .serialized)
struct TRPStayAddressViewModelTests {

    @Test func searchWithoutBoxOrCenterStillSearchesWithoutCornersAndClosesPreloader() async {
        let requests = RecordingRequests()
        let spy = PreloaderSpy()
        let viewModel = StayAddressViewModel(boundarySW: nil, boundaryNE: nil, cityCenter: nil, meetingPoint: nil,
                                             placeSearch: TRPLodgingFirstPlaceSearch(request: requests.request))
        viewModel.googleApiKey = "test-key"
        viewModel.delegate = spy
        viewModel.searchAddress(text: "hotel")
        #expect(requests.calls.count == 2)
        #expect(requests.calls.allSatisfy { $0.southWest == nil && $0.northEast == nil })
        #expect(spy.preloaderStates == [true])
        for call in requests.calls { call.completion(nil, nil) }
        await drainMain()
        #expect(spy.preloaderStates.last == false)
    }

    @Test func searchWithCityBoxPassesTheBoxUnpadded() async {
        let requests = RecordingRequests()
        let spy = PreloaderSpy()
        let viewModel = StayAddressViewModel(boundarySW: TRPLocation(lat: -1, lon: 10),
                                             boundaryNE: TRPLocation(lat: 1, lon: 12),
                                             cityCenter: nil, meetingPoint: nil,
                                             placeSearch: TRPLodgingFirstPlaceSearch(request: requests.request))
        viewModel.googleApiKey = "test-key"
        viewModel.delegate = spy
        viewModel.searchAddress(text: "hotel")
        #expect(requests.calls.count == 2)
        for call in requests.calls {
            #expect(call.southWest?.lat == -1)
            #expect(call.northEast?.lat == 1)
            #expect(call.southWest?.lon == 10)
            #expect(call.northEast?.lon == 12)
        }
        for call in requests.calls { call.completion(nil, nil) }
        await drainMain()
        #expect(spy.preloaderStates.last == false)
    }
}
