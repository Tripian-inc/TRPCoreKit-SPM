import Foundation
import TRPFoundationKit
@testable import TRPCoreKit

/// Shared builders for the QA finding 57 suites: a five-day trip whose day 2 is 2026-07-02.
enum F57 {

    static let tripHash = "hash-57"
    static let dayTwo = "2026-07-02"

    static func city(_ id: Int = 1) -> TRPCity {
        TRPCity(id: id, name: "City\(id)", coordinate: TRPLocation(lat: 21.1, lon: -86.8))
    }

    static func sentinel(start: String = "2026-07-01 00:00", end: String = "2026-07-05 23:59") -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.title = "TimelineDate"
        segment.available = false
        segment.startDate = start
        segment.endDate = end
        return segment
    }

    static func manualActivity(_ activityId: String,
                               start: String,
                               end: String,
                               duration: Double? = 120,
                               title: String? = nil,
                               cityId: Int = 1) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = .reservedActivity
        segment.available = false
        segment.cityId = cityId
        segment.city = city(cityId)
        segment.title = title ?? "Tour \(activityId)"
        segment.startDate = start
        segment.endDate = end
        segment.additionalData = TRPSegmentActivityItem(
            activityId: activityId, bookingId: nil, title: segment.title, imageUrl: nil, description: nil,
            startDatetime: start, endDatetime: end, coordinate: TRPLocation(lat: 21.1, lon: -86.8),
            cancellation: nil, adultCount: 2, childCount: 0, duration: duration, cityId: cityId)
        return segment
    }

    static func bookedActivity(_ activityId: String, start: String, end: String, cityId: Int = 1) -> TRPTimelineSegment {
        let segment = manualActivity(activityId, start: start, end: end, cityId: cityId)
        segment.segmentType = .bookedActivity
        return segment
    }

    static func hostItem(_ activityId: String, start: String = "2026-07-02 09:00", end: String = "2026-07-02 10:00") -> TRPSegmentActivityItem {
        TRPSegmentActivityItem(
            activityId: activityId, bookingId: nil, title: "Tour \(activityId)", imageUrl: nil, description: nil,
            startDatetime: start, endDatetime: end, coordinate: TRPLocation(lat: 21.1, lon: -86.8),
            cancellation: nil, adultCount: 2, childCount: 0, cityId: 1)
    }

    static func timeline(_ segments: [TRPTimelineSegment], withSentinel: Bool = true) -> TRPTimeline {
        let profile = TRPTimelineProfile()
        profile.segments = (withSentinel ? [sentinel()] : []) + segments
        return TRPTimeline(id: 1, tripHash: tripHash, tripProfile: profile, city: city(), plans: [], segments: nil)
    }

    static func itinerary(start: String = "2026-07-01 00:00",
                          end: String = "2026-07-05 23:59",
                          cityIds: [Int] = [1],
                          hostItems: [TRPSegmentActivityItem]? = []) -> TRPItineraryWithActivities {
        TRPItineraryWithActivities(
            tripName: nil, startDatetime: start, endDatetime: end, uniqueId: "", tripianHash: nil,
            destinationItems: cityIds.map { TRPSegmentDestinationItem(title: "City\($0)", coordinate: "21.1,-86.8", cityId: $0, dates: nil) },
            favouriteItems: nil, tripItems: hostItems)
    }

    static let fixedNow: () -> Date = { Date(timeIntervalSince1970: 1_782_000_000) }

    static func makeViewModel(_ timeline: TRPTimeline, repository: TimelineRepository, defaultsSuite: String) -> TRPTimelineItineraryViewModel {
        let model = TRPTimelineItineraryViewModel(timeline: timeline)
        model.currentDate = fixedNow
        model.timelineRepository = repository
        model.timelineModeUseCases = TRPTimelineModeUseCases(
            timelineRepository: repository,
            planRepository: MockTimelinePlanRepository(),
            stepRepository: RecordingStepRepository(recorder: CallRecorder()),
            timelineModelRepository: MockTimelineModelRepository(),
            poiRepository: MockPoiRepository())
        model.removedActivityExclusionDefaults = UserDefaults(suiteName: defaultsSuite)!
        model.hasLoadedData = false
        model.processTimelineData()
        return model
    }

    static func spin(timeout: TimeInterval = 3, until condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    static func dayKeys(_ model: TRPTimelineItineraryViewModel) -> [String] {
        model.allTripDates.map { CityDayClock.dayKey($0) }
    }

    static func selectDay(_ ymd: String, in model: TRPTimelineItineraryViewModel) {
        model.selectedDayIndex = dayKeys(model).firstIndex(of: ymd) ?? -1
        model.updateDisplayItems()
    }

    static func listedItems(_ model: TRPTimelineItineraryViewModel) -> [TRPMergedTimelineItem] {
        model.displayItems.flatMap { $0.items }
    }

    static func flatItems(_ model: TRPTimelineItineraryViewModel) -> [TRPMergedTimelineItem] {
        model.flatSections.flatMap { $0.rows }.compactMap { $0.item }
    }

    static func flatTitles(_ model: TRPTimelineItineraryViewModel) -> [String] {
        flatItems(model).compactMap { $0.title }
    }
}

/// Repository fake that parks every fetch so a test chooses the order in which the responses arrive.
final class F57ParkingRepository: TimelineRepository {
    private(set) var fetchCount = 0
    private(set) var createdProfiles: [TRPCreateEditTimelineSegmentProfile] = []
    private(set) var deletedIndexes: [Int] = []
    private(set) var events: [String] = []
    private var parkedFetches: [(TimelineResultValue) -> Void] = []
    var createEditResult: TimelineResultStatus = .success(true)
    var deleteResult: TimelineResultStatus = .success(true)

    var parkedFetchCount: Int { parkedFetches.count }

    func release(_ index: Int, with timeline: TRPTimeline) {
        parkedFetches[index](.success(timeline))
    }

    func fail(_ index: Int) {
        parkedFetches[index](.failure(GeneralError.customMessage("fetch failed")))
    }

    func fetchTimeline(tripHash: String, completion: @escaping (TimelineResultValue) -> Void) {
        fetchCount += 1
        events.append("GET")
        parkedFetches.append(completion)
    }

    func createTimeline(profile: TRPTimelineProfile, completion: @escaping (TimelineResultValue) -> Void) {
        completion(.failure(GeneralError.customMessage("unsupported")))
    }

    func createEditTimelineSegment(profile: TRPCreateEditTimelineSegmentProfile, completion: @escaping (TimelineResultStatus) -> Void) {
        createdProfiles.append(profile)
        events.append("PUT")
        completion(createEditResult)
    }

    func deleteTimeline(tripHash: String, completion: @escaping (TimelineResultStatus) -> Void) { completion(.success(true)) }

    func deleteTimelineSegment(tripHash: String, segmentIndex: Int, completion: @escaping (TimelineResultStatus) -> Void) {
        deletedIndexes.append(segmentIndex)
        events.append("DELETE \(segmentIndex)")
        completion(deleteResult)
    }

    func fetchLocalTimeline(tripHash: String, completion: @escaping (TimelineResultValue) -> Void) {
        completion(.failure(GeneralError.customMessage("unsupported")))
    }

    func saveTimeline(tripHash: String, data: TRPTimeline) {}
}
