import Foundation
import Testing
import TRPFoundationKit
@testable import TRPCoreKit

private let evalBase = Date(timeIntervalSince1970: 1_800_000_000)

private func evalAt(_ minutes: Int) -> Date { evalBase.addingTimeInterval(TimeInterval(minutes * 60)) }

private let previousPoint = TRPLocation(lat: 41.00, lon: 29.00)
private let candidatePoint = TRPLocation(lat: 41.10, lon: 29.10)
private let nextPoint = TRPLocation(lat: 41.20, lon: 29.20)

private func evalSlot(_ id: String, _ startMin: Int, _ endMin: Int, coordinate: TRPLocation?) -> PlannedTimeSlot {
    PlannedTimeSlot(id: id, title: id, start: evalAt(startMin), end: evalAt(endMin), coordinate: coordinate)
}

private func evalLocalize(_ key: String) -> String { AddPlanLocalizationKeys.defaultValues[key] ?? key }

private final class FakeTravelTimeProvider: AddPlanTravelTimeProviding {
    var requests: [[TRPLocation]] = []
    var completions: [([TimeInterval]?) -> Void] = []
    var cancelCount = 0

    func travelSeconds(between locations: [TRPLocation], completion: @escaping ([TimeInterval]?) -> Void) {
        requests.append(locations)
        completions.append(completion)
    }

    func cancel() {
        cancelCount += 1
    }

    func complete(_ index: Int, with seconds: [TimeInterval]?) {
        completions[index](seconds)
    }
}

private final class FakeDelayScheduler: AddPlanDelayScheduling {
    struct Entry {
        let delay: TimeInterval
        let work: DispatchWorkItem
        var fired = false
    }

    var entries: [Entry] = []

    func schedule(after delay: TimeInterval, _ work: DispatchWorkItem) {
        entries.append(Entry(delay: delay, work: work))
    }

    func activeCount(delay: TimeInterval) -> Int {
        entries.filter { $0.delay == delay && !$0.fired && !$0.work.isCancelled }.count
    }

    func cancelledCount(delay: TimeInterval) -> Int {
        entries.filter { $0.delay == delay && $0.work.isCancelled }.count
    }

    func fire(delay: TimeInterval) {
        for index in entries.indices where entries[index].delay == delay && !entries[index].fired && !entries[index].work.isCancelled {
            entries[index].fired = true
            entries[index].work.perform()
        }
    }
}

private let debounce: TimeInterval = 1
private let timeout: TimeInterval = 10

private struct Harness {
    let provider = FakeTravelTimeProvider()
    let scheduler = FakeDelayScheduler()
    let evaluator: AddPlanScheduleWarningEvaluator
    let changes = ChangeLog()

    final class ChangeLog {
        var values: [String?] = []
    }

    init(coordinate: TRPLocation? = candidatePoint) {
        evaluator = AddPlanScheduleWarningEvaluator(coordinate: coordinate,
                                                    travelTimeProvider: provider,
                                                    travelTimeout: timeout,
                                                    debounceInterval: debounce,
                                                    scheduler: scheduler,
                                                    localize: evalLocalize)
        let log = changes
        evaluator.onWarningTextChange = { log.values.append($0) }
    }
}

private let daySlots = [
    evalSlot("prev", 0, 60, coordinate: previousPoint),
    evalSlot("next", 100, 160, coordinate: nextPoint)
]

@Suite("Add Plan Schedule Warning Evaluator Tests")
struct AddPlanScheduleWarningEvaluatorTests {

    @Test func overlapIsPublishedSynchronouslyWithoutRequestingTravel() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(30), end: evalAt(70), daySlots: daySlots)
        #expect(h.evaluator.warningText?.contains("prev") == true)
        #expect(h.provider.requests.isEmpty)
        #expect(h.scheduler.entries.isEmpty)
    }

    @Test func travelIsNotRequestedUntilTheDebounceFires() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        #expect(h.provider.requests.isEmpty)
        #expect(h.evaluator.warningText == nil)
        #expect(h.scheduler.activeCount(delay: debounce) == 1)
    }

    @Test func firedDebounceRequestsFromFirstMissingLegThroughTheTos() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        h.scheduler.fire(delay: debounce)
        #expect(h.provider.requests.count == 1)
        let locations = h.provider.requests[0]
        #expect(locations.count == 3)
        #expect(locations[0].lat == previousPoint.lat && locations[0].lon == previousPoint.lon)
        #expect(locations[1].lat == candidatePoint.lat && locations[1].lon == candidatePoint.lon)
        #expect(locations[2].lat == nextPoint.lat && locations[2].lon == nextPoint.lon)
    }

    @Test func travelLongerThanTheGapPublishesTheTravelSentence() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        h.scheduler.fire(delay: debounce)
        h.provider.complete(0, with: [600, 60])
        let text = h.evaluator.warningText
        #expect(text?.contains("10 min") == true)
        #expect(text?.contains("prev") == true)
        #expect(text?.contains("next") == false)
        #expect(h.changes.values.last ?? nil == text)
    }

    @Test func travelWithinTheGapPublishesNothing() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        h.scheduler.fire(delay: debounce)
        h.provider.complete(0, with: [300, 300])
        #expect(h.evaluator.warningText == nil)
        #expect(h.changes.values.isEmpty)
    }

    @Test func severalEvaluationsBeforeTheDebounceRequestOnlyTheLastSelection() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        h.evaluator.evaluate(start: evalAt(66), end: evalAt(96), daySlots: daySlots)
        h.evaluator.evaluate(start: evalAt(67), end: evalAt(97), daySlots: daySlots)
        #expect(h.scheduler.cancelledCount(delay: debounce) == 2)
        #expect(h.scheduler.activeCount(delay: debounce) == 1)
        h.scheduler.fire(delay: debounce)
        #expect(h.provider.requests.count == 1)
        h.provider.complete(0, with: [3600, 3600])
        #expect(h.evaluator.warningText?.contains("7 min") == true)
    }

    @Test func newerRequestCancelsTheProviderAndLateOlderResultIsIgnored() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        h.scheduler.fire(delay: debounce)
        #expect(h.provider.requests.count == 1)

        h.evaluator.evaluate(start: evalAt(170), end: evalAt(200), daySlots: daySlots)
        h.scheduler.fire(delay: debounce)
        #expect(h.provider.cancelCount == 1)
        #expect(h.provider.requests.count == 2)

        h.provider.complete(0, with: [3600, 3600])
        #expect(h.evaluator.warningText == nil)

        h.provider.complete(1, with: [3600])
        #expect(h.evaluator.warningText?.contains("next") == true)

        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        #expect(h.evaluator.warningText == nil)
        #expect(h.scheduler.activeCount(delay: debounce) == 1)
    }

    @Test func resolvedPairsAreCachedAndPublishImmediately() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        h.scheduler.fire(delay: debounce)
        h.provider.complete(0, with: [3600, 3600])
        let entriesBefore = h.scheduler.entries.count

        h.evaluator.evaluate(start: evalAt(62), end: evalAt(92), daySlots: daySlots)
        #expect(h.evaluator.warningText?.contains("2 min") == true)
        #expect(h.provider.requests.count == 1)
        #expect(h.scheduler.entries.count == entriesBefore)
    }

    @Test func incompleteSelectionHidesTheWarning() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(30), end: evalAt(70), daySlots: daySlots)
        #expect(h.evaluator.warningText != nil)
        h.evaluator.evaluate(start: nil, end: evalAt(70), daySlots: daySlots)
        #expect(h.evaluator.warningText == nil)
        h.evaluator.evaluate(start: evalAt(30), end: evalAt(70), daySlots: daySlots)
        h.evaluator.evaluate(start: evalAt(30), end: nil, daySlots: daySlots)
        #expect(h.evaluator.warningText == nil)
    }

    @Test func clearHidesTheWarningAndDropsThePendingDebounce() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(30), end: evalAt(70), daySlots: daySlots)
        h.evaluator.clear()
        #expect(h.evaluator.warningText == nil)
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        h.evaluator.clear()
        #expect(h.scheduler.activeCount(delay: debounce) == 0)
        h.scheduler.fire(delay: debounce)
        #expect(h.provider.requests.isEmpty)
    }

    @Test func providerFailurePublishesNothingAndCachesNothing() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        h.scheduler.fire(delay: debounce)
        h.provider.complete(0, with: nil)
        #expect(h.evaluator.warningText == nil)

        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        #expect(h.scheduler.activeCount(delay: debounce) == 1)
        h.scheduler.fire(delay: debounce)
        #expect(h.provider.requests.count == 2)
    }

    @Test func timeoutCancelsTheProviderAndIgnoresTheLateResult() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        h.scheduler.fire(delay: debounce)
        h.scheduler.fire(delay: timeout)
        #expect(h.provider.cancelCount == 1)
        #expect(h.evaluator.warningText == nil)
        h.provider.complete(0, with: [3600, 3600])
        #expect(h.evaluator.warningText == nil)
    }

    @Test func resultBeforeTheTimeoutCancelsTheTimeoutWork() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        h.scheduler.fire(delay: debounce)
        h.provider.complete(0, with: [60, 60])
        #expect(h.scheduler.activeCount(delay: timeout) == 0)
        h.scheduler.fire(delay: timeout)
        #expect(h.provider.cancelCount == 0)
    }

    @Test func missingCandidateCoordinateNeverRequestsTravel() {
        let h = Harness(coordinate: nil)
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        #expect(h.scheduler.entries.isEmpty)
        #expect(h.provider.requests.isEmpty)
    }

    @Test func zeroCandidateCoordinateNeverRequestsTravel() {
        let h = Harness(coordinate: TRPLocation(lat: 0, lon: 0))
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        #expect(h.scheduler.entries.isEmpty)
        #expect(h.provider.requests.isEmpty)
    }

    @Test func neighboursWithoutCoordinatesNeverRequestTravel() {
        let h = Harness()
        let slots = [evalSlot("prev", 0, 60, coordinate: nil), evalSlot("next", 100, 160, coordinate: nil)]
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: slots)
        #expect(h.scheduler.entries.isEmpty)
        #expect(h.evaluator.warningText == nil)
    }

    @Test func negligibleDistanceLegIsNotRequestedAndCountsAsZeroSeconds() {
        let h = Harness()
        let nearby = TRPLocation(lat: candidatePoint.lat + 0.0001, lon: candidatePoint.lon)
        let slots = [evalSlot("prev", 0, 60, coordinate: nearby), evalSlot("next", 100, 160, coordinate: nextPoint)]
        h.evaluator.evaluate(start: evalAt(60), end: evalAt(95), daySlots: slots)
        h.scheduler.fire(delay: debounce)
        #expect(h.provider.requests.count == 1)
        let locations = h.provider.requests[0]
        #expect(locations.count == 2)
        #expect(locations[0].lat == candidatePoint.lat && locations[1].lat == nextPoint.lat)
        h.provider.complete(0, with: [60])
        #expect(h.evaluator.warningText == nil)
    }

    @Test func onlyNegligibleLegsMeansNoRequestAtAll() {
        let h = Harness()
        let nearby = TRPLocation(lat: candidatePoint.lat + 0.0001, lon: candidatePoint.lon)
        let slots = [evalSlot("prev", 0, 60, coordinate: nearby)]
        h.evaluator.evaluate(start: evalAt(60), end: evalAt(95), daySlots: slots)
        #expect(h.scheduler.entries.isEmpty)
        #expect(h.evaluator.warningText == nil)
    }

    @Test func textChangeCallbackFiresOnlyWhenTheTextChanges() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(30), end: evalAt(70), daySlots: daySlots)
        h.evaluator.evaluate(start: evalAt(30), end: evalAt(70), daySlots: daySlots)
        #expect(h.changes.values.count == 1)
        h.evaluator.evaluate(start: evalAt(90), end: evalAt(120), daySlots: daySlots)
        #expect(h.changes.values.count == 2)
        h.evaluator.clear()
        #expect(h.changes.values.count == 3)
        h.evaluator.clear()
        #expect(h.changes.values.count == 3)
        #expect(h.changes.values.last! == nil)
    }

    private func decide(_ h: Harness, _ gate: AddPlanScheduleConfirmGate? = nil, into decisions: ResolveLog) {
        let gate = gate ?? decisions.gate
        gate.confirm(resolveWarningText: { h.evaluator.resolveWarningText(completion: $0) },
                     completion: { decisions.values.append($0) })
    }

    @Test func settledOverlapResolvesSynchronouslyToTheCardTextAndAsks() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(30), end: evalAt(70), daySlots: daySlots)
        let log = ResolveLog()
        decide(h, into: log)
        #expect(h.evaluator.warningText != nil)
        #expect(log.values == [.ask(message: h.evaluator.warningText!)])
        #expect(h.provider.requests.isEmpty)
    }

    @Test func issueFreeSelectionResolvesToAddWithoutResolvingCallbacks() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: [])
        let gate = AddPlanScheduleConfirmGate()
        var resolvingCalls = 0
        gate.onResolvingChange = { _ in resolvingCalls += 1 }
        let log = ResolveLog()
        decide(h, gate, into: log)
        #expect(log.values == [.add])
        #expect(resolvingCalls == 0)
    }

    @Test func pendingTravelIsRequestedAtOnceWithoutFiringTheDebounceAndAsksWithTheTravelSentence() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        #expect(h.provider.requests.isEmpty)
        let gate = AddPlanScheduleConfirmGate()
        var resolving: [Bool] = []
        gate.onResolvingChange = { resolving.append($0) }
        let log = ResolveLog()
        decide(h, gate, into: log)

        #expect(h.provider.requests.count == 1)
        #expect(h.scheduler.activeCount(delay: debounce) == 0)
        #expect(log.values.isEmpty)
        #expect(resolving == [true])

        h.provider.complete(0, with: [600, 60])
        let text = h.evaluator.warningText
        #expect(text?.contains("10 min") == true)
        #expect(log.values == [.ask(message: text!)])
        #expect(resolving == [true, false])
    }

    @Test func resolveWhileARequestIsInFlightDoesNotIssueASecondRequest() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        h.scheduler.fire(delay: debounce)
        #expect(h.provider.requests.count == 1)
        let log = ResolveLog()
        decide(h, into: log)
        #expect(h.provider.requests.count == 1)
        #expect(h.provider.cancelCount == 0)
        h.provider.complete(0, with: [600, 60])
        #expect(log.values == [.ask(message: h.evaluator.warningText!)])
    }

    @Test func pendingTravelWithinTheGapResolvesToAdd() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        let log = ResolveLog()
        decide(h, into: log)
        h.provider.complete(0, with: [300, 300])
        #expect(log.values == [.add])
    }

    @Test func providerFailureWhileResolvingCountsAsNoIssue() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        let log = ResolveLog()
        decide(h, into: log)
        h.provider.complete(0, with: nil)
        #expect(log.values == [.add])
    }

    @Test func shortProviderResultWhileResolvingCountsAsNoIssueForTheMissingLeg() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        let log = ResolveLog()
        decide(h, into: log)
        h.provider.complete(0, with: [])
        #expect(log.values == [.add])
    }

    @Test func timeoutWhileResolvingCountsAsNoIssue() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        let log = ResolveLog()
        decide(h, into: log)
        h.scheduler.fire(delay: timeout)
        #expect(log.values == [.add])
        #expect(h.provider.cancelCount == 1)
    }

    @Test func missingCandidateCoordinateResolvesToAddWithoutRequestingTravel() {
        let h = Harness(coordinate: nil)
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        let log = ResolveLog()
        decide(h, into: log)
        #expect(log.values == [.add])
        #expect(h.provider.requests.isEmpty)
    }

    @Test func neighboursWithoutCoordinatesResolveToAdd() {
        let h = Harness()
        let slots = [evalSlot("prev", 0, 60, coordinate: nil), evalSlot("next", 100, 160, coordinate: nil)]
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: slots)
        let log = ResolveLog()
        decide(h, into: log)
        #expect(log.values == [.add])
        #expect(h.provider.requests.isEmpty)
    }

    @Test func rangesTouchingTheNeighboursProduceNoOverlapText() {
        let h = Harness(coordinate: nil)
        h.evaluator.evaluate(start: evalAt(60), end: evalAt(100), daySlots: daySlots)
        #expect(h.evaluator.warningText == nil)
        let log = ResolveLog()
        decide(h, into: log)
        #expect(log.values == [.add])
    }

    @Test func allPendingResolveCallbacksAreFlushedOnce() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        var results: [String?] = []
        h.evaluator.resolveWarningText { results.append($0) }
        h.evaluator.resolveWarningText { results.append($0) }
        #expect(h.provider.requests.count == 1)
        h.provider.complete(0, with: [600, 60])
        #expect(results.count == 2)
        #expect(results[0] == h.evaluator.warningText)
        #expect(results[1] == h.evaluator.warningText)
        h.evaluator.evaluate(start: evalAt(30), end: evalAt(70), daySlots: daySlots)
        #expect(results.count == 2)
    }

    @Test func clearDuringAPendingResolveCompletesWithNil() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        var results: [String?] = []
        var completed = 0
        h.evaluator.resolveWarningText { results.append($0); completed += 1 }
        h.evaluator.clear()
        #expect(completed == 1)
        #expect(results[0] == nil)
    }

    @Test func evaluateDuringAPendingResolveSettlesAgainstTheNewSelection() {
        let h = Harness()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: daySlots)
        var results: [String?] = []
        h.evaluator.resolveWarningText { results.append($0) }
        h.evaluator.evaluate(start: evalAt(30), end: evalAt(70), daySlots: daySlots)
        #expect(results.count == 1)
        #expect(results[0] == h.evaluator.warningText)
        #expect(results[0]?.contains("prev") == true)
    }

    @Test func gateReleasesAfterQuestionClosedAndNewIssueFreeSelectionAdds() {
        let h = Harness()
        let gate = AddPlanScheduleConfirmGate()
        let log = ResolveLog()
        h.evaluator.evaluate(start: evalAt(30), end: evalAt(70), daySlots: daySlots)
        decide(h, gate, into: log)
        gate.questionClosed()
        h.evaluator.evaluate(start: evalAt(65), end: evalAt(95), daySlots: [])
        decide(h, gate, into: log)
        #expect(log.values.count == 2)
        #expect(log.values[1] == .add)
    }
}

private final class ResolveLog {
    let gate = AddPlanScheduleConfirmGate()
    var values: [AddPlanScheduleConfirmGate.Decision] = []
}
