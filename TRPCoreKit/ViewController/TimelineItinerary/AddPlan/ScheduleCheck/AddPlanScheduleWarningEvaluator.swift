//
//  AddPlanScheduleWarningEvaluator.swift
//  TRPCoreKit
//

import Foundation
import TRPFoundationKit

/// Runs delayed work for the schedule warning; injected so tests can fire the debounce and timeout on demand.
protocol AddPlanDelayScheduling {
    func schedule(after delay: TimeInterval, _ work: DispatchWorkItem)
}

/// Runs delayed work on the main queue.
struct AddPlanMainQueueDelayScheduler: AddPlanDelayScheduling {
    func schedule(after delay: TimeInterval, _ work: DispatchWorkItem) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

/// Live inline warning for a plan being added by hand: re-evaluated on every selection change.
/// Overlaps are reported at once; travel times are requested after a debounce, the latest request wins,
/// and each neighbour pair is routed once and cached for the evaluator's lifetime.
/// Routing failures, the timeout and missing coordinates yield no travel sentence. Main thread only.
final class AddPlanScheduleWarningEvaluator {

    static let defaultTravelTimeout: TimeInterval = 4
    static let defaultDebounceInterval: TimeInterval = 0.4

    /// Called with the new text, or nil to hide the warning, whenever the text changes.
    var onWarningTextChange: ((String?) -> Void)?
    private(set) var warningText: String?

    private struct Selection {
        let start: Date
        let end: Date
        let daySlots: [PlannedTimeSlot]
    }

    private struct LegKey: Hashable {
        let fromLat: Double
        let fromLon: Double
        let toLat: Double
        let toLon: Double
    }

    private struct Leg {
        let from: TRPLocation
        let to: TRPLocation

        var key: LegKey {
            return LegKey(fromLat: from.lat, fromLon: from.lon, toLat: to.lat, toLon: to.lon)
        }

        var isNegligible: Bool {
            return AddPlanScheduleChecker.isNegligibleDistance(from: from, to: to)
        }
    }

    private let coordinate: TRPLocation?
    private let travelTimeProvider: AddPlanTravelTimeProviding
    private let travelTimeout: TimeInterval
    private let debounceInterval: TimeInterval
    private let scheduler: AddPlanDelayScheduling
    private let localize: (String) -> String

    private var selection: Selection?
    private var travelSecondsByLeg: [LegKey: TimeInterval] = [:]
    private var pendingDebounce: DispatchWorkItem?
    private var pendingTimeout: DispatchWorkItem?
    private var inFlightLegs: Set<LegKey> = []
    private var requestToken = 0
    private var unroutableLegs: Set<LegKey> = []
    private var resolutionCallbacks: [(String?) -> Void] = []

    /// - Parameter coordinate: The new plan's location; nil or a zero location disables the travel check.
    init(coordinate: TRPLocation?,
         travelTimeProvider: AddPlanTravelTimeProviding = AddPlanMapboxTravelTimeProvider(),
         travelTimeout: TimeInterval = AddPlanScheduleWarningEvaluator.defaultTravelTimeout,
         debounceInterval: TimeInterval = AddPlanScheduleWarningEvaluator.defaultDebounceInterval,
         scheduler: AddPlanDelayScheduling = AddPlanMainQueueDelayScheduler(),
         localize: @escaping (String) -> String = AddPlanLocalizationKeys.localized) {
        self.coordinate = coordinate.flatMap { $0.isMissingOrZero ? nil : $0 }
        self.travelTimeProvider = travelTimeProvider
        self.travelTimeout = travelTimeout
        self.debounceInterval = debounceInterval
        self.scheduler = scheduler
        self.localize = localize
    }

    deinit {
        pendingDebounce?.cancel()
        pendingTimeout?.cancel()
        if !inFlightLegs.isEmpty {
            travelTimeProvider.cancel()
        }
    }

    /// Re-evaluates for the picked range on the plan's day; a nil `start` or `end` hides the warning.
    func evaluate(start: Date?, end: Date?, daySlots: [PlannedTimeSlot]) {
        if let start = start, let end = end {
            selection = Selection(start: start, end: end, daySlots: daySlots)
        } else {
            selection = nil
        }
        unroutableLegs = []
        refresh(requestMissing: true)
        settleResolutions()
    }

    /// Hides the warning and drops the pending travel request.
    func clear() {
        selection = nil
        unroutableLegs = []
        refresh(requestMissing: true)
        settleResolutions()
    }

    /// Settles the warning for the current selection without waiting for the debounce: missing travel times are
    /// requested at once and an in-flight request is awaited, bounded by the travel timeout. `completion` runs on
    /// the main thread with the final warning text, or nil when there is no issue. Routing failures, the timeout
    /// and missing coordinates count as no issue.
    func resolveWarningText(completion: @escaping (String?) -> Void) {
        resolutionCallbacks.append(completion)
        settleResolutions()
    }

    private func settleResolutions() {
        guard !resolutionCallbacks.isEmpty else { return }
        let evaluation = evaluateSelection()
        let unsettledLegs = evaluation.missingLegs.filter { !unroutableLegs.contains($0.key) }
        guard unsettledLegs.isEmpty else {
            pendingDebounce?.cancel()
            pendingDebounce = nil
            requestMissingLegs()
            return
        }
        let callbacks = resolutionCallbacks
        resolutionCallbacks = []
        callbacks.forEach { $0(evaluation.text) }
    }

    private func refresh(requestMissing: Bool) {
        let evaluation = evaluateSelection()
        publish(evaluation.text)

        guard requestMissing else { return }
        pendingDebounce?.cancel()
        pendingDebounce = nil
        guard !evaluation.missingLegs.isEmpty else { return }

        let work = DispatchWorkItem { [weak self] in
            self?.requestMissingLegs()
        }
        pendingDebounce = work
        scheduler.schedule(after: debounceInterval, work)
    }

    private func evaluateSelection() -> (text: String?, missingLegs: [Leg]) {
        guard let selection = selection,
              AddPlanScheduleChecker.isCheckable(start: selection.start, end: selection.end) else {
            return (nil, [])
        }

        if let overlap = AddPlanScheduleChecker.overlapConflict(start: selection.start, end: selection.end, in: selection.daySlots) {
            return (text(for: overlap), [])
        }

        let neighbours = AddPlanScheduleChecker.neighbours(start: selection.start, end: selection.end, in: selection.daySlots)
        let previousLeg = coordinate.flatMap { candidate in neighbours.previous?.coordinate.map { Leg(from: $0, to: candidate) } }
        let nextLeg = coordinate.flatMap { candidate in neighbours.next?.coordinate.map { Leg(from: candidate, to: $0) } }

        let conflict = AddPlanScheduleChecker.reachabilityConflict(
            start: selection.start,
            end: selection.end,
            previous: previousLeg != nil ? neighbours.previous : nil,
            next: nextLeg != nil ? neighbours.next : nil,
            travelFromPreviousSeconds: previousLeg.flatMap(knownTravelSeconds),
            travelToNextSeconds: nextLeg.flatMap(knownTravelSeconds)
        )

        let missing = [previousLeg, nextLeg].compactMap { $0 }.filter { knownTravelSeconds(for: $0) == nil }
        return (conflict.flatMap(text(for:)), missing)
    }

    private func knownTravelSeconds(for leg: Leg) -> TimeInterval? {
        if leg.isNegligible {
            return 0
        }
        return travelSecondsByLeg[leg.key]
    }

    private func requestMissingLegs() {
        pendingDebounce = nil
        let missing = evaluateSelection().missingLegs
        guard !missing.isEmpty else { return }

        let keys = Set(missing.map { $0.key })
        if !inFlightLegs.isEmpty {
            guard !keys.isSubset(of: inFlightLegs) else { return }
            travelTimeProvider.cancel()
        }

        pendingTimeout?.cancel()
        requestToken += 1
        let token = requestToken
        inFlightLegs = keys

        let timeout = DispatchWorkItem { [weak self] in
            self?.handleTimeout(token: token)
        }
        pendingTimeout = timeout
        scheduler.schedule(after: travelTimeout, timeout)

        let locations = [missing[0].from] + missing.map { $0.to }
        travelTimeProvider.travelSeconds(between: locations) { [weak self] seconds in
            self?.handleTravelSeconds(seconds, legs: missing, token: token)
        }
    }

    private func handleTravelSeconds(_ seconds: [TimeInterval]?, legs: [Leg], token: Int) {
        guard token == requestToken, !inFlightLegs.isEmpty else { return }
        pendingTimeout?.cancel()
        pendingTimeout = nil
        inFlightLegs = []

        for (index, leg) in legs.enumerated() {
            if let value = seconds?[safe: index] {
                travelSecondsByLeg[leg.key] = value
            } else {
                unroutableLegs.insert(leg.key)
            }
        }
        refresh(requestMissing: false)
        settleResolutions()
    }

    private func handleTimeout(token: Int) {
        guard token == requestToken, !inFlightLegs.isEmpty else { return }
        pendingTimeout = nil
        unroutableLegs.formUnion(inFlightLegs)
        inFlightLegs = []
        requestToken += 1
        travelTimeProvider.cancel()
        settleResolutions()
    }

    private func text(for conflict: AddPlanScheduleConflict) -> String? {
        let message = conflict.message(localize: localize)
        return message.isEmpty ? nil : message
    }

    private func publish(_ text: String?) {
        guard text != warningText else { return }
        warningText = text
        onWarningTextChange?(text)
    }
}
