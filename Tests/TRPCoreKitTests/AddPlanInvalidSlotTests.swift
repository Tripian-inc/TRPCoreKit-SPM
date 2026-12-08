import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private let fixedNow = Date(timeIntervalSince1970: 1_773_162_000)

private final class SlotDelegate: AddPlanTimeSelectionViewModelDelegate {
    var errors: [NSError] = []
    var loadersShown = 0
    var slotsLoaded: (() -> Void)?
    func timeSlotsDidLoad() { slotsLoaded?() }
    func segmentCreationDidSucceed() {}
    func segmentUpdateDidSucceed() {}
    func stepUpdateDidSucceed() {}
    func viewModel(error: Error) { errors.append(error as NSError) }
    func viewModel(showLottie presentation: LottieLoaderPresentation, textMode: LottieLoadingTextMode, completion: (() -> Void)?) {
        loadersShown += 1
    }
}

private final class FlexibleScheduleRepository: TourRepository {
    var tours: [TRPTourProduct] = []
    var toursWithParameters: [TourParameters: [TRPTourProduct]] = [:]
    var scheduleDays: [String] = []

    func fetchTours(cityId: Int, parameters: TourParameters, completion: @escaping (TourResultsValue) -> Void) {}
    func fetchTours(coordinate: TRPLocation, parameters: TourParameters, completion: @escaping (TourResultsValue) -> Void) {}
    func addTours(contentsOf: [TRPTourProduct]) {}
    func getTourSchedule(productId: String, date: String, to: String?, currency: String, lang: String,
                         completion: @escaping (Result<TRPTourSchedule, Error>) -> Void) {
        let days = scheduleDays.map { TRPTourScheduleDay(date: $0, slots: [TRPTourScheduleSlot(time: nil, price: nil)]) }
        completion(.success(TRPTourSchedule(title: "t", dates: days)))
    }
    func lookupTourProduct(providerId: Int, productId: String, completion: @escaping (TourResultValue) -> Void) {}
    func getTourScheduleAvailability(items: [String], date: String, currency: String?, lang: String?,
                                     completion: @escaping (Result<[TRPTourScheduleAvailability], Error>) -> Void) {}
}

/// An unreadable slot time is reported as an invalid time format and never defaulted; flexible days are built from text.
@MainActor
@Suite("Add Plan Invalid Slot Tests")
struct AddPlanInvalidSlotTests {

    private func utcMidnight(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return utc.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func city() -> TRPCity {
        var city = TRPCity(id: 0, name: "Bogota", coordinate: TRPLocation(lat: 4.7, lon: -74.1))
        city.timezone = "America/Bogota"
        return city
    }

    private func planData(day: Date) -> AddPlanData {
        var data = AddPlanData()
        data.selectedDay = day
        data.selectedCity = city()
        data.availableDays = [day]
        data.tripHash = "hash"
        return data
    }

    private func tour(slots: [TRPTourSlot]?, day: Date) -> TRPTourProduct {
        TRPTourProduct(id: "p1", productId: "p1", cityId: 1, name: "Tour", image: nil, gallery: nil,
                       duration: 90, price: nil, rating: nil, ratingCount: nil, description: nil,
                       webUrl: nil, phone: nil, hours: nil, address: nil, icon: "",
                       coordinate: TRPLocation(lat: 4.7, lon: -74.1), categories: [], tags: [],
                       distance: nil, status: true, offers: [], additionalData: nil, slots: slots)
    }

    private func timedViewModel(day: Date) -> (AddPlanTimeSelectionViewModel, SlotDelegate) {
        let key = CityDayClock.dayKey(day)
        let slots = [TRPTourSlot(date: key, time: "09:00", price: nil)]
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour(slots: slots, day: day), planData: planData(day: day))
        viewModel.currentDate = { fixedNow }
        let delegate = SlotDelegate()
        viewModel.delegate = delegate
        return (viewModel, delegate)
    }

    private func pick(_ time: String, on viewModel: AddPlanTimeSelectionViewModel) {
        viewModel.selectTimeSlot(DisplayTimeSlot(time: time, price: nil, isDisabled: false))
    }

    private var expectedMessage: String {
        AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.errorInvalidTimeFormat)
    }

    private func flexibleViewModel(day: Date) async -> AddPlanTimeSelectionViewModel {
        let repository = FlexibleScheduleRepository()
        repository.scheduleDays = [CityDayClock.dayKey(day)]
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour(slots: nil, day: day), planData: planData(day: day),
                                                      tourRepository: repository)
        viewModel.currentDate = { fixedNow }
        let delegate = SlotDelegate()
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
        return viewModel
    }

    @Test(arguments: ["25:00", "abc"])
    func creatingWithAnUnreadableSlotReportsTheInvalidTimeFormatError(time: String) {
        let (viewModel, delegate) = timedViewModel(day: utcMidnight(2026, 3, 20))
        pick(time, on: viewModel)

        viewModel.createReservedActivitySegment()

        #expect(delegate.errors.count == 1)
        #expect(delegate.errors.first?.code == -3)
        #expect(delegate.errors.first?.localizedDescription == expectedMessage)
        #expect(delegate.loadersShown == 0)
    }

    @Test func scheduledTimeSlotIsNilForAnUnreadableSlot() {
        let (viewModel, _) = timedViewModel(day: utcMidnight(2026, 3, 20))
        pick("25:00", on: viewModel)
        #expect(viewModel.scheduledTimeSlot() == nil)
    }

    @Test func updatingAStepWithAnUnreadableSlotReportsTheInvalidTimeFormatError() throws {
        let step = try #require(TRPTimelineMockData.getMockTimeline().plans!.flatMap { $0.steps }.first { $0.poi != nil })
        let day = utcMidnight(2026, 3, 20)
        let viewModel = AddPlanTimeSelectionViewModel(step: step, planData: planData(day: day))
        viewModel.currentDate = { fixedNow }
        let delegate = SlotDelegate()
        viewModel.delegate = delegate
        pick("25:00", on: viewModel)

        viewModel.updateActivityStep()

        #expect(delegate.errors.count == 1)
        #expect(delegate.errors.first?.code == -3)
        #expect(delegate.errors.first?.localizedDescription == expectedMessage)
        #expect(delegate.loadersShown == 0)
    }

    @Test func aFlexibleFutureDayPinsStartAndEndToMidnightText() async throws {
        let day = utcMidnight(2026, 3, 20)
        let viewModel = await flexibleViewModel(day: day)
        #expect(viewModel.isSelectedDayFlexible())

        let times = try #require(viewModel.calculateSegmentTimes(selectedDate: day, selectedTimeSlot: nil))

        #expect(times.startDateString == "2026-03-20 00:00")
        #expect(times.endDateString == "2026-03-20 00:00")
        #expect(times.startDatetimeString == "2026-03-20 00:00:00")
        #expect(times.endDatetimeString == "2026-03-20 00:00:00")
    }

    @Test func aFlexibleDayThatIsTheCitysTodayPinsStartAndEndToTheLastMinuteText() async throws {
        let today = utcMidnight(2026, 3, 10)
        let viewModel = await flexibleViewModel(day: today)
        #expect(viewModel.isSelectedDayFlexible())

        let times = try #require(viewModel.calculateSegmentTimes(selectedDate: today, selectedTimeSlot: nil))

        #expect(times.startDateString == "2026-03-10 23:59")
        #expect(times.endDateString == "2026-03-10 23:59")
        #expect(times.startDatetimeString == "2026-03-10 23:59:00")
        #expect(times.endDatetimeString == "2026-03-10 23:59:00")
    }
}
