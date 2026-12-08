import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

/// An item with a start but an unknown duration is sent with its end equal to its start; no default duration is assumed.
@MainActor
@Suite("Unknown Duration No End Tests")
struct UnknownDurationNoEndTests {

    private let fixedNow = Date(timeIntervalSince1970: 1_773_162_000)

    private func futureDay() -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let day = utc.date(byAdding: .day, value: 5, to: fixedNow)!
        let parts = utc.dateComponents([.year, .month, .day], from: day)
        return utc.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day))!
    }

    private func makeViewModel(duration: Int?, day: Date) -> AddPlanTimeSelectionViewModel {
        var city = TRPCity(id: 0, name: "Bogota", coordinate: TRPLocation(lat: 4.7, lon: -74.1))
        city.timezone = "America/Bogota"
        var data = AddPlanData()
        data.selectedDay = day
        data.selectedCity = city
        data.availableDays = [day]
        data.tripHash = "hash"
        let key = CityDayClock.dayKey(day)
        let tour = TRPTourProduct(id: "p1", productId: "p1", cityId: 1, name: "Tour", image: nil, gallery: nil,
                                  duration: duration, price: nil, rating: nil, ratingCount: nil, description: nil,
                                  webUrl: nil, phone: nil, hours: nil, address: nil, icon: "",
                                  coordinate: TRPLocation(lat: 4.7, lon: -74.1), categories: [], tags: [],
                                  distance: nil, status: true, offers: [], additionalData: nil,
                                  slots: [TRPTourSlot(date: key, time: "09:00", price: nil)])
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour, planData: data)
        viewModel.currentDate = { fixedNow }
        return viewModel
    }

    private func slot(_ time: String) -> TimeSlot { TimeSlot(time: time, price: nil) }

    @Test func nilDurationSendsTheEndEqualToTheStart() throws {
        let day = futureDay()
        let times = try #require(makeViewModel(duration: nil, day: day).calculateSegmentTimes(selectedDate: day, selectedTimeSlot: slot("09:00")))
        #expect(times.endDateString == times.startDateString)
        #expect(times.endDatetimeString == times.startDatetimeString)
        #expect(times.startDateString.hasSuffix("09:00"))
        #expect(times.startDatetimeString.hasSuffix("09:00:00"))
    }

    @Test func zeroDurationSendsTheEndEqualToTheStart() throws {
        let day = futureDay()
        let times = try #require(makeViewModel(duration: 0, day: day).calculateSegmentTimes(selectedDate: day, selectedTimeSlot: slot("09:00")))
        #expect(times.endDateString == times.startDateString)
        #expect(times.endDatetimeString == times.startDatetimeString)
    }

    @Test func negativeDurationSendsTheEndEqualToTheStart() throws {
        let day = futureDay()
        let times = try #require(makeViewModel(duration: -1, day: day).calculateSegmentTimes(selectedDate: day, selectedTimeSlot: slot("09:00")))
        #expect(times.endDatetimeString == times.startDatetimeString)
    }

    @Test func knownDurationAddsItToTheStart() throws {
        let day = futureDay()
        let times = try #require(makeViewModel(duration: 90, day: day).calculateSegmentTimes(selectedDate: day, selectedTimeSlot: slot("09:00")))
        #expect(times.endDateString.hasSuffix("10:30"))
        #expect(times.endDatetimeString.hasSuffix("10:30:00"))
    }

    @Test func stepEndTimeIsLeftToTheStepWithoutADuration() {
        let day = futureDay()
        #expect(makeViewModel(duration: nil, day: day).stepEndTime(forStart: "09:00") == nil)
        #expect(makeViewModel(duration: 0, day: day).stepEndTime(forStart: "09:00") == nil)
    }

    @Test func stepEndTimeAddsAKnownDuration() {
        let day = futureDay()
        #expect(makeViewModel(duration: 90, day: day).stepEndTime(forStart: "09:00") == "10:30")
    }

    @Test func scheduledSlotIsAPointWhenDurationIsUnknown() throws {
        let day = futureDay()
        let viewModel = makeViewModel(duration: nil, day: day)
        viewModel.selectTimeSlot(DisplayTimeSlot(time: "09:00", price: nil, isDisabled: false))
        let scheduled = try #require(viewModel.scheduledTimeSlot())
        #expect(scheduled.end == scheduled.start)
    }

    @Test func scheduledSlotUsesAKnownDuration() throws {
        let day = futureDay()
        let viewModel = makeViewModel(duration: 90, day: day)
        viewModel.selectTimeSlot(DisplayTimeSlot(time: "09:00", price: nil, isDisabled: false))
        let scheduled = try #require(viewModel.scheduledTimeSlot())
        #expect(scheduled.end.timeIntervalSince(scheduled.start) == 5400)
    }

    @Test func analyticsTimeTextWithEnd() {
        #expect(TRPTimelineItineraryViewModel.analyticsTimeText(startTime: "09:00", endTime: "10:00") == "09:00-10:00")
    }

    @Test func analyticsTimeTextWithoutEndIsTheStartAlone() {
        #expect(TRPTimelineItineraryViewModel.analyticsTimeText(startTime: "09:00", endTime: nil) == "09:00")
    }

    @Test func freshTimeRangeSelectionIsNotConfirmable() {
        #expect(TRPTimeRangeSelectionViewController().isSelectionConfirmable == false)
    }

    @Test func startOnlyTimeRangeSelectionIsConfirmable() {
        let controller = TRPTimeRangeSelectionViewController()
        controller.setInitialStartOnly(from: Date(timeIntervalSince1970: 1_773_162_000))
        #expect(controller.isSelectionConfirmable == true)
    }

    @Test func endNotAfterStartIsNotConfirmable() {
        let controller = TRPTimeRangeSelectionViewController()
        let start = Date(timeIntervalSince1970: 1_773_162_000)
        controller.setInitialTimes(from: start, to: start)
        #expect(controller.isSelectionConfirmable == false)
        controller.setInitialTimes(from: start, to: start.addingTimeInterval(-1800))
        #expect(controller.isSelectionConfirmable == false)
    }

    @Test func endAfterStartIsConfirmable() {
        let controller = TRPTimeRangeSelectionViewController()
        let start = Date(timeIntervalSince1970: 1_773_162_000)
        controller.setInitialTimes(from: start, to: start.addingTimeInterval(3600))
        #expect(controller.isSelectionConfirmable == true)
    }
}
