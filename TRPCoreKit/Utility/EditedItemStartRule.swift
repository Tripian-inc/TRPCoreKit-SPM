//
//  EditedItemStartRule.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Past-start rule for changing the time of an item already in the plan: a start the user left as saved
/// is not checked against the city's clock, so only the end of an item that has already started can be moved.
enum EditedItemStartRule {

    /// Minutes into the day of the saved "yyyy-MM-dd HH:mm[:ss]" start, or nil when it cannot be read.
    static func savedStartMinute(of savedDateTime: String?) -> Int? {
        TRPDateHelper.minuteOfDay(TRPDateHelper.extractHourMinute(from: savedDateTime))
    }

    /// False only when both minutes are known and the edited start equals the saved one.
    static func requiresPastStartCheck(editedStartMinute: Int?, savedStartMinute: Int?) -> Bool {
        guard let edited = editedStartMinute, let saved = savedStartMinute else { return true }
        return edited != saved
    }
}
