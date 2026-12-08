import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

/// A new timed segment ends on the trip day at start + duration, capped at 23:59, whatever the device time zone or DST.
@MainActor
@Suite("Segment Creation Midnight Tests", .serialized)
struct SegmentCreationMidnightTests {

    private let fixedNow = Date(timeIntervalSince1970: 1_767_225_600)

    private func utcMidnight(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return utc.date(from: DateComponents(year: year, month: month, day: day))!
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

    private func times(duration: Int?, day: Date, slotTime: String?) throws -> (start: String, end: String, startFull: String, endFull: String) {
        let viewModel = makeViewModel(duration: duration, day: day)
        #expect(viewModel.isSelectedDayFlexible() == false)
        let result = try #require(viewModel.calculateSegmentTimes(selectedDate: day, selectedTimeSlot: slotTime.map(slot)))
        return (result.startDateString, result.endDateString, result.startDatetimeString, result.endDatetimeString)
    }

    @Test func lateStartIsCappedAtTheEndOfTheSameDay() throws {
        let day = utcMidnight(2026, 6, 15)
        let result = try times(duration: 120, day: day, slotTime: "22:30")
        #expect(result.start == "2026-06-15 22:30")
        #expect(result.end == "2026-06-15 23:59")
        #expect(result.startFull == "2026-06-15 22:30:00")
        #expect(result.endFull == "2026-06-15 23:59:00")
    }

    @Test(arguments: [1440, 1500, 100_000])
    func fullDayOrLongerDurationEndsAt2359(duration: Int) throws {
        let day = utcMidnight(2026, 6, 15)
        let result = try times(duration: duration, day: day, slotTime: "10:00")
        #expect(result.end == "2026-06-15 23:59")
        #expect(result.endFull == "2026-06-15 23:59:00")
    }

    @Test func startAtTheLastMinuteWithADurationIsAPoint() throws {
        let day = utcMidnight(2026, 6, 15)
        let result = try times(duration: 60, day: day, slotTime: "23:59")
        #expect(result.start == "2026-06-15 23:59")
        #expect(result.end == result.start)
        #expect(result.endFull == result.startFull)
    }

    @Test func unknownDurationEndsAtTheStart() throws {
        let day = utcMidnight(2026, 6, 15)
        for duration in [nil, 0, -30] as [Int?] {
            let result = try times(duration: duration, day: day, slotTime: "22:30")
            #expect(result.end == result.start)
            #expect(result.endFull == result.startFull)
        }
    }

    @Test func exactStringsForAKnownDuration() throws {
        let day = utcMidnight(2026, 6, 15)
        let result = try times(duration: 90, day: day, slotTime: "09:00")
        #expect(result.start == "2026-06-15 09:00")
        #expect(result.end == "2026-06-15 10:30")
        #expect(result.startFull == "2026-06-15 09:00:00")
        #expect(result.endFull == "2026-06-15 10:30:00")
    }

    @Test(arguments: [(2026, 3, 29), (2026, 3, 8), (2026, 10, 25)])
    func stringsAreBuiltFromTextOnDstDays(year: Int, month: Int, dayOfMonth: Int) throws {
        let day = utcMidnight(year, month, dayOfMonth)
        let ymd = String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
        let early = try #require(makeViewModel(duration: 90, day: day).calculateSegmentTimes(selectedDate: day, selectedTimeSlot: slot("01:30")))
        #expect(early.startDateString == "\(ymd) 01:30")
        #expect(early.endDateString == "\(ymd) 03:00")
        #expect(early.startDatetimeString == "\(ymd) 01:30:00")
        #expect(early.endDatetimeString == "\(ymd) 03:00:00")

        let late = try #require(makeViewModel(duration: 120, day: day).calculateSegmentTimes(selectedDate: day, selectedTimeSlot: slot("22:30")))
        #expect(late.startDateString == "\(ymd) 22:30")
        #expect(late.endDateString == "\(ymd) 23:59")
        #expect(late.endDatetimeString == "\(ymd) 23:59:00")
    }

    @Test(arguments: ["25:00", "abc", "", "12"])
    func anUnreadableSlotOnATimedDayYieldsNoTimes(time: String) {
        let day = utcMidnight(2026, 6, 15)
        let viewModel = makeViewModel(duration: 90, day: day)
        #expect(viewModel.calculateSegmentTimes(selectedDate: day, selectedTimeSlot: slot(time)) == nil)
    }

    @Test func aMissingSlotOnATimedDayYieldsNoTimes() {
        let day = utcMidnight(2026, 6, 15)
        let viewModel = makeViewModel(duration: nil, day: day)
        #expect(viewModel.calculateSegmentTimes(selectedDate: day, selectedTimeSlot: nil) == nil)
    }

    @Test func aSlotWithSpacesAroundTheClockIsStillRead() throws {
        let day = utcMidnight(2026, 6, 15)
        let result = try times(duration: 30, day: day, slotTime: " 09 : 05")
        #expect(result.start == "2026-06-15 09:05")
        #expect(result.end == "2026-06-15 09:35")
    }
}
