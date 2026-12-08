import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private let bogotaZone = TimeZone(identifier: "America/Bogota")!
private let fixedNow = Date(timeIntervalSince1970: 1_773_162_000)

private final class RecordingDelegate: AddPlanTimeSelectionViewModelDelegate {
    var errors: [Error] = []
    var slotsLoaded: (() -> Void)?
    func timeSlotsDidLoad() { slotsLoaded?() }
    func segmentCreationDidSucceed() {}
    func segmentUpdateDidSucceed() {}
    func stepUpdateDidSucceed() {}
    func viewModel(error: Error) { errors.append(error) }
}

private final class StubTourRepository: TourRepository {
    var tours: [TRPTourProduct] = []
    var toursWithParameters: [TourParameters: [TRPTourProduct]] = [:]
    var scheduleRequests = 0
    var scheduleTimes: [String] = []
    var scheduleDays: [String] = []

    func fetchTours(cityId: Int, parameters: TourParameters, completion: @escaping (TourResultsValue) -> Void) {}
    func fetchTours(coordinate: TRPLocation, parameters: TourParameters, completion: @escaping (TourResultsValue) -> Void) {}
    func addTours(contentsOf: [TRPTourProduct]) {}
    func getTourSchedule(productId: String, date: String, to: String?, currency: String, lang: String,
                         completion: @escaping (Result<TRPTourSchedule, Error>) -> Void) {
        scheduleRequests += 1
        let days = scheduleDays.map { day in
            TRPTourScheduleDay(date: day, slots: scheduleTimes.map { TRPTourScheduleSlot(time: $0, price: nil) })
        }
        completion(.success(TRPTourSchedule(title: "t", dates: days)))
    }
    func lookupTourProduct(providerId: Int, productId: String, completion: @escaping (TourResultValue) -> Void) {}
    func getTourScheduleAvailability(items: [String], date: String, currency: String?, lang: String?,
                                     completion: @escaping (Result<[TRPTourScheduleAvailability], Error>) -> Void) {}
}

/// Add-plan time selection decisions driven by the selected city's clock (GMT-5 Bogota), independent of the device zone.
@Suite("Add Plan Time Selection City Clock Tests")
struct AddPlanTimeSelectionCityClockTests {

    private func bogotaCity() -> TRPCity {
        var city = TRPCity(id: 0, name: "Bogota", coordinate: TRPLocation(lat: 4.7, lon: -74.1))
        city.timezone = "America/Bogota"
        return city
    }

    private func tripDay(offsetFromBogotaToday offset: Int) -> Date {
        var bogotaCalendar = Calendar(identifier: .gregorian)
        bogotaCalendar.timeZone = bogotaZone
        let shifted = bogotaCalendar.date(byAdding: .day, value: offset, to: fixedNow)!
        let parts = bogotaCalendar.dateComponents([.year, .month, .day], from: shifted)
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(identifier: "UTC")!
        return utcCalendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day))!
    }

    private func utcInstant(of day: Date, bogotaHour: Int, _ bogotaMinute: Int = 0) -> Date {
        var bogotaCalendar = Calendar(identifier: .gregorian)
        bogotaCalendar.timeZone = bogotaZone
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = utcCalendar.dateComponents([.year, .month, .day], from: day)
        return bogotaCalendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day,
                                                        hour: bogotaHour, minute: bogotaMinute))!
    }

    private func planData(day: Date, days: [Date]? = nil, tripHash: String? = "hash") -> AddPlanData {
        var data = AddPlanData()
        data.selectedDay = day
        data.selectedCity = bogotaCity()
        data.availableDays = days ?? [day]
        data.tripHash = tripHash
        return data
    }

    private func tour(slots: [TRPTourSlot]?) -> TRPTourProduct {
        TRPTourProduct(id: "p1", productId: "p1", cityId: 1, name: "Tour", image: nil, gallery: nil, duration: 60,
                       price: nil, rating: nil, ratingCount: nil, description: nil, webUrl: nil, phone: nil,
                       hours: nil, address: nil, icon: "", coordinate: TRPLocation(lat: 4.7, lon: -74.1),
                       categories: [], tags: [], distance: nil, status: true, offers: [], additionalData: nil,
                       slots: slots)
    }

    private func slots(on day: Date, _ times: [String?]) -> [TRPTourSlot] {
        let key = CityDayClock.dayKey(day)
        return times.map { TRPTourSlot(date: key, time: $0, price: nil) }
    }

    @Test func slotsAlreadyPastOnTheCityClockAreReturnedDisabledOnItsToday() {
        let today = tripDay(offsetFromBogotaToday: 0)
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour(slots: slots(on: today, ["00:00", "23:59"])),
                                                      planData: planData(day: today))
        viewModel.currentDate = { fixedNow }
        let displayed = Dictionary(uniqueKeysWithValues: viewModel.getDisplayedTimeSlots().map { ($0.time, $0.isDisabled) })
        #expect(displayed["00:00"] == true)
        #expect(displayed["23:59"] == false)
    }

    @Test func noSlotIsDisabledOnAFutureCityDay() {
        let future = tripDay(offsetFromBogotaToday: 3)
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour(slots: slots(on: future, ["00:00", "01:00"])),
                                                      planData: planData(day: future))
        viewModel.currentDate = { fixedNow }
        #expect(viewModel.getDisplayedTimeSlots().map(\.isDisabled) == [false, false])
    }

    @Test func everySlotIsDisabledOnAPastCityDay() {
        let past = tripDay(offsetFromBogotaToday: -1)
        let future = tripDay(offsetFromBogotaToday: 2)
        let viewModel = AddPlanTimeSelectionViewModel(
            tour: tour(slots: slots(on: past, ["10:00", "23:59"]) + slots(on: future, ["10:00"])),
            planData: planData(day: past, days: [past, future]))
        viewModel.currentDate = { fixedNow }
        #expect(viewModel.getDisplayedTimeSlots().map(\.isDisabled) == [true, true])
    }

    @Test func soldOutWarningStaysOffInAddModeEvenWhenSlotsArePast() {
        let today = tripDay(offsetFromBogotaToday: 0)
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour(slots: slots(on: today, ["00:00", "23:59"])),
                                                      planData: planData(day: today))
        viewModel.currentDate = { fixedNow }
        #expect(viewModel.shouldShowSoldOutWarning == false)
    }

    private func editViewModel(day: Date, savedTime: String, scheduleTimes: [String],
                               repository: StubTourRepository) -> AddPlanTimeSelectionViewModel {
        let segment = TRPTimelineSegment()
        segment.segmentType = .reservedActivity
        segment.startDate = "\(CityDayClock.dayKey(day)) \(savedTime)"
        segment.additionalData = TRPSegmentActivityItem(activityId: "p1", bookingId: nil, title: "Tour", imageUrl: nil,
                                                        description: nil, startDatetime: nil, endDatetime: nil,
                                                        coordinate: TRPLocation(lat: 4.7, lon: -74.1), cancellation: nil,
                                                        adultCount: 1, childCount: 0)
        repository.scheduleDays = [CityDayClock.dayKey(day)]
        repository.scheduleTimes = scheduleTimes
        let viewModel = AddPlanTimeSelectionViewModel(segment: segment, planData: planData(day: day), tourRepository: repository)
        viewModel.currentDate = { fixedNow }
        return viewModel
    }

    private func loadSlots(_ viewModel: AddPlanTimeSelectionViewModel) async {
        let delegate = RecordingDelegate()
        viewModel.delegate = delegate
        await withCheckedContinuation { continuation in
            var resumed = false
            delegate.slotsLoaded = {
                guard !resumed else { return }
                resumed = true
                continuation.resume()
            }
            viewModel.fetchTimeSlots()
        }
        withExtendedLifetime(delegate) {}
    }

    @Test func soldOutWarningShowsWhenTheSavedEditTimeIsMissingFromTheSchedule() async {
        let day = tripDay(offsetFromBogotaToday: 3)
        let viewModel = editViewModel(day: day, savedTime: "05:30", scheduleTimes: ["09:00", "10:00"],
                                      repository: StubTourRepository())
        await loadSlots(viewModel)
        #expect(viewModel.shouldShowSoldOutWarning == true)
        #expect(viewModel.getDisplayedTimeSlots().first(where: { $0.time == "05:30" })?.isDisabled == true)
    }

    @Test func soldOutWarningStaysOffWhenTheSavedEditTimeIsInTheSchedule() async {
        let day = tripDay(offsetFromBogotaToday: 3)
        let viewModel = editViewModel(day: day, savedTime: "09:00", scheduleTimes: ["09:00", "10:00"],
                                      repository: StubTourRepository())
        await loadSlots(viewModel)
        #expect(viewModel.shouldShowSoldOutWarning == false)
    }

    @Test func soldOutWarningStaysOffWhenTheSavedEditTimeIsScheduledButPastOnTheCityToday() async {
        let today = tripDay(offsetFromBogotaToday: 0)
        let viewModel = editViewModel(day: today, savedTime: "00:00", scheduleTimes: ["00:00", "23:59"],
                                      repository: StubTourRepository())
        await loadSlots(viewModel)
        #expect(viewModel.shouldShowSoldOutWarning == false)
    }

    @Test func selectionInPastFollowsTheCityClockNotUTC() {
        let day = tripDay(offsetFromBogotaToday: 2)
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour(slots: slots(on: day, ["10:00"])),
                                                      planData: planData(day: day))
        viewModel.currentDate = { fixedNow }
        viewModel.selectTimeSlot(DisplayTimeSlot(time: "10:00", price: nil, isDisabled: false))
        #expect(viewModel.isSelectionInPast(on: day, now: utcInstant(of: day, bogotaHour: 9, 59)) == false)
        #expect(viewModel.isSelectionInPast(on: day, now: utcInstant(of: day, bogotaHour: 10, 1)) == true)
        #expect(viewModel.isSelectionInPast(on: day, now: utcInstant(of: day, bogotaHour: 20)) == true)
    }

    @Test func flexibleSelectionIsPastOnlyOnceTheCityDayHasEnded() {
        let day = tripDay(offsetFromBogotaToday: 2)
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour(slots: slots(on: day, [nil])),
                                                      planData: planData(day: day))
        viewModel.currentDate = { fixedNow }
        #expect(viewModel.isSelectionInPast(on: day, now: utcInstant(of: day, bogotaHour: 22)) == false)
        let nextBogotaDay = utcInstant(of: day, bogotaHour: 23, 59).addingTimeInterval(120)
        #expect(viewModel.isSelectionInPast(on: day, now: nextBogotaDay) == true)
    }

    @Test func timeReferenceCityPrefersSegmentCityWithTimezoneThenPlanCity() {
        let day = tripDay(offsetFromBogotaToday: 1)
        let repository = StubTourRepository()
        let viewModel = editViewModel(day: day, savedTime: "09:00", scheduleTimes: ["09:00"], repository: repository)
        #expect(viewModel.timeReferenceCity()?.timezone == "America/Bogota")
    }

    @Test func createOnAPastCityDaySendsStartInPastToTheDelegate() {
        let past = tripDay(offsetFromBogotaToday: -1)
        let future = tripDay(offsetFromBogotaToday: 2)
        let repository = StubTourRepository()
        let viewModel = AddPlanTimeSelectionViewModel(
            tour: tour(slots: slots(on: past, [nil]) + slots(on: future, ["10:00"])),
            planData: planData(day: past, days: [past, future]),
            tourRepository: repository)
        viewModel.currentDate = { fixedNow }
        let delegate = RecordingDelegate()
        viewModel.delegate = delegate

        viewModel.createReservedActivitySegment()

        #expect(delegate.errors.count == 1)
        #expect(delegate.errors.first is AddPlanStartInPastError)
        #expect(repository.scheduleRequests == 0)
    }

    @Test func allDaysUnavailableWhenEveryTripDayIsPastOnTheCityClock() {
        let past = tripDay(offsetFromBogotaToday: -2)
        let alsoPast = tripDay(offsetFromBogotaToday: -1)
        let viewModel = AddPlanTimeSelectionViewModel(
            tour: tour(slots: slots(on: past, ["10:00"]) + slots(on: alsoPast, ["10:00"])),
            planData: planData(day: past, days: [past, alsoPast]))
        viewModel.currentDate = { fixedNow }
        #expect(viewModel.allDaysUnavailable() == true)
    }

    @Test func allDaysAvailableWhenTheCityTodayStillHasSlots() {
        let today = tripDay(offsetFromBogotaToday: 0)
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour(slots: slots(on: today, ["23:59"])),
                                                      planData: planData(day: today))
        viewModel.currentDate = { fixedNow }
        #expect(viewModel.allDaysUnavailable() == false)
    }

    private func editViewModel(savedDay: Date, selectedDay: Date, days: [Date], savedTime: String,
                               scheduleDays: [Date], scheduleTimes: [String]) -> AddPlanTimeSelectionViewModel {
        let segment = TRPTimelineSegment()
        segment.segmentType = .reservedActivity
        segment.startDate = "\(CityDayClock.dayKey(savedDay)) \(savedTime)"
        segment.additionalData = TRPSegmentActivityItem(activityId: "p1", bookingId: nil, title: "Tour", imageUrl: nil,
                                                        description: nil, startDatetime: nil, endDatetime: nil,
                                                        coordinate: TRPLocation(lat: 4.7, lon: -74.1), cancellation: nil,
                                                        adultCount: 1, childCount: 0)
        let repository = StubTourRepository()
        repository.scheduleDays = scheduleDays.map { CityDayClock.dayKey($0) }
        repository.scheduleTimes = scheduleTimes
        let viewModel = AddPlanTimeSelectionViewModel(segment: segment, planData: planData(day: selectedDay, days: days),
                                                      tourRepository: repository)
        viewModel.currentDate = { fixedNow }
        return viewModel
    }

    @Test func editModeOpensOnTheSavedDayWhenItIsInTheTrip() {
        let saved = tripDay(offsetFromBogotaToday: 5)
        let other = tripDay(offsetFromBogotaToday: 6)
        let viewModel = editViewModel(savedDay: saved, selectedDay: other, days: [saved, other], savedTime: "05:30",
                                      scheduleDays: [saved, other], scheduleTimes: ["09:00"])
        #expect(viewModel.getSelectedDate() == saved)
    }

    @Test func editModePlaceholderShowsOnlyOnTheSavedDay() async {
        let saved = tripDay(offsetFromBogotaToday: 5)
        let other = tripDay(offsetFromBogotaToday: 6)
        let viewModel = editViewModel(savedDay: saved, selectedDay: other, days: [saved, other], savedTime: "05:30",
                                      scheduleDays: [saved, other], scheduleTimes: ["09:00", "10:00"])
        await loadSlots(viewModel)
        #expect(viewModel.shouldShowSoldOutWarning == true)
        #expect(viewModel.getDisplayedTimeSlots().contains { $0.time == "05:30" && $0.isDisabled })

        viewModel.selectDay(at: 1)

        #expect(viewModel.shouldShowSoldOutWarning == false)
        #expect(viewModel.getDisplayedTimeSlots().contains { $0.time == "05:30" } == false)
    }

    @Test func editModeFallsBackToThePlanDayAndShowsNoPlaceholderWhenTheSavedDayIsOutsideTheTrip() async {
        let outside = tripDay(offsetFromBogotaToday: 20)
        let inTrip = tripDay(offsetFromBogotaToday: 5)
        let viewModel = editViewModel(savedDay: outside, selectedDay: inTrip, days: [inTrip], savedTime: "05:30",
                                      scheduleDays: [inTrip], scheduleTimes: ["09:00"])
        await loadSlots(viewModel)
        #expect(viewModel.getSelectedDate() == inTrip)
        #expect(viewModel.shouldShowSoldOutWarning == false)
        #expect(viewModel.getDisplayedTimeSlots().contains { $0.time == "05:30" } == false)
    }

    @Test func slotsTurnPastAtTheCityMidnightRollover() {
        let day = tripDay(offsetFromBogotaToday: 0)
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour(slots: slots(on: day, ["23:59"])),
                                                      planData: planData(day: day))
        viewModel.currentDate = { utcInstant(of: day, bogotaHour: 23, 58) }
        #expect(viewModel.getDisplayedTimeSlots().map(\.isDisabled) == [false])
        viewModel.currentDate = { utcInstant(of: day, bogotaHour: 23, 59).addingTimeInterval(60) }
        #expect(viewModel.getDisplayedTimeSlots().map(\.isDisabled) == [true])
    }
}
