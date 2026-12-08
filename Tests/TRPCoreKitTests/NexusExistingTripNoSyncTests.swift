import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

/// Opening an existing trip from My Plans must be fetch-only: no itinerary, so reconcile never removes segments.
@Suite("Nexus Existing Trip No Sync Tests")
struct NexusExistingTripNoSyncTests {

    private func city(_ id: Int) -> TRPCity {
        TRPCity(id: id, name: "City\(id)", coordinate: TRPLocation(lat: 1, lon: 2))
    }

    private func bookedSegment(cityId: Int, start: String) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = .bookedActivity
        segment.cityId = cityId
        segment.city = city(cityId)
        segment.startDate = start
        return segment
    }

    private func timeline(segments: [TRPTimelineSegment]) -> TRPTimeline {
        let profile = TRPTimelineProfile()
        profile.segments = segments
        return TRPTimeline(id: 1, tripHash: "hash-1", tripProfile: profile, city: city(1), plans: [], segments: nil)
    }

    @Test("Existing trip view model is fetch-only")
    func testExistingTripViewModelIsFetchOnly() {
        let viewModel = TRPSDKCoordinater.existingTripViewModel(tripHash: "hash-1")
        #expect(viewModel.itineraryModel == nil)
        #expect(viewModel.destinationItems.isEmpty)
        #expect(viewModel.pendingInitialTripHash == "hash-1")
    }

    @Test("Reconcile on an existing trip removes no segment")
    func testReconcileOnExistingTripKeepsSegments() async {
        let viewModel = TRPSDKCoordinater.existingTripViewModel(tripHash: "hash-1")
        let segments = [bookedSegment(cityId: 5, start: "2020-01-01 09:00"),
                        bookedSegment(cityId: 6, start: "2031-01-01 09:00")]
        viewModel.timeline = timeline(segments: segments)

        await withCheckedContinuation { continuation in
            viewModel.reconcileSegmentsWithItinerary { _ in continuation.resume() }
        }

        #expect(viewModel.timeline?.tripProfile?.segments.count == 2)
    }

    @Test("A normal itinerary still flags a segment of a removed city as cityRemoved")
    func testNormalPathStillFlagsRemovedCity() {
        let itinerary = TRPItineraryWithActivities(
            tripName: nil, startDatetime: "2026-07-01 00:00", endDatetime: "2026-07-10 23:59",
            uniqueId: "", tripianHash: nil,
            destinationItems: [TRPSegmentDestinationItem(title: "City1", coordinate: "1,2", cityId: 1, dates: nil)],
            favouriteItems: nil, tripItems: nil)
        let viewModel = TRPTimelineItineraryViewModel(tripHash: "hash-1")
        viewModel.itineraryModel = itinerary
        let kept = bookedSegment(cityId: 1, start: "2026-07-02 09:00")
        let removed = bookedSegment(cityId: 5, start: "2026-07-02 09:00")

        let candidates = viewModel.collectSegmentsForRemovedCities(in: [kept, removed], itinerary: itinerary)

        #expect(candidates.count == 1)
        #expect(candidates.first?.index == 1)
        #expect(candidates.first?.reason == .cityRemoved)
    }
}
