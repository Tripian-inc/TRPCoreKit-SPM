import XCTest
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// The `anchors` of the smart recommendation request after each way the view model comes to hold its segments.
/// Every trip has one day, 2026-07-02, with a booked and a reserved activity unless a test says otherwise.
final class TimelineAnchorFlowTests: XCTestCase {

    private let suite = "TimelineAnchorFlowTests"
    private let repository = F57ParkingRepository()
    private var savedTimeZone: TimeZone!
    private var savedProvider: TripianProvider!

    override func setUp() {
        super.setUp()
        savedTimeZone = NSTimeZone.default
        savedProvider = TRPCoreKit.shared.provider
        NSTimeZone.default = TimeZone(identifier: "Europe/Istanbul")!
        TRPCoreKit.shared.provider = .nexus
        repository.createEditResult = .success(false)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        NSTimeZone.default = savedTimeZone
        TRPCoreKit.shared.provider = savedProvider
        TRPTimelineRefreshState.shared.setIdle()
        super.tearDown()
    }

    private func booked(_ activityId: String = "BOOKED", hour: Int = 9) -> TRPTimelineSegment {
        F57.bookedActivity(activityId, start: at(hour), end: at(hour + 1))
    }

    private func reserved(_ activityId: String = "RESERVED", hour: Int = 11) -> TRPTimelineSegment {
        F57.manualActivity(activityId, start: at(hour), end: at(hour + 1))
    }

    private func at(_ hour: Int) -> String {
        String(format: "2026-07-02 %02d:00", hour)
    }

    private func host(_ activityId: String, hour: Int) -> TRPSegmentActivityItem {
        var item = F57.hostItem(activityId, start: at(hour), end: at(hour + 1))
        item.duration = 120
        return item
    }

    private func emptyModel() -> TRPTimelineItineraryViewModel {
        let model = TRPTimelineItineraryViewModel(timeline: nil)
        model.currentDate = F57.fixedNow
        model.timelineRepository = repository
        model.removedActivityExclusionDefaults = UserDefaults(suiteName: suite)!
        return model
    }

    private func model(_ timeline: TRPTimeline) -> TRPTimelineItineraryViewModel {
        F57.makeViewModel(timeline, repository: repository, defaultsSuite: suite)
    }

    /// The first load after the coordinator created the trip from `hostItems`.
    private func createdByCoordinator(server: [TRPTimelineSegment],
                                      hostItems: [TRPSegmentActivityItem]) -> TRPTimelineItineraryViewModel {
        let model = emptyModel()
        model.applyInitialTimeline(F57.timeline(server),
                                   mergeProfile: F57.itinerary(hostItems: hostItems).createTimelineProfileFromBookings())
        F57.spin { model.hasLoadedData }
        XCTAssertTrue(model.hasLoadedData)
        return model
    }

    private var planData: AddPlanData {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = NSTimeZone.default
        var data = AddPlanData()
        data.selectedCity = F57.city()
        data.startTime = calendar.date(from: DateComponents(year: 2026, month: 7, day: 2, hour: 9))
        data.endTime = calendar.date(from: DateComponents(year: 2026, month: 7, day: 2, hour: 22))
        data.startingPointLocation = F57.city().coordinate
        data.travelers = 2
        return data
    }

    private var smartRequests: [TRPCreateEditTimelineSegmentProfile] {
        repository.createdProfiles.filter { $0.smartRecommendation == true }
    }

    private func anchors(_ profile: TRPCreateEditTimelineSegmentProfile) throws -> [[String: Any]] {
        let settings = try XCTUnwrap(TimelineProfileMapper().makeTimelineSegmentSettings(editTimelineProfile: profile,
                                                                                        tripHash: F57.tripHash))
        let params = try XCTUnwrap(settings.getParameters())
        let data = try JSONSerialization.data(withJSONObject: params)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return body["anchors"] as? [[String: Any]] ?? []
    }

    private func sentIds(_ profile: TRPCreateEditTimelineSegmentProfile) throws -> [String] {
        try anchors(profile).compactMap { $0["activityId"] as? String }
    }

    /// Asks for a smart recommendation that nothing holds back and returns the activity ids it sends.
    private func requestedIds(_ model: TRPTimelineItineraryViewModel,
                              file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        let before = smartRequests.count
        model.createSmartRecommendationSegment(from: planData)
        XCTAssertEqual(smartRequests.count, before + 1, "request held back", file: file, line: line)
        return try sentIds(try XCTUnwrap(smartRequests.last, file: file, line: line))
    }

    func testAfterCoordinatorCreationBeforeAnyRefetchTheBookedAndReservedActivitiesAreSent() throws {
        let model = createdByCoordinator(server: [booked(), reserved()], hostItems: [host("BOOKED", hour: 9)])
        XCTAssertEqual(model.timeline?.segments?.compactMap { $0.additionalData?.activityId }, ["BOOKED"])

        XCTAssertEqual(try requestedIds(model), ["BOOKED", "RESERVED"])
        XCTAssertEqual(repository.fetchCount, 0)
    }

    func testAfterCoordinatorCreationAHostBookingTheServerResponseLacksIsStillSent() throws {
        let model = createdByCoordinator(server: [booked(), reserved()],
                                         hostItems: [host("BOOKED", hour: 9), host("HOST-ONLY", hour: 13)])
        XCTAssertFalse(model.isTimelineWriteDeferred)

        let sent = try requestedIds(model)

        XCTAssertEqual(repository.fetchCount, 0)
        let strict = XCTExpectedFailure.Options()
        strict.isStrict = true
        XCTExpectFailure("A booking missing from the create response stays only in timeline.segments", options: strict) {
            XCTAssertEqual(sent, ["BOOKED", "RESERVED", "HOST-ONLY"])
        }
    }

    func testAfterItineraryCreationTheBookedAndReservedActivitiesAreSent() throws {
        let model = emptyModel()
        model.completeTimelineGeneration(tripHash: F57.tripHash,
                                         itineraryModel: F57.itinerary(hostItems: [host("BOOKED", hour: 9)]),
                                         generatedTimeline: F57.timeline([booked(), reserved()]))
        F57.spin { model.hasLoadedData && !model.syncGate.isBusy }

        XCTAssertEqual(repository.events, [])
        XCTAssertEqual(try requestedIds(model), ["BOOKED", "RESERVED"])
    }

    func testAfterResumeTheBookedAndReservedActivitiesAreSent() throws {
        let model = emptyModel()
        model.loadTimeline(tripHash: F57.tripHash, prefetchedTimeline: F57.timeline([booked(), reserved()]),
                           itineraryModel: F57.itinerary(hostItems: [host("BOOKED", hour: 9)]))
        F57.spin { model.hasLoadedData && !model.syncGate.isBusy }

        XCTAssertEqual(repository.events, [])
        XCTAssertEqual(try requestedIds(model), ["BOOKED", "RESERVED"])
    }

    /// Opens a trip whose host has a booking the server lacks, asks for a recommendation while the sync is adding it,
    /// then lets every fetch answer with the server timeline that holds it.
    private func assertAHeldRequestSendsTheAddedHostBooking(
        open: (TRPTimelineItineraryViewModel, TRPTimeline, TRPItineraryWithActivities) -> Void,
        file: StaticString = #filePath, line: UInt = #line) throws {
        repository.createEditResult = .success(true)
        let model = emptyModel()
        open(model, F57.timeline([booked(), reserved()]),
             F57.itinerary(hostItems: [host("BOOKED", hour: 9), host("HOST-ONLY", hour: 13)]))
        F57.spin { model.syncGate.isBusy && repository.parkedFetchCount > 0 }
        XCTAssertTrue(model.syncGate.isBusy, file: file, line: line)

        model.createSmartRecommendationSegment(from: planData)
        XCTAssertEqual(smartRequests.count, 0, file: file, line: line)

        repository.createEditResult = .success(false)
        var released = 0
        F57.spin {
            while released < repository.parkedFetchCount {
                released += 1
                repository.release(released - 1, with: F57.timeline([booked(), reserved(), booked("HOST-ONLY", hour: 13)]))
            }
            return !smartRequests.isEmpty
        }

        XCTAssertEqual(repository.createdProfiles.filter { $0.segmentType == .bookedActivity }.count, 1,
                       file: file, line: line)
        XCTAssertEqual(try sentIds(try XCTUnwrap(smartRequests.first, file: file, line: line)),
                       ["BOOKED", "RESERVED", "HOST-ONLY"], file: file, line: line)
    }

    func testAfterItineraryCreationARequestWaitsForTheHostBookingTheServerLacks() throws {
        try assertAHeldRequestSendsTheAddedHostBooking { model, server, itinerary in
            model.completeTimelineGeneration(tripHash: F57.tripHash, itineraryModel: itinerary,
                                             generatedTimeline: server)
        }
    }

    func testAfterResumeARequestWaitsForTheHostBookingTheServerLacks() throws {
        try assertAHeldRequestSendsTheAddedHostBooking { model, server, itinerary in
            model.loadTimeline(tripHash: F57.tripHash, prefetchedTimeline: server, itineraryModel: itinerary)
        }
    }

    /// The add screen marks the timeline stale once the server took the reserved activity.
    func testAfterAddingAReservedActivityTheRefetchedTimelineProvidesItsAnchor() throws {
        let model = createdByCoordinator(server: [booked()], hostItems: [host("BOOKED", hour: 9)])
        model.markTimelineStale()
        model.refreshTimeline()
        repository.release(0, with: F57.timeline([booked(), reserved()]))
        F57.spin { !model.isTimelineWriteDeferred }

        XCTAssertEqual(try requestedIds(model), ["BOOKED", "RESERVED"])
    }

    func testARequestMadeBeforeTheRefetchOfAnAddedReservedActivityArrivesWaitsForIt() throws {
        let model = createdByCoordinator(server: [booked()], hostItems: [host("BOOKED", hour: 9)])
        model.markTimelineStale()
        model.refreshTimeline()

        model.createSmartRecommendationSegment(from: planData)
        F57.spin { repository.parkedFetchCount == 2 }
        XCTAssertEqual(smartRequests.count, 0)
        repository.release(0, with: F57.timeline([booked()]))
        repository.release(1, with: F57.timeline([booked(), reserved()]))
        F57.spin { !smartRequests.isEmpty }

        XCTAssertEqual(try sentIds(try XCTUnwrap(smartRequests.first)), ["BOOKED", "RESERVED"])
    }

    func testAnActivityTheUserDeletedIsNoLongerSent() throws {
        let cases = [("BOOKED-2", 2, ["BOOKED", "RESERVED"]), ("RESERVED", 3, ["BOOKED", "BOOKED-2"])]
        for (deleted, serverIndex, remaining) in cases {
            let server = { [self] in [booked(), booked("BOOKED-2", hour: 13), reserved()] }
            let model = createdByCoordinator(server: server(),
                                             hostItems: [host("BOOKED", hour: 9), host("BOOKED-2", hour: 13)])
            let segment = try XCTUnwrap(model.timeline?.tripProfile?.segments.first {
                $0.additionalData?.activityId == deleted
            })
            let fetches = repository.parkedFetchCount
            let deletions = repository.deletedIndexes.count
            var removed = false

            model.removeSegment(segment) { _ in removed = true }
            F57.spin { repository.parkedFetchCount == fetches + 1 }
            repository.release(fetches, with: F57.timeline(server().filter {
                $0.additionalData?.activityId != deleted
            }))
            F57.spin { removed }

            XCTAssertEqual(Array(repository.deletedIndexes.dropFirst(deletions)), [serverIndex], deleted)
            XCTAssertEqual(try requestedIds(model), remaining, deleted)
        }
    }

    func testABookingReconcileRemovedIsNoLongerSentEvenWhileTheMergedListStillHoldsIt() throws {
        let model = createdByCoordinator(server: [booked(), booked("CANCELLED", hour: 13), reserved()],
                                         hostItems: [host("BOOKED", hour: 9), host("CANCELLED", hour: 13)])
        model.itineraryModel = F57.itinerary(hostItems: [host("BOOKED", hour: 9)])
        var finished = false

        model.reconcileSegmentsWithItinerary { _ in finished = true }
        F57.spin { finished }

        XCTAssertEqual(repository.deletedIndexes.count, 1)
        XCTAssertEqual(model.timeline?.segments?.compactMap { $0.additionalData?.activityId }, ["BOOKED", "CANCELLED"])
        XCTAssertEqual(try requestedIds(model), ["BOOKED", "RESERVED"])
    }

    func testWithoutATripProfileTheTimelineSegmentsProvideTheAnchors() throws {
        let timeline = TRPTimeline(id: 1, tripHash: F57.tripHash, tripProfile: nil, city: F57.city(), plans: [],
                                   segments: [booked(), reserved()])

        XCTAssertEqual(try requestedIds(model(timeline)), ["BOOKED", "RESERVED"])
    }

    func testWithAnEmptyTripProfileTheTimelineSegmentsProvideTheAnchors() throws {
        var timeline = F57.timeline([], withSentinel: false)
        timeline.segments = [booked(), reserved()]

        XCTAssertEqual(try requestedIds(model(timeline)), ["BOOKED", "RESERVED"])
    }

    func testTwoDifferingCopiesOfABookingGiveOneAnchorWithTheTripProfileValues() throws {
        var timeline = F57.timeline([booked(), reserved()])
        let copy = booked(hour: 15)
        copy.city = TRPCity(id: 1, name: "CITY 1", coordinate: F57.city().coordinate)
        copy.title = "Tour BOOKED (host)"
        copy.additionalData?.title = "Tour BOOKED (host)"
        timeline.segments = [copy]
        let model = model(timeline)

        XCTAssertEqual(try requestedIds(model), ["BOOKED", "RESERVED"])
        let sent = try anchors(try XCTUnwrap(smartRequests.last))
        XCTAssertEqual(sent.first?["startDatetime"] as? String, "2026-07-02 09:00")
        XCTAssertEqual(sent.first?["title"] as? String, "Tour BOOKED")
    }
}
