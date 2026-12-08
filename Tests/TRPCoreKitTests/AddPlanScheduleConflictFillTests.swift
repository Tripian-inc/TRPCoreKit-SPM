import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private let fillBase = Date(timeIntervalSince1970: 1_800_000_000)

private func fillSlot(_ title: String) -> PlannedTimeSlot {
    PlannedTimeSlot(id: title, title: title, start: fillBase, end: fillBase.addingTimeInterval(3600), coordinate: nil)
}

private func enText(_ key: String) -> String { AddPlanLocalizationKeys.defaultValues[key] ?? key }

private func templates(_ map: [String: String]) -> (String) -> String {
    { map[$0] ?? $0 }
}

@Suite("Add Plan Schedule Conflict Fill Tests")
struct AddPlanScheduleConflictFillTests {

    @Test func singleOverlapMessageIsOneSentence() {
        let message = AddPlanScheduleConflict(overlaps: [fillSlot("Museum")]).message(localize: enText)
        #expect(message == "This time overlaps with Museum.")
    }

    @Test func multipleOverlapMessageUsesTheCount() {
        let message = AddPlanScheduleConflict(overlaps: [fillSlot("a"), fillSlot("b"), fillSlot("c")]).message(localize: enText)
        #expect(message == "This time overlaps with 3 plans on this day.")
    }

    @Test func previousOnlyMessageHasNoQuestion() {
        let shortfall = AddPlanScheduleConflict.TravelShortfall(slot: fillSlot("Cafe"), travelMinutes: 20, gapMinutes: 5)
        let message = AddPlanScheduleConflict(travelFromPrevious: shortfall).message(localize: enText)
        #expect(message == "It takes about 20 min to get here from Cafe, but there are only 5 min between them.")
    }

    @Test func nextOnlyMessageHasNoQuestion() {
        let shortfall = AddPlanScheduleConflict.TravelShortfall(slot: fillSlot("Park"), travelMinutes: 30, gapMinutes: 10)
        let message = AddPlanScheduleConflict(travelToNext: shortfall).message(localize: enText)
        #expect(message == "It takes about 30 min to get to Park from here, but there are only 10 min between them.")
    }

    @Test func previousAndNextAreJoinedByExactlyOneSpace() {
        let previous = AddPlanScheduleConflict.TravelShortfall(slot: fillSlot("A"), travelMinutes: 20, gapMinutes: 5)
        let next = AddPlanScheduleConflict.TravelShortfall(slot: fillSlot("B"), travelMinutes: 30, gapMinutes: 10)
        let message = AddPlanScheduleConflict(travelFromPrevious: previous, travelToNext: next).message(localize: enText)
        #expect(message == "It takes about 20 min to get here from A, but there are only 5 min between them. It takes about 30 min to get to B from here, but there are only 10 min between them.")
        #expect(!message.contains("  "))
        #expect(!message.hasSuffix(" "))
    }

    @Test func emptyConflictHasEmptyMessage() {
        #expect(AddPlanScheduleConflict().message(localize: enText).isEmpty)
    }

    @Test func fillReplacesNumbersThenName() {
        let result = AddPlanScheduleConflict.fill("%1$@ / %2$@ / %3$@", numbers: [1: 7, 3: 9], name: (2, "Zoo"))
        #expect(result == "7 / Zoo / 9")
    }

    @Test func fillLeavesCStyleMarkersAlone() {
        let result = AddPlanScheduleConflict.fill("%s %1$s %d", numbers: [1: 7], name: (2, "Zoo"))
        #expect(result == "%s %1$s %d")
    }

    @Test func fillWithoutMarkersReturnsTemplateUnchanged() {
        #expect(AddPlanScheduleConflict.fill("plain text", numbers: [1: 7], name: (2, "Zoo")) == "plain text")
    }

    @Test func fillKeepsUnknownMarkers() {
        let result = AddPlanScheduleConflict.fill("%1$@ %4$@", numbers: [1: 7], name: (2, "Zoo"))
        #expect(result == "7 %4$@")
    }

    @Test func fillInsertsNameContainingPercentLiterally() {
        let result = AddPlanScheduleConflict.fill("at %2$@ now", numbers: [1: 7], name: (2, "100% Fun"))
        #expect(result == "at 100% Fun now")
    }

    @Test func fillDoesNotReSubstituteMarkersInsideTheName() {
        let result = AddPlanScheduleConflict.fill("%1$@ min to %2$@ gap %3$@", numbers: [1: 7, 3: 9], name: (2, "%1$@ %3$@"))
        #expect(result == "7 min to %1$@ %3$@ gap 9")
    }

    @Test func fillInsertsNameContainingDollarLiterally() {
        let result = AddPlanScheduleConflict.fill("%2$@", numbers: [:], name: (2, "$1 Bar $"))
        #expect(result == "$1 Bar $")
    }

    @Test func messageWithCustomTemplateInsertsNameWithMarkerLiterally() {
        let map = [AddPlanLocalizationKeys.conflictOverlapSingle: "Overlap: %1$@!"]
        let message = AddPlanScheduleConflict(overlaps: [fillSlot("%1$@")]).message(localize: templates(map))
        #expect(message == "Overlap: %1$@!")
    }

    @Test func messageWithPrintfStyleTemplatesDoesNotCrash() {
        let map = [
            AddPlanLocalizationKeys.conflictOverlapSingle: "Overlap %s and %1$s",
            AddPlanLocalizationKeys.conflictTravelFromPrevious: "from %s %1$s %4$@",
            AddPlanLocalizationKeys.conflictTravelToNext: "no markers"
        ]
        let previous = AddPlanScheduleConflict.TravelShortfall(slot: fillSlot("A"), travelMinutes: 20, gapMinutes: 5)
        let next = AddPlanScheduleConflict.TravelShortfall(slot: fillSlot("B"), travelMinutes: 30, gapMinutes: 10)
        let travel = AddPlanScheduleConflict(travelFromPrevious: previous, travelToNext: next).message(localize: templates(map))
        #expect(travel == "from %s %1$s %4$@ no markers")
        let overlap = AddPlanScheduleConflict(overlaps: [fillSlot("A")]).message(localize: templates(map))
        #expect(overlap == "Overlap %s and %1$s")
    }

    @Test func messageWithNameContainingFormatCharactersKeepsItVerbatim() {
        let shortfall = AddPlanScheduleConflict.TravelShortfall(slot: fillSlot("50% $ %@ %1$@"), travelMinutes: 20, gapMinutes: 5)
        let message = AddPlanScheduleConflict(travelFromPrevious: shortfall).message(localize: enText)
        #expect(message == "It takes about 20 min to get here from 50% $ %@ %1$@, but there are only 5 min between them.")
    }
}
