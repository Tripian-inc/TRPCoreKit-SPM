//
//  AddPlanDayAvailability.swift
//  TRPCoreKit
//

import Foundation

/// Why a trip day can or cannot take the activity in the add flow. An already-planned day wins over missing availability.
enum AddPlanDayAvailability: Equatable {
    case available
    case alreadyPlanned
    case noAvailability

    static func classify(isAlreadyPlanned: Bool, hasTimedSlot: Bool, isFlexible: Bool) -> AddPlanDayAvailability {
        if isAlreadyPlanned { return .alreadyPlanned }
        if hasTimedSlot || isFlexible { return .available }
        return .noAvailability
    }

    var isSelectable: Bool {
        return self == .available
    }
}

/// Notice shown in the time-selection banner area when an already-planned day blocks the user's choice.
enum AddPlanDayNotice: Equatable {
    case alreadyAddedDay
    case alreadyAddedDayMoved

    var localizationKey: String {
        switch self {
        case .alreadyAddedDay:
            return AddPlanLocalizationKeys.activityAlreadyAddedDay
        case .alreadyAddedDayMoved:
            return AddPlanLocalizationKeys.activityAlreadyAddedDayMoved
        }
    }

    /// Notice to show after the screen tried to keep `viewedDay`; nil when nothing moved or the move was caused only by missing availability.
    static func afterAutoShift(viewedDay: AddPlanDayAvailability, moved: Bool) -> AddPlanDayNotice? {
        guard moved, viewedDay == .alreadyPlanned else { return nil }
        return .alreadyAddedDayMoved
    }

    /// Notice for a tap on a day that cannot be selected; nil for days that only lack availability.
    static func afterTap(on availability: AddPlanDayAvailability) -> AddPlanDayNotice? {
        return availability == .alreadyPlanned ? .alreadyAddedDay : nil
    }
}
