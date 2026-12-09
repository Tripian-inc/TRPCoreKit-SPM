import Foundation
import TRPFoundationKit

/// Widens a host itinerary to the plan the server timeline already holds, so the post-load sync never shrinks a plan
/// the user extended by hand. Pure: no mutation, no I/O.
enum TimelinePlanScopeMerger {

    /// `host` with its day range widened to cover the date-range segment and the start day of every other segment in
    /// `segments` except booked activities, and with the cities of those segments the host does not list appended after
    /// the host destinations. Booked activities widen neither: the host scope already holds them. Fields the plan does
    /// not widen keep the host's values.
    static func merged(_ host: TRPItineraryWithActivities, segments: [TRPTimelineSegment]) -> TRPItineraryWithActivities {
        var plan = host
        let days = planDays(in: segments)

        if let hostStart = day(of: host.startDatetime), let earliest = days.min(), earliest < hostStart {
            plan.startDatetime = "\(earliest) 00:00"
        }
        if let hostEnd = day(of: host.endDatetime), let latest = days.max(), latest > hostEnd {
            plan.endDatetime = "\(latest) 23:59"
        }

        var knownCityIds = Set(host.destinationItems.compactMap { $0.cityId }.filter { $0 > 0 })
        for segment in segments where !isDateRange(segment) && segment.segmentType != .bookedActivity {
            guard let city = segment.city, city.id > 0, knownCityIds.insert(city.id).inserted else { continue }
            plan.destinationItems.append(TRPSegmentDestinationItem(
                title: city.name,
                coordinate: "\(city.coordinate.lat),\(city.coordinate.lon)",
                cityId: city.id,
                dates: nil))
        }
        return plan
    }

    /// `yyyy-MM-dd` days the plan covers: both ends of the date-range segment and the start day of every other segment
    /// that is not a booked activity. Booked days come from the host, whose range already holds them.
    static func planDays(in segments: [TRPTimelineSegment]) -> [String] {
        return segments.flatMap { segment -> [String] in
            if isDateRange(segment) {
                return [segment.startDate, segment.endDate].compactMap { day(of: $0) }
            }
            guard segment.segmentType != .bookedActivity else { return [] }
            return [day(of: segment.startDate)].compactMap { $0 }
        }
    }

    /// The day range the day list shows: `start` and `end`, the date-range segment's ends, widened to the start day of
    /// every other segment in `segments` so no item sits on an unlisted day. A widened end reads `yyyy-MM-dd 00:00` or
    /// `yyyy-MM-dd 23:59`; an end that needs no widening is returned unchanged.
    static func displayedDateRange(start: String, end: String, segments: [TRPTimelineSegment]) -> (start: String, end: String) {
        let itemDays = segments
            .filter { !isDateRange($0) }
            .compactMap { day(of: $0.additionalData?.startDatetime ?? $0.startDate) }
            .filter { CityDayClock.tripDay(fromYMD: $0) != nil }
        var range = (start: start, end: end)
        if let startDay = day(of: start), let earliest = itemDays.min(), earliest < startDay {
            range.start = "\(earliest) 00:00"
        }
        if let endDay = day(of: end), let latest = itemDays.max(), latest > endDay {
            range.end = "\(latest) 23:59"
        }
        return range
    }

    private static func isDateRange(_ segment: TRPTimelineSegment) -> Bool {
        return segment.title == "TimelineDate" && segment.available == false
    }

    private static func day(of datetime: String?) -> String? {
        guard let datetime, datetime.count >= 10 else { return nil }
        return String(datetime.prefix(10))
    }
}
