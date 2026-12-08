import XCTest
import UIKit
import TRPFoundationKit
@testable import TRPCoreKit

/// Step edit from the time-selection sheet goes through `submitStepTimeEdit`; segment time edits that cannot
/// resolve their segment report the generic error after the bottom-sheet loader hides.
final class TRPStepTimeSubmissionTests: XCTestCase {

    private let genericText = TimelineLocalizationKeys.localized(TimelineLocalizationKeys.errorSomethingWentWrong)

    private func makeTimelineViewModel() -> (TRPTimelineItineraryViewModel, RecordingTimelineRepository, RecordingStepRepository, LoaderRecordingDelegateSpy) {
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
        let spy = LoaderRecordingDelegateSpy()
        viewModel.delegate = spy
        return (viewModel, repository, stepRepository, spy)
    }

    private func narrowRangeStep(in viewModel: TRPTimelineItineraryViewModel) -> TRPTimelineStep {
        viewModel.timeline!.plans!.first { $0.id == "25460" }!.steps.first { $0.id == 126405 }!
    }

    private func utcDay(_ ymd: String) -> Date {
        let parts = ymd.split(separator: "-").map { Int($0)! }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))!
    }

    private func makeSelectionViewModel(step: TRPTimelineStep, submitter: AddPlanStepTimeSubmitting?) -> (AddPlanTimeSelectionViewModel, SelectionDelegateSpy) {
        let day = utcDay("2025-12-08")
        var data = AddPlanData()
        data.selectedDay = day
        data.availableDays = [day]
        data.tripHash = "hash"
        let model = AddPlanTimeSelectionViewModel(step: step, planData: data)
        model.currentDate = { Date(timeIntervalSince1970: 1_764_547_200) }
        model.stepTimeSubmitter = submitter
        let spy = SelectionDelegateSpy()
        model.delegate = spy
        return (model, spy)
    }

    private func pick(_ time: String, on model: AddPlanTimeSelectionViewModel) {
        model.selectTimeSlot(DisplayTimeSlot(time: time, price: nil, isDisabled: false))
    }

    // MARK: - Slot path

    func testSlotInsideSegmentEditsTheStepOnceWithoutSegmentRequest() {
        let (timelineVM, repository, stepRepository, _) = makeTimelineViewModel()
        let step = narrowRangeStep(in: timelineVM)
        stepRepository.editResult = .success(step)
        let (model, spy) = makeSelectionViewModel(step: step, submitter: timelineVM)
        pick("10:00", on: model)

        model.updateActivityStep()

        wait(for: [spy.succeeded], timeout: 2)
        XCTAssertTrue(repository.createEditCalls.isEmpty)
        XCTAssertEqual(stepRepository.editedSteps.map { $0.stepId }, [step.id])
        XCTAssertEqual(spy.shownLoaders, [.inView])
        XCTAssertTrue(spy.errors.isEmpty)
    }

    func testSlotOutsideSegmentWidensTheSegmentBeforeEditingTheStep() {
        let (timelineVM, repository, stepRepository, _) = makeTimelineViewModel()
        let step = narrowRangeStep(in: timelineVM)
        stepRepository.editResult = .success(step)
        let (model, spy) = makeSelectionViewModel(step: step, submitter: timelineVM)
        pick("23:00", on: model)

        model.updateActivityStep()

        wait(for: [spy.succeeded], timeout: 2)
        XCTAssertEqual(repository.createEditCalls.count, 1)
        XCTAssertEqual(repository.createEditCalls.first?.startDate, "2025-12-08 09:00")
        XCTAssertNotNil(repository.createEditCalls.first?.endDate)
        XCTAssertNotEqual(repository.createEditCalls.first?.endDate, "2025-12-08 22:00")
        XCTAssertEqual(stepRepository.editedSteps.map { $0.stepId }, [step.id])
        XCTAssertEqual(Array(repository.callOrder.prefix(2)), ["createEditTimelineSegment", "editStep"])
        XCTAssertEqual(spy.shownLoaders, [.inView])
    }

    func testSegmentFailureOnTheSlotPathSkipsTheStepAndHidesTheInViewLoaderOnce() {
        let (timelineVM, repository, stepRepository, _) = makeTimelineViewModel()
        let step = narrowRangeStep(in: timelineVM)
        repository.createEditResult = .failure(GeneralError.customMessage("segment update failed"))
        let (model, spy) = makeSelectionViewModel(step: step, submitter: timelineVM)
        pick("23:00", on: model)

        model.updateActivityStep()

        wait(for: [spy.errored], timeout: 2)
        XCTAssertTrue(stepRepository.editedSteps.isEmpty)
        XCTAssertEqual(spy.shownLoaders, [.inView])
        XCTAssertEqual(spy.hiddenLoaders, [.inView])
        XCTAssertEqual(spy.errors.count, 1)
        XCTAssertEqual(spy.errors.first?.localizedDescription, genericText)
        XCTAssertEqual(spy.successCount, 0)
    }

    func testMissingSubmitterShowsTheGenericErrorWithoutLoaderOrRequest() {
        let (timelineVM, repository, stepRepository, _) = makeTimelineViewModel()
        let step = narrowRangeStep(in: timelineVM)
        let (model, spy) = makeSelectionViewModel(step: step, submitter: nil)
        pick("10:00", on: model)

        model.updateActivityStep()

        XCTAssertEqual(spy.errors.first?.localizedDescription, genericText)
        XCTAssertTrue(spy.shownLoaders.isEmpty)
        XCTAssertTrue(repository.createEditCalls.isEmpty)
        XCTAssertTrue(stepRepository.editedSteps.isEmpty)
    }

    // MARK: - updateSegmentTime unresolved segment

    private func assertGenericFailure(_ viewModel: TRPTimelineItineraryViewModel, _ spy: LoaderRecordingDelegateSpy, _ repository: RecordingTimelineRepository, segment: TRPTimelineSegment) {
        var completionResult: Result<Bool, Error>?
        viewModel.updateSegmentTime(segment: segment, startTime: "09:00", endTime: "10:00") { completionResult = $0 }

        XCTAssertEqual(spy.hiddenPresentations, [.bottomSheet])
        XCTAssertTrue(spy.shownPresentations.isEmpty)
        XCTAssertTrue(spy.errors.isEmpty, "error must wait for the loader to finish hiding")
        spy.capturedHideLottieCompletion?()
        XCTAssertEqual(spy.errors.count, 1)
        XCTAssertEqual(spy.errors.first?.localizedDescription, genericText)
        guard case .failure? = completionResult else { return XCTFail("expected failure completion") }
        XCTAssertTrue(repository.createEditCalls.isEmpty)
        XCTAssertTrue(repository.callOrder.isEmpty)
    }

    func testUpdateSegmentTimeForASegmentOutsideTheTripProfileReportsTheGenericError() {
        let (viewModel, repository, _, spy) = makeTimelineViewModel()
        let stranger = TRPTimelineSegment()
        stranger.startDate = "2025-12-08 09:00"
        stranger.endDate = "2025-12-08 22:00"

        assertGenericFailure(viewModel, spy, repository, segment: stranger)
    }

    func testUpdateSegmentTimeForASegmentWithoutStartDateReportsTheGenericError() {
        let (viewModel, repository, _, spy) = makeTimelineViewModel()
        let segment = viewModel.timeline!.tripProfile!.segments.first { $0.title == "Gothic Quarter Deep Dive" }!
        segment.startDate = nil

        assertGenericFailure(viewModel, spy, repository, segment: segment)
    }

    // MARK: - preferredContentHeight

    private func makeSheet() -> AddPlanTimeSelectionVC {
        let day1 = Calendar.current.date(byAdding: .day, value: 30, to: Date())!
        let day2 = Calendar.current.date(byAdding: .day, value: 31, to: Date())!
        var data = AddPlanData()
        data.selectedDay = day1
        data.availableDays = [day1, day2]
        data.tripHash = "hash"
        let tour = TRPTourProduct(id: "p1", productId: "p1", cityId: 1, name: "Tour", image: nil, gallery: nil, duration: 60,
                                  price: nil, rating: nil, ratingCount: nil, description: nil, webUrl: nil, phone: nil,
                                  hours: nil, address: nil, icon: "", coordinate: TRPLocation(lat: 4.7, lon: -74.1),
                                  categories: [], tags: [], distance: nil, status: true, offers: [], additionalData: nil,
                                  slots: [TRPTourSlot(date: CityDayClock.dayKey(day1), time: "10:00", price: nil)])
        let sheet = AddPlanTimeSelectionVC(tour: tour, planData: data)
        sheet.view.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        sheet.loadViewIfNeeded()
        sheet.timeSlotsDidLoad()
        return sheet
    }

    private func infoLabel(in sheet: AddPlanTimeSelectionVC) -> UILabel? {
        let text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.unavailableDaysInfo)
        return sheet.view.labels().first { $0.text == text }
    }

    func testPreferredHeightGrowsByExactlyTheInfoExtraWhileTheGreyDayLabelIsVisible() {
        let sheet = makeSheet()
        let label = infoLabel(in: sheet)
        XCTAssertNotNil(label)
        XCTAssertEqual(label?.isHidden, false)
        let visibleHeight = sheet.preferredContentHeight

        label?.isHidden = true
        let hiddenHeight = sheet.preferredContentHeight

        let width = sheet.view.bounds.width
        let extra = AddPlanTimeSelectionVC.unavailableDaysInfoExtraHeight(isVisible: true, availableWidth: width)
        XCTAssertGreaterThan(extra, 0)
        XCTAssertEqual(visibleHeight - hiddenHeight, extra, accuracy: 0.001)
    }

    func testHeaderHeightStepModeIsNavigationBarPlusTitleSpacingPlusOneLine() {
        let line = ceil(FontSet.montserratLight.font(12).lineHeight)
        let height = AddPlanTimeSelectionVC.headerHeight(showsDayFilter: false, isUnavailableDaysInfoVisible: false, availableWidth: 320)
        XCTAssertEqual(height, 56 + 24 + line, accuracy: 0.001)
    }

    func testHeaderHeightAddModeCoversNavigationDayFilterAndBothLabels() {
        let line = ceil(FontSet.montserratLight.font(12).lineHeight)
        let height = AddPlanTimeSelectionVC.headerHeight(showsDayFilter: true, isUnavailableDaysInfoVisible: false, availableWidth: 320)
        XCTAssertEqual(height, 56 + 25 + line + 16 + 74 + 24 + line, accuracy: 0.001)
    }

    func testHeaderHeightAddModeIsTallerThanStepMode() {
        let step = AddPlanTimeSelectionVC.headerHeight(showsDayFilter: false, isUnavailableDaysInfoVisible: false, availableWidth: 320)
        let add = AddPlanTimeSelectionVC.headerHeight(showsDayFilter: true, isUnavailableDaysInfoVisible: false, availableWidth: 320)
        XCTAssertGreaterThan(add, step)
    }

    func testHeaderHeightVisibleInfoLineAddsExactlyTheInfoExtra() {
        let hidden = AddPlanTimeSelectionVC.headerHeight(showsDayFilter: true, isUnavailableDaysInfoVisible: false, availableWidth: 320)
        let visible = AddPlanTimeSelectionVC.headerHeight(showsDayFilter: true, isUnavailableDaysInfoVisible: true, availableWidth: 320)
        let extra = AddPlanTimeSelectionVC.unavailableDaysInfoExtraHeight(isVisible: true, availableWidth: 320)
        XCTAssertEqual(visible - hidden, extra, accuracy: 0.001)
    }

    func testHeaderHeightStepModeIgnoresTheInfoLine() {
        let hidden = AddPlanTimeSelectionVC.headerHeight(showsDayFilter: false, isUnavailableDaysInfoVisible: false, availableWidth: 320)
        let visible = AddPlanTimeSelectionVC.headerHeight(showsDayFilter: false, isUnavailableDaysInfoVisible: true, availableWidth: 320)
        XCTAssertEqual(hidden, visible, accuracy: 0.001)
    }

    private func tour(slots: [TRPTourSlot]) -> TRPTourProduct {
        TRPTourProduct(id: "p1", productId: "p1", cityId: 1, name: "Tour", image: nil, gallery: nil, duration: 60,
                       price: nil, rating: nil, ratingCount: nil, description: nil, webUrl: nil, phone: nil,
                       hours: nil, address: nil, icon: "", coordinate: TRPLocation(lat: 4.7, lon: -74.1),
                       categories: [], tags: [], distance: nil, status: true, offers: [], additionalData: nil,
                       slots: slots)
    }

    /// Builds an add-mode sheet from preloaded slots and lets production's own `fetchTimeSlots` deliver them.
    /// A nil time in `day1Times` / `day2Times` is a flexible slot on that day.
    private func makeAddSheet(day1Times: [String?], day2Times: [String?]) -> AddPlanTimeSelectionVC {
        let day1 = Calendar.current.date(byAdding: .day, value: 30, to: Date())!
        let day2 = Calendar.current.date(byAdding: .day, value: 31, to: Date())!
        var data = AddPlanData()
        data.selectedDay = day1
        data.availableDays = [day1, day2]
        data.tripHash = "hash"
        let slots = day1Times.map { TRPTourSlot(date: CityDayClock.dayKey(day1), time: $0, price: nil) }
            + day2Times.map { TRPTourSlot(date: CityDayClock.dayKey(day2), time: $0, price: nil) }
        let sheet = AddPlanTimeSelectionVC(tour: tour(slots: slots), planData: data)
        sheet.loadViewIfNeeded()
        drainMainQueue()
        return sheet
    }

    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
    }

    /// Places the sheet at the bottom of a full-screen window at its own `preferredContentHeight`,
    /// with the safe area of a bottom sheet: nothing on top, the 34pt home indicator at the bottom.
    /// - Parameter width: sheet width; the screen width when nil.
    private func host(_ sheet: AddPlanTimeSelectionVC, width: CGFloat? = nil,
                      file: StaticString = #filePath, line: UInt = #line) -> UIWindow {
        let window = UIWindow(frame: UIScreen.main.bounds)
        let container = UIViewController()
        window.rootViewController = container
        window.makeKeyAndVisible()
        container.addChild(sheet)
        container.view.addSubview(sheet.view)
        sheet.didMove(toParent: container)
        let bounds = container.view.bounds
        let sheetWidth = width ?? bounds.width
        sheet.view.frame = CGRect(x: 0, y: 0, width: sheetWidth, height: bounds.height)
        for _ in 0..<3 {
            sheet.view.setNeedsLayout()
            sheet.view.layoutIfNeeded()
            let height = sheet.preferredContentHeight
            sheet.view.frame = CGRect(x: 0, y: bounds.height - height, width: sheetWidth, height: height)
            sheet.view.setNeedsLayout()
            sheet.view.layoutIfNeeded()
            let insets = sheet.view.safeAreaInsets
            let additional = sheet.additionalSafeAreaInsets
            sheet.additionalSafeAreaInsets = UIEdgeInsets(top: additional.top - insets.top, left: 0,
                                                          bottom: additional.bottom + 34 - insets.bottom, right: 0)
        }
        sheet.view.setNeedsLayout()
        sheet.view.layoutIfNeeded()
        XCTAssertEqual(sheet.view.safeAreaInsets.top, 0, accuracy: 0.5, "sheet top inset", file: file, line: line)
        XCTAssertEqual(sheet.view.safeAreaInsets.bottom, 34, accuracy: 0.5, "sheet bottom inset", file: file, line: line)
        XCTAssertEqual(sheet.view.bounds.width, sheetWidth, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(sheet.view.bounds.height, sheet.preferredContentHeight, accuracy: 0.5, file: file, line: line)
        return window
    }

    private func frame(of subview: UIView, in sheet: AddPlanTimeSelectionVC) -> CGRect {
        subview.convert(subview.bounds, to: sheet.view)
    }

    private func label(_ key: String, in sheet: AddPlanTimeSelectionVC) -> UILabel? {
        let text = AddPlanLocalizationKeys.localized(key)
        return sheet.view.labels().first { $0.text == text }
    }

    private func grid(of sheet: AddPlanTimeSelectionVC) -> UICollectionView? {
        sheet.view.allSubviews().compactMap { $0 as? UICollectionView }.first { $0.dataSource === sheet }
    }

    private func fittingHeight(of label: UILabel) -> CGFloat {
        label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
    }

    /// Asserts the title keeps its height and sits between the header and the content below it,
    /// and the continue button lies fully inside the sheet's safe area.
    private func assertHeaderAndContinueButton(in sheet: AddPlanTimeSelectionVC, contentTop: CGFloat, expectsDayFilter: Bool,
                                               file: StaticString, line: UInt) {
        guard let title = label(AddPlanLocalizationKeys.selectATime, in: sheet) else {
            return XCTFail("title label not found", file: file, line: line)
        }
        let titleFrame = frame(of: title, in: sheet)
        XCTAssertGreaterThanOrEqual(title.frame.height + 0.5, title.intrinsicContentSize.height, "title height", file: file, line: line)
        XCTAssertLessThanOrEqual(titleFrame.maxY, contentTop + 0.5, "title overlaps content", file: file, line: line)
        let dayFilter = sheet.view.allSubviews().first { $0 is TRPTimelineDayFilterView && $0.window != nil }
        if expectsDayFilter {
            if let dayFilter {
                XCTAssertGreaterThanOrEqual(titleFrame.minY, frame(of: dayFilter, in: sheet).maxY - 0.5, "title overlaps day filter", file: file, line: line)
            } else {
                XCTFail("day filter not found", file: file, line: line)
            }
        }

        let continueText = CommonLocalizationKeys.localized(CommonLocalizationKeys.continueButton)
        guard let continueButton = sheet.view.allSubviews().compactMap({ $0 as? UIButton }).first(where: { $0.title(for: .normal) == continueText }) else {
            return XCTFail("continue button not found", file: file, line: line)
        }
        let buttonFrame = frame(of: continueButton, in: sheet)
        XCTAssertGreaterThan(buttonFrame.height, 0, "continue button height", file: file, line: line)
        XCTAssertGreaterThanOrEqual(buttonFrame.minY, sheet.view.safeAreaInsets.top - 0.5, "continue button above the sheet", file: file, line: line)
        XCTAssertLessThanOrEqual(buttonFrame.maxY, sheet.view.bounds.height - sheet.view.safeAreaInsets.bottom + 0.5,
                                 "continue button below the safe area", file: file, line: line)
    }

    /// Extra height tolerated above the measured content: the sheet rounds each measured text height and its total height up.
    private static let gridHeightTolerance: CGFloat = 2

    /// Extra space tolerated below the flexible subtitle beyond its 32pt gap to the continue button: the same ceil rounding.
    private static let flexibleSlackTolerance: CGFloat = 3

    /// Asserts the time grid gets the full height of its rows and the sheet leaves no more than `slack` of unused space.
    private func assertGridLayout(in sheet: AddPlanTimeSelectionVC, expectsDayFilter: Bool, minimumItems: Int,
                                  slack: CGFloat = TRPStepTimeSubmissionTests.gridHeightTolerance,
                                  file: StaticString = #filePath, line: UInt = #line) {
        guard let grid = grid(of: sheet) else {
            return XCTFail("collection view not found", file: file, line: line)
        }
        let items = grid.numberOfItems(inSection: 0)
        XCTAssertGreaterThanOrEqual(items, minimumItems, "grid items", file: file, line: line)
        XCTAssertFalse(grid.isHidden, "grid hidden", file: file, line: line)
        let rows = CGFloat(Int(ceil(Double(items) / 4.0)))
        let required = rows * 40 + max(0, rows - 1) * 12
        let gridFrame = frame(of: grid, in: sheet)
        XCTAssertGreaterThanOrEqual(gridFrame.height + 0.5, required, "grid squeezed", file: file, line: line)
        XCTAssertLessThanOrEqual(gridFrame.height, required + slack, "sheet taller than its content", file: file, line: line)
        assertHeaderAndContinueButton(in: sheet, contentTop: gridFrame.minY, expectsDayFilter: expectsDayFilter, file: file, line: line)
    }

    func testAddModeLayoutKeepsTheGridAndContinueButtonWhileTheGreyLineIsHidden() {
        let sheet = makeAddSheet(day1Times: ["09:00", "10:00", "11:00", "12:00", "13:00", "14:00"], day2Times: ["10:00"])
        XCTAssertEqual(infoLabel(in: sheet)?.isHidden, true)
        let window = host(sheet)
        assertGridLayout(in: sheet, expectsDayFilter: true, minimumItems: 6)
        window.isHidden = true
    }

    func testAddModeLayoutKeepsTheGridAndContinueButtonWhileTheGreyLineIsVisible() {
        let sheet = makeAddSheet(day1Times: ["09:00", "10:00", "11:00", "12:00", "13:00", "14:00"], day2Times: [])
        XCTAssertEqual(infoLabel(in: sheet)?.isHidden, false)
        let window = host(sheet)
        assertGridLayout(in: sheet, expectsDayFilter: true, minimumItems: 6)
        window.isHidden = true
    }

    /// Asserts the flexible card and its subtitle keep their fitting heights and sit between the header and the continue button.
    private func assertFlexibleLayout(in sheet: AddPlanTimeSelectionVC, slack: CGFloat = TRPStepTimeSubmissionTests.flexibleSlackTolerance,
                                      file: StaticString = #filePath, line: UInt = #line) {
        guard let cardLabel = label(AddPlanLocalizationKeys.flexibleTimeInfo, in: sheet),
              let card = cardLabel.superview,
              let subtitle = label(AddPlanLocalizationKeys.flexibleTimePinTopHint, in: sheet) else {
            return XCTFail("flexible block not found", file: file, line: line)
        }
        XCTAssertFalse(card.isHidden, "card hidden", file: file, line: line)
        XCTAssertFalse(subtitle.isHidden, "subtitle hidden", file: file, line: line)
        XCTAssertEqual(grid(of: sheet)?.isHidden, true, "grid visible", file: file, line: line)
        let cardFrame = frame(of: card, in: sheet)
        let subtitleFrame = frame(of: subtitle, in: sheet)
        XCTAssertGreaterThanOrEqual(cardLabel.frame.height + 0.5, fittingHeight(of: cardLabel), "card label squeezed", file: file, line: line)
        XCTAssertGreaterThanOrEqual(cardFrame.height + 0.5, 16 + max(20, fittingHeight(of: cardLabel)) + 16, "card squeezed", file: file, line: line)
        XCTAssertGreaterThanOrEqual(subtitle.frame.height + 0.5, fittingHeight(of: subtitle), "subtitle squeezed", file: file, line: line)
        XCTAssertGreaterThanOrEqual(subtitleFrame.minY, cardFrame.maxY + 8 - 0.5, "subtitle overlaps card", file: file, line: line)
        let continueText = CommonLocalizationKeys.localized(CommonLocalizationKeys.continueButton)
        if let continueButton = sheet.view.allSubviews().compactMap({ $0 as? UIButton }).first(where: { $0.title(for: .normal) == continueText }) {
            let gap = frame(of: continueButton, in: sheet).minY - subtitleFrame.maxY
            XCTAssertLessThanOrEqual(subtitleFrame.maxY, frame(of: continueButton, in: sheet).minY - 32 + 0.5,
                                     "subtitle too close to continue", file: file, line: line)
            XCTAssertLessThanOrEqual(gap - 32, slack, "unused space below the subtitle", file: file, line: line)
        }
        assertHeaderAndContinueButton(in: sheet, contentTop: cardFrame.minY, expectsDayFilter: true, file: file, line: line)
    }

    /// Runs at 375pt, the width at which the flexible subtitle wraps to two lines.
    func testAddModeLayoutKeepsTheFlexibleCardSubtitleAndContinueButtonOnANarrowPhone() {
        let sheet = makeAddSheet(day1Times: [nil], day2Times: [nil])
        let window = host(sheet, width: 375)
        defer { window.isHidden = true }
        assertFlexibleLayout(in: sheet)
    }

    /// Registers the SDK fonts first, as the SDK does at launch, so the text measures the same whatever test ran before.
    func testAddModeLayoutKeepsTheFlexibleCardSubtitleAndContinueButtonAtTheFullScreenWidth() {
        TRPFonts.registerAll()
        let sheet = makeAddSheet(day1Times: [nil], day2Times: [nil])
        let window = host(sheet)
        defer { window.isHidden = true }
        assertFlexibleLayout(in: sheet)
    }

    func testSlotGridHeightFollowsTheRowCount() {
        XCTAssertEqual(AddPlanTimeSelectionVC.slotGridHeight(cellCount: 0), 40)
        XCTAssertEqual(AddPlanTimeSelectionVC.slotGridHeight(cellCount: 4), 40)
        XCTAssertEqual(AddPlanTimeSelectionVC.slotGridHeight(cellCount: 5), 92)
        XCTAssertEqual(AddPlanTimeSelectionVC.slotGridHeight(cellCount: 9), 144)
    }

    func testStepModeLayoutKeepsTheGridAndContinueButton() {
        let ymd = CityDayClock.ymd(of: Date().addingTimeInterval(30 * 86_400))
        let day = CityDayClock.tripDay(fromYMD: ymd)!
        var step = TRPTimelineMockData.getMockTimeline().plans!.first { $0.id == "25460" }!.steps.first { $0.id == 126405 }!
        step.startDateTimes = "\(ymd) 10:00:00"
        step.endDateTimes = "\(ymd) 11:00:00"
        var data = AddPlanData()
        data.selectedDay = day
        data.availableDays = [day]
        data.tripHash = "hash"

        TourScheduleStubURLProtocol.dayString = CityDayClock.dayKey(day)
        TourScheduleStubURLProtocol.times = ["09:00", "10:00", "11:00", "12:00", "13:00", "14:00"]
        TourScheduleStubURLProtocol.servedSchedules = 0
        URLProtocol.registerClass(TourScheduleStubURLProtocol.self)
        defer { URLProtocol.unregisterClass(TourScheduleStubURLProtocol.self) }

        let sheet = AddPlanTimeSelectionVC(step: step, planData: data)
        sheet.loadViewIfNeeded()
        let deadline = Date().addingTimeInterval(5)
        while (grid(of: sheet)?.numberOfItems(inSection: 0) ?? 0) < 6 && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(TourScheduleStubURLProtocol.servedSchedules, 1)

        let window = host(sheet)
        assertGridLayout(in: sheet, expectsDayFilter: false, minimumItems: 6)
        window.isHidden = true
    }

    func testInfoExtraHeightIsZeroWhenHiddenAndPositiveWhenVisibleAtWidth320() {
        XCTAssertEqual(AddPlanTimeSelectionVC.unavailableDaysInfoExtraHeight(isVisible: false, availableWidth: 320), 0)
        XCTAssertGreaterThan(AddPlanTimeSelectionVC.unavailableDaysInfoExtraHeight(isVisible: true, availableWidth: 320), 0)
    }

    func testInfoExtraHeightCoversTheWrappedLinesOfTheEnglishTextAtWidth320() {
        let text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.unavailableDaysInfo)
        let font = FontSet.montserratLight.font(12)
        let bounds = CGSize(width: 288, height: CGFloat.greatestFiniteMagnitude)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let measured: CGFloat = (text as NSString).boundingRect(with: bounds,
                                                                options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                                attributes: attributes, context: nil).height
        let lines = ceil(measured / font.lineHeight)
        XCTAssertGreaterThanOrEqual(lines, 2)
        let extra = AddPlanTimeSelectionVC.unavailableDaysInfoExtraHeight(isVisible: true, availableWidth: 320)
        let expectedMinimum: CGFloat = font.lineHeight * lines + 8 + 16 - 24 - 1
        XCTAssertGreaterThanOrEqual(extra, expectedMinimum)
    }

    // MARK: - Catalog duration vs the step's current length

    private func stepWithCatalogDuration(_ duration: Int?, in viewModel: TRPTimelineItineraryViewModel) -> TRPTimelineStep {
        var step = narrowRangeStep(in: viewModel)
        step.poi?.duration = duration
        return step
    }

    func testUnknownCatalogDurationKeepsTheStepLengthThroughTheSheet() {
        let (timelineVM, repository, stepRepository, _) = makeTimelineViewModel()
        let step = stepWithCatalogDuration(nil, in: timelineVM)
        stepRepository.editResult = .success(step)
        let (model, spy) = makeSelectionViewModel(step: step, submitter: timelineVM)
        pick("10:00", on: model)

        model.updateActivityStep()

        wait(for: [spy.succeeded], timeout: 2)
        XCTAssertTrue(repository.createEditCalls.isEmpty)
        XCTAssertEqual(stepRepository.editedSteps.first?.startTime, "10:00")
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "12:00")
    }

    func testUnknownCatalogDurationKeepsTheStepLengthAndWidensTheSegmentWhenItPassesItsEnd() {
        let (timelineVM, repository, stepRepository, _) = makeTimelineViewModel()
        let step = stepWithCatalogDuration(0, in: timelineVM)
        stepRepository.editResult = .success(step)
        let (model, spy) = makeSelectionViewModel(step: step, submitter: timelineVM)
        pick("21:00", on: model)

        model.updateActivityStep()

        wait(for: [spy.succeeded], timeout: 2)
        XCTAssertEqual(repository.createEditCalls.count, 1)
        XCTAssertEqual(stepRepository.editedSteps.first?.startTime, "21:00")
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "23:00")
    }

    func testKnownCatalogDurationReplacesTheStepLengthThroughTheSheet() {
        let (timelineVM, _, stepRepository, _) = makeTimelineViewModel()
        let step = stepWithCatalogDuration(30, in: timelineVM)
        stepRepository.editResult = .success(step)
        let (model, spy) = makeSelectionViewModel(step: step, submitter: timelineVM)
        pick("10:00", on: model)

        model.updateActivityStep()

        wait(for: [spy.succeeded], timeout: 2)
        XCTAssertEqual(stepRepository.editedSteps.first?.endTime, "10:30")
    }
}

/// Timeline view model delegate that records loader presentations and holds the hide completion until the test runs it.
final class LoaderRecordingDelegateSpy: TRPTimelineItineraryViewModelDelegate {
    var errors: [Error] = []
    var shownPresentations: [LottieLoaderPresentation] = []
    var hiddenPresentations: [LottieLoaderPresentation] = []
    var capturedHideLottieCompletion: (() -> Void)?

    func timelineItineraryViewModel(didUpdateTimeline: Bool) {}
    func timelineItineraryViewModel(noCitiesAvailable: Bool) {}
    func timelineItineraryViewModel(someCitiesUnavailable cityNames: [String]) {}
    func viewModel(error: Error) { errors.append(error) }
    func viewModel(showLottie presentation: LottieLoaderPresentation, textMode: LottieLoadingTextMode, completion: (() -> Void)?) {
        shownPresentations.append(presentation)
        completion?()
    }
    func viewModel(hideLottie presentation: LottieLoaderPresentation, completion: (() -> Void)?) {
        hiddenPresentations.append(presentation)
        capturedHideLottieCompletion = completion
    }
}

/// Records what the time-selection view model tells its delegate.
final class SelectionDelegateSpy: AddPlanTimeSelectionViewModelDelegate {
    var errors: [Error] = []
    var shownLoaders: [LottieLoaderPresentation] = []
    var hiddenLoaders: [LottieLoaderPresentation] = []
    var successCount = 0
    let succeeded = XCTestExpectation(description: "stepUpdateDidSucceed")
    let errored = XCTestExpectation(description: "error")

    func timeSlotsDidLoad() {}
    func segmentCreationDidSucceed() {}
    func segmentUpdateDidSucceed() {}
    func stepUpdateDidSucceed() { successCount += 1; succeeded.fulfill() }
    func viewModel(dataLoaded: Bool) {}
    func viewModel(error: Error) { errors.append(error); errored.fulfill() }
    func viewModel(showPreloader: Bool) {}
    func viewModel(showMessage: String, type: EvrAlertLevel) {}
    func viewModel(showLottie presentation: LottieLoaderPresentation, textMode: LottieLoadingTextMode, completion: (() -> Void)?) {
        shownLoaders.append(presentation)
        completion?()
    }
    func viewModel(hideLottie presentation: LottieLoaderPresentation, completion: (() -> Void)?) {
        hiddenLoaders.append(presentation)
        completion?()
    }
}

/// Answers the tour schedule request with `times` on `dayString` and fails every other request offline.
private final class TourScheduleStubURLProtocol: URLProtocol {
    static var dayString = ""
    static var times: [String] = []
    private static let servedSchedulesLock = NSLock()
    private static var servedSchedulesStorage = 0

    /// Number of schedule requests answered; safe to read and write from the URL loading thread and the test thread.
    static var servedSchedules: Int {
        get {
            servedSchedulesLock.lock()
            defer { servedSchedulesLock.unlock() }
            return servedSchedulesStorage
        }
        set {
            servedSchedulesLock.lock()
            defer { servedSchedulesLock.unlock() }
            servedSchedulesStorage = newValue
        }
    }

    private static func recordServedSchedule() {
        servedSchedulesLock.lock()
        defer { servedSchedulesLock.unlock() }
        servedSchedulesStorage += 1
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.path.hasSuffix("/schedule") else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        Self.recordServedSchedule()
        let day = Self.dayString
        let slots = Self.times.map { ["time": $0] }
        let body: [String: Any] = [
            "status": 200,
            "success": true,
            "data": ["productId": "p1", "title": "Tour", "date": day, "dates": [["date": day, "slots": slots]]]
        ]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private extension UIView {
    func allSubviews() -> [UIView] {
        subviews + subviews.flatMap { $0.allSubviews() }
    }

    func labels() -> [UILabel] {
        var result: [UILabel] = (self as? UILabel).map { [$0] } ?? []
        for sub in subviews { result += sub.labels() }
        return result
    }
}
