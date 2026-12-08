//
//  AddPlanPOIScheduleWarningSource.swift
//  TRPCoreKit
//

import Foundation

/// Feeds the time range sheet's selections for a place being added by hand into a schedule warning evaluator.
final class AddPlanPOIScheduleWarningSource: TRPTimeRangeScheduleWarningSource {

    var onWarningTextChange: ((String?) -> Void)? {
        get { evaluator.onWarningTextChange }
        set { evaluator.onWarningTextChange = newValue }
    }

    private let evaluator: AddPlanScheduleWarningEvaluator
    private let daySlots: [PlannedTimeSlot]
    private let rangeOnPlanDay: (Date, Date) -> (start: Date, end: Date)

    /// - Parameter rangeOnPlanDay: Maps the sheet's picked times onto the plan's day.
    init(evaluator: AddPlanScheduleWarningEvaluator,
         daySlots: [PlannedTimeSlot],
         rangeOnPlanDay: @escaping (Date, Date) -> (start: Date, end: Date)) {
        self.evaluator = evaluator
        self.daySlots = daySlots
        self.rangeOnPlanDay = rangeOnPlanDay
    }

    func timeRangeSelectionChanged(from: Date?, to: Date?) {
        guard let from = from, let to = to else {
            evaluator.evaluate(start: nil, end: nil, daySlots: daySlots)
            return
        }
        let range = rangeOnPlanDay(from, to)
        evaluator.evaluate(start: range.start, end: range.end, daySlots: daySlots)
    }

    func resolveWarningText(completion: @escaping (String?) -> Void) {
        evaluator.resolveWarningText(completion: completion)
    }
}
