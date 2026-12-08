import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private let base = Date(timeIntervalSince1970: 1_800_000_000)

private func at(_ minutes: Int) -> Date { base.addingTimeInterval(TimeInterval(minutes * 60)) }

private func slot(_ id: String, _ startMin: Int, _ endMin: Int, coordinate: TRPLocation? = nil) -> PlannedTimeSlot {
    PlannedTimeSlot(id: id, title: id, start: at(startMin), end: at(endMin), coordinate: coordinate)
}

private func en(_ key: String) -> String { AddPlanLocalizationKeys.defaultValues[key] ?? key }

@Suite("Add Plan Schedule Checker Tests")
struct AddPlanScheduleCheckerTests {

    @Test func intersectingRangeOverlaps() {
        let result = AddPlanScheduleChecker.overlappingSlots(start: at(60), end: at(120), in: [slot("a", 90, 150)])
        #expect(result.map(\.id) == ["a"])
    }

    @Test func rangeStartingWhenSlotEndsDoesNotOverlap() {
        let result = AddPlanScheduleChecker.overlappingSlots(start: at(150), end: at(200), in: [slot("a", 90, 150)])
        #expect(result.isEmpty)
    }

    @Test func rangeEndingWhenSlotStartsDoesNotOverlap() {
        let result = AddPlanScheduleChecker.overlappingSlots(start: at(30), end: at(90), in: [slot("a", 90, 150)])
        #expect(result.isEmpty)
    }

    @Test func rangeContainingSlotOverlaps() {
        let result = AddPlanScheduleChecker.overlappingSlots(start: at(60), end: at(200), in: [slot("a", 90, 150)])
        #expect(result.count == 1)
    }

    @Test func rangeContainedInSlotOverlaps() {
        let result = AddPlanScheduleChecker.overlappingSlots(start: at(100), end: at(120), in: [slot("a", 90, 150)])
        #expect(result.count == 1)
    }

    @Test func multipleOverlapsAreAllReturned() {
        let slots = [slot("a", 0, 70), slot("b", 80, 100), slot("c", 200, 220)]
        let result = AddPlanScheduleChecker.overlappingSlots(start: at(60), end: at(90), in: slots)
        #expect(Set(result.map(\.id)) == ["a", "b"])
    }

    @Test func emptyDayHasNoOverlapAndNoNeighbours() {
        #expect(AddPlanScheduleChecker.overlappingSlots(start: at(0), end: at(60), in: []).isEmpty)
        #expect(AddPlanScheduleChecker.overlapConflict(start: at(0), end: at(60), in: []) == nil)
        let n = AddPlanScheduleChecker.neighbours(start: at(0), end: at(60), in: [])
        #expect(n.previous == nil && n.next == nil)
    }

    @Test func overlapConflictCarriesTheOverlappingSlots() {
        let conflict = AddPlanScheduleChecker.overlapConflict(start: at(60), end: at(120), in: [slot("a", 90, 150)])
        #expect(conflict?.overlaps.map(\.id) == ["a"])
        #expect(conflict?.hasIssue == true)
    }

    @Test func previousIsTheLatestEndingSlotBeforeStart() {
        let slots = [slot("early", 0, 30), slot("late", 20, 50), slot("mid", 10, 40)]
        let n = AddPlanScheduleChecker.neighbours(start: at(100), end: at(120), in: slots)
        #expect(n.previous?.id == "late")
    }

    @Test func nextIsTheEarliestStartingSlotAfterEnd() {
        let slots = [slot("far", 300, 330), slot("near", 200, 260), slot("mid", 250, 270)]
        let n = AddPlanScheduleChecker.neighbours(start: at(100), end: at(120), in: slots)
        #expect(n.next?.id == "near")
    }

    @Test func touchingSlotsAreNeighbours() {
        let slots = [slot("p", 0, 100), slot("n", 120, 180)]
        let n = AddPlanScheduleChecker.neighbours(start: at(100), end: at(120), in: slots)
        #expect(n.previous?.id == "p")
        #expect(n.next?.id == "n")
    }

    @Test func gapMinutesRoundsDownAndNeverGoesNegative() {
        #expect(AddPlanScheduleChecker.gapMinutes(from: at(0), to: at(0).addingTimeInterval(119)) == 1)
        #expect(AddPlanScheduleChecker.gapMinutes(from: at(10), to: at(0)) == 0)
    }

    @Test func travelMinutesRoundsUp() {
        #expect(AddPlanScheduleChecker.travelMinutes(fromSeconds: 600) == 10)
        #expect(AddPlanScheduleChecker.travelMinutes(fromSeconds: 601) == 11)
        #expect(AddPlanScheduleChecker.travelMinutes(fromSeconds: 1) == 1)
    }

    @Test func travelMinutesIsZeroForInvalidSeconds() {
        #expect(AddPlanScheduleChecker.travelMinutes(fromSeconds: 0) == 0)
        #expect(AddPlanScheduleChecker.travelMinutes(fromSeconds: -30) == 0)
        #expect(AddPlanScheduleChecker.travelMinutes(fromSeconds: .nan) == 0)
        #expect(AddPlanScheduleChecker.travelMinutes(fromSeconds: .infinity) == 0)
    }

    @Test func unreachableOnlyWhenTravelStrictlyExceedsGap() {
        #expect(AddPlanScheduleChecker.isUnreachable(travelMinutes: 10, gapMinutes: 10) == false)
        #expect(AddPlanScheduleChecker.isUnreachable(travelMinutes: 11, gapMinutes: 10) == true)
        #expect(AddPlanScheduleChecker.isUnreachable(travelMinutes: 9, gapMinutes: 10) == false)
    }

    @Test func reachabilityEqualTravelAndGapGivesNoConflict() {
        let previous = slot("p", 0, 50)
        let conflict = AddPlanScheduleChecker.reachabilityConflict(
            start: at(60), end: at(90), previous: previous, next: nil,
            travelFromPreviousSeconds: 600, travelToNextSeconds: nil)
        #expect(conflict == nil)
    }

    @Test func reachabilityOneMinuteOverGapGivesConflict() {
        let previous = slot("p", 0, 50)
        let conflict = AddPlanScheduleChecker.reachabilityConflict(
            start: at(60), end: at(90), previous: previous, next: nil,
            travelFromPreviousSeconds: 601, travelToNextSeconds: nil)
        #expect(conflict?.travelFromPrevious?.travelMinutes == 11)
        #expect(conflict?.travelFromPrevious?.gapMinutes == 10)
        #expect(conflict?.travelToNext == nil)
    }

    @Test func reachabilityToNextShortfallIsReported() {
        let next = slot("n", 100, 130)
        let conflict = AddPlanScheduleChecker.reachabilityConflict(
            start: at(60), end: at(90), previous: nil, next: next,
            travelFromPreviousSeconds: nil, travelToNextSeconds: 900)
        #expect(conflict?.travelToNext?.travelMinutes == 15)
        #expect(conflict?.travelToNext?.gapMinutes == 10)
    }

    @Test func reachabilityWithoutSecondsGivesNoConflict() {
        let conflict = AddPlanScheduleChecker.reachabilityConflict(
            start: at(60), end: at(90), previous: slot("p", 0, 59), next: slot("n", 91, 120),
            travelFromPreviousSeconds: nil, travelToNextSeconds: nil)
        #expect(conflict == nil)
    }

    @Test func exactlyTwentyFourHoursIsNotCheckable() {
        #expect(AddPlanScheduleChecker.isCheckable(start: at(0), end: at(24 * 60)) == false)
    }

    @Test func justUnderTwentyFourHoursIsCheckable() {
        #expect(AddPlanScheduleChecker.isCheckable(start: at(0), end: at(24 * 60).addingTimeInterval(-1)))
    }

    @Test func reversedRangeIsNotCheckableButAPointIs() {
        #expect(AddPlanScheduleChecker.isCheckable(start: at(60), end: at(60)))
        #expect(AddPlanScheduleChecker.isCheckable(start: at(60), end: at(30)) == false)
    }

    @Test func midnightCrossingRangeIsCheckableAndOverlapsLateSlot() {
        let start = at(23 * 60 + 30)
        let end = at(24 * 60 + 30)
        #expect(AddPlanScheduleChecker.isCheckable(start: start, end: end))
        let result = AddPlanScheduleChecker.overlappingSlots(start: start, end: end, in: [slot("late", 23 * 60 + 45, 23 * 60 + 55)])
        #expect(result.map(\.id) == ["late"])
    }

    @Test func negligibleDistanceForSamePoint() {
        let p = TRPLocation(lat: 41.0, lon: 2.0)
        #expect(AddPlanScheduleChecker.isNegligibleDistance(from: p, to: p))
    }

    @Test func negligibleDistanceForAboutFortyMeters() {
        let a = TRPLocation(lat: 41.0, lon: 2.0)
        let b = TRPLocation(lat: 41.00036, lon: 2.0)
        #expect(AddPlanScheduleChecker.isNegligibleDistance(from: a, to: b))
    }

    @Test func distanceOfAboutSixtyMetersIsNotNegligible() {
        let a = TRPLocation(lat: 41.0, lon: 2.0)
        let b = TRPLocation(lat: 41.00054, lon: 2.0)
        #expect(AddPlanScheduleChecker.isNegligibleDistance(from: a, to: b) == false)
    }

    @Test func negligibleDistanceBoundaryIsAroundFiftyMeters() {
        let a = TRPLocation(lat: 41.0, lon: 2.0)
        #expect(AddPlanScheduleChecker.isNegligibleDistance(from: a, to: TRPLocation(lat: 41.00044, lon: 2.0)))
        #expect(AddPlanScheduleChecker.isNegligibleDistance(from: a, to: TRPLocation(lat: 41.00047, lon: 2.0)) == false)
    }
}

@Suite("Add Plan Schedule Conflict Message Tests")
struct AddPlanScheduleConflictMessageTests {

    @Test func singleOverlapNamesTheSlot() {
        let c = AddPlanScheduleConflict(overlaps: [slot("Museum", 0, 60)])
        #expect(c.message(localize: en) == "This time overlaps with Museum.")
    }

    @Test func multipleOverlapsShowTheCount() {
        let c = AddPlanScheduleConflict(overlaps: [slot("a", 0, 60), slot("b", 0, 60), slot("c", 0, 60)])
        #expect(c.message(localize: en) == "This time overlaps with 3 plans on this day.")
    }

    @Test func previousTravelSentence() {
        let s = AddPlanScheduleConflict.TravelShortfall(slot: slot("Park", 0, 10), travelMinutes: 11, gapMinutes: 10)
        let c = AddPlanScheduleConflict(travelFromPrevious: s)
        #expect(c.message(localize: en) == "It takes about 11 min to get here from Park, but there are only 10 min between them.")
    }

    @Test func nextTravelSentence() {
        let s = AddPlanScheduleConflict.TravelShortfall(slot: slot("Dinner", 0, 10), travelMinutes: 20, gapMinutes: 5)
        let c = AddPlanScheduleConflict(travelToNext: s)
        #expect(c.message(localize: en) == "It takes about 20 min to get to Dinner from here, but there are only 5 min between them.")
    }

    @Test func previousAndNextSentencesAreJoinedBySingleSpace() {
        let p = AddPlanScheduleConflict.TravelShortfall(slot: slot("A", 0, 10), travelMinutes: 11, gapMinutes: 10)
        let n = AddPlanScheduleConflict.TravelShortfall(slot: slot("B", 0, 10), travelMinutes: 20, gapMinutes: 5)
        let c = AddPlanScheduleConflict(travelFromPrevious: p, travelToNext: n)
        #expect(c.message(localize: en) == "It takes about 11 min to get here from A, but there are only 10 min between them. "
            + "It takes about 20 min to get to B from here, but there are only 5 min between them.")
    }

    @Test func emptyConflictHasNoIssue() {
        #expect(AddPlanScheduleConflict().hasIssue == false)
    }
}
