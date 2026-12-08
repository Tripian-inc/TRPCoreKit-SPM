//
//  AddPlanScheduleChecker.swift
//  TRPCoreKit
//

import Foundation
import CoreLocation
import TRPFoundationKit

/// Pure schedule rules for adding a plan to a day: overlap with the day's slots, the nearest
/// neighbours on either side, and whether a neighbour can be reached in the free time between them.
enum AddPlanScheduleChecker {

    /// Ranges this many wall-clock minutes long or longer are left out of the timeline overlap rule and are never checked.
    static let maximumCheckableMinutes = 24 * 60

    /// Pairs closer than this in a straight line count as zero travel time and are not routed.
    static let negligibleDistanceMeters: CLLocationDistance = 50

    /// True when `start..<end` is a range shorter than `maximumCheckableMinutes` or a point in time (`end == start`,
    /// an item of unknown duration); `end` is the actual end, past midnight when the range crosses it.
    static func isCheckable(start: Date, end: Date) -> Bool {
        return end >= start && TRPDateHelper.wallClockMinutes(from: start, to: end) < maximumCheckableMinutes
    }

    /// True when the straight-line distance between the two locations is below `negligibleDistanceMeters`.
    static func isNegligibleDistance(from: TRPLocation, to: TRPLocation) -> Bool {
        let distance = CLLocation(latitude: from.lat, longitude: from.lon)
            .distance(from: CLLocation(latitude: to.lat, longitude: to.lon))
        return distance < negligibleDistanceMeters
    }

    /// Slots that collide with `start..<end` under `TRPUnknownDurationRule.overlaps`: ranges that only touch do not
    /// overlap, and a point (end equal to start) overlaps the ranges it falls in and other points in the same minute.
    static func overlappingSlots(start: Date, end: Date, in slots: [PlannedTimeSlot]) -> [PlannedTimeSlot] {
        return slots.filter {
            TRPUnknownDurationRule.overlaps(start: start, end: end, otherStart: $0.start, otherEnd: $0.end)
        }
    }

    /// The latest-ending slot that ends at or before `start`, and the earliest-starting slot that starts at or after `end`.
    static func neighbours(start: Date, end: Date, in slots: [PlannedTimeSlot]) -> (previous: PlannedTimeSlot?, next: PlannedTimeSlot?) {
        let previous = slots.filter { $0.end <= start }.max { $0.end < $1.end }
        let next = slots.filter { $0.start >= end }.min { $0.start < $1.start }
        return (previous, next)
    }

    /// Whole minutes from `from` to `to`, rounded down; never negative.
    static func gapMinutes(from: Date, to: Date) -> Int {
        return max(0, Int((to.timeIntervalSince(from) / 60).rounded(.down)))
    }

    /// Travel duration in minutes, rounded up.
    static func travelMinutes(fromSeconds seconds: TimeInterval) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int((seconds / 60).rounded(.up))
    }

    /// True only when the travel takes strictly longer than the gap.
    static func isUnreachable(travelMinutes: Int, gapMinutes: Int) -> Bool {
        return travelMinutes > gapMinutes
    }

    /// The conflict for a range that overlaps at least one slot, or nil when it overlaps none.
    static func overlapConflict(start: Date, end: Date, in slots: [PlannedTimeSlot]) -> AddPlanScheduleConflict? {
        let overlaps = overlappingSlots(start: start, end: end, in: slots)
        guard !overlaps.isEmpty else { return nil }
        return AddPlanScheduleConflict(overlaps: overlaps)
    }

    /// The reachability conflict for a non-overlapping range, given the travel seconds of each neighbour pair
    /// (nil when that pair was not or could not be routed). Returns nil when both neighbours are reachable.
    static func reachabilityConflict(start: Date,
                                     end: Date,
                                     previous: PlannedTimeSlot?,
                                     next: PlannedTimeSlot?,
                                     travelFromPreviousSeconds: TimeInterval?,
                                     travelToNextSeconds: TimeInterval?) -> AddPlanScheduleConflict? {
        var fromPrevious: AddPlanScheduleConflict.TravelShortfall?
        if let previous = previous, let seconds = travelFromPreviousSeconds {
            fromPrevious = shortfall(slot: previous, travelSeconds: seconds, gapMinutes: gapMinutes(from: previous.end, to: start))
        }

        var toNext: AddPlanScheduleConflict.TravelShortfall?
        if let next = next, let seconds = travelToNextSeconds {
            toNext = shortfall(slot: next, travelSeconds: seconds, gapMinutes: gapMinutes(from: end, to: next.start))
        }

        let conflict = AddPlanScheduleConflict(travelFromPrevious: fromPrevious, travelToNext: toNext)
        return conflict.hasIssue ? conflict : nil
    }

    private static func shortfall(slot: PlannedTimeSlot, travelSeconds: TimeInterval, gapMinutes: Int) -> AddPlanScheduleConflict.TravelShortfall? {
        let travel = travelMinutes(fromSeconds: travelSeconds)
        guard isUnreachable(travelMinutes: travel, gapMinutes: gapMinutes) else { return nil }
        return AddPlanScheduleConflict.TravelShortfall(slot: slot, travelMinutes: travel, gapMinutes: gapMinutes)
    }
}
