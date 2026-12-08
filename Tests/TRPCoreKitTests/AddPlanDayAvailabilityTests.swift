import Foundation
import Testing
@testable import TRPCoreKit

@Suite("Add Plan Day Availability Tests")
struct AddPlanDayAvailabilityTests {

    @Test func timedSlotMakesDayAvailable() {
        #expect(AddPlanDayAvailability.classify(isAlreadyPlanned: false, hasTimedSlot: true, isFlexible: false) == .available)
    }

    @Test func flexibleMakesDayAvailable() {
        #expect(AddPlanDayAvailability.classify(isAlreadyPlanned: false, hasTimedSlot: false, isFlexible: true) == .available)
    }

    @Test func neitherTimedNorFlexibleIsNoAvailability() {
        #expect(AddPlanDayAvailability.classify(isAlreadyPlanned: false, hasTimedSlot: false, isFlexible: false) == .noAvailability)
    }

    @Test func alreadyPlannedWinsOverTimedAndFlexible() {
        #expect(AddPlanDayAvailability.classify(isAlreadyPlanned: true, hasTimedSlot: true, isFlexible: true) == .alreadyPlanned)
        #expect(AddPlanDayAvailability.classify(isAlreadyPlanned: true, hasTimedSlot: false, isFlexible: false) == .alreadyPlanned)
    }

    @Test func onlyAvailableIsSelectable() {
        #expect(AddPlanDayAvailability.available.isSelectable)
        #expect(!AddPlanDayAvailability.alreadyPlanned.isSelectable)
        #expect(!AddPlanDayAvailability.noAvailability.isSelectable)
    }

    @Test func autoShiftNoticeOnlyWhenMovedAwayFromAlreadyPlannedDay() {
        #expect(AddPlanDayNotice.afterAutoShift(viewedDay: .alreadyPlanned, moved: true) == .alreadyAddedDayMoved)
        #expect(AddPlanDayNotice.afterAutoShift(viewedDay: .alreadyPlanned, moved: false) == nil)
        #expect(AddPlanDayNotice.afterAutoShift(viewedDay: .noAvailability, moved: true) == nil)
        #expect(AddPlanDayNotice.afterAutoShift(viewedDay: .available, moved: true) == nil)
    }

    @Test func tapNoticeOnlyForAlreadyPlannedDay() {
        #expect(AddPlanDayNotice.afterTap(on: .alreadyPlanned) == .alreadyAddedDay)
        #expect(AddPlanDayNotice.afterTap(on: .noAvailability) == nil)
        #expect(AddPlanDayNotice.afterTap(on: .available) == nil)
    }

    @Test func noticesMapToLocalizationKeys() {
        #expect(AddPlanDayNotice.alreadyAddedDay.localizationKey == "addPlan.activity.alreadyAddedDay")
        #expect(AddPlanDayNotice.alreadyAddedDayMoved.localizationKey == "addPlan.activity.alreadyAddedDayMoved")
    }
}
