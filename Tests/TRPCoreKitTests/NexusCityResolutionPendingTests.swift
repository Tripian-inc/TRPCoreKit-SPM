import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

/// Items whose city resolution is pending never create, re-time or re-add segments and suspend city-based removal.
@Suite("Nexus City Resolution Pending Tests")
struct NexusCityResolutionPendingTests {

    private func city(_ id: Int) -> TRPCity {
        TRPCity(id: id, name: "City\(id)", coordinate: TRPLocation(lat: 1, lon: 2))
    }

    private func tripItem(activityId: String, cityId: Int?, start: String, end: String? = nil,
                          pending: Bool = false) -> TRPSegmentActivityItem {
        var item = TRPSegmentActivityItem(activityId: activityId, bookingId: nil, title: "Tour", imageUrl: nil,
                                          description: nil, startDatetime: start, endDatetime: end ?? start,
                                          coordinate: TRPLocation(lat: 0, lon: 0), cancellation: nil,
                                          adultCount: 2, childCount: 0, cityId: cityId, isNoLocation: true)
        item.isCityResolutionPending = pending
        return item
    }

    private func bookedSegment(activityId: String, cityId: Int, start: String) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = .bookedActivity
        segment.cityId = cityId
        segment.city = city(cityId)
        segment.startDate = start
        segment.endDate = start
        segment.additionalData = tripItem(activityId: activityId, cityId: cityId, start: start)
        return segment
    }

    private func timeline(segments: [TRPTimelineSegment]) -> TRPTimeline {
        let profile = TRPTimelineProfile()
        profile.segments = segments
        return TRPTimeline(id: 1, tripHash: "hash-1", tripProfile: profile, city: city(1), plans: [], segments: nil)
    }

    private func itinerary(items: [TRPSegmentActivityItem], cityIds: [Int] = [1]) -> TRPItineraryWithActivities {
        TRPItineraryWithActivities(
            tripName: nil, startDatetime: "2026-07-01 00:00", endDatetime: "2026-07-10 23:59",
            uniqueId: "", tripianHash: nil,
            destinationItems: cityIds.map { TRPSegmentDestinationItem(title: "City\($0)", coordinate: "1,2", cityId: $0, dates: nil) },
            favouriteItems: nil, tripItems: items)
    }

    private func viewModel(_ itinerary: TRPItineraryWithActivities) -> TRPTimelineItineraryViewModel {
        let viewModel = TRPTimelineItineraryViewModel(tripHash: "hash-1")
        viewModel.itineraryModel = itinerary
        return viewModel
    }

    @Test("hasPendingCityResolution reflects any pending trip item")
    func testHasPendingFlag() {
        let normal = tripItem(activityId: "1", cityId: 1, start: "2026-07-02 10:00")
        let pending = tripItem(activityId: "2", cityId: nil, start: "2026-07-02 11:00", pending: true)
        #expect(itinerary(items: [normal]).hasPendingCityResolution == false)
        #expect(itinerary(items: [normal, pending]).hasPendingCityResolution == true)
    }

    @Test("Timeline profile creation makes no segment for a pending item")
    func testProfileSkipsPendingItem() {
        let normal = tripItem(activityId: "1", cityId: 1, start: "2026-07-02 10:00")
        let pending = tripItem(activityId: "2", cityId: nil, start: "2026-07-03 11:00", pending: true)
        let segments = itinerary(items: [normal, pending]).createTimelineProfileFromBookings().segments
        let activityIds = segments.compactMap { $0.additionalData?.activityId }
        #expect(activityIds == ["1"])
    }

    @Test("Time edits skip the pending item and still edit the resolved one")
    func testTimeEditsSkipPendingItem() {
        let normal = tripItem(activityId: "1", cityId: 1, start: "2026-07-02 12:00")
        let pending = tripItem(activityId: "2", cityId: nil, start: "2026-07-03 15:00", pending: true)
        let storedNormal = bookedSegment(activityId: "1", cityId: 1, start: "2026-07-02 10:00")
        let storedPending = bookedSegment(activityId: "2", cityId: 1, start: "2026-07-03 09:00")
        let itinerary = itinerary(items: [normal, pending])

        let edits = viewModel(itinerary).bookedActivityTimeEdits(
            in: timeline(segments: [storedNormal, storedPending]), itinerary: itinerary)

        #expect(edits.count == 1)
        #expect(edits.first?.additionalData?.activityId == "1")
        #expect(edits.first?.startDate == "2026-07-02 12:00")
    }

    @Test("Time edits still re-time a resolved item when nothing is pending")
    func testTimeEditsWithoutPending() {
        let normal = tripItem(activityId: "1", cityId: 1, start: "2026-07-02 12:00")
        let stored = bookedSegment(activityId: "1", cityId: 1, start: "2026-07-02 10:00")
        let itinerary = itinerary(items: [normal])

        let edits = viewModel(itinerary).bookedActivityTimeEdits(in: timeline(segments: [stored]), itinerary: itinerary)

        #expect(edits.count == 1)
    }

    @Test("Missing items exclude the pending one")
    func testMissingItemsExcludePending() {
        let normal = tripItem(activityId: "1", cityId: 1, start: "2026-07-02 10:00")
        let pending = tripItem(activityId: "2", cityId: nil, start: "2026-07-03 11:00", pending: true)
        let itinerary = itinerary(items: [normal, pending])

        let missing = viewModel(itinerary).missingBookedTripItems(in: timeline(segments: []), itinerary: itinerary)

        #expect(missing.map { $0.activityId } == ["1"])
    }

    @Test("Missing items are all returned when nothing is pending")
    func testMissingItemsWithoutPending() {
        let first = tripItem(activityId: "1", cityId: 1, start: "2026-07-02 10:00")
        let second = tripItem(activityId: "2", cityId: 1, start: "2026-07-03 11:00")
        let itinerary = itinerary(items: [first, second])

        let missing = viewModel(itinerary).missingBookedTripItems(in: timeline(segments: []), itinerary: itinerary)

        #expect(missing.map { $0.activityId } == ["1", "2"])
    }

    @Test("Removed-city collection returns nothing while a trip item is pending")
    func testRemovedCityGuardWhilePending() {
        let pending = tripItem(activityId: "2", cityId: nil, start: "2026-07-03 11:00", pending: true)
        let itinerary = itinerary(items: [pending])
        let foreign = bookedSegment(activityId: "9", cityId: 5, start: "2026-07-02 09:00")

        let candidates = viewModel(itinerary).collectSegmentsForRemovedCities(in: [foreign], itinerary: itinerary)

        #expect(candidates.isEmpty)
    }

    @Test("Removed-city collection still flags a removed city when nothing is pending")
    func testRemovedCityStillFlaggedWithoutPending() {
        let normal = tripItem(activityId: "1", cityId: 1, start: "2026-07-02 10:00")
        let itinerary = itinerary(items: [normal])
        let foreign = bookedSegment(activityId: "9", cityId: 5, start: "2026-07-02 09:00")

        let candidates = viewModel(itinerary).collectSegmentsForRemovedCities(in: [foreign], itinerary: itinerary)

        #expect(candidates.count == 1)
        #expect(candidates.first?.reason == .cityRemoved)
    }

    @Test("Pending guard does not touch the out-of-date-range rule")
    func testOutOfDateRangeUnaffectedByPending() {
        let pending = tripItem(activityId: "2", cityId: nil, start: "2026-07-03 11:00", pending: true)
        let itinerary = itinerary(items: [pending])
        let outside = bookedSegment(activityId: "9", cityId: 1, start: "2030-01-01 09:00")

        let candidates = viewModel(itinerary).collectSegmentsOutOfDateRange(in: [outside], itinerary: itinerary)

        #expect(candidates.count == 1)
        #expect(candidates.first?.reason == .outOfDateRange)
    }

    private func reservedSegment(activityId: String, cityId: Int, start: String) -> TRPTimelineSegment {
        let segment = bookedSegment(activityId: activityId, cityId: cityId, start: start)
        segment.segmentType = .reservedActivity
        return segment
    }

    @Test("A reserved segment paired with a pending booked item is not a removal candidate")
    func testReservedNowBookedSkipsPendingItem() {
        let pending = tripItem(activityId: "77", cityId: nil, start: "2026-07-02 10:00", pending: true)
        let itinerary = itinerary(items: [pending])
        let reserved = reservedSegment(activityId: "77", cityId: 1, start: "2026-07-02 10:00")

        let candidates = viewModel(itinerary).collectReservedNowBookedSegments(in: [reserved], itinerary: itinerary)

        #expect(candidates.isEmpty)
    }

    @Test("A pending booked item for a reserved product is not added as a missing item")
    func testPendingItemForReservedProductIsNotMissing() {
        let pending = tripItem(activityId: "77", cityId: nil, start: "2026-07-02 10:00", pending: true)
        let itinerary = itinerary(items: [pending])
        let reserved = reservedSegment(activityId: "77", cityId: 1, start: "2026-07-02 10:00")

        let missing = viewModel(itinerary).missingBookedTripItems(in: timeline(segments: [reserved]), itinerary: itinerary)

        #expect(missing.isEmpty)
    }

    @Test("A reserved segment paired with a resolved booked item is still a reservedNowBooked candidate")
    func testReservedNowBookedStillFlaggedWithoutPending() {
        let resolved = tripItem(activityId: "77", cityId: 1, start: "2026-07-02 10:00")
        let itinerary = itinerary(items: [resolved])
        let reserved = reservedSegment(activityId: "77", cityId: 1, start: "2026-07-02 10:00")

        let candidates = viewModel(itinerary).collectReservedNowBookedSegments(in: [reserved], itinerary: itinerary)

        #expect(candidates.count == 1)
        #expect(candidates.first?.reason == .reservedNowBooked)
    }

    @Test("With one pending and one resolved item of different products only the resolved one's reservation is removed")
    func testReservedNowBookedMixedPending() {
        let pending = tripItem(activityId: "77", cityId: nil, start: "2026-07-02 10:00", pending: true)
        let resolved = tripItem(activityId: "88", cityId: 1, start: "2026-07-03 10:00")
        let itinerary = itinerary(items: [pending, resolved])
        let reservedPending = reservedSegment(activityId: "77", cityId: 1, start: "2026-07-02 10:00")
        let reservedResolved = reservedSegment(activityId: "88", cityId: 1, start: "2026-07-03 10:00")

        let candidates = viewModel(itinerary).collectReservedNowBookedSegments(
            in: [reservedPending, reservedResolved], itinerary: itinerary)

        #expect(candidates.map { $0.index } == [1])
    }
}
