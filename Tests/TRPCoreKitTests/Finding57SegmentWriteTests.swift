import XCTest
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

/// I2: what the client sends when a manual activity is added: one new segment, no index, the planned ids to exclude.
final class Finding57SegmentWriteTests: XCTestCase {

    private func createProfile(activityIds: [String]?, start: String, end: String) -> TRPCreateEditTimelineSegmentProfile {
        let profile = TRPCreateEditTimelineSegmentProfile(tripHash: F57.tripHash)
        profile.segmentType = .reservedActivity
        profile.available = false
        profile.distinctPlan = true
        profile.city = F57.city()
        profile.startDate = start
        profile.endDate = end
        profile.excludedActivityIds = activityIds
        return profile
    }

    private func settings(_ profile: TRPCreateEditTimelineSegmentProfile) -> TRPTimelineSegmentSettings? {
        TimelineProfileMapper().makeTimelineSegmentSettings(editTimelineProfile: profile, tripHash: F57.tripHash)
    }

    func testCreateBodyForASecondActivityCarriesTheFirstAsExcluded() {
        let body = settings(createProfile(activityIds: ["A"], start: "2026-07-02 13:00", end: "2026-07-02 15:00"))

        XCTAssertEqual(body?.excludedActivityIds, ["A"])
    }

    func testCreateBodyForAThirdActivityCarriesBothEarlierOnesAsExcluded() {
        let body = settings(createProfile(activityIds: ["A", "B"], start: "2026-07-02 16:00", end: "2026-07-02 18:00"))

        XCTAssertEqual(body?.excludedActivityIds, ["A", "B"])
    }

    func testCreateBodyHasNoSegmentIndexAndDoesNotAskForRegeneration() {
        let profile = createProfile(activityIds: ["A"], start: "2026-07-02 13:00", end: "2026-07-02 15:00")
        let body = settings(profile)

        XCTAssertNil(profile.segmentIndex)
        XCTAssertNil(body?.segmentIndex)
        XCTAssertEqual(body?.doNotGenerate, 0)
    }

    func testCreateBodyKeepsTheNewSegmentDatesCityAndTripHash() {
        let body = settings(createProfile(activityIds: nil, start: "2026-07-02 13:00", end: "2026-07-02 15:00"))

        XCTAssertEqual(body?.startDate, "2026-07-02 13:00")
        XCTAssertEqual(body?.endDate, "2026-07-02 15:00")
        XCTAssertEqual(body?.cityId, 1)
        XCTAssertEqual(body?.hash, F57.tripHash)
        XCTAssertEqual(body?.available, false)
        XCTAssertEqual(body?.distinctPlan, true)
    }

    func testEditBodyOfAReservedActivityCarriesItsIndex() {
        let profile = createProfile(activityIds: nil, start: "2026-07-02 13:00", end: "2026-07-02 15:00")
        profile.segmentIndex = 3

        XCTAssertEqual(settings(profile)?.segmentIndex, 3)
    }

    func testCalculatedTimesForTheSecondDayKeepTheSelectedDateAndSlot() throws {
        var city = TRPCity(id: 1, name: "City1", coordinate: TRPLocation(lat: 21.1, lon: -86.8))
        city.timezone = "America/Cancun"
        var data = AddPlanData()
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let day = utc.date(from: DateComponents(year: 2026, month: 7, day: 2))!
        data.selectedDay = day
        data.selectedCity = city
        data.availableDays = [day]
        data.tripHash = F57.tripHash
        let tour = TRPTourProduct(id: "p1", productId: "p1", cityId: 1, name: "Tour", image: nil, gallery: nil,
                                  duration: 120, price: nil, rating: nil, ratingCount: nil, description: nil,
                                  webUrl: nil, phone: nil, hours: nil, address: nil, icon: "",
                                  coordinate: TRPLocation(lat: 21.1, lon: -86.8), categories: [], tags: [],
                                  distance: nil, status: true, offers: [], additionalData: nil,
                                  slots: [TRPTourSlot(date: "2026-07-02", time: "10:00", price: nil)])
        let viewModel = AddPlanTimeSelectionViewModel(tour: tour, planData: data)
        viewModel.currentDate = { Date(timeIntervalSince1970: 1_782_000_000) }

        let result = try XCTUnwrap(viewModel.calculateSegmentTimes(selectedDate: day, selectedTimeSlot: TimeSlot(time: "10:00", price: nil)))

        XCTAssertEqual(result.startDateString, "2026-07-02 10:00")
        XCTAssertEqual(result.endDateString, "2026-07-02 12:00")
    }
}
