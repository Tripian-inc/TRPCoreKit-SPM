//
//  TRPTimeRangeInlineNotice.swift
//  TRPCoreKit
//

import Foundation

/// The single inline message the time range sheet shows above Confirm.
/// Priority: already planned on the day, then a start already past on the day, then outside the opening hours,
/// then the schedule (conflict or transfer) warning.
enum TRPTimeRangeInlineNotice: Equatable {
    case alreadyPlanned
    case pastStart
    case outsideOpeningHours
    case schedule(String)

    static func resolve(isAlreadyPlanned: Bool,
                        isStartInPast: Bool,
                        isOutsideOpeningHours: Bool,
                        scheduleWarning: String?) -> TRPTimeRangeInlineNotice? {
        if isAlreadyPlanned { return .alreadyPlanned }
        if isStartInPast { return .pastStart }
        if isOutsideOpeningHours { return .outsideOpeningHours }
        if let scheduleWarning = scheduleWarning { return .schedule(scheduleWarning) }
        return nil
    }

    /// True when Confirm must stay disabled while this notice is shown.
    var blocksConfirm: Bool {
        switch self {
        case .alreadyPlanned, .pastStart, .outsideOpeningHours:
            return true
        case .schedule:
            return false
        }
    }

    /// Text for the shared notice card; nil for the opening-hours notice, which has its own card.
    var cardText: String? {
        switch self {
        case .alreadyPlanned:
            return AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.placeAlreadyAddedDay)
        case .pastStart:
            return AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.pastTimesUnavailable)
        case .outsideOpeningHours:
            return nil
        case .schedule(let text):
            return text
        }
    }
}
