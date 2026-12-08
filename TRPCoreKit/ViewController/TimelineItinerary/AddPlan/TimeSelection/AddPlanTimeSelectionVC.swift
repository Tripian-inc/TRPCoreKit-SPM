//
//  AddPlanTimeSelectionVC.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 29.12.2025.
//  Copyright © 2024 Tripian Inc. All rights reserved.
//

import UIKit

public class AddPlanTimeSelectionVC: TRPBaseUIViewController, DynamicHeightPresentable {

    // MARK: - DynamicHeightPresentable
    public var preferredContentHeight: CGFloat {
        let removeButtonBlock = showsRemoveButton ? Self.actionButtonSpacing + Self.actionButtonHeight : 0
        let bottom: CGFloat = 16 + Self.actionButtonHeight + removeButtonBlock + bottomSafeAreaInset

        let allDaysUnavailable = viewModel?.allDaysUnavailable() == true
        let isFlexible = !allDaysUnavailable && viewModel?.isSelectedDayFlexible() == true

        let availableWidth = (view.bounds.width > 0)
            ? view.bounds.width
            : UIScreen.main.bounds.width
        let labelFont = FontSet.montserratMedium.font(14)
        let cardLabelMaxWidth = max(0, availableWidth - 92)

        let dayNoticeContribution: CGFloat
        if !allDaysUnavailable, let noticeText = viewModel?.dayNoticeText() {
            let noticeLabelHeight = Self.textHeight(for: noticeText, font: labelFont, maxWidth: cardLabelMaxWidth)
            dayNoticeContribution = 16 + max(20, noticeLabelHeight) + 16 + 16
        } else {
            dayNoticeContribution = 0
        }

        let middle: CGFloat
        if allDaysUnavailable {
            let bannerText = viewModel?.unavailableBannerText() ?? ""
            let bannerLabelHeight = Self.textHeight(for: bannerText, font: labelFont, maxWidth: cardLabelMaxWidth)
            let bannerHeight = 16 + max(20, bannerLabelHeight) + 16
            middle = 16 + bannerHeight + 16
        } else if isFlexible {
            let subtitleMaxWidth = max(0, availableWidth - 32)

            let cardLabelText = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.flexibleTimeInfo)
            let subtitleText = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.flexibleTimePinTopHint)

            let cardLabelHeight = Self.textHeight(for: cardLabelText, font: labelFont, maxWidth: cardLabelMaxWidth)
            let subtitleHeight = Self.textHeight(for: subtitleText, font: labelFont, maxWidth: subtitleMaxWidth)

            let cardHeight = 16 + max(20, cardLabelHeight) + 16

            middle = 16 + cardHeight + 8 + subtitleHeight + 32
        } else {
            let displayedCount = viewModel?.getDisplayedTimeSlots().count ?? 0
            let extraForShowMore = (viewModel?.hasMoreTimeSlotsToShow() == true) ? 1 : 0
            let gridHeight = Self.slotGridHeight(cellCount: displayedCount + extraForShowMore)

            let showSoldOut = viewModel?.shouldShowSoldOutWarning == true
            let soldOutContribution: CGFloat
            if showSoldOut {
                let soldOutText = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.soldOutWarning)
                let soldOutLabelHeight = Self.textHeight(for: soldOutText, font: labelFont, maxWidth: cardLabelMaxWidth)
                let soldOutHeight = 16 + max(20, soldOutLabelHeight) + 16
                soldOutContribution = soldOutHeight + 16
            } else {
                soldOutContribution = 0
            }

            let scheduleWarningContribution: CGFloat
            if isScheduleWarningVisible, let warningText = scheduleWarningText {
                let maxLabelHeight = ceil(labelFont.lineHeight * CGFloat(Self.scheduleWarningMaxLines))
                let warningLabelMaxWidth = max(0, availableWidth - 84)
                let warningLabelHeight = min(maxLabelHeight, Self.textHeight(for: warningText, font: labelFont, maxWidth: warningLabelMaxWidth))
                scheduleWarningContribution = 12 + max(20, warningLabelHeight) + 12 + 16
            } else {
                scheduleWarningContribution = 0
            }

            middle = 16 + gridHeight + 16 + soldOutContribution + scheduleWarningContribution
        }
        let header = Self.headerHeight(showsDayFilter: viewModel?.isStepEditMode != true,
                                       isUnavailableDaysInfoVisible: isUnavailableDaysInfoVisible,
                                       availableWidth: availableWidth)
        return header + dayNoticeContribution + middle + bottom
    }

    private static let navigationBarHeight: CGFloat = 56
    private static let addToDayLabelTopSpacing: CGFloat = 25
    private static let dayFilterTopSpacing: CGFloat = 16
    private static let dayFilterHeight: CGFloat = 74
    private static let titleTopSpacingWithoutDayFilter: CGFloat = 24
    private static let unavailableDaysInfoTopSpacing: CGFloat = 8
    private static let titleSpacingBelowUnavailableDaysInfo: CGFloat = 16
    private static let titleSpacingBelowDayFilter: CGFloat = 24
    private static let headerLabelFont = FontSet.montserratLight.font(12)
    private static let unavailableDaysInfoFont = FontSet.montserratLight.font(12)
    private static let actionButtonHeight: CGFloat = 48
    private static let actionButtonSpacing: CGFloat = 12
    private static let slotColumnCount = 4
    private static let slotCellHeight: CGFloat = 40
    private static let slotSpacing: CGFloat = 12
    private static let homeIndicatorInset: CGFloat = 34

    /// Height of the time grid holding `cellCount` cells (at least one row), from the same column count,
    /// cell height and spacing the grid is laid out with.
    static func slotGridHeight(cellCount: Int) -> CGFloat {
        let rowCount = max(1, (cellCount + slotColumnCount - 1) / slotColumnCount)
        return CGFloat(rowCount) * slotCellHeight + CGFloat(rowCount - 1) * slotSpacing
    }

    /// The sheet's bottom safe area: the view's own inset once laid out in a window, otherwise the inset of the
    /// window it will be shown in, and the home indicator height only when no window exists yet.
    private var bottomSafeAreaInset: CGFloat {
        let viewInset = view.safeAreaInsets.bottom
        if viewInset > 0 { return viewInset }
        guard let window = view.window ?? UIApplication.currentUIWindow() else { return Self.homeIndicatorInset }
        return window.safeAreaInsets.bottom
    }

    private var isUnavailableDaysInfoVisible: Bool {
        unavailableDaysInfoLabel.superview != nil && !unavailableDaysInfoLabel.isHidden
    }

    /// Height from the navigation bar top to the bottom of the "Select a time" title, measured from the
    /// same spacings, day filter height and fonts the header is laid out with.
    /// - Parameter showsDayFilter: false in step edit mode, where the title sits directly under the navigation bar.
    static func headerHeight(showsDayFilter: Bool, isUnavailableDaysInfoVisible: Bool, availableWidth: CGFloat) -> CGFloat {
        let titleHeight = ceil(headerLabelFont.lineHeight)
        guard showsDayFilter else {
            return navigationBarHeight + titleTopSpacingWithoutDayFilter + titleHeight
        }
        let addToDayLabelHeight = ceil(headerLabelFont.lineHeight)
        let dayFilterBlock = addToDayLabelTopSpacing + addToDayLabelHeight + dayFilterTopSpacing + dayFilterHeight
        let infoExtra = unavailableDaysInfoExtraHeight(isVisible: isUnavailableDaysInfoVisible, availableWidth: availableWidth)
        return navigationBarHeight + dayFilterBlock + titleSpacingBelowDayFilter + infoExtra + titleHeight
    }

    /// Height the grey-day info line adds below the day filter at a sheet width of `availableWidth`; 0 while it is hidden.
    static func unavailableDaysInfoExtraHeight(isVisible: Bool, availableWidth: CGFloat) -> CGFloat {
        guard isVisible else { return 0 }
        let text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.unavailableDaysInfo)
        let labelHeight = textHeight(for: text, font: unavailableDaysInfoFont, maxWidth: max(0, availableWidth - 32))
        return unavailableDaysInfoTopSpacing + labelHeight + titleSpacingBelowUnavailableDaysInfo - titleSpacingBelowDayFilter
    }

    /// Height of `text` in a multi-line `UILabel` of the given font and width, so the estimate wraps like the label on screen.
    private static func textHeight(for text: String, font: UIFont, maxWidth: CGFloat) -> CGFloat {
        guard maxWidth > 0 else { return 0 }
        let label = UILabel()
        label.font = font
        label.numberOfLines = 0
        label.text = text
        return ceil(label.sizeThatFits(CGSize(width: maxWidth, height: .greatestFiniteMagnitude)).height)
    }

    // MARK: - Properties
    private var viewModel: AddPlanTimeSelectionViewModel!

    private static let scheduleWarningMaxLines = 5

    private var scheduleWarningText: String?

    private let scheduleConfirmGate = AddPlanScheduleConfirmGate()

    public var onTimeSelected: ((Date, TimeSlot) -> Void)?

    /// Passes the selected day for navigation.
    public var onSegmentCreated: ((Date?) -> Void)?

    /// Receives the range and day just written, before the timeline refresh it triggers is announced.
    var onTimeSlotScheduled: ((PlannedTimeSlot, Date) -> Void)? {
        get { viewModel.onTimeSlotScheduled }
        set { viewModel.onTimeSlotScheduled = newValue }
    }

    public var onSegmentUpdated: (() -> Void)?

    public var onStepUpdated: (() -> Void)?

    /// Saves the time picked in step edit mode; see `AddPlanTimeSelectionViewModel.stepTimeSubmitter`.
    var stepTimeSubmitter: AddPlanStepTimeSubmitting? {
        get { viewModel.stepTimeSubmitter }
        set { viewModel.stepTimeSubmitter = newValue }
    }

    /// Set by SavedPlans to opt the sheet into the "Select + Remove" layout: the primary
    /// button reads "Select" and a Remove button appears below it. Invoked after the
    /// favourite has been removed so SavedPlans can drop it from its list.
    public var onRemoveFavourite: (() -> Void)?

    /// Set by the change-time presenter (segment/step edit) to drive the host's
    /// "remove from plan" flow when the Remove button is tapped.
    public var onRemoveFromPlan: (() -> Void)?

    private var isSavedPlansContext: Bool { onRemoveFavourite != nil }

    /// Remove button shows for SavedPlans (remove favourite) and change-time edit (remove from plan).
    private var showsRemoveButton: Bool { isSavedPlansContext || viewModel.isEditMode }

    // MARK: - UI Components
    private var customNavigationBar: TRPTimelineCustomNavigationBar!

    private let dayFilterView: TRPTimelineDayFilterView = {
        let view = TRPTimelineDayFilterView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    /// Explains the grey day tiles; shown only while at least one day is unselectable.
    private let unavailableDaysInfoLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.unavailableDaysInfo)
        label.font = AddPlanTimeSelectionVC.unavailableDaysInfoFont
        label.textColor = ColorSet.fgWeak.uiColor
        label.numberOfLines = 0
        label.isHidden = true
        return label
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.selectATime)
        label.font = AddPlanTimeSelectionVC.headerLabelFont
        label.textColor = ColorSet.fg.uiColor
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        return label
    }()

    private let addToDayLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = AddPlanTimeSelectionVC.headerLabelFont
        label.textColor = ColorSet.fg.uiColor
        return label
    }()

    private lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = AddPlanTimeSelectionVC.slotSpacing
        layout.minimumInteritemSpacing = AddPlanTimeSelectionVC.slotSpacing

        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.translatesAutoresizingMaskIntoConstraints = false
        cv.backgroundColor = .white
        cv.delegate = self
        cv.dataSource = self
        cv.showsVerticalScrollIndicator = false
        cv.register(AddPlanTimeSlotCell.self, forCellWithReuseIdentifier: AddPlanTimeSlotCell.reuseIdentifier)
        cv.register(AddPlanShowMoreSlotCell.self, forCellWithReuseIdentifier: AddPlanShowMoreSlotCell.reuseIdentifier)
        return cv
    }()

    private lazy var continueButton: TRPButton = {
        let button = TRPButton(
            title: CommonLocalizationKeys.localized(CommonLocalizationKeys.continueButton),
            style: .primary,
            height: AddPlanTimeSelectionVC.actionButtonHeight
        )
        button.setEnabled(false)
        return button
    }()

    private lazy var removeButton: TRPButton = {
        let button = TRPButton(
            title: TimelineLocalizationKeys.localized(TimelineLocalizationKeys.remove),
            style: .outlined,
            height: AddPlanTimeSelectionVC.actionButtonHeight
        )
        return button
    }()

    private let loadingIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.hidesWhenStopped = true
        return indicator
    }()

    private let emptyStateLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.noAvailableTimes)
        label.font = FontSet.montserratRegular.font(16)
        label.textColor = ColorSet.fgWeak.uiColor
        label.textAlignment = .center
        label.isHidden = true
        return label
    }()

    // MARK: - Flexible-time UI
    /// Shown in place of the time grid when the selected day has no specific slots.
    private let flexibleInfoCard: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = ColorSet.infoBg.uiColor
        view.layer.cornerRadius = 8
        view.isHidden = true
        return view
    }()

    private let flexibleInfoIcon: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.image = UIImage(systemName: "info.circle")
        iv.tintColor = ColorSet.infoIcon.uiColor
        iv.contentMode = .scaleAspectFit
        return iv
    }()

    private let flexibleInfoLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.flexibleTimeInfo)
        label.font = FontSet.montserratMedium.font(14)
        label.textColor = ColorSet.fg.uiColor
        label.numberOfLines = 0
        return label
    }()

    private let flexibleSubtitleLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.flexibleTimePinTopHint)
        label.font = FontSet.montserratMedium.font(14)
        label.textColor = ColorSet.fgWeak.uiColor
        label.numberOfLines = 0
        label.isHidden = true
        return label
    }()

    // MARK: - All-days-unavailable banner
    /// Shown in place of the time grid when the activity has no availability on any trip day.
    private let unavailableBanner: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = ColorSet.warningBg.uiColor
        view.layer.cornerRadius = 8
        view.isHidden = true
        return view
    }()

    private let unavailableBannerIcon: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.image = UIImage(systemName: "exclamationmark.triangle")
        iv.tintColor = ColorSet.warningIcon.uiColor
        iv.contentMode = .scaleAspectFit
        return iv
    }()

    private let unavailableBannerLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.activityNotAvailableForTrip)
        label.font = FontSet.montserratMedium.font(14)
        label.textColor = ColorSet.fg.uiColor
        label.numberOfLines = 0
        return label
    }()

    // MARK: - Sold-out warning banner
    /// Edit-mode warning when the activity's saved time is no longer in the schedule (sold out / past).
    private let soldOutBanner: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = ColorSet.errorBg.uiColor
        view.layer.cornerRadius = 8
        view.isHidden = true
        return view
    }()

    private let soldOutBannerIcon: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.image = TRPImageController().getImage(inFramework: "ic_error_popup", inApp: nil)
        iv.contentMode = .scaleAspectFit
        return iv
    }()

    private let soldOutBannerLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.soldOutWarning)
        label.font = FontSet.montserratMedium.font(14)
        label.textColor = ColorSet.fg.uiColor
        label.numberOfLines = 0
        return label
    }()

    // MARK: - Schedule warning banner
    /// Add-mode warning when the picked time overlaps the day's plans or leaves too little time to travel.
    private let scheduleWarningBanner: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = ColorSet.warningBg.uiColor
        view.layer.cornerRadius = 8
        view.isHidden = true
        return view
    }()

    private let scheduleWarningIcon: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.image = TRPImageController().getImage(inFramework: "ic_warning", inApp: nil)
        iv.contentMode = .scaleAspectFit
        return iv
    }()

    private let scheduleWarningLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = FontSet.montserratMedium.font(14)
        label.textColor = ColorSet.primaryText.uiColor
        label.numberOfLines = AddPlanTimeSelectionVC.scheduleWarningMaxLines
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    /// Pins the collection view above the continue button (sold-out banner hidden).
    private var collectionViewBottomToContinue: NSLayoutConstraint!
    /// Pins the collection view above the sold-out banner (banner visible).
    private var collectionViewBottomToSoldOutBanner: NSLayoutConstraint!
    /// Pins the collection view above the schedule warning banner (banner visible).
    private var collectionViewBottomToScheduleWarning: NSLayoutConstraint!
    /// Keeps the flexible-time hint above the continue button; active only while the flexible block is shown,
    /// so the hidden block never competes with the title for height.
    private var flexibleSubtitleBottomLimit: NSLayoutConstraint?
    /// Pins the title under the day filter (no grey-day explanation shown).
    private var titleTopToDayFilter: NSLayoutConstraint?
    /// Pins the title under the grey-day explanation (explanation shown).
    private var titleTopToUnavailableDaysInfo: NSLayoutConstraint?
    /// Pins the slot content under the title (no banner above it).
    private var contentTopToTitleConstraints: [NSLayoutConstraint] = []
    /// Pins the slot content under the banner while a day notice is shown.
    private var contentTopToBannerConstraints: [NSLayoutConstraint] = []

    // MARK: - Initialization
    /// - Parameter plannedActivityIdsByDay: "yyyy-MM-dd" → ids that day already holds. Days holding
    ///   this activity render unselectable, and the picked day's ids ship as `excludedActivityIds`.
    /// - Parameter plannedTimeSlotsByDay: "yyyy-MM-dd" → the day's timed items; a new time that overlaps
    ///   them or cannot be reached from its neighbours shows an inline warning above the continue button.
    public init(tour: TRPTourProduct,
                planData: AddPlanData,
                plannedActivityIdsByDay: [String: [String]] = [:],
                plannedTimeSlotsByDay: [String: [PlannedTimeSlot]] = [:]) {
        super.init(nibName: nil, bundle: nil)
        self.viewModel = AddPlanTimeSelectionViewModel(tour: tour,
                                                       planData: planData,
                                                       plannedActivityIdsByDay: plannedActivityIdsByDay,
                                                       plannedTimeSlotsByDay: plannedTimeSlotsByDay)
        self.viewModel.delegate = self
    }

    /// Edit mode — change time of an existing reserved activity.
    public init(segment: TRPTimelineSegment, planData: AddPlanData) {
        super.init(nibName: nil, bundle: nil)
        self.viewModel = AddPlanTimeSelectionViewModel(segment: segment, planData: planData)
        self.viewModel.delegate = self
    }

    /// Step edit mode — change time of an activity step in recommendations.
    public init(step: TRPTimelineStep, planData: AddPlanData) {
        super.init(nibName: nil, bundle: nil)
        self.viewModel = AddPlanTimeSelectionViewModel(step: step, planData: planData)
        self.viewModel.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Lifecycle
    public override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        setupDayFilter()
        setupActions()
        scheduleConfirmGate.onResolvingChange = { [weak self] isResolving in
            self?.showLoading(isResolving)
        }

        viewModel.fetchTimeSlots()
        TRPAnalytics.screen(TRPAnalyticsScreen.timeSelection, [
            TRPAnalyticsParam.tripHash: viewModel.planData.tripHash,
            TRPAnalyticsParam.itemId: viewModel.tour.productId.cleanedAsActivityId(),
            TRPAnalyticsParam.itemName: viewModel.tour.name,
            TRPAnalyticsParam.source: analyticsSource
        ])
    }

    private var analyticsSource: String {
        if isSavedPlansContext { return TRPAnalyticsScreen.savedPlans }
        return viewModel.isEditMode || viewModel.isStepEditMode ? TRPAnalyticsScreen.timeline : TRPAnalyticsScreen.activityListing
    }

    // MARK: - Setup
    private func setupUI() {
        view.backgroundColor = .white

        let navTitle = viewModel.isEditMode
            ? TimelineLocalizationKeys.localized(TimelineLocalizationKeys.changeTime)
            : AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.addPlan)
        customNavigationBar = setupCustomNavigationBar(title: navTitle, height: Self.navigationBarHeight)
        customNavigationBar.topPadding = 16
        customNavigationBar.delegate = self

        view.addSubview(dayFilterView)
        if !viewModel.isStepEditMode {
            addToDayLabel.text = AddPlanLocalizationKeys.localized(
                viewModel.isEditMode ? AddPlanLocalizationKeys.moveDay : AddPlanLocalizationKeys.addToDay
            )
            view.addSubview(addToDayLabel)
            view.addSubview(unavailableDaysInfoLabel)
        }
        view.addSubview(titleLabel)
        view.addSubview(collectionView)
        view.addSubview(emptyStateLabel)
        view.addSubview(flexibleInfoCard)
        flexibleInfoCard.addSubview(flexibleInfoIcon)
        flexibleInfoCard.addSubview(flexibleInfoLabel)
        view.addSubview(flexibleSubtitleLabel)
        view.addSubview(unavailableBanner)
        unavailableBanner.addSubview(unavailableBannerIcon)
        unavailableBanner.addSubview(unavailableBannerLabel)
        view.addSubview(soldOutBanner)
        soldOutBanner.addSubview(soldOutBannerIcon)
        soldOutBanner.addSubview(soldOutBannerLabel)
        view.addSubview(scheduleWarningBanner)
        scheduleWarningBanner.addSubview(scheduleWarningIcon)
        scheduleWarningBanner.addSubview(scheduleWarningLabel)
        view.addSubview(continueButton)
        if showsRemoveButton {
            view.addSubview(removeButton)
        }
        view.addSubview(loadingIndicator)

        // Step edit mode is locked to the step's own day: hide the day filter and pin the title under the nav bar.
        let hideDayFilter = viewModel.isStepEditMode
        dayFilterView.isHidden = hideDayFilter

        if hideDayFilter {
            NSLayoutConstraint.activate([
                titleLabel.topAnchor.constraint(equalTo: customNavigationBar.bottomAnchor, constant: Self.titleTopSpacingWithoutDayFilter),
                titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                titleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            ])
        } else {
            NSLayoutConstraint.activate([
                addToDayLabel.topAnchor.constraint(equalTo: customNavigationBar.bottomAnchor, constant: Self.addToDayLabelTopSpacing),
                addToDayLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                addToDayLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

                dayFilterView.topAnchor.constraint(equalTo: addToDayLabel.bottomAnchor, constant: Self.dayFilterTopSpacing),
                dayFilterView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                dayFilterView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                dayFilterView.heightAnchor.constraint(equalToConstant: Self.dayFilterHeight),

                unavailableDaysInfoLabel.topAnchor.constraint(equalTo: dayFilterView.bottomAnchor, constant: Self.unavailableDaysInfoTopSpacing),
                unavailableDaysInfoLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                unavailableDaysInfoLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

                titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                titleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            ])
            titleTopToDayFilter = titleLabel.topAnchor.constraint(equalTo: dayFilterView.bottomAnchor, constant: Self.titleSpacingBelowDayFilter)
            titleTopToUnavailableDaysInfo = titleLabel.topAnchor.constraint(equalTo: unavailableDaysInfoLabel.bottomAnchor, constant: Self.titleSpacingBelowUnavailableDaysInfo)
            titleTopToDayFilter?.isActive = true
        }

        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            continueButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            continueButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            emptyStateLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),
            emptyStateLabel.leadingAnchor.constraint(equalTo: collectionView.leadingAnchor, constant: 16),
            emptyStateLabel.trailingAnchor.constraint(equalTo: collectionView.trailingAnchor, constant: -16),

            flexibleInfoCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            flexibleInfoCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            flexibleInfoIcon.leadingAnchor.constraint(equalTo: flexibleInfoCard.leadingAnchor, constant: 16),
            flexibleInfoIcon.topAnchor.constraint(equalTo: flexibleInfoCard.topAnchor, constant: 16),
            flexibleInfoIcon.widthAnchor.constraint(equalToConstant: 20),
            flexibleInfoIcon.heightAnchor.constraint(equalToConstant: 20),

            flexibleInfoLabel.topAnchor.constraint(equalTo: flexibleInfoCard.topAnchor, constant: 16),
            flexibleInfoLabel.bottomAnchor.constraint(equalTo: flexibleInfoCard.bottomAnchor, constant: -16),
            flexibleInfoLabel.leadingAnchor.constraint(equalTo: flexibleInfoIcon.trailingAnchor, constant: 8),
            flexibleInfoLabel.trailingAnchor.constraint(equalTo: flexibleInfoCard.trailingAnchor, constant: -16),

            flexibleSubtitleLabel.topAnchor.constraint(equalTo: flexibleInfoCard.bottomAnchor, constant: 8),
            flexibleSubtitleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            flexibleSubtitleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            unavailableBanner.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 16),
            unavailableBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            unavailableBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            unavailableBannerIcon.leadingAnchor.constraint(equalTo: unavailableBanner.leadingAnchor, constant: 16),
            unavailableBannerIcon.topAnchor.constraint(equalTo: unavailableBanner.topAnchor, constant: 16),
            unavailableBannerIcon.widthAnchor.constraint(equalToConstant: 20),
            unavailableBannerIcon.heightAnchor.constraint(equalToConstant: 20),

            unavailableBannerLabel.topAnchor.constraint(equalTo: unavailableBanner.topAnchor, constant: 16),
            unavailableBannerLabel.bottomAnchor.constraint(equalTo: unavailableBanner.bottomAnchor, constant: -16),
            unavailableBannerLabel.leadingAnchor.constraint(equalTo: unavailableBannerIcon.trailingAnchor, constant: 8),
            unavailableBannerLabel.trailingAnchor.constraint(equalTo: unavailableBanner.trailingAnchor, constant: -16),

            soldOutBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            soldOutBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            soldOutBanner.bottomAnchor.constraint(equalTo: continueButton.topAnchor, constant: -16),

            soldOutBannerIcon.leadingAnchor.constraint(equalTo: soldOutBanner.leadingAnchor, constant: 16),
            soldOutBannerIcon.topAnchor.constraint(equalTo: soldOutBanner.topAnchor, constant: 16),
            soldOutBannerIcon.widthAnchor.constraint(equalToConstant: 20),
            soldOutBannerIcon.heightAnchor.constraint(equalToConstant: 20),

            soldOutBannerLabel.topAnchor.constraint(equalTo: soldOutBanner.topAnchor, constant: 16),
            soldOutBannerLabel.bottomAnchor.constraint(equalTo: soldOutBanner.bottomAnchor, constant: -16),
            soldOutBannerLabel.leadingAnchor.constraint(equalTo: soldOutBannerIcon.trailingAnchor, constant: 8),
            soldOutBannerLabel.trailingAnchor.constraint(equalTo: soldOutBanner.trailingAnchor, constant: -16),

            scheduleWarningBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            scheduleWarningBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            scheduleWarningBanner.bottomAnchor.constraint(equalTo: continueButton.topAnchor, constant: -16),

            scheduleWarningIcon.leadingAnchor.constraint(equalTo: scheduleWarningBanner.leadingAnchor, constant: 12),
            scheduleWarningIcon.topAnchor.constraint(equalTo: scheduleWarningBanner.topAnchor, constant: 12),
            scheduleWarningIcon.widthAnchor.constraint(equalToConstant: 20),
            scheduleWarningIcon.heightAnchor.constraint(equalToConstant: 20),

            scheduleWarningLabel.topAnchor.constraint(equalTo: scheduleWarningBanner.topAnchor, constant: 12),
            scheduleWarningLabel.bottomAnchor.constraint(equalTo: scheduleWarningBanner.bottomAnchor, constant: -12),
            scheduleWarningLabel.leadingAnchor.constraint(equalTo: scheduleWarningIcon.trailingAnchor, constant: 8),
            scheduleWarningLabel.trailingAnchor.constraint(equalTo: scheduleWarningBanner.trailingAnchor, constant: -12),
        ])

        collectionViewBottomToContinue = collectionView.bottomAnchor.constraint(
            equalTo: continueButton.topAnchor, constant: -16
        )
        collectionViewBottomToSoldOutBanner = collectionView.bottomAnchor.constraint(
            equalTo: soldOutBanner.topAnchor, constant: -16
        )
        collectionViewBottomToScheduleWarning = collectionView.bottomAnchor.constraint(
            equalTo: scheduleWarningBanner.topAnchor, constant: -16
        )
        collectionViewBottomToContinue.isActive = true

        flexibleSubtitleBottomLimit = flexibleSubtitleLabel.bottomAnchor.constraint(
            lessThanOrEqualTo: continueButton.topAnchor, constant: -32
        )

        contentTopToTitleConstraints = [
            collectionView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 16),
            flexibleInfoCard.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 16),
        ]
        contentTopToBannerConstraints = [
            collectionView.topAnchor.constraint(equalTo: unavailableBanner.bottomAnchor, constant: 16),
            flexibleInfoCard.topAnchor.constraint(equalTo: unavailableBanner.bottomAnchor, constant: 16),
        ]
        NSLayoutConstraint.activate(contentTopToTitleConstraints)

        // SavedPlans context: primary button becomes "Select".
        if isSavedPlansContext {
            continueButton.updateTitle(CommonLocalizationKeys.localized(CommonLocalizationKeys.select))
        }
        // SavedPlans (remove favourite) or change-time (remove from plan): stack a Remove button below.
        if showsRemoveButton {
            NSLayoutConstraint.activate([
                removeButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                removeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
                removeButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
                continueButton.bottomAnchor.constraint(equalTo: removeButton.topAnchor, constant: -Self.actionButtonSpacing),
            ])
        } else {
            continueButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16).isActive = true
        }
    }

    private func setupDayFilter() {
        dayFilterView.delegate = self
        dayFilterView.cityForDay = { [weak self] _ in self?.viewModel.timeReferenceCity() }

        let days = viewModel.getAvailableDays()
        let selectedIndex = viewModel.getSelectedDayIndex()

        dayFilterView.configure(with: days, selectedDay: selectedIndex, mode: .addPlan)
    }

    private func setupActions() {
        continueButton.addTarget(self, action: #selector(continueTapped), for: .touchUpInside)
        if showsRemoveButton {
            removeButton.addTarget(self, action: #selector(removeButtonTapped), for: .touchUpInside)
        }
    }

    // MARK: - Actions
    @objc private func continueTapped() {
        guard let confirmedSelection = currentSelection() else { return }
        guard !viewModel.isStepEditMode, !viewModel.isEditMode else {
            submitCurrentSelection()
            return
        }

        scheduleConfirmGate.confirm(
            resolveWarningText: { [weak self] completion in
                self?.viewModel.resolveScheduleWarning(completion: completion)
            },
            isCurrent: { [weak self] in
                self?.isCurrentSelection(confirmedSelection) ?? false
            },
            completion: { [weak self] decision in
                switch decision {
                case .add:
                    self?.submitCurrentSelection()
                case .ask(let message):
                    self?.askBeforeAdding(message: message, confirmedSelection: confirmedSelection)
                case .dropped:
                    break
                }
            }
        )
    }

    /// The day and slot Continue submits; the slot is nil on a flexible-time day, where Continue is valid without one.
    private func currentSelection() -> (date: Date, timeSlot: TimeSlot?)? {
        guard let selectedDate = viewModel.getAvailableDays()[safe: viewModel.getSelectedDayIndex()] else {
            return nil
        }
        let selectedTimeSlot = viewModel.getSelectedTimeSlot()
        guard selectedTimeSlot != nil || viewModel.isSelectedDayFlexible() else { return nil }
        return (selectedDate, selectedTimeSlot)
    }

    /// True while the screen still shows the day and slot that were confirmed.
    private func isCurrentSelection(_ confirmedSelection: (date: Date, timeSlot: TimeSlot?)) -> Bool {
        guard let selection = currentSelection() else { return false }
        return selection.date == confirmedSelection.date
            && (selection.timeSlot == nil) == (confirmedSelection.timeSlot == nil)
            && selection.timeSlot?.time == confirmedSelection.timeSlot?.time
    }

    private func submitCurrentSelection() {
        guard let selection = currentSelection() else { return }

        if let selectedTimeSlot = selection.timeSlot {
            onTimeSelected?(selection.date, selectedTimeSlot)
        }

        if viewModel.isStepEditMode {
            viewModel.updateActivityStep()
        } else if viewModel.isEditMode {
            viewModel.updateReservedActivitySegment()
        } else {
            viewModel.createReservedActivitySegment()
        }
    }

    /// Asks whether to add despite the schedule warning; "Change Time" or any other close keeps the sheet as it is.
    /// "Add anyway" submits at most once per question, and only while the confirmed selection is still shown.
    private func askBeforeAdding(message: String, confirmedSelection: (date: Date, timeSlot: TimeSlot?)) {
        var hasSubmitted = false
        showConfirmAlert(
            title: TimelineLocalizationKeys.localized(TimelineLocalizationKeys.timeOverlap),
            message: message,
            confirmTitle: AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.conflictAddAnyway),
            cancelTitle: TimelineLocalizationKeys.localized(TimelineLocalizationKeys.changeTime),
            btnConfirmAction: { [weak self] in
                guard let self = self, !hasSubmitted, self.isCurrentSelection(confirmedSelection) else { return }
                hasSubmitted = true
                self.submitCurrentSelection()
            }
        )
    }

    override func closedPopup() {
        super.closedPopup()
        scheduleConfirmGate.questionClosed()
    }

    @objc private func removeButtonTapped() {
        if isSavedPlansContext {
            showConfirmAlert(
                title: TimelineLocalizationKeys.localized(TimelineLocalizationKeys.removeFavouriteTitle),
                message: TimelineLocalizationKeys.localized(TimelineLocalizationKeys.removeFavouriteMessage),
                confirmTitle: TimelineLocalizationKeys.localized(TimelineLocalizationKeys.remove),
                cancelTitle: CommonLocalizationKeys.localized(CommonLocalizationKeys.cancel),
                btnConfirmAction: { [weak self] in
                    guard let self = self else { return }
                    let baseId = self.viewModel.excludeFavouriteFromTimeline()
                    TRPAnalytics.log(TRPAnalyticsEvent.favoriteRemoved, [
                        TRPAnalyticsParam.tripHash: self.viewModel.planData.tripHash,
                        TRPAnalyticsParam.itemId: baseId,
                        TRPAnalyticsParam.itemType: TRPAnalyticsItemType.favorite,
                        TRPAnalyticsParam.itemName: self.viewModel.tour.name
                    ])
                    TRPCoreKit.shared.delegate?.trpCoreKitDidRemoveFavorite(activityId: baseId)
                    self.dismiss(animated: true) {
                        self.onRemoveFavourite?()
                    }
                }
            )
            return
        }

        // Change-time (edit) mode: confirm over the still-open sheet, then dismiss and run the
        // host's remove-from-plan flow (removeSegment / removeStep, no second confirm).
        let isStep = viewModel.isStepEditMode
        let titleKey = isStep ? TimelineLocalizationKeys.removeStepTitle : TimelineLocalizationKeys.removeActivityTitle
        let messageKey = isStep ? TimelineLocalizationKeys.removeStepMessage : TimelineLocalizationKeys.removeActivityMessage
        showConfirmAlert(
            title: TimelineLocalizationKeys.localized(titleKey),
            message: TimelineLocalizationKeys.localized(messageKey),
            confirmTitle: TimelineLocalizationKeys.localized(TimelineLocalizationKeys.remove),
            cancelTitle: CommonLocalizationKeys.localized(CommonLocalizationKeys.cancel),
            btnConfirmAction: { [weak self] in
                self?.dismiss(animated: true) {
                    self?.onRemoveFromPlan?()
                }
            }
        )
    }

    /// Expand the slot grid on a "Show more" tap and refresh the sheet detent for the new rows.
    private func handleShowMoreTapped() {
        viewModel.expandTimeSlots()
        collectionView.reloadData()
        updateSheetHeight()
    }

    /// Shows validation messages as they are and every backend or network failure as the generic error text.
    public override func viewModel(error: Error) {
        super.viewModel(error: AddPlanFailureMessage.presentableError(for: error))
    }

    // MARK: - Helpers
    private func updateContinueButton() {
        let canContinue = viewModel.canContinue()
        continueButton.setEnabled(canContinue)
    }

    /// Toggle the sold-out warning and swap the collection view's bottom anchor accordingly.
    private func updateSoldOutBanner(_ showSoldOut: Bool) {
        soldOutBanner.isHidden = !showSoldOut
        updateCollectionViewBottom()
    }

    /// The schedule warning shows only over the timed grid; the all-days-unavailable banner takes precedence.
    private var isScheduleWarningVisible: Bool {
        guard scheduleWarningText != nil, let viewModel = viewModel else { return false }
        return !viewModel.allDaysUnavailable() && !viewModel.isSelectedDayFlexible()
    }

    private func updateScheduleWarningBanner() {
        scheduleWarningLabel.text = scheduleWarningText
        scheduleWarningBanner.isHidden = !isScheduleWarningVisible
        updateCollectionViewBottom()
    }

    private func updateCollectionViewBottom() {
        collectionViewBottomToContinue.isActive = false
        collectionViewBottomToSoldOutBanner.isActive = false
        collectionViewBottomToScheduleWarning.isActive = false

        if !soldOutBanner.isHidden {
            collectionViewBottomToSoldOutBanner.isActive = true
        } else if !scheduleWarningBanner.isHidden {
            collectionViewBottomToScheduleWarning.isActive = true
        } else {
            collectionViewBottomToContinue.isActive = true
        }
    }
}

// MARK: - UICollectionViewDataSource
extension AddPlanTimeSelectionVC: UICollectionViewDataSource {

    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        // Slot cells plus a trailing "Show more" cell when the grid is collapsed with hidden slots.
        let displayedCount = viewModel.getDisplayedTimeSlots().count
        let extraForShowMore = viewModel.hasMoreTimeSlotsToShow() ? 1 : 0
        return displayedCount + extraForShowMore
    }

    public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let displayedCount = viewModel.getDisplayedTimeSlots().count
        let isShowMoreItem = viewModel.hasMoreTimeSlotsToShow() && indexPath.item == displayedCount

        if isShowMoreItem {
            guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: AddPlanShowMoreSlotCell.reuseIdentifier, for: indexPath) as? AddPlanShowMoreSlotCell else {
                return UICollectionViewCell()
            }
            let title = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.showMoreTimeSlots)
            cell.configure(title: title)
            return cell
        }

        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: AddPlanTimeSlotCell.reuseIdentifier, for: indexPath) as? AddPlanTimeSlotCell else {
            return UICollectionViewCell()
        }

        let timeSlots = viewModel.getDisplayedTimeSlots()
        let timeSlot = timeSlots[indexPath.item]
        let isSelected = viewModel.getSelectedTimeSlot()?.time == timeSlot.time

        cell.configure(with: timeSlot, isSelected: isSelected)

        return cell
    }
}

// MARK: - UICollectionViewDelegate
extension AddPlanTimeSelectionVC: UICollectionViewDelegate {

    /// Disabled placeholder cells (sold-out/past saved time) aren't selectable; "Show more" is.
    public func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        let timeSlots = viewModel.getDisplayedTimeSlots()
        guard indexPath.item < timeSlots.count else { return true }
        return !timeSlots[indexPath.item].isDisabled
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let displayedCount = viewModel.getDisplayedTimeSlots().count

        // Trailing "Show more" cell expands the grid instead of selecting a slot.
        if viewModel.hasMoreTimeSlotsToShow() && indexPath.item == displayedCount {
            handleShowMoreTapped()
            return
        }

        let timeSlots = viewModel.getDisplayedTimeSlots()
        let timeSlot = timeSlots[indexPath.item]

        viewModel.selectTimeSlot(timeSlot)
        collectionView.reloadData()
        updateContinueButton()
    }
}

// MARK: - UICollectionViewDelegateFlowLayout
extension AddPlanTimeSelectionVC: UICollectionViewDelegateFlowLayout {

    public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let numberOfColumns = CGFloat(Self.slotColumnCount)
        let totalSpacing = Self.slotSpacing * (numberOfColumns - 1)
        let width = (collectionView.bounds.width - totalSpacing) / numberOfColumns

        return CGSize(width: width, height: Self.slotCellHeight)
    }
}

// MARK: - AddPlanTimeSelectionViewModelDelegate
extension AddPlanTimeSelectionVC: AddPlanTimeSelectionViewModelDelegate {

    public func timeSlotsDidLoad() {
        let allDaysUnavailable = viewModel.allDaysUnavailable()
        let isFlexible = !allDaysUnavailable && viewModel.isSelectedDayFlexible()
        // Use *displayed* slots (incl. the edit-mode disabled placeholder) so the saved time shows as disabled rather than empty.
        let hasTimeSlots = !allDaysUnavailable && !viewModel.getDisplayedTimeSlots().isEmpty

        let dayNoticeText = allDaysUnavailable ? nil : viewModel.dayNoticeText()
        unavailableBanner.isHidden = !allDaysUnavailable && dayNoticeText == nil
        unavailableBannerLabel.text = dayNoticeText ?? viewModel.unavailableBannerText()
        updateContentTop(belowBanner: dayNoticeText != nil)

        flexibleInfoCard.isHidden = allDaysUnavailable || !isFlexible
        flexibleSubtitleLabel.isHidden = allDaysUnavailable || !isFlexible
        flexibleSubtitleBottomLimit?.isActive = !flexibleSubtitleLabel.isHidden
        collectionView.isHidden = allDaysUnavailable || isFlexible
        emptyStateLabel.isHidden = allDaysUnavailable || isFlexible || hasTimeSlots

        // Sold-out warning only in edit mode, on the activity's own day, when the timed grid is visible.
        let shouldShowSoldOutBanner = !allDaysUnavailable && !isFlexible && hasTimeSlots && viewModel.shouldShowSoldOutWarning
        updateSoldOutBanner(shouldShowSoldOutBanner)
        updateScheduleWarningBanner()

        collectionView.reloadData()
        updateContinueButton()

        // Unavailable days render disabled in the filter; re-sync the visual selection here.
        dayFilterView.setUnavailableDayIndices(viewModel.unavailableDayIndices())
        dayFilterView.updateSelectedDay(viewModel.getSelectedDayIndex())
        updateUnavailableDaysInfo(isVisible: viewModel.hasUnselectableDays())

        updateSheetHeight()
    }

    public func scheduleWarningDidChange(_ text: String?) {
        scheduleWarningText = text
        guard isViewLoaded else { return }
        updateScheduleWarningBanner()
        updateSheetHeight()
    }

    public func timeSlotsDidFail(error: Error) {
        let errorTitle = TimelineLocalizationKeys.localized(TimelineLocalizationKeys.error)
        let okTitle = TRPLanguagesController.shared.getLanguageValue(for: "ok")
        let alert = UIAlertController(title: errorTitle,
                                      message: AddPlanFailureMessage.displayText(for: error),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: okTitle.isEmpty ? "OK" : okTitle, style: .default))
        present(alert, animated: true)
    }

    public func showLoading(_ show: Bool) {
        if show {
            loadingIndicator.startAnimating()
            collectionView.alpha = 0.5
            continueButton.setEnabled(false)
        } else {
            loadingIndicator.stopAnimating()
            collectionView.alpha = 1.0
            continueButton.setEnabled(viewModel.canContinue())
        }
    }

    public func segmentCreationDidSucceed() {
        let activityId = viewModel.tour.productId.cleanedAsActivityId()
        TRPAnalytics.log(TRPAnalyticsEvent.stepAdded, [
            TRPAnalyticsParam.source: analyticsSource,
            TRPAnalyticsParam.tripHash: viewModel.planData.tripHash,
            TRPAnalyticsParam.itemId: activityId,
            TRPAnalyticsParam.itemType: TRPAnalyticsItemType.activity,
            TRPAnalyticsParam.itemName: viewModel.tour.name,
            TRPAnalyticsParam.date: viewModel.getSelectedDate()?.toString(format: "yyyy-MM-dd"),
            TRPAnalyticsParam.time: viewModel.getSelectedTimeSlot()?.time
        ])

        TRPCoreKit.shared.delegate?.trpCoreKitDidAddActivity(activityId: activityId)

        dismiss(animated: true) { [weak self] in
            self?.onSegmentCreated?(self?.viewModel.getSelectedDate())
        }
    }

    public func segmentUpdateDidSucceed() {
        logActivityTimeChanged()
        // Don't dismiss — the inline "Changing time" loader must stay until the host dismisses post-refresh.
        onSegmentUpdated?()
    }

    public func stepUpdateDidSucceed() {
        logActivityTimeChanged()
        // Host dismisses post-refresh, same as `segmentUpdateDidSucceed`.
        onStepUpdated?()
    }
}

extension AddPlanTimeSelectionVC {
    private func updateUnavailableDaysInfo(isVisible: Bool) {
        guard let toDayFilter = titleTopToDayFilter, let toInfo = titleTopToUnavailableDaysInfo else { return }
        unavailableDaysInfoLabel.isHidden = !isVisible
        NSLayoutConstraint.deactivate(isVisible ? [toDayFilter] : [toInfo])
        NSLayoutConstraint.activate(isVisible ? [toInfo] : [toDayFilter])
    }

    private func updateContentTop(belowBanner: Bool) {
        NSLayoutConstraint.deactivate(belowBanner ? contentTopToTitleConstraints : contentTopToBannerConstraints)
        NSLayoutConstraint.activate(belowBanner ? contentTopToBannerConstraints : contentTopToTitleConstraints)
    }

    internal func logActivityTimeChanged() {
        TRPAnalytics.log(TRPAnalyticsEvent.stepTimeChanged, [
            TRPAnalyticsParam.tripHash: viewModel.planData.tripHash,
            TRPAnalyticsParam.itemId: viewModel.tour.productId.cleanedAsActivityId(),
            TRPAnalyticsParam.itemType: TRPAnalyticsItemType.activity,
            TRPAnalyticsParam.itemName: viewModel.tour.name,
            TRPAnalyticsParam.date: viewModel.getSelectedDate()?.toString(format: "yyyy-MM-dd"),
            TRPAnalyticsParam.time: viewModel.getSelectedTimeSlot()?.time
        ])
    }
}

// MARK: - Array Safe Subscript
extension Array {
    subscript(safe index: Index) -> Element? {
        return indices.contains(index) ? self[index] : nil
    }
}

// MARK: - TRPTimelineDayFilterViewDelegate
extension AddPlanTimeSelectionVC: TRPTimelineDayFilterViewDelegate {

    public func dayFilterViewDidSelectDay(_ view: TRPTimelineDayFilterView, dayIndex: Int) {
        let days = viewModel.getAvailableDays()
        guard dayIndex < days.count, !days[dayIndex].isPastDay(in: viewModel.timeReferenceCity()) else { return }
        viewModel.selectDay(at: dayIndex)
        collectionView.reloadData()
        updateContinueButton()
    }

    public func dayFilterViewDidTapDisabledDay(_ view: TRPTimelineDayFilterView, dayIndex: Int) {
        viewModel.didTapUnselectableDay(at: dayIndex)
    }
}

// MARK: - TRPTimelineCustomNavigationBarDelegate
extension AddPlanTimeSelectionVC: TRPTimelineCustomNavigationBarDelegate {

    func customNavigationBarDidTapBack(_ navigationBar: TRPTimelineCustomNavigationBar) {
        dismiss(animated: true)
    }
}
