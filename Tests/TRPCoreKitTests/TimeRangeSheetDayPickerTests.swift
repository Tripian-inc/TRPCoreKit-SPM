import UIKit
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private final class FakeScheduleSource: TRPTimeRangeScheduleWarningSource {
    let text: String
    var onWarningTextChange: ((String?) -> Void)?
    var selectionChanges = 0

    init(text: String) { self.text = text }

    func timeRangeSelectionChanged(from: Date?, to: Date?) {
        selectionChanges += 1
        onWarningTextChange?(text)
    }

    func resolveWarningText(completion: @escaping (String?) -> Void) { completion(nil) }
}

/// The opt-in day row of the Time sheet: moving to another trip day re-checks the picked range against that day.
/// Days are built around "today" on the Bogota clock; the past-start case needs a start at 00:00 and is skipped in the first minute of that day.
@MainActor
@Suite("Time Sheet Day Picker Tests")
struct TimeRangeSheetDayPickerTests {

    private static let zone = TimeZone(identifier: "America/Bogota")!

    private var city: TRPCity {
        var city = TRPCity(id: 0, name: "Bogota", coordinate: TRPLocation(lat: 4.7, lon: -74.1))
        city.timezone = "America/Bogota"
        return city
    }

    private func day(offset: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Self.zone
        let shifted = calendar.date(byAdding: .day, value: offset, to: Date())!
        let parts = calendar.dateComponents([.year, .month, .day], from: shifted)
        let key = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        return CityDayClock.tripDay(fromYMD: key)!
    }

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
    }

    private var cityMinuteIsMidnight: Bool {
        CityDayClock.currentMinute(cityTimeZone: Self.zone) == 0
    }

    private func configuration(initial: Int,
                               planned: @escaping (Date) -> Bool = { _ in false },
                               sources: @escaping (Date) -> TRPTimeRangeScheduleWarningSource? = { _ in nil }) -> TRPTimeRangeDayPickerConfiguration {
        let city = self.city
        return TRPTimeRangeDayPickerConfiguration(days: [-1, 0, 1, 2].map { day(offset: $0) },
                                                  initialDay: day(offset: initial),
                                                  cityForDay: { _ in city },
                                                  isAlreadyPlanned: planned,
                                                  scheduleWarningSource: sources)!
    }

    /// Resumes after every block already queued on the main queue (such as the sheet's initial-times refresh) has run.
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func makeSheet(initial: Int,
                           planned: @escaping (Date) -> Bool = { _ in false },
                           sources: @escaping (Date) -> TRPTimeRangeScheduleWarningSource? = { _ in nil },
                           from: Date, to: Date) -> TRPTimeRangeSelectionViewController {
        let sheet = TRPTimeRangeSelectionViewController()
        sheet.setSelectedCity(city)
        sheet.setDayPicker(configuration(initial: initial, planned: planned, sources: sources))
        sheet.setInitialTimes(from: from, to: to)
        return sheet
    }

    @Test func movingToTodayWithAStartAlreadyPastKeepsTheTimesAndBlocksConfirm() throws {
        try #require(!cityMinuteIsMidnight)
        let sheet = makeSheet(initial: 1, from: time(0), to: time(1))
        #expect(sheet.isSelectionConfirmable)
        #expect(sheet.inlineNotice == nil)

        sheet.selectDay(at: 1)

        #expect(CityDayClock.dayKey(sheet.selectedDate!) == CityDayClock.dayKey(day(offset: 0)))
        #expect(sheet.inlineNotice == .pastStart)
        #expect(!sheet.isSelectionConfirmable)
        #expect(sheet.fromDate != nil)
        #expect(sheet.toDate != nil)
    }

    @Test func movingBackToAFutureDayClearsThePastStartNotice() throws {
        try #require(!cityMinuteIsMidnight)
        let sheet = makeSheet(initial: 1, from: time(0), to: time(1))
        sheet.selectDay(at: 1)
        #expect(sheet.inlineNotice == .pastStart)

        sheet.selectDay(at: 2)

        #expect(sheet.inlineNotice == nil)
        #expect(sheet.isSelectionConfirmable)
    }

    @Test func aPastDayCannotBeSelected() {
        let sheet = makeSheet(initial: 1, from: time(10), to: time(11))
        let before = sheet.selectedDate

        sheet.selectDay(at: 0)

        #expect(sheet.selectedDate == before)
    }

    @Test func outOfRangeIndexIsIgnored() {
        let sheet = makeSheet(initial: 1, from: time(10), to: time(11))
        let before = sheet.selectedDate

        sheet.selectDay(at: 99)
        sheet.selectDay(at: -1)

        #expect(sheet.selectedDate == before)
    }

    @Test func aFutureDayHasNoMinimumStartTimeWhileTodayHasOne() throws {
        #expect(TimePickerBounds.minimumStartTime(selectedDay: day(offset: 1), city: city) == nil)
        #expect(TimePickerBounds.minimumStartTime(selectedDay: day(offset: 2), city: city) == nil)
        #expect(TimePickerBounds.minimumStartTime(selectedDay: day(offset: 0), city: city) != nil)
    }

    @Test func duplicateOnTheTargetDayBlocksConfirmAndSwitchingAwayClearsIt() {
        let plannedDay = day(offset: 2)
        let sheet = makeSheet(initial: 1,
                              planned: { CityDayClock.dayKey($0) == CityDayClock.dayKey(plannedDay) },
                              from: time(10), to: time(11))
        #expect(sheet.isSelectionConfirmable)

        sheet.selectDay(at: 3)

        #expect(sheet.inlineNotice == .alreadyPlanned)
        #expect(!sheet.isSelectionConfirmable)

        sheet.selectDay(at: 2)

        #expect(sheet.inlineNotice == nil)
        #expect(sheet.isSelectionConfirmable)
    }

    @Test func duplicateOnTheOpeningDayBlocksConfirmFromTheStart() async {
        let plannedDay = day(offset: 1)
        let sheet = makeSheet(initial: 1,
                              planned: { CityDayClock.dayKey($0) == CityDayClock.dayKey(plannedDay) },
                              from: time(10), to: time(11))
        await drainMainQueue()
        #expect(sheet.inlineNotice == .alreadyPlanned)
        #expect(!sheet.isSelectionConfirmable)
        #expect(CityDayClock.dayKey(sheet.selectedDate!) == CityDayClock.dayKey(plannedDay))
    }

    @Test func scheduleWarningComesFromTheTargetDaysSourceAndTheOldOneIsDetached() {
        let listingSource = FakeScheduleSource(text: "listing-day-warning")
        let targetSource = FakeScheduleSource(text: "target-day-warning")
        let listingKey = CityDayClock.dayKey(day(offset: 1))
        let sheet = makeSheet(initial: 1,
                              sources: { CityDayClock.dayKey($0) == listingKey ? listingSource : targetSource },
                              from: time(10), to: time(11))
        sheet.selectDay(at: 3)
        #expect(sheet.inlineNotice == .schedule("target-day-warning"))

        sheet.selectDay(at: 2)
        #expect(sheet.inlineNotice == .schedule("listing-day-warning"))
        #expect(targetSource.onWarningTextChange == nil)
        #expect(sheet.isSelectionConfirmable)
    }

    @Test func scheduleWarningOfThePreviousDayIsClearedWhenTheTargetDayHasNoSource() {
        let source = FakeScheduleSource(text: "warning")
        let sourceKey = CityDayClock.dayKey(day(offset: 1))
        let sheet = makeSheet(initial: 1,
                              sources: { CityDayClock.dayKey($0) == sourceKey ? source : nil },
                              from: time(10), to: time(11))
        sheet.selectDay(at: 3)
        sheet.selectDay(at: 2)
        #expect(sheet.inlineNotice == .schedule("warning"))
        sheet.selectDay(at: 3)

        #expect(sheet.inlineNotice == nil)
    }

    @Test func sheetOpensOnTheConfigurationsInitialDay() {
        let sheet = makeSheet(initial: 2, from: time(10), to: time(11))
        #expect(CityDayClock.dayKey(sheet.selectedDate!) == CityDayClock.dayKey(day(offset: 2)))
        #expect(sheet.dayPicker?.initialIndex == 3)
    }

    @Test func editModeHasNoDayRowAndIgnoresDuplicateAndPastChecks() throws {
        let sheet = TRPTimeRangeSelectionViewController()
        sheet.setSelectedCity(city)
        sheet.setSelectedDate(day(offset: 0))
        sheet.setInitialTimes(from: time(0), to: time(1))

        #expect(sheet.dayPicker == nil)
        #expect(sheet.isSelectionConfirmable)
        sheet.selectDay(at: 1)
        #expect(CityDayClock.dayKey(sheet.selectedDate!) == CityDayClock.dayKey(day(offset: 0)))
        #expect(sheet.inlineNotice == nil)
    }

    @Test func editModeConfirmabilityStillFollowsOnlyTheRange() {
        let sheet = TRPTimeRangeSelectionViewController()
        #expect(!sheet.isSelectionConfirmable)
        sheet.setInitialTimes(from: time(11), to: time(10))
        #expect(!sheet.isSelectionConfirmable)
        sheet.setInitialTimes(from: time(10), to: time(11))
        #expect(sheet.isSelectionConfirmable)
    }
}
