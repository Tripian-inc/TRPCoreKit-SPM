import XCTest
import TRPFoundationKit
@testable import TRPCoreKit

/// Step and segment time edits without an end are sent with the end equal to the start.
final class TRPUnknownDurationSubmissionTests: XCTestCase {

    private func makeViewModel() -> (TRPTimelineItineraryViewModel, RecordingTimelineRepository, RecordingStepRepository) {
        let viewModel = TRPTimelineItineraryViewModel(timeline: TRPTimelineMockData.getMockTimeline())
        viewModel.currentDate = { Date(timeIntervalSince1970: 1_764_547_200) }
        let recorder = CallRecorder()
        let repository = RecordingTimelineRepository(recorder: recorder)
        repository.fetchTimelineResult = .success(viewModel.timeline!)
        let stepRepository = RecordingStepRepository(recorder: recorder)
        viewModel.timelineRepository = repository
        viewModel.timelineModeUseCases = TRPTimelineModeUseCases(
            timelineRepository: repository,
            planRepository: MockTimelinePlanRepository(),
            stepRepository: stepRepository,
            timelineModelRepository: MockTimelineModelRepository(),
            poiRepository: MockPoiRepository()
        )
        viewModel.delegate = StepTimeDelegateSpy()
        return (viewModel, repository, stepRepository)
    }

    /// Step whose owning segment (2025-12-08 09:00-22:00) is narrow enough to be widened.
    private func narrowRangeStep(in viewModel: TRPTimelineItineraryViewModel) -> TRPTimelineStep {
        viewModel.timeline!.plans!.first { $0.id == "25460" }!.steps.first { $0.id == 126405 }!
    }

    /// Step whose owning segment spans several days.
    private func wideRangeStep(in viewModel: TRPTimelineItineraryViewModel) -> TRPTimelineStep {
        viewModel.timeline!.plans!.first { $0.id == "25459" }!.steps.first { $0.id == 126396 }!
    }

    private func pointStep(_ step: TRPTimelineStep, endingAtItsStart: Bool) -> TRPTimelineStep {
        var point = step
        point.endDateTimes = endingAtItsStart ? step.startDateTimes : nil
        return point
    }

    func testStepEditWithoutAnEndSendsTheEndEqualToTheStart() {
        let (viewModel, repository, stepRepository) = makeViewModel()
        let step = pointStep(wideRangeStep(in: viewModel), endingAtItsStart: false)
        stepRepository.editResult = .success(step)
        let done = expectation(description: "updateStepTime")

        viewModel.updateStepTime(step: step, startTime: "16:00", endTime: nil) { result in
            guard case .success = result else { return XCTFail("expected success") }
            done.fulfill()
        }

        wait(for: [done], timeout: 2)
        XCTAssertTrue(repository.createEditCalls.isEmpty)
        XCTAssertEqual(stepRepository.editedSteps.first?.startTime, "16:00")
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "16:00")
    }

    func testStepEditWithAKnownEndSendsThatEnd() {
        let (viewModel, _, stepRepository) = makeViewModel()
        let step = wideRangeStep(in: viewModel)
        stepRepository.editResult = .success(step)
        let done = expectation(description: "updateStepTime")

        viewModel.updateStepTime(step: step, startTime: "16:00", endTime: "18:00") { _ in done.fulfill() }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "18:00")
    }

    func testPointStepStaysAPointWhenOnlyItsStartChanges() {
        let (viewModel, _, stepRepository) = makeViewModel()
        let step = pointStep(wideRangeStep(in: viewModel), endingAtItsStart: true)
        stepRepository.editResult = .success(step)
        let done = expectation(description: "updateStepTime")

        viewModel.updateStepTime(step: step, startTime: "16:30", endTime: nil) { _ in done.fulfill() }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(stepRepository.editedSteps.first?.startTime, "16:30")
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "16:30")
    }

    func testKnownDurationIsKeptWhenOnlyTheStartChanges() {
        let (viewModel, repository, stepRepository) = makeViewModel()
        let step = wideRangeStep(in: viewModel)
        stepRepository.editResult = .success(step)
        let done = expectation(description: "updateStepTime")

        viewModel.updateStepTime(step: step, startTime: "11:00", endTime: nil) { result in
            guard case .success = result else { return XCTFail("expected success") }
            done.fulfill()
        }

        wait(for: [done], timeout: 2)
        XCTAssertTrue(repository.createEditCalls.isEmpty)
        XCTAssertEqual(stepRepository.editedSteps.first?.startTime, "11:00")
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "12:30")
    }

    func testKnownDurationIsKeptWhenAnEmptyEndArrives() {
        let (viewModel, _, stepRepository) = makeViewModel()
        let step = wideRangeStep(in: viewModel)
        stepRepository.editResult = .success(step)
        let done = expectation(description: "updateStepTime")

        viewModel.updateStepTime(step: step, startTime: "11:00", endTime: "") { _ in done.fulfill() }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "12:30")
    }

    func testKeptDurationPastTheSegmentEndWidensTheSegment() {
        let (viewModel, repository, stepRepository) = makeViewModel()
        let step = narrowRangeStep(in: viewModel)
        stepRepository.editResult = .success(step)
        let done = expectation(description: "updateStepTime")

        viewModel.updateStepTime(step: step, startTime: "21:00", endTime: nil) { result in
            guard case .success = result else { return XCTFail("expected success") }
            done.fulfill()
        }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(repository.createEditCalls.first?.startDate, "2025-12-08 09:00")
        XCTAssertEqual(repository.createEditCalls.first?.endDate, "2025-12-08 23:00")
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "23:00")
    }

    func testStepPointOutsideTheSegmentWidensTheSegmentToThePoint() {
        let (viewModel, repository, stepRepository) = makeViewModel()
        let step = pointStep(narrowRangeStep(in: viewModel), endingAtItsStart: false)
        stepRepository.editResult = .success(step)
        let done = expectation(description: "updateStepTime")

        viewModel.updateStepTime(step: step, startTime: "23:00", endTime: nil) { result in
            guard case .success = result else { return XCTFail("expected success") }
            done.fulfill()
        }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(repository.createEditCalls.count, 1)
        XCTAssertEqual(repository.createEditCalls.first?.startDate, "2025-12-08 09:00")
        XCTAssertEqual(repository.createEditCalls.first?.endDate, "2025-12-08 23:00")
        XCTAssertEqual(stepRepository.editedSteps.first?.startTime, "23:00")
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "23:00")
        XCTAssertEqual(Array(repository.callOrder.prefix(2)), ["createEditTimelineSegment", "editStep"])
    }

    func testStepPointInsideASegmentWithoutAnEndWidensItFromItsStart() {
        let (viewModel, repository, stepRepository) = makeViewModel()
        let step = pointStep(narrowRangeStep(in: viewModel), endingAtItsStart: true)
        viewModel.mergedItem(containing: step)!.segment.endDate = nil
        stepRepository.editResult = .success(step)
        let done = expectation(description: "updateStepTime")

        viewModel.updateStepTime(step: step, startTime: "11:00", endTime: nil) { _ in done.fulfill() }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(repository.createEditCalls.first?.startDate, "2025-12-08 09:00")
        XCTAssertEqual(repository.createEditCalls.first?.endDate, "2025-12-08 11:00")
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "11:00")
    }

    func testSegmentEditWithoutAnEndSendsTheEndEqualToTheStart() {
        let (viewModel, repository, _) = makeViewModel()
        let segment = viewModel.timeline!.tripProfile!.segments.first { $0.title == "Gothic Quarter Deep Dive" }!
        let done = expectation(description: "updateSegmentTime")

        viewModel.updateSegmentTime(segment: segment, startTime: "10:00", endTime: nil) { result in
            guard case .success = result else { return XCTFail("expected success") }
            done.fulfill()
        }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(repository.createEditCalls.count, 1)
        XCTAssertEqual(repository.createEditCalls.first?.startDate, "2025-12-08 10:00")
        XCTAssertEqual(repository.createEditCalls.first?.endDate, "2025-12-08 10:00")
    }

    func testSegmentEditWithAKnownEndSendsThatEnd() {
        let (viewModel, repository, _) = makeViewModel()
        let segment = viewModel.timeline!.tripProfile!.segments.first { $0.title == "Gothic Quarter Deep Dive" }!
        let done = expectation(description: "updateSegmentTime")

        viewModel.updateSegmentTime(segment: segment, startTime: "10:00", endTime: "12:00") { _ in done.fulfill() }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(repository.createEditCalls.first?.endDate, "2025-12-08 12:00")
    }

    func testStepOfTwentyFiveHoursMovedToElevenSendsTheLastMinuteOfTheDay() {
        let (viewModel, _, stepRepository) = makeViewModel()
        var step = wideRangeStep(in: viewModel)
        step.startDateTimes = "2025-12-08 10:00"
        step.endDateTimes = "2025-12-09 11:00"
        stepRepository.editResult = .success(step)
        let done = expectation(description: "submitStepTimeEdit")

        viewModel.submitStepTimeEdit(step: step, startTime: "11:00", endTime: nil) { _ in done.fulfill() }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(stepRepository.editedSteps.first?.startTime, "11:00")
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "23:59")
    }

    func testStepMovedToTheLastMinuteIsSentAsAPointThere() {
        let (viewModel, _, stepRepository) = makeViewModel()
        var step = wideRangeStep(in: viewModel)
        step.startDateTimes = "2025-12-08 10:00"
        step.endDateTimes = "2025-12-08 11:30"
        stepRepository.editResult = .success(step)
        let done = expectation(description: "submitStepTimeEdit")

        viewModel.submitStepTimeEdit(step: step, startTime: "23:59", endTime: nil) { _ in done.fulfill() }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(stepRepository.editedSteps.first?.startTime, "23:59")
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "23:59")
    }

    func testTimeSheetOpensStartOnlyForAnUnknownDuration() {
        let start = Date(timeIntervalSince1970: 1_773_162_000)
        let startOnly = TRPTimeRangeSelectionViewController()
        startOnly.setInitialSavedTimes(from: start, to: nil)
        XCTAssertTrue(startOnly.isSelectionConfirmable)

        let sameMinute = TRPTimeRangeSelectionViewController()
        sameMinute.setInitialSavedTimes(from: start, to: start)
        XCTAssertTrue(sameMinute.isSelectionConfirmable)

        let ranged = TRPTimeRangeSelectionViewController()
        ranged.setInitialSavedTimes(from: start, to: start.addingTimeInterval(3600))
        XCTAssertTrue(ranged.isSelectionConfirmable)
    }
}
