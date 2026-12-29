//
//  TRPTimelineAnchorCollector.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation
import TRPFoundationKit

/// Selects the booked and reserved activities of a day and city that a smart recommendation request is planned around.
enum TRPTimelineAnchorCollector {

    /// Upper limit of anchors in one request.
    static let maximumAnchorCount = 50

    /// Anchors of `targetDay` ("yyyy-MM-dd") in `targetCityId`, ordered by start, end and activity id.
    /// Anchors equal in every field count once; a segment without a known city counts as in the target city.
    static func anchors(in segments: [TRPTimelineSegment],
                        targetDay: String,
                        targetCityId: Int) -> [TRPSegmentAnchor] {
        var seenValues = Set<AnchorValue>()
        let distinctAnchors = segments
            .filter { isInCity($0, cityId: targetCityId) }
            .compactMap { anchor(from: $0, on: targetDay) }
            .filter { seenValues.insert(AnchorValue($0)).inserted }
        return Array(distinctAnchors.sorted(by: precedes).prefix(maximumAnchorCount))
    }

    /// The anchor of a booked or reserved segment starting on `day`; nil for other types, days, placeholder time slots
    /// and unreadable starts.
    private static func anchor(from segment: TRPTimelineSegment, on day: String) -> TRPSegmentAnchor? {
        guard segment.segmentType == .bookedActivity || segment.segmentType == .reservedActivity,
              let activity = segment.additionalData,
              activity.duration != TRPDateHelper.placeholderDuration,
              let start = AnchorDatetime(trimmed(activity.startDatetime) ?? trimmed(segment.startDate)),
              start.day == day else { return nil }
        let end = AnchorDatetime(trimmed(activity.endDatetime) ?? trimmed(segment.endDate))
        return TRPSegmentAnchor(activityId: requestActivityId(of: activity),
                                title: trimmed(activity.title) ?? trimmed(segment.title),
                                startDatetime: start.text,
                                endDatetime: endText(start: start, end: end),
                                coordinate: requestCoordinate(of: activity))
    }

    private static func isInCity(_ segment: TRPTimelineSegment, cityId: Int) -> Bool {
        let candidateIds = [segment.city?.id, segment.cityId, segment.additionalData?.cityId]
        guard let knownId = candidateIds.compactMap({ $0 }).first(where: { $0 != 0 }) else { return true }
        return knownId == cityId
    }

    /// `end` kept within the start's day: the start itself when `end` is missing or earlier, 23:59 when it is on a later day.
    private static func endText(start: AnchorDatetime, end: AnchorDatetime?) -> String {
        guard let end = end, end.text >= start.text else { return start.text }
        guard end.day == start.day else { return "\(start.day) \(TRPDateHelper.placeholderEndTime)" }
        return end.text
    }

    /// The stored activity id without surrounding whitespace; nil leaves the key out of the request while the anchor stays.
    private static func requestActivityId(of activity: TRPSegmentActivityItem) -> String? {
        return trimmed(activity.activityId)
    }

    private static func requestCoordinate(of activity: TRPSegmentActivityItem) -> TRPLocation? {
        guard !activity.isNoLocation, activity.coordinate.isRealPosition else { return nil }
        return activity.coordinate
    }

    /// Order by start, end and activity id; a missing activity id comes first.
    private static func precedes(_ lhs: TRPSegmentAnchor, _ rhs: TRPSegmentAnchor) -> Bool {
        return (lhs.startDatetime, lhs.endDatetime, lhs.activityId ?? "")
            < (rhs.startDatetime, rhs.endDatetime, rhs.activityId ?? "")
    }

    /// `value` without surrounding whitespace and newlines; nil when nothing else is left.
    private static func trimmed(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}

/// Every field of an anchor, compared by value.
private struct AnchorValue: Hashable {
    let activityId: String?
    let title: String?
    let startDatetime: String
    let endDatetime: String
    let latitude: Double?
    let longitude: Double?

    init(_ anchor: TRPSegmentAnchor) {
        activityId = anchor.activityId
        title = anchor.title
        startDatetime = anchor.startDatetime
        endDatetime = anchor.endDatetime
        latitude = anchor.coordinate?.lat
        longitude = anchor.coordinate?.lon
    }
}

/// A stored wall-clock datetime reduced to minutes. Reads "y-M-d H:m" with a space or "T" separator; seconds, fractions
/// and a time zone suffix are dropped without conversion.
private struct AnchorDatetime {
    private static let expression = try? NSRegularExpression(
        pattern: "\\A([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})[ T]([0-9]{1,2}):([0-9]{1,2})"
            + "(?::[0-9]{1,2}(?:\\.[0-9]+)?)?(?:Z|[+-][0-9]{2}:[0-9]{2})?\\z"
    )

    /// "yyyy-MM-dd"
    let day: String
    /// "yyyy-MM-dd HH:mm"; its alphabetical order is its chronological order.
    let text: String

    /// Nil when `stored` is missing, has another shape or names a day or time that does not exist.
    init?(_ stored: String?) {
        guard let stored = stored, let parts = Self.numbers(in: stored),
              (0...23).contains(parts[3]), (0...59).contains(parts[4]) else { return nil }
        let day = String(format: "%04d-%02d-%02d", parts[0], parts[1], parts[2])
        guard CityDayClock.tripDay(fromYMD: day) != nil else { return nil }
        self.day = day
        text = day + String(format: " %02d:%02d", parts[3], parts[4])
    }

    /// Year, month, day, hour and minute of `stored`; nil when its shape does not match.
    private static func numbers(in stored: String) -> [Int]? {
        let wholeRange = NSRange(stored.startIndex..., in: stored)
        guard let match = expression?.firstMatch(in: stored, range: wholeRange) else { return nil }
        let numbers = (1...5).compactMap { Range(match.range(at: $0), in: stored).flatMap { Int(stored[$0]) } }
        return numbers.count == 5 ? numbers : nil
    }
}
