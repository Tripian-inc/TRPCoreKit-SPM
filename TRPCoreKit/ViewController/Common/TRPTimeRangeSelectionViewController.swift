//
//  TRPTimeRangeSelectionViewController.swift
//  TRPCoreKit
//
//  Created on 2.12.2025.
//

import UIKit
import TRPFoundationKit

protocol TRPTimeRangeSelectionDelegate: AnyObject {
    func timeRangeSelected(fromTime: String, toTime: String)
    func timeRangeSelected(fromDate: Date, toDate: Date)
    /// Called instead of the range callbacks when an item saved without an end is confirmed with a start only ("HH:mm").
    func timeStartSelected(fromTime: String)
    /// Called instead of `timeRangeSelected(fromDate:toDate:)` when the sheet shows its day row; `day` is the day picked there.
    func timeRangeSelected(fromDate: Date, toDate: Date, on day: Date)
}

extension TRPTimeRangeSelectionDelegate {
    func timeStartSelected(fromTime: String) {}
    func timeRangeSelected(fromDate: Date, toDate: Date, on day: Date) {
        timeRangeSelected(fromDate: fromDate, toDate: toDate)
    }
}

/// Supplies the live schedule warning shown above Confirm while a plan is added by hand.
protocol TRPTimeRangeScheduleWarningSource: AnyObject {
    /// Called with the text to show, or nil to hide the warning.
    var onWarningTextChange: ((String?) -> Void)? { get set }
    func timeRangeSelectionChanged(from: Date?, to: Date?)
    /// Settles the warning for the last reported selection without waiting and calls back on the main thread
    /// with the text to ask about before adding, or nil when the add can go ahead.
    func resolveWarningText(completion: @escaping (String?) -> Void)
}

class TRPTimeRangeSelectionViewController: TRPBaseUIViewController, DynamicHeightPresentable {

    // MARK: - DynamicHeightPresentable
    var preferredContentHeight: CGFloat {
        // Header (56) + separator (0.5) + padding (24) + start field (64) + spacing (16) + end field (64) + button padding (16) + button (52) + bottom (16)
        let base: CGFloat = 56 + 0.5 + 24 + 64 + 16 + 64 + 16 + 52 + 16  // ~308.5
        let warning = closedWarningView.isHidden ? 0 : closedWarningHeight
        let scheduleWarning = scheduleWarningView.isHidden ? 0 : scheduleWarningHeight
        return base + dayPickerHeight + warning + scheduleWarning + endTimeClearedHeight
    }

    private static let dayPickerLabelTopSpacing: CGFloat = 25
    private static let dayPickerFilterTopSpacing: CGFloat = 16
    private static let dayPickerFilterHeight: CGFloat = 74
    private static let dayPickerLabelFont = FontSet.montserratLight.font(12)

    /// Label spacing + label + filter spacing + filter, added while the day row is shown.
    private var dayPickerHeight: CGFloat {
        guard dayPicker != nil else { return 0 }
        return Self.dayPickerLabelTopSpacing + ceil(Self.dayPickerLabelFont.lineHeight)
            + Self.dayPickerFilterTopSpacing + Self.dayPickerFilterHeight
    }

    /// Spacing (8) + the cleared-end message's own height, added while it is visible.
    private var endTimeClearedHeight: CGFloat {
        guard !endTimeClearedStackView.isHidden else { return 0 }
        let width = max(view.bounds.width, UIScreen.main.bounds.width) - 32
        let messageHeight = endTimeClearedStackView.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return 8 + ceil(messageHeight)
    }

    /// Spacing (16) + the warning card's own height, added while it is visible.
    private var closedWarningHeight: CGFloat {
        let available = max(view.bounds.width, UIScreen.main.bounds.width) - 32 - 24 - 20 - 8
        let textHeight = closedWarningLabel.sizeThatFits(
            CGSize(width: available, height: .greatestFiniteMagnitude)
        ).height
        return 16 + max(44, textHeight + 24)
    }

    /// Spacing (16) + the schedule warning card's own height, added while it is visible.
    private var scheduleWarningHeight: CGFloat {
        let available = max(view.bounds.width, UIScreen.main.bounds.width) - 32 - 24 - 20 - 8
        let textHeight = scheduleWarningLabel.sizeThatFits(
            CGSize(width: available, height: .greatestFiniteMagnitude)
        ).height
        return 16 + max(44, ceil(textHeight) + 24)
    }

    // MARK: - Properties
    weak var delegate: TRPTimeRangeSelectionDelegate?
    private(set) var fromDate: Date?
    private(set) var toDate: Date?
    /// The day being planned for; drives the minimum start time and the past-start check.
    private(set) var selectedDate: Date?
    /// Optional. When set, "today" detection and the minimum-time computation
    /// use this city's IANA timezone instead of the device timezone. Mirrors
    /// `selectedDate` — both are call-site optional; without them we silently
    /// fall back to `Calendar.current`.
    private var selectedCity: TRPCity?
    private var editingStartTime = false  // Track which time is being edited
    /// Saved start of the item being edited, in minutes into the day; nil when the sheet adds a new item.
    private var savedStartMinute: Int?
    /// True when the edited item was saved without an end, so Confirm works with a start only.
    private var isEndOptional = false
    /// Raw POI `hours` string. With `openingHoursDay` it drives the outside-opening-hours
    /// warning; nil means no warning is ever shown.
    private var openingHours: String?
    /// Day the opening-hours check runs against. Kept separate from `selectedDate`
    /// so callers can warn without also opting into the minimum-time gate.
    private var openingHoursDay: Date?
    private var scheduleWarningSource: TRPTimeRangeScheduleWarningSource?
    private var scheduleWarningText: String?
    private let scheduleConfirmGate = AddPlanScheduleConfirmGate()
    private var hasCommittedSelection = false
    /// Set only when a new item is added; nil keeps the sheet without a day row.
    private(set) var dayPicker: TRPTimeRangeDayPickerConfiguration?
    /// The inline message currently applied above Confirm.
    private(set) var inlineNotice: TRPTimeRangeInlineNotice?

    // MARK: - UI Components
    private let headerView: UIView = {
        let view = UIView()
        view.backgroundColor = .white
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.timeTitle)
        label.font = FontSet.montserratSemiBold.font(18)
        label.textAlignment = .center
        label.textColor = ColorSet.primaryText.uiColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let closeButton: UIButton = {
        let button = UIButton(type: .system)
        button.setImage(TRPImageController().getImage(inFramework: "ic_close", inApp: nil), for: .normal)
        button.tintColor = ColorSet.fg.uiColor
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private let separatorView: UIView = {
        let view = UIView()
        view.backgroundColor = ColorSet.neutral200.uiColor
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var addToDayLabel: UILabel = {
        let label = UILabel()
        label.text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.addToDay)
        label.font = Self.dayPickerLabelFont
        label.textColor = ColorSet.fg.uiColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var dayFilterView: TRPTimelineDayFilterView = {
        let view = TRPTimelineDayFilterView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    // Time Selection Fields
    private lazy var startTimeField: TRPTimeSelectionField = {
        let field = TRPTimeSelectionField(
            title: AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.startTime)
        )
        field.onTap = { [weak self] in self?.startTimeFieldTapped() }
        return field
    }()

    private lazy var endTimeField: TRPTimeSelectionField = {
        let field = TRPTimeSelectionField(
            title: AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.endTime)
        )
        field.onTap = { [weak self] in self?.endTimeFieldTapped() }
        return field
    }()

    private let endTimeClearedIconView: UIImageView = {
        let imageView = UIImageView()
        imageView.image = TRPImageController().getImage(inFramework: "ic_warning", inApp: nil)?.withRenderingMode(.alwaysTemplate)
        imageView.tintColor = ColorSet.primary.uiColor
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let endTimeClearedLabel: UILabel = {
        let label = UILabel()
        label.text = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.endTimeCleared)
        label.font = FontSet.montserratMedium.font(12)
        label.textColor = ColorSet.primary.uiColor
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var endTimeClearedStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [endTimeClearedIconView, endTimeClearedLabel])
        stack.axis = .horizontal
        stack.alignment = .top
        stack.spacing = 6
        stack.isHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private var closedWarningTopToEndField: NSLayoutConstraint!
    private var closedWarningTopToEndTimeCleared: NSLayoutConstraint!

    private let closedWarningView: UIView = {
        let view = UIView()
        view.backgroundColor = ColorSet.warningBg.uiColor
        view.layer.cornerRadius = 8
        view.isHidden = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let closedWarningIcon: UIImageView = {
        let imageView = UIImageView()
        imageView.image = TRPImageController().getImage(inFramework: "ic_warning", inApp: nil)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let closedWarningLabel: UILabel = {
        let label = UILabel()
        label.font = FontSet.montserratMedium.font(14)
        label.textColor = ColorSet.primaryText.uiColor
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private var scheduleWarningTopToEndField: NSLayoutConstraint!
    private var scheduleWarningTopToEndTimeCleared: NSLayoutConstraint!

    private let scheduleWarningView: UIView = {
        let view = UIView()
        view.backgroundColor = ColorSet.warningBg.uiColor
        view.layer.cornerRadius = 8
        view.isHidden = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let scheduleWarningIcon: UIImageView = {
        let imageView = UIImageView()
        imageView.image = TRPImageController().getImage(inFramework: "ic_warning", inApp: nil)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let scheduleWarningLabel: UILabel = {
        let label = UILabel()
        label.font = FontSet.montserratMedium.font(14)
        label.textColor = ColorSet.primaryText.uiColor
        label.numberOfLines = 5
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var confirmButton: TRPButton = {
        let button = TRPButton(
            title: CommonLocalizationKeys.localized(CommonLocalizationKeys.confirm),
            style: .primary
        )
        button.setEnabled(false)
        return button
    }()

    // MARK: - Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        setupActions()
        updateConfirmButtonState()
        scheduleConfirmGate.onResolvingChange = { [weak self] isResolving in
            self?.setScheduleConfirmResolving(isResolving)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateStartTimeDisplay()
        updateEndTimeDisplay()
        updateConfirmButtonState()
        updateClosedWarning()
        notifyScheduleWarningSource()
    }

    // MARK: - Setup
    private func setupUI() {
        view.backgroundColor = .white

        // Header
        view.addSubview(headerView)
        headerView.addSubview(titleLabel)
        headerView.addSubview(closeButton)

        // Separator
        view.addSubview(separatorView)

        // Content
        if dayPicker != nil {
            view.addSubview(addToDayLabel)
            view.addSubview(dayFilterView)
        }
        view.addSubview(startTimeField)
        view.addSubview(endTimeField)
        view.addSubview(endTimeClearedStackView)
        view.addSubview(closedWarningView)
        closedWarningView.addSubview(closedWarningIcon)
        closedWarningView.addSubview(closedWarningLabel)
        view.addSubview(scheduleWarningView)
        scheduleWarningView.addSubview(scheduleWarningIcon)
        scheduleWarningView.addSubview(scheduleWarningLabel)
        view.addSubview(confirmButton)

        setupConstraints()
        setupDayPicker()
    }

    private func setupDayPicker() {
        guard let dayPicker = dayPicker else { return }
        dayFilterView.delegate = self
        dayFilterView.cityForDay = dayPicker.cityForDay
        let selectedIndex = selectedDate.flatMap { TRPTimeRangeDayPickerConfiguration.index(of: $0, in: dayPicker.days) }
        dayFilterView.configure(with: dayPicker.days, selectedDay: selectedIndex ?? dayPicker.initialIndex, mode: .addPlan)
    }

    private func setupConstraints() {
        closedWarningTopToEndField = closedWarningView.topAnchor.constraint(equalTo: endTimeField.bottomAnchor, constant: 16)
        closedWarningTopToEndTimeCleared = closedWarningView.topAnchor.constraint(equalTo: endTimeClearedStackView.bottomAnchor, constant: 16)
        closedWarningTopToEndField.isActive = true
        scheduleWarningTopToEndField = scheduleWarningView.topAnchor.constraint(equalTo: endTimeField.bottomAnchor, constant: 16)
        scheduleWarningTopToEndTimeCleared = scheduleWarningView.topAnchor.constraint(equalTo: endTimeClearedStackView.bottomAnchor, constant: 16)
        scheduleWarningTopToEndField.isActive = true

        if dayPicker != nil {
            NSLayoutConstraint.activate([
                addToDayLabel.topAnchor.constraint(equalTo: separatorView.bottomAnchor, constant: Self.dayPickerLabelTopSpacing),
                addToDayLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                addToDayLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

                dayFilterView.topAnchor.constraint(equalTo: addToDayLabel.bottomAnchor, constant: Self.dayPickerFilterTopSpacing),
                dayFilterView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                dayFilterView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                dayFilterView.heightAnchor.constraint(equalToConstant: Self.dayPickerFilterHeight),

                startTimeField.topAnchor.constraint(equalTo: dayFilterView.bottomAnchor, constant: 24),
            ])
        } else {
            startTimeField.topAnchor.constraint(equalTo: separatorView.bottomAnchor, constant: 24).isActive = true
        }

        NSLayoutConstraint.activate([
            // Header view
            headerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 56),

            // Title (centered in header)
            titleLabel.centerXAnchor.constraint(equalTo: headerView.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            // Close button (right side of header)
            closeButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -16),
            closeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24),

            // Separator
            separatorView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            separatorView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            separatorView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            separatorView.heightAnchor.constraint(equalToConstant: 0.5),

            // Start time field
            startTimeField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            startTimeField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            // End time field
            endTimeField.topAnchor.constraint(equalTo: startTimeField.bottomAnchor, constant: 16),
            endTimeField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            endTimeField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            endTimeClearedStackView.topAnchor.constraint(equalTo: endTimeField.bottomAnchor, constant: 8),
            endTimeClearedStackView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            endTimeClearedStackView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            endTimeClearedIconView.widthAnchor.constraint(equalToConstant: 16),
            endTimeClearedIconView.heightAnchor.constraint(equalToConstant: 16),

            // Outside-opening-hours warning
            closedWarningView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            closedWarningView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            closedWarningIcon.leadingAnchor.constraint(equalTo: closedWarningView.leadingAnchor, constant: 12),
            closedWarningIcon.topAnchor.constraint(equalTo: closedWarningView.topAnchor, constant: 12),
            closedWarningIcon.widthAnchor.constraint(equalToConstant: 20),
            closedWarningIcon.heightAnchor.constraint(equalToConstant: 20),

            closedWarningLabel.leadingAnchor.constraint(equalTo: closedWarningIcon.trailingAnchor, constant: 8),
            closedWarningLabel.trailingAnchor.constraint(equalTo: closedWarningView.trailingAnchor, constant: -12),
            closedWarningLabel.topAnchor.constraint(equalTo: closedWarningView.topAnchor, constant: 12),
            closedWarningLabel.bottomAnchor.constraint(equalTo: closedWarningView.bottomAnchor, constant: -12),

            scheduleWarningView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            scheduleWarningView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            scheduleWarningIcon.leadingAnchor.constraint(equalTo: scheduleWarningView.leadingAnchor, constant: 12),
            scheduleWarningIcon.topAnchor.constraint(equalTo: scheduleWarningView.topAnchor, constant: 12),
            scheduleWarningIcon.widthAnchor.constraint(equalToConstant: 20),
            scheduleWarningIcon.heightAnchor.constraint(equalToConstant: 20),

            scheduleWarningLabel.leadingAnchor.constraint(equalTo: scheduleWarningIcon.trailingAnchor, constant: 8),
            scheduleWarningLabel.trailingAnchor.constraint(equalTo: scheduleWarningView.trailingAnchor, constant: -12),
            scheduleWarningLabel.topAnchor.constraint(equalTo: scheduleWarningView.topAnchor, constant: 12),
            scheduleWarningLabel.bottomAnchor.constraint(equalTo: scheduleWarningView.bottomAnchor, constant: -12),

            // Confirm button
            confirmButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            confirmButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            confirmButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
        ])
    }

    private func setupActions() {
        closeButton.addTarget(self, action: #selector(closeButtonTapped), for: .touchUpInside)
        confirmButton.addTarget(self, action: #selector(confirmButtonTapped), for: .touchUpInside)
    }

    // MARK: - Actions
    @objc private func closeButtonTapped() {
        dismiss(animated: true, completion: nil)
    }

    @objc private func confirmButtonTapped() {
        guard fromDate != nil, toDate != nil || isEndOptional else {
            return
        }
        guard !rejectPastStartIfNeeded() else { return }
        let day = selectedDate
        guard let source = scheduleWarningSource else {
            commitSelection(on: day)
            return
        }
        guard !hasCommittedSelection else { return }

        scheduleConfirmGate.confirm(
            resolveWarningText: { completion in
                source.resolveWarningText(completion: completion)
            },
            completion: { [weak self] decision in
                switch decision {
                case .add:
                    self?.commitSelectionOnce(on: day)
                case .ask(let message):
                    self?.askBeforeCommitting(message: message, on: day)
                case .dropped:
                    break
                }
            }
        )
    }

    /// Dismisses the sheet, then reports the picked range to the delegate as HH:mm strings and as dates,
    /// or only the start when an item saved without an end is confirmed without one.
    /// `day` is the day selected when Confirm was tapped; it is reported only while the day row is shown.
    private func commitSelection(on day: Date?) {
        guard let fromDate = fromDate, toDate != nil || isEndOptional else {
            return
        }
        guard !rejectPastStartIfNeeded() else {
            hasCommittedSelection = false
            return
        }

        let fromTimeHHmm = convertTo24HourFormat(fromDate)
        guard let toDate = toDate else {
            dismiss(animated: true, completion: { [weak self] in
                self?.delegate?.timeStartSelected(fromTime: fromTimeHHmm)
            })
            return
        }
        let toTimeHHmm = convertTo24HourFormat(toDate)
        let pickedDay = dayPicker == nil ? nil : day

        dismiss(animated: true, completion: { [weak self] in
            self?.delegate?.timeRangeSelected(fromTime: fromTimeHHmm, toTime: toTimeHHmm)
            if let pickedDay = pickedDay {
                self?.delegate?.timeRangeSelected(fromDate: fromDate, toDate: toDate, on: pickedDay)
            } else {
                self?.delegate?.timeRangeSelected(fromDate: fromDate, toDate: toDate)
            }
        })
    }

    /// Keeps the sheet open and tells the user when the picked start is already behind the planned city's clock.
    /// Returns true when the selection was rejected. Without a planned day there is nothing to check.
    private func rejectPastStartIfNeeded() -> Bool {
        guard isStartInPast() else { return false }
        EvrAlertView.showAlert(contentText: AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.pastTimesUnavailable),
                               type: .error)
        return true
    }

    /// True when the picked start is already behind the planned city's clock on the selected day.
    /// A start left at the edited item's saved minute is never past (see `EditedItemStartRule`).
    private func isStartInPast() -> Bool {
        guard let selectedDate = selectedDate, let fromDate = fromDate,
              EditedItemStartRule.requiresPastStartCheck(editedStartMinute: minutesOfDay(fromDate),
                                                         savedStartMinute: savedStartMinute) else { return false }
        return CityDayClock.isStartMinuteInPast(minutesOfDay(fromDate),
                                                on: selectedDate,
                                                cityTimeZone: TimePickerBounds.cityTimeZone(of: selectedCity))
    }

    private func commitSelectionOnce(on day: Date?) {
        guard !hasCommittedSelection else { return }
        hasCommittedSelection = true
        commitSelection(on: day)
    }

    /// Asks whether to add despite the schedule warning; "Change Time" or any other close keeps the sheet as it is.
    private func askBeforeCommitting(message: String, on day: Date?) {
        showConfirmAlert(
            title: TimelineLocalizationKeys.localized(TimelineLocalizationKeys.timeOverlap),
            message: message,
            confirmTitle: AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.conflictAddAnyway),
            cancelTitle: TimelineLocalizationKeys.localized(TimelineLocalizationKeys.changeTime),
            btnConfirmAction: { [weak self] in
                self?.commitSelectionOnce(on: day)
            }
        )
    }

    override func closedPopup() {
        super.closedPopup()
        scheduleConfirmGate.questionClosed()
    }

    private func setScheduleConfirmResolving(_ isResolving: Bool) {
        showLoader(isResolving)
        if dayPicker != nil {
            dayFilterView.isUserInteractionEnabled = !isResolving
        }
        if isResolving {
            confirmButton.setEnabled(false)
        } else {
            updateConfirmButtonState()
        }
    }

    private func startTimeFieldTapped() {
        editingStartTime = true
        // Bounds (minimum + default initial) come from the shared `TimePickerBounds`
        // helper — keeps the city-tz / next-top-of-hour rules out of the VC.
        let initialTime = fromDate ?? TimePickerBounds.defaultInitialTime(
            selectedDay: selectedDate,
            city: selectedCity
        )
        let minimumTime = TimePickerBounds.minimumStartTime(selectedDay: selectedDate, city: selectedCity)
        let picker = TRPSingleTimePickerViewController(
            title: AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.startTime),
            selectedDate: selectedDate,
            minimumTime: minimumTime,
            maximumTime: nil,
            initialTime: initialTime,
            showBackButton: true,
            hint: TimePickerHint.make(
                city: selectedCity,
                selectedDay: selectedDate,
                hasTodayMinimum: minimumTime != nil
            ),
            cityTimeZone: TimePickerBounds.cityTimeZone(of: selectedCity)
        )
        picker.delegate = self
        presentVCWithDynamicHeight(picker)
    }

    private func endTimeFieldTapped() {
        editingStartTime = false
        // Strict-minimum only when an actual start time exists. In that case the
        // picker minimum IS the start time and must NOT itself be confirmable
        // (end > start). Without a start time, the minimum is the earliest
        // sensible moment (today+30m, or unrestricted on future days) and is a
        // valid pick on its own. Mirrors the smart-recommendation screen
        // (`AddPlanTimeAndTravelersVC.endTimeButtonTapped`).
        // Initial: previously-picked end, or "start + 1h" / city-tz fallback.
        let hasStartTime = fromDate != nil
        let initialTime = toDate ?? TimePickerBounds.defaultInitialEndTime(
            selectedDay: selectedDate,
            city: selectedCity,
            currentStartTime: fromDate
        )
        let minimumTime = TimePickerBounds.minimumEndTime(
            selectedDay: selectedDate,
            city: selectedCity,
            currentStartTime: fromDate
        )
        let picker = TRPSingleTimePickerViewController(
            title: AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.endTime),
            selectedDate: selectedDate,
            minimumTime: minimumTime,
            maximumTime: nil,
            initialTime: initialTime,
            showBackButton: true,
            strictMinimum: hasStartTime,
            hint: TimePickerHint.make(
                city: selectedCity,
                selectedDay: selectedDate,
                hasTodayMinimum: !hasStartTime && minimumTime != nil
            ),
            cityTimeZone: TimePickerBounds.cityTimeZone(of: selectedCity)
        )
        picker.delegate = self
        presentVCWithDynamicHeight(picker)
    }

    // Time-picker bounds (minimum + default initial time) live in
    // `TimePickerBounds` so this VC stays focused on view wiring.

    // MARK: - UI Updates
    private func updateStartTimeDisplay() {
        startTimeField.setValue(fromDate)
    }

    private func updateEndTimeDisplay() {
        endTimeField.setValue(toDate)
    }

    private func updateConfirmButtonState() {
        confirmButton.setEnabled(isSelectionConfirmable)
    }

    /// True when Confirm may be tapped: a start, plus an end after it inside the opening hours, or no end for an item
    /// saved without one. Start and end are compared as HH:mm only, because the picker hands back dates whose
    /// day components can differ between the two.
    /// While the day row is shown, a duplicate on the selected day or a start already past on it also blocks Confirm.
    var isSelectionConfirmable: Bool {
        guard let fromDate = fromDate else { return false }
        if dayPicker != nil, resolveInlineNotice()?.blocksConfirm == true { return false }
        guard let toDate = toDate else { return isEndOptional }
        return minutesOfDay(toDate) > minutesOfDay(fromDate) && !isSelectionOutsideOpeningHours()
    }

    /// True only when the hours are known and the picked span falls outside them.
    private func isSelectionOutsideOpeningHours() -> Bool {
        TRPOpeningHours.coversSelection(
            openingHours,
            date: openingHoursDay ?? selectedDate,
            startTime: fromDate.map(convertTo24HourFormat),
            endTime: toDate.map(convertTo24HourFormat)
        ) == false
    }

    /// Shows the closed notice when the picked span falls outside the POI's opening
    /// hours for `selectedDate`; Confirm stays disabled while it is visible. Hidden when
    /// the hours are unknown or unparsable, so a missing `hours` string never blocks the user.
    private func updateClosedWarning() {
        if isSelectionOutsideOpeningHours() {
            let closedLabel = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.closedAtSelectedTime)
            if let dayText = TRPOpeningHours.dayText(openingHours, date: openingHoursDay ?? selectedDate) {
                let openLabel = AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.openHours)
                closedWarningLabel.text = "\(closedLabel)\n\(openLabel): \(dayText)"
            } else {
                closedWarningLabel.text = closedLabel
            }
        }
        applyInlineNotice()
    }

    /// Forwards the current selection to the schedule warning source, if one was set.
    private func notifyScheduleWarningSource() {
        scheduleWarningSource?.timeRangeSelectionChanged(from: fromDate, to: toDate)
    }

    private func applyScheduleWarningText(_ text: String?) {
        scheduleWarningText = text
        applyInlineNotice()
        updateSheetHeight()
    }

    /// The single inline notice for the current day and selection; duplicate and past-start checks run only with the day row.
    private func resolveInlineNotice() -> TRPTimeRangeInlineNotice? {
        let dayPickerDay = dayPicker == nil ? nil : selectedDate
        return TRPTimeRangeInlineNotice.resolve(
            isAlreadyPlanned: dayPickerDay.map { dayPicker?.isAlreadyPlanned($0) ?? false } ?? false,
            isStartInPast: dayPickerDay != nil && isStartInPast(),
            isOutsideOpeningHours: isSelectionOutsideOpeningHours(),
            scheduleWarning: scheduleWarningText
        )
    }

    /// Shows the resolved notice: the opening-hours card for that notice, the shared notice card for any other.
    private func applyInlineNotice() {
        let notice = resolveInlineNotice()
        let wasClosedWarningHidden = closedWarningView.isHidden
        let previousCardText = scheduleWarningView.isHidden ? nil : scheduleWarningLabel.text
        inlineNotice = notice
        closedWarningView.isHidden = notice != .outsideOpeningHours
        scheduleWarningLabel.text = notice?.cardText
        scheduleWarningView.isHidden = notice?.cardText == nil
        if wasClosedWarningHidden != closedWarningView.isHidden || previousCardText != notice?.cardText {
            updateSheetHeight()
        }
    }

    /// Shows or hides the inline note telling the user a new start time cleared the end time.
    private func setEndTimeClearedVisible(_ visible: Bool) {
        guard endTimeClearedStackView.isHidden == visible else { return }
        endTimeClearedStackView.isHidden = !visible
        closedWarningTopToEndField.isActive = false
        closedWarningTopToEndTimeCleared.isActive = false
        closedWarningTopToEndTimeCleared.isActive = visible
        closedWarningTopToEndField.isActive = !visible
        scheduleWarningTopToEndField.isActive = false
        scheduleWarningTopToEndTimeCleared.isActive = false
        scheduleWarningTopToEndTimeCleared.isActive = visible
        scheduleWarningTopToEndField.isActive = !visible
        updateSheetHeight()
    }

    /// Minutes since midnight — the only meaningful axis for these time-of-day proxies.
    private func minutesOfDay(_ date: Date) -> Int {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    // MARK: - Helper Methods
    /// Converts Date to "HH:mm" format string
    private func convertTo24HourFormat(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func timeStringFromDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"  // 12-hour format: "9:30 AM"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: date)
    }

    private func dateFromTimeString(_ timeString: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        formatter.locale = Locale(identifier: "en_US_POSIX")

        if let date = formatter.date(from: timeString) {
            return date
        }

        // Fallback: try with leading zero
        formatter.dateFormat = "hh:mm a"
        if let date = formatter.date(from: timeString) {
            return date
        }

        // Fallback: try without space
        formatter.dateFormat = "h:mma"
        return formatter.date(from: timeString.replacingOccurrences(of: " ", with: ""))
    }

    // MARK: - Public Methods
    func show(from parentViewController: UIViewController? = nil) {
        guard let presentingViewController = parentViewController ?? UIApplication.getTopViewController() else {
            print("[Error] TopViewController is nil")
            return
        }

        presentingViewController.presentVCWithDynamicHeight(self)
    }

    /// Sets the date being planned for (used for minimum time validation)
    func setSelectedDate(_ date: Date) {
        self.selectedDate = date
    }

    /// Optional. Shows the day row so a new item can be added on another trip day, opening on the configuration's
    /// initial day with that day's schedule warning source. Set it before the sheet is shown; leave unset when editing.
    func setDayPicker(_ configuration: TRPTimeRangeDayPickerConfiguration) {
        dayPicker = configuration
        selectedDate = configuration.initialDay
        setScheduleWarningSource(configuration.scheduleWarningSource(configuration.initialDay))
    }

    /// Moves the sheet to the day row's day at `index`. The picked start and end are kept and re-checked against
    /// that day: time bounds, opening hours, duplicate, past start and the day's schedule warning.
    /// A day already past in its planned city is ignored, as in the day row itself.
    func selectDay(at index: Int) {
        guard let dayPicker = dayPicker, dayPicker.days.indices.contains(index) else { return }
        let day = dayPicker.days[index]
        guard !day.isPastDay(in: dayPicker.cityForDay(day)) else { return }
        if let selectedDate = selectedDate, CityDayClock.dayCalendar.isDate(selectedDate, inSameDayAs: day) { return }
        selectedDate = day
        if isViewLoaded {
            dayFilterView.updateSelectedDay(index)
        }
        scheduleWarningText = nil
        setScheduleWarningSource(dayPicker.scheduleWarningSource(day))
        updateConfirmButtonState()
        updateClosedWarning()
        notifyScheduleWarningSource()
    }

    /// Optional. When set, the minimum-time gate and the default initial time
    /// are computed in this city's IANA timezone instead of the device
    /// timezone. Pass the segment / planData city at the call site.
    func setSelectedCity(_ city: TRPCity?) {
        self.selectedCity = city
    }

    /// Optional. The saved start of the item being edited; a start left at this minute skips the past-start rejection
    /// (see `EditedItemStartRule`). Leave unset when the sheet adds a new item.
    func setSavedStartMinute(_ minute: Int?) {
        self.savedStartMinute = minute
    }

    /// Optional POI `hours` string; a selection outside that day's opening hours
    /// raises an inline warning. Pass `day` when the screen has no `selectedDate`
    /// (setting one would also enable the minimum-time gate).
    func setOpeningHours(_ hours: String?, on day: Date? = nil) {
        self.openingHours = hours
        self.openingHoursDay = day
    }

    /// Optional. Enables the live schedule warning above Confirm; set it before the sheet is shown.
    /// Without a source the sheet shows no schedule warning.
    func setScheduleWarningSource(_ source: TRPTimeRangeScheduleWarningSource?) {
        scheduleWarningSource?.onWarningTextChange = nil
        scheduleWarningSource = source
        source?.onWarningTextChange = { [weak self] text in
            self?.applyScheduleWarningText(text)
        }
    }

    func setInitialTimes(from: String, to: String) {
        fromDate = dateFromTimeString(from)
        toDate = dateFromTimeString(to)

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.updateStartTimeDisplay()
            self.updateEndTimeDisplay()
            self.updateConfirmButtonState()
            self.updateClosedWarning()
            self.notifyScheduleWarningSource()
        }
    }

    /// Pre-fills the start of an item saved without an end; Confirm then works without picking an end.
    func setInitialStartOnly(from: Date) {
        fromDate = from
        toDate = nil
        isEndOptional = true

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.updateStartTimeDisplay()
            self.updateEndTimeDisplay()
            self.updateConfirmButtonState()
            self.updateClosedWarning()
            self.notifyScheduleWarningSource()
        }
    }

    /// Pre-fills a saved item: its range when the duration is known, otherwise its start alone (see `TRPUnknownDurationRule`).
    func setInitialSavedTimes(from: Date, to: Date?) {
        if let to = to, !TRPUnknownDurationRule.isUnknownDuration(start: from, end: to) {
            setInitialTimes(from: from, to: to)
        } else {
            setInitialStartOnly(from: from)
        }
    }

    func setInitialTimes(from: Date, to: Date) {
        fromDate = from
        toDate = to

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.updateStartTimeDisplay()
            self.updateEndTimeDisplay()
            self.updateConfirmButtonState()
            self.updateClosedWarning()
            self.notifyScheduleWarningSource()
        }
    }
}

// MARK: - TRPTimelineDayFilterViewDelegate
extension TRPTimeRangeSelectionViewController: TRPTimelineDayFilterViewDelegate {

    func dayFilterViewDidSelectDay(_ view: TRPTimelineDayFilterView, dayIndex: Int) {
        selectDay(at: dayIndex)
    }
}

// MARK: - TRPSingleTimePickerDelegate
extension TRPTimeRangeSelectionViewController: TRPSingleTimePickerDelegate {

    func singleTimePickerDidSelectTime(_ picker: TRPSingleTimePickerViewController, time: Date) {
        if editingStartTime {  // Start time
            fromDate = time
            updateStartTimeDisplay()

            // Clear end time if it's now invalid (at or before the new start time).
            // HH:mm comparison — see updateConfirmButtonState for why a full Date compare is wrong here.
            if let toDate = toDate, minutesOfDay(toDate) <= minutesOfDay(time) {
                self.toDate = nil
                updateEndTimeDisplay()
                setEndTimeClearedVisible(true)
            }
        } else {  // End time
            toDate = time
            updateEndTimeDisplay()
            setEndTimeClearedVisible(false)
        }

        updateConfirmButtonState()
        updateClosedWarning()
        notifyScheduleWarningSource()
    }

    func singleTimePickerDidCancel(_ picker: TRPSingleTimePickerViewController) {
        // No action needed
    }
}

// MARK: - TRPTimeSelectionField
private class TRPTimeSelectionField: UIView {

    // MARK: - Properties
    var onTap: (() -> Void)?

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = FontSet.montserratLight.font(12)
        label.textColor = ColorSet.primaryText.uiColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let container: UIView = {
        let view = UIView()
        view.backgroundColor = .white
        view.layer.cornerRadius = 4
        view.layer.borderWidth = 1
        view.layer.borderColor = ColorSet.lineWeak.uiColor.cgColor
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let valueLabel: UILabel = {
        let label = UILabel()
        label.text = CommonLocalizationKeys.localized(CommonLocalizationKeys.select)
        label.font = FontSet.montserratRegular.font(16)
        label.textColor = ColorSet.fgWeak.uiColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let arrowIcon: UIImageView = {
        let imageView = UIImageView()
        imageView.image = TRPImageController().getImage(inFramework: "ic_next", inApp: nil)?.withRenderingMode(.alwaysTemplate)
        imageView.tintColor = ColorSet.fgWeak.uiColor
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    // MARK: - Init
    init(title: String) {
        super.init(frame: .zero)
        titleLabel.text = title
        setupView()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Setup
    private func setupView() {
        translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(container)
        container.addSubview(valueLabel)
        container.addSubview(arrowIcon)

        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        container.addGestureRecognizer(tapGesture)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),

            container.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.heightAnchor.constraint(equalToConstant: 40),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),

            valueLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            valueLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            arrowIcon.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            arrowIcon.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            arrowIcon.widthAnchor.constraint(equalToConstant: 20),
            arrowIcon.heightAnchor.constraint(equalToConstant: 20),
        ])
    }

    // MARK: - Actions
    @objc private func handleTap() {
        onTap?()
    }

    // MARK: - Public Methods
    func setValue(_ time: Date?) {
        if let time = time {
            let formatter = DateFormatter()
            formatter.dateFormat = "h:mm a"  // 12-hour format: "9:30 AM"
            formatter.locale = Locale(identifier: "en_US_POSIX")
            valueLabel.text = formatter.string(from: time)
            valueLabel.textColor = ColorSet.primaryText.uiColor
        } else {
            valueLabel.text = CommonLocalizationKeys.localized(CommonLocalizationKeys.select)
            valueLabel.textColor = ColorSet.fgWeak.uiColor
        }
    }
}
