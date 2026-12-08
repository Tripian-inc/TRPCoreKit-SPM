import Testing
import Foundation
import UIKit
import TRPFoundationKit
@testable import TRPCoreKit

/// Pins down GMT-offset hints for the time picker and the per-trip removed-activity exclusion rules.
@Suite("Time picker hint and removed activity exclusion")
struct TRPRemovedActivityExclusionTests {

    private func date(_ iso: String) -> Date {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: iso)!
    }

    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "trp.tests.removed.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    private func makeStep(stepType: String? = "activity", productId: String? = "4695", providerId: Int? = nil) -> TRPTimelineStep {
        var step = TRPTimelineMockData.getMockTimeline().plans!.flatMap { $0.steps }.first { $0.poi != nil }!
        step.stepType = stepType
        step.poi?.additionalData = TRPAdditionalData(productId: productId, providerId: providerId)
        return step
    }

    private func apiId(_ productId: String, providerId: Int = TRPRemovedActivityExclusion.fallbackProviderId, cityId: Int? = nil) -> String {
        TRPActivityIdFormat.make(productId, providerId: providerId, cityId: cityId)
    }

    @Test func offsetSuffixForPositiveWholeHours() {
        let zone = TimeZone(identifier: "Europe/Istanbul")!
        #expect(TimePickerBounds.gmtOffsetSuffix(timeZone: zone, at: date("2026-07-01T12:00:00Z")) == " (GMT+3)")
    }

    @Test func offsetSuffixForNegativeWholeHours() {
        let zone = TimeZone(secondsFromGMT: -5 * 3600)!
        #expect(TimePickerBounds.gmtOffsetSuffix(timeZone: zone, at: Date()) == " (GMT-5)")
    }

    @Test func offsetSuffixForHalfHourZone() {
        let zone = TimeZone(identifier: "Asia/Kolkata")!
        #expect(TimePickerBounds.gmtOffsetSuffix(timeZone: zone, at: Date()) == " (GMT+5:30)")
    }

    @Test func offsetSuffixForNegativeHalfHourZone() {
        let zone = TimeZone(secondsFromGMT: -(3 * 3600 + 1800))!
        #expect(TimePickerBounds.gmtOffsetSuffix(timeZone: zone, at: Date()) == " (GMT-3:30)")
    }

    @Test func offsetSuffixForZeroOffsetHasNoSign() {
        #expect(TimePickerBounds.gmtOffsetSuffix(timeZone: TimeZone(identifier: "UTC")!, at: Date()) == " (GMT)")
    }

    @Test func offsetSuffixFollowsDaylightSaving() {
        let madrid = TimeZone(identifier: "Europe/Madrid")!
        #expect(TimePickerBounds.gmtOffsetSuffix(timeZone: madrid, at: date("2026-07-01T12:00:00Z")) == " (GMT+2)")
        #expect(TimePickerBounds.gmtOffsetSuffix(timeZone: madrid, at: date("2026-01-15T12:00:00Z")) == " (GMT+1)")
    }

    @Test func hintCombinesLocalTimeWithOffsetAndPastTimes() {
        let hint = TimePickerHint.make(timeZone: TimeZone(identifier: "Europe/Istanbul")!, day: date("2026-07-01T12:00:00Z"),
                                       hasTodayMinimum: true, localTimeHint: "Local", pastTimesUnavailable: "Past")
        #expect(hint == TimePickerHint(localTimeText: "Local (GMT+3)", pastTimesText: "Past"))
    }

    @Test func hintOmitsPastTimesWithoutTodayMinimum() {
        let hint = TimePickerHint.make(timeZone: TimeZone(identifier: "UTC")!, day: Date(),
                                       hasTodayMinimum: false, localTimeHint: "Local", pastTimesUnavailable: "Past")
        #expect(hint?.localTimeText == "Local (GMT)")
        #expect(hint?.pastTimesText == nil)
    }

    @Test func hintWithoutTimeZoneKeepsOnlyPastTimes() {
        let hint = TimePickerHint.make(timeZone: nil, day: Date(), hasTodayMinimum: true,
                                       localTimeHint: "Local", pastTimesUnavailable: "Past")
        #expect(hint == TimePickerHint(localTimeText: nil, pastTimesText: "Past"))
    }

    @Test func hintIsNilWithoutTimeZoneAndWithoutTodayMinimum() {
        #expect(TimePickerHint.make(timeZone: nil, day: Date(), hasTodayMinimum: false,
                                    localTimeHint: "Local", pastTimesUnavailable: "Past") == nil)
    }

    @Test func storageAddsIdsInOrderWithoutDuplicates() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds(["a", "b"], tripHash: "t", defaults: defaults)
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds(["b", "c", "a"], tripHash: "t", defaults: defaults)
        #expect(TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: "t", defaults: defaults) == ["a", "b", "c"])
    }

    @Test func storageRemovesByPlainIdWhenStoredInApiForm() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let stored = apiId("4695", providerId: 15, cityId: 7)
        let other = apiId("9999", providerId: 15, cityId: 7)
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds([stored, other], tripHash: "t", defaults: defaults)
        TRPRemovedActivityExclusionStorage.removeExcludedActivity(matching: "4695", tripHash: "t", defaults: defaults)
        #expect(TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: "t", defaults: defaults) == [other])
    }

    @Test func storageRemovesByApiFormWhenStoredAsPlainId() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds(["4695", "9999"], tripHash: "t", defaults: defaults)
        TRPRemovedActivityExclusionStorage.removeExcludedActivity(matching: apiId("4695", providerId: 15, cityId: 7), tripHash: "t", defaults: defaults)
        #expect(TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: "t", defaults: defaults) == ["9999"])
    }

    @Test func storageRemovingLastEntryClearsTheKey() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds(["4695"], tripHash: "t", defaults: defaults)
        TRPRemovedActivityExclusionStorage.removeExcludedActivity(matching: "4695", tripHash: "t", defaults: defaults)
        #expect(defaults.object(forKey: TRPRemovedActivityExclusionStorage.key(for: "t")) == nil)
    }

    @Test func storageRemovingUnknownIdLeavesEntriesUntouched() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds(["4695"], tripHash: "t", defaults: defaults)
        TRPRemovedActivityExclusionStorage.removeExcludedActivity(matching: "1", tripHash: "t", defaults: defaults)
        #expect(TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: "t", defaults: defaults) == ["4695"])
    }

    @Test func storageKeepsTripHashesSeparate() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds(["a"], tripHash: "one", defaults: defaults)
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds(["b"], tripHash: "two", defaults: defaults)
        TRPRemovedActivityExclusionStorage.removeExcludedActivity(matching: "a", tripHash: "one", defaults: defaults)
        #expect(TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: "one", defaults: defaults).isEmpty)
        #expect(TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: "two", defaults: defaults) == ["b"])
    }

    @Test func removingActivityStepRecordsApiFormIdWithCity() {
        let step = makeStep(productId: "4695", providerId: 7)
        #expect(TRPRemovedActivityExclusion.activityIds(removing: step, cityId: 42) == [apiId("4695", providerId: 7, cityId: 42)])
    }

    @Test func removingActivityStepFallsBackToProviderFifteenAndCleansPrefixedProduct() {
        let prefixed = apiId("4695", providerId: 15)
        let step = makeStep(productId: prefixed)
        #expect(TRPRemovedActivityExclusion.activityIds(removing: step, cityId: nil) == [apiId("4695", providerId: 15)])
    }

    @Test func removingNonActivityStepRecordsNothing() {
        #expect(TRPRemovedActivityExclusion.activityIds(removing: makeStep(stepType: "poi"), cityId: 1).isEmpty)
        #expect(TRPRemovedActivityExclusion.activityIds(removing: makeStep(stepType: nil), cityId: 1).isEmpty)
    }

    @Test func removingActivityStepWithoutProductIdRecordsNothing() {
        #expect(TRPRemovedActivityExclusion.activityIds(removing: makeStep(productId: nil), cityId: 1).isEmpty)
        #expect(TRPRemovedActivityExclusion.activityIds(removing: makeStep(productId: ""), cityId: 1).isEmpty)
    }

    private func makePlan(steps: [TRPTimelineStep]) -> TRPTimelinePlan {
        var plan = TRPTimelineMockData.getMockTimeline().plans!.first!
        plan.steps = steps
        return plan
    }

    @Test func removingItinerarySegmentRecordsEveryActivityStepOfItsPlanOnce() {
        var first = makeStep(productId: "1")
        first.id = 1001
        var duplicate = makeStep(productId: "1")
        duplicate.id = 1002
        var second = makeStep(productId: "2")
        second.id = 1003
        var plain = makeStep(stepType: "poi", productId: "3")
        plain.id = 1004
        let plan = makePlan(steps: [first, duplicate, second, plain])
        let segment = TRPTimelineSegment()
        segment.segmentType = .itinerary
        let cityId = plan.city?.id ?? segment.city?.id
        #expect(TRPRemovedActivityExclusion.activityIds(removing: segment, plan: plan)
                == [apiId("1", cityId: cityId), apiId("2", cityId: cityId)])
    }

    private func makeReservedSegment(activityId: String?, cityId: Int? = nil) -> TRPTimelineSegment {
        let segment = TRPTimelineSegment()
        segment.segmentType = .reservedActivity
        segment.city = cityId.map { TRPCity(id: $0, name: "City", coordinate: TRPLocation(lat: 1, lon: 1)) }
        segment.additionalData = TRPSegmentActivityItem(activityId: activityId, bookingId: nil, title: "Tour", imageUrl: nil,
                                                        description: nil, startDatetime: nil, endDatetime: nil,
                                                        coordinate: TRPLocation(lat: 1, lon: 1), cancellation: nil,
                                                        adultCount: 1, childCount: 0)
        return segment
    }

    @Test func removingBookedAndManualSegmentsRecordsNothing() {
        let plan = makePlan(steps: [makeStep(productId: "1")])
        for type in [TRPTimelineSegmentType.bookedActivity, .manualPoi] {
            let segment = makeReservedSegment(activityId: "4695", cityId: 3)
            segment.segmentType = type
            #expect(TRPRemovedActivityExclusion.activityIds(removing: segment, plan: plan).isEmpty)
        }
    }

    @Test func removingReservedSegmentRecordsItsOwnActivityWithParsedProviderAndCity() {
        let prefixed = apiId("4695", providerId: 7, cityId: 9)
        let segment = makeReservedSegment(activityId: prefixed, cityId: 3)
        #expect(TRPRemovedActivityExclusion.activityIds(removing: segment, plan: nil) == [apiId("4695", providerId: 7, cityId: 3)])
    }

    @Test func removingReservedSegmentWithPlainIdFallsBackToProviderFifteen() {
        let segment = makeReservedSegment(activityId: "4695", cityId: 3)
        #expect(TRPRemovedActivityExclusion.activityIds(removing: segment, plan: nil) == [apiId("4695", providerId: 15, cityId: 3)])
    }

    @Test func removingReservedSegmentWithoutCityOmitsTheCitySuffix() {
        let segment = makeReservedSegment(activityId: "4695")
        #expect(TRPRemovedActivityExclusion.activityIds(removing: segment, plan: nil) == [apiId("4695", providerId: 15)])
    }

    @Test func removingReservedSegmentWithoutActivityIdRecordsNothing() {
        #expect(TRPRemovedActivityExclusion.activityIds(removing: makeReservedSegment(activityId: nil), plan: nil).isEmpty)
        #expect(TRPRemovedActivityExclusion.activityIds(removing: makeReservedSegment(activityId: ""), plan: nil).isEmpty)
    }

    @Test func filteringRemovedDropsIdsMatchingByKeyAcrossForms() {
        let include = [apiId("4695", providerId: 15, cityId: 7), "9999", "4695¬TKT", "1111"]
        let removed = [apiId("4695", providerId: 7, cityId: 3), "9999¬TKT"]
        #expect(TRPRemovedActivityExclusion.filteringRemoved(include, removed: removed) == ["1111"])
    }

    @Test func filteringRemovedWithNothingRemovedReturnsInputUnchanged() {
        let include = ["a", apiId("4695", cityId: 7)]
        #expect(TRPRemovedActivityExclusion.filteringRemoved(include, removed: []) == include)
        #expect(TRPRemovedActivityExclusion.filteringRemoved(include, removed: [""]) == include)
    }

    @Test func removingItinerarySegmentWithoutPlanRecordsNothing() {
        let segment = TRPTimelineSegment()
        segment.segmentType = .itinerary
        #expect(TRPRemovedActivityExclusion.activityIds(removing: segment, plan: nil).isEmpty)
    }

    @Test func unionKeepsOrderAndDropsDuplicates() {
        #expect(TRPRemovedActivityExclusion.union(["a", "b"], ["b", "c", "c", "a", "d"]) == ["a", "b", "c", "d"])
        #expect(TRPRemovedActivityExclusion.union(["x", "x"], []) == ["x"])
    }

    @Test func removingMatchesPlainAndApiFormAndIgnoresEmptyKey() {
        let stored = [apiId("4695", providerId: 15, cityId: 7), "9999", "4695¬TKT"]
        #expect(TRPRemovedActivityExclusion.removing("4695", from: stored) == ["9999"])
        #expect(TRPRemovedActivityExclusion.removing("", from: stored) == stored)
    }

    private func makeViewModel(tripHash: String, defaults: UserDefaults)
        -> (TRPTimelineItineraryViewModel, RecordingStepRepository, StubSegmentRepository) {
        var timeline = TRPTimelineMockData.getMockTimeline()
        timeline.tripHash = tripHash
        let viewModel = TRPTimelineItineraryViewModel(timeline: timeline)
        viewModel.removedActivityExclusionDefaults = defaults
        let recorder = CallRecorder()
        let repository = StubSegmentRepository(timeline: timeline)
        let stepRepository = RecordingStepRepository(recorder: recorder)
        viewModel.timelineRepository = repository
        viewModel.timelineModeUseCases = TRPTimelineModeUseCases(
            timelineRepository: repository,
            planRepository: MockTimelinePlanRepository(),
            stepRepository: stepRepository,
            timelineModelRepository: MockTimelineModelRepository(),
            poiRepository: MockPoiRepository()
        )
        return (viewModel, stepRepository, repository)
    }

    private func remove(step: TRPTimelineStep, from viewModel: TRPTimelineItineraryViewModel) async -> Result<Bool, Error> {
        await withCheckedContinuation { continuation in
            viewModel.removeStep(step) { continuation.resume(returning: $0) }
        }
    }

    private func remove(segment: TRPTimelineSegment, from viewModel: TRPTimelineItineraryViewModel) async -> Result<Bool, Error> {
        await withCheckedContinuation { continuation in
            viewModel.removeSegment(segment) { continuation.resume(returning: $0) }
        }
    }

    private func stepOfPlan(in viewModel: TRPTimelineItineraryViewModel, stepType: String?, productId: String?)
        -> (TRPTimelineStep, Int?) {
        let plan = viewModel.timeline!.plans!.first { !$0.steps.isEmpty }!
        var step = plan.steps.first { $0.poi != nil }!
        step.stepType = stepType
        step.poi?.additionalData = TRPAdditionalData(productId: productId, providerId: 7)
        return (step, plan.city?.id)
    }

    @Test func removeStepSuccessRecordsTheActivityStepInTheInjectedSuite() async {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let (viewModel, _, _) = makeViewModel(tripHash: "t-step", defaults: defaults)
        let (step, owningCityId) = stepOfPlan(in: viewModel, stepType: "activity", productId: "4695")
        let result = await remove(step: step, from: viewModel)
        guard case .success = result else { Issue.record("expected success"); return }
        #expect(TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: "t-step", defaults: defaults)
                == [apiId("4695", providerId: 7, cityId: owningCityId)])
    }

    @Test func removeStepSuccessForPoiStepWritesNothing() async {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let (viewModel, _, _) = makeViewModel(tripHash: "t-poi", defaults: defaults)
        let (step, _) = stepOfPlan(in: viewModel, stepType: "poi", productId: "4695")
        let result = await remove(step: step, from: viewModel)
        guard case .success = result else { Issue.record("expected success"); return }
        #expect(defaults.object(forKey: TRPRemovedActivityExclusionStorage.key(for: "t-poi")) == nil)
    }

    @Test func removeStepFailureWritesNothing() async {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let (viewModel, stepRepository, _) = makeViewModel(tripHash: "t-fail", defaults: defaults)
        stepRepository.deleteResult = .failure(GeneralError.customMessage("delete failed"))
        let (step, _) = stepOfPlan(in: viewModel, stepType: "activity", productId: "4695")
        let result = await remove(step: step, from: viewModel)
        guard case .failure = result else { Issue.record("expected failure"); return }
        #expect(defaults.object(forKey: TRPRemovedActivityExclusionStorage.key(for: "t-fail")) == nil)
    }

    @Test func removeSegmentSuccessRecordsAReservedSegmentInTheInjectedSuite() async {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let (viewModel, _, repository) = makeViewModel(tripHash: "t-seg", defaults: defaults)
        let segment = makeReservedSegment(activityId: apiId("4695", providerId: 7), cityId: 3)
        viewModel.timeline!.tripProfile!.segments.append(segment)
        let index = viewModel.timeline!.tripProfile!.segments.count - 1
        let result = await remove(segment: segment, from: viewModel)
        guard case .success = result else { Issue.record("expected success"); return }
        #expect(repository.deletedSegmentIndexes == [index])
        #expect(TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: "t-seg", defaults: defaults)
                == [apiId("4695", providerId: 7, cityId: 3)])
    }

    @Test func removeSegmentSuccessForABookedSegmentWritesNothing() async {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let (viewModel, _, repository) = makeViewModel(tripHash: "t-booked", defaults: defaults)
        let segment = makeReservedSegment(activityId: "4695", cityId: 3)
        segment.segmentType = .bookedActivity
        viewModel.timeline!.tripProfile!.segments.append(segment)
        let result = await remove(segment: segment, from: viewModel)
        guard case .success = result else { Issue.record("expected success"); return }
        #expect(repository.deletedSegmentIndexes.count == 1)
        #expect(defaults.object(forKey: TRPRemovedActivityExclusionStorage.key(for: "t-booked")) == nil)
    }

    @Test func removeSegmentFailureWritesNothing() async {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let (viewModel, _, repository) = makeViewModel(tripHash: "t-segfail", defaults: defaults)
        repository.deleteSegmentResult = .failure(GeneralError.customMessage("delete failed"))
        let segment = makeReservedSegment(activityId: "4695", cityId: 3)
        viewModel.timeline!.tripProfile!.segments.append(segment)
        let result = await remove(segment: segment, from: viewModel)
        guard case .failure = result else { Issue.record("expected failure"); return }
        #expect(defaults.object(forKey: TRPRemovedActivityExclusionStorage.key(for: "t-segfail")) == nil)
    }

    @Test func collectExcludedActivityIdsIncludesStoredRemovedIdExactlyOnce() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let (viewModel, _, _) = makeViewModel(tripHash: "t-collect", defaults: defaults)
        let removed = apiId("removed-product-1", providerId: 15, cityId: 3)
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds([removed, removed], tripHash: "t-collect", defaults: defaults)
        let city = viewModel.timeline!.plans!.first!.city!
        let ids = viewModel.collectExcludedActivityIds(for: city, on: "2026-01-01")
        #expect(ids.filter { $0 == removed }.count == 1)
    }

    @MainActor
    @Test func recommendationIncludedActivityIdsDropsRemovedFavouritesAndKeepsOthers() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let (viewModel, _, _) = makeViewModel(tripHash: "t-fav", defaults: defaults)
        let city = viewModel.timeline!.city
        func favourite(_ id: String, cityId: Int?) -> TRPSegmentFavoriteItem {
            TRPSegmentFavoriteItem(activityId: id, title: id, cityName: city.name, cityId: cityId, photoUrl: nil,
                                   description: nil, activityUrl: nil, coordinate: TRPLocation(lat: 1, lon: 1),
                                   rating: nil, ratingCount: nil, cancellation: nil, duration: nil, price: nil, locations: nil)
        }
        viewModel.filteredFavoriteItems = [favourite("4695", cityId: city.id), favourite("9999", cityId: city.id),
                                           favourite("7777", cityId: city.id + 1)]
        #expect(viewModel.recommendationIncludedActivityIds(for: city)
                == [apiId("4695", cityId: city.id), apiId("9999", cityId: city.id)])
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds([apiId("4695", providerId: 7, cityId: 1)],
                                                                  tripHash: "t-fav", defaults: defaults)
        #expect(viewModel.recommendationIncludedActivityIds(for: city) == [apiId("9999", cityId: city.id)])
    }

    @Test func reAddingARemovedActivityClearsItFromTheSuiteAndTheKey() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let removed = apiId("4695", providerId: 7, cityId: 3)
        TRPRemovedActivityExclusionStorage.addExcludedActivityIds([removed], tripHash: "t-readd", defaults: defaults)
        TRPRemovedActivityExclusionStorage.removeExcludedActivity(matching: "4695¬TKT", tripHash: "t-readd", defaults: defaults)
        #expect(TRPRemovedActivityExclusionStorage.excludedActivityIds(tripHash: "t-readd", defaults: defaults).isEmpty)
        #expect(defaults.object(forKey: TRPRemovedActivityExclusionStorage.key(for: "t-readd")) == nil)
    }

    @Test func timeSelectionViewModelUsesStandardDefaultsUnlessInjected() {
        let segment = makeReservedSegment(activityId: apiId("4695", providerId: 7), cityId: 3)
        segment.startDate = "2026-01-01 10:00"
        let viewModel = AddPlanTimeSelectionViewModel(segment: segment, planData: AddPlanData())
        #expect(viewModel.removedActivityExclusionDefaults === UserDefaults.standard)
    }

    @MainActor
    @Test func selectingACardRecoloursItsIconCircleWhiteAndUnselectingRestoresPink() {
        let card = UIView()
        let circle = AddPlanSelectableCardStyle.makeIconCircle(cornerRadius: 20)
        card.addSubview(circle)
        #expect(circle.backgroundColor == ColorSet.bgPink.uiColor)
        AddPlanSelectableCardStyle.apply(to: card, isSelected: true, selectedBorderWidth: 2, unselectedBorderColor: .lightGray)
        #expect(circle.backgroundColor == .white)
        AddPlanSelectableCardStyle.apply(to: card, isSelected: false, selectedBorderWidth: 2, unselectedBorderColor: .lightGray)
        #expect(circle.backgroundColor == ColorSet.bgPink.uiColor)
    }

    @MainActor
    @Test func plainSubviewsAreNotRecolouredBySelection() {
        let card = UIView()
        let plain = UIView()
        plain.backgroundColor = .red
        card.addSubview(plain)
        AddPlanSelectableCardStyle.apply(to: card, isSelected: true, selectedBorderWidth: 2, unselectedBorderColor: .lightGray)
        #expect(plain.backgroundColor == .red)
    }

    @Test func floatingButtonListBottomInsetClearsTheWholeStack() {
        #expect(TRPTimelineItineraryVC.FloatingButtonLayout.listBottomInset == 168)
    }
}

/// Timeline repository stub whose segment deletion result is configurable and whose calls are recorded.
final class StubSegmentRepository: TimelineRepository {
    var deleteSegmentResult: TimelineResultStatus = .success(true)
    var deletedSegmentIndexes: [Int] = []
    private let timeline: TRPTimeline

    init(timeline: TRPTimeline) {
        self.timeline = timeline
    }

    func fetchTimeline(tripHash: String, completion: @escaping (TimelineResultValue) -> Void) { completion(.success(timeline)) }
    func createTimeline(profile: TRPTimelineProfile, completion: @escaping (TimelineResultValue) -> Void) {
        completion(.failure(GeneralError.customMessage("unsupported")))
    }
    func createEditTimelineSegment(profile: TRPCreateEditTimelineSegmentProfile, completion: @escaping (TimelineResultStatus) -> Void) {
        completion(.success(true))
    }
    func deleteTimeline(tripHash: String, completion: @escaping (TimelineResultStatus) -> Void) { completion(.success(true)) }
    func deleteTimelineSegment(tripHash: String, segmentIndex: Int, completion: @escaping (TimelineResultStatus) -> Void) {
        deletedSegmentIndexes.append(segmentIndex)
        completion(deleteSegmentResult)
    }
    func fetchLocalTimeline(tripHash: String, completion: @escaping (TimelineResultValue) -> Void) {
        completion(.failure(GeneralError.customMessage("unsupported")))
    }
    func saveTimeline(tripHash: String, data: TRPTimeline) {}
}
