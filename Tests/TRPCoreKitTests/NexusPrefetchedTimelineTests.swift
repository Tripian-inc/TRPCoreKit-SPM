import Foundation
import Testing
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// Prefetched-timeline paths of the trip-hash-only view model and the My Plans list.
@Suite("Nexus Prefetched Timeline Tests")
struct NexusPrefetchedTimelineTests {

    private func makeTimeline(_ hash: String = "hash-1") -> TRPTimeline {
        let city = TRPCity(id: 1, name: "City1", coordinate: TRPLocation(lat: 1, lon: 2))
        return TRPTimeline(id: 1, tripHash: hash, tripProfile: TRPTimelineProfile(), city: city, plans: [], segments: nil)
    }

    private final class Delegate: ViewModelDelegate {
        var hidden: [LottieLoaderPresentation] = []
        var loaded: [Bool] = []
        func viewModel(dataLoaded: Bool) { loaded.append(dataLoaded) }
        func viewModel(hideLottie presentation: LottieLoaderPresentation, completion: (() -> Void)?) {
            hidden.append(presentation)
            completion?()
        }
    }

    @Test("The initializer stores the prefetched timeline")
    func testInitStoresPrefetched() {
        let viewModel = TRPTimelineItineraryViewModel(tripHash: "hash-1", prefetchedTimeline: makeTimeline())
        #expect(viewModel.pendingPrefetchedTimeline?.tripHash == "hash-1")
        #expect(viewModel.pendingInitialTripHash == "hash-1")
    }

    @Test("existingTripViewModel passes the prefetched timeline through")
    func testExistingTripViewModelPassesThrough() {
        let viewModel = TRPSDKCoordinater.existingTripViewModel(tripHash: "hash-1", prefetchedTimeline: makeTimeline())
        #expect(viewModel.pendingPrefetchedTimeline?.tripHash == "hash-1")
    }

    @Test("A prefetched timeline of the same hash is applied synchronously and consumed")
    func testLoadInitialAppliesPrefetched() {
        let viewModel = TRPTimelineItineraryViewModel(tripHash: "hash-1", prefetchedTimeline: makeTimeline())
        viewModel.loadInitialTimelineIfNeeded()
        #expect(viewModel.timeline?.tripHash == "hash-1")
        #expect(viewModel.pendingInitialTripHash == nil)
        #expect(viewModel.pendingPrefetchedTimeline == nil)
    }

    @Test("showTrips sets the trips and notifies the delegate without a request")
    func testShowTripsNotifiesDelegate() {
        let viewModel = NexusMyPlansViewModel()
        let delegate = Delegate()
        viewModel.delegate = delegate
        viewModel.showTrips([makeTimeline("hash-1"), makeTimeline("hash-2")])
        #expect(viewModel.numberOfTrips == 2)
        #expect(delegate.hidden == [.fullScreen])
        #expect(delegate.loaded == [true])
    }
}
