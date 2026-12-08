import Foundation
import Testing
@testable import TRPCoreKit

/// The inline notice above Confirm shows one message by priority and blocks Confirm for everything except the schedule warning.
@Suite("Time Range Inline Notice Tests")
struct TRPTimeRangeInlineNoticeTests {

    private func resolve(planned: Bool = false, past: Bool = false, outside: Bool = false, schedule: String? = nil) -> TRPTimeRangeInlineNotice? {
        TRPTimeRangeInlineNotice.resolve(isAlreadyPlanned: planned, isStartInPast: past, isOutsideOpeningHours: outside, scheduleWarning: schedule)
    }

    @Test func nothingFlaggedResolvesToNoNotice() {
        #expect(resolve() == nil)
    }

    @Test func duplicateBeatsEverythingElse() {
        #expect(resolve(planned: true, past: true, outside: true, schedule: "s") == .alreadyPlanned)
    }

    @Test func pastStartBeatsOutsideHoursAndSchedule() {
        #expect(resolve(past: true, outside: true, schedule: "s") == .pastStart)
    }

    @Test func outsideHoursBeatsSchedule() {
        #expect(resolve(outside: true, schedule: "s") == .outsideOpeningHours)
    }

    @Test func scheduleWarningShowsWhenNothingElseIsFlagged() {
        #expect(resolve(schedule: "overlap") == .schedule("overlap"))
    }

    @Test func onlyTheScheduleNoticeLeavesConfirmEnabled() {
        #expect(TRPTimeRangeInlineNotice.alreadyPlanned.blocksConfirm)
        #expect(TRPTimeRangeInlineNotice.pastStart.blocksConfirm)
        #expect(TRPTimeRangeInlineNotice.outsideOpeningHours.blocksConfirm)
        #expect(!TRPTimeRangeInlineNotice.schedule("s").blocksConfirm)
    }

    @Test func cardTextMatchesEachNotice() {
        #expect(TRPTimeRangeInlineNotice.alreadyPlanned.cardText == AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.placeAlreadyAddedDay))
        #expect(TRPTimeRangeInlineNotice.pastStart.cardText == AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.pastTimesUnavailable))
        #expect(TRPTimeRangeInlineNotice.outsideOpeningHours.cardText == nil)
        #expect(TRPTimeRangeInlineNotice.schedule("overlap").cardText == "overlap")
    }
}
