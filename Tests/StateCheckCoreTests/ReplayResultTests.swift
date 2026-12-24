import StateCheckFixtures
import Testing
@testable import StateCheckCore

/// Two replay gaps:
/// 1. `ReplayResult.isolation` surfaces the trial's `tearDown` report (`TrialOutcome.isolation`
///    carried over unchanged) so a `.notConfirmed` cannot hide behind a clean-looking verdict.
/// 2. `replay(_ trace:)` validates the trace's `expectation` before creating a system, like
///    `replay(simulationTrace:)` and `Trace(document:codec:)` already do.
@MainActor
struct ReplayResultTests {
    private let nonnegative = Specification<ScriptedState, ScriptedAction> {
        Invariant("nonnegative") { $0.value >= 0 }
    }
    private let notConfirmed = IsolationReport.notConfirmed(reason: "leftover work")

    // 1
    @Test func unconfirmedIsolationIsReportedWithoutChangingVerdictOrStopReason() async throws {
        let script = ScriptedSystem.Script(isolation: { _ in self.notConfirmed })

        // Violation: the verdict, stop reason and expectation match stay as they were.
        let violation = try await replay(
            Trace(
                steps: [TraceStep(action: ScriptedAction.decrement)],
                expectation: TraceExpectation(status: .violation, specificationID: "nonnegative", stepCount: 1)
            ),
            specification: nonnegative
        ) { ScriptedSystem(script: script) }
        #expect(violation.verdict == .violated("nonnegative"))
        #expect(violation.stopReason == .violation)
        #expect(violation.expectation == .reproduced)
        #expect(violation.isolation == notConfirmed)

        // A send error: the verdict stays `.systemError`.
        var failing = script
        failing.send[0] = .fail
        let errored = try await replay(
            Trace(steps: [TraceStep(action: ScriptedAction.increment)]), specification: nonnegative
        ) { ScriptedSystem(script: failing) }
        guard case .systemError(let info) = errored.verdict else {
            Issue.record("Expected a send failure, got \(errored.verdict)")
            return
        }
        #expect(info.phase == .send)
        #expect(errored.stopReason == .systemError)
        #expect(errored.isolation == notConfirmed)

        // A clean run: as before, an unconfirmed isolation turns a passed trial into
        // `.incomplete(isolationNotConfirmed)` with `.completed` (every step was sent and observed).
        let clean = try await replay(
            Trace(steps: [TraceStep(action: ScriptedAction.increment)]), specification: nonnegative
        ) { ScriptedSystem(script: script) }
        #expect(clean.verdict == .incomplete(.init(code: .isolationNotConfirmed)))
        #expect(clean.stopReason == .completed)
        #expect(clean.isolation == notConfirmed)
    }

    // 1
    @Test func confirmedIsolationIsReportedAndInvalidTracesReportNil() async throws {
        // A confirmed isolation carries `.isolated`.
        let isolated = try await replay(
            Trace(steps: [TraceStep(action: ScriptedAction.increment)]), specification: nonnegative
        ) { ScriptedSystem() }
        #expect(isolated.verdict == .passed)
        #expect(isolated.stopReason == .completed)
        #expect(isolated.isolation == .isolated)

        // No system was created, so `tearDown` was never called.
        let factory = ScriptedSystemFactory()
        var unknown = TraceStep(action: ScriptedAction.increment)
        unknown.kind = .init(rawValue: "unknown")
        let invalid = try await replay(
            Trace(steps: [unknown]), specification: nonnegative
        ) { try factory.makeSystem() }
        #expect(invalid.verdict == .invalidTrace(.init(code: .unknownStepKind, stepIndex: 0)))
        #expect(invalid.isolation == nil)
        #expect(factory.callCount == 0)
    }

    // 2
    @Test func invalidExpectationStopsBeforeTheFactory() async throws {
        let factory = ScriptedSystemFactory()
        let invalid: [(TraceExpectation, String)] = [
            (TraceExpectation(status: .passed, stepCount: -1), "stepCount below zero"),
            (TraceExpectation(status: .passed, stepCount: 2), "stepCount beyond the trace"),
            (TraceExpectation(status: .violation, stepCount: 1), "violation without a specificationID"),
        ]
        for (expectation, label) in invalid {
            let trace = Trace(steps: [TraceStep(action: ScriptedAction.increment)], expectation: expectation)
            let replayed = try await replay(trace, specification: nonnegative) { try factory.makeSystem() }
            #expect(replayed.verdict == .invalidTrace(.init(code: .malformedDocument)), "\(label): \(expectation)")
            #expect(replayed.stopReason == .invalidTrace)
            #expect(replayed.inputStepCount == 1)
            #expect(replayed.sentStepCount == 0)
            #expect(replayed.isolation == nil)
        }
        #expect(factory.callCount == 0)
    }

    // 2
    @Test func boundaryExpectationStepCountsRunTheTrial() async throws {
        let factory = ScriptedSystemFactory()

        // `stepCount == steps.count` runs normally.
        let atEnd = Trace(
            steps: [TraceStep(action: ScriptedAction.decrement)],
            expectation: TraceExpectation(status: .violation, specificationID: "nonnegative", stepCount: 1)
        )
        let replayed = try await replay(atEnd, specification: nonnegative) { try factory.makeSystem() }
        #expect(replayed.verdict == .violated("nonnegative"))
        #expect(replayed.expectation == .reproduced)
        #expect(replayed.isolation == .isolated)
        #expect(factory.callCount == 1)

        // `stepCount == 0` runs normally too: an initial-state violation of a zero-step trace
        // reproduces before any send.
        factory.script = { _ in ScriptedSystem.Script(initialState: ScriptedState(value: -1)) }
        let atStart = Trace<ScriptedAction>(
            steps: [],
            expectation: TraceExpectation(status: .violation, specificationID: "nonnegative", stepCount: 0)
        )
        let initial = try await replay(atStart, specification: nonnegative) { try factory.makeSystem() }
        #expect(initial.verdict == .violated("nonnegative"))
        #expect(initial.sentStepCount == 0)
        #expect(initial.expectation == .reproduced)
        #expect(factory.callCount == 2)
    }

    // 2, review: the expectation is checked before the step shape.
    @Test func expectationMismatchIsReportedBeforeABrokenStep() async throws {
        let factory = ScriptedSystemFactory()
        var unknown = TraceStep(action: ScriptedAction.increment)
        unknown.kind = .init(rawValue: "unknown")
        let trace = Trace(
            steps: [unknown],
            expectation: TraceExpectation(status: .violation, stepCount: 1)
        )
        let replayed = try await replay(trace, specification: nonnegative) { try factory.makeSystem() }
        #expect(replayed.verdict == .invalidTrace(.init(code: .malformedDocument)))
        #expect(replayed.sentStepCount == 0)
        #expect(replayed.isolation == nil)
        #expect(factory.callCount == 0)
    }

    // 1, review: `makeSystem` was never reached, or it threw, so `tearDown` was never called.
    @Test func throwingFactoryAndCancellationBeforeTheFactoryReportNilIsolation() async throws {
        let factory = ScriptedSystemFactory(failingCalls: [0])
        let trace = Trace(steps: [TraceStep(action: ScriptedAction.increment)])

        let thrown = try await replay(trace, specification: nonnegative) { try factory.makeSystem() }
        guard case .systemError(let info) = thrown.verdict else {
            Issue.record("Expected a factory failure, got \(thrown.verdict)")
            return
        }
        #expect(info.phase == .makeSystem)
        #expect(thrown.stopReason == .systemError)
        #expect(thrown.isolation == nil)
        #expect(factory.callCount == 1)

        let task = Task { @MainActor in
            try await replay(trace, specification: nonnegative) { try factory.makeSystem() }
        }
        task.cancel()
        let cancelled = try await task.value
        #expect(cancelled.verdict == .incomplete(.init(code: .cancelled)))
        #expect(cancelled.stopReason == .cancelled)
        #expect(cancelled.isolation == nil)
        #expect(factory.callCount == 1)
    }

    // 1, review: cancelled before any send, with an unconfirmed isolation.
    @Test func cancellationBeforeSendWithUnconfirmedIsolationKeepsCancelledStopReason() async throws {
        var script = ScriptedSystem.Script(isolation: { _ in self.notConfirmed })
        script.boundary[0] = [.custom { _, _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return .quiescent
        }]
        let replayed = try await replay(
            Trace(steps: [TraceStep(action: ScriptedAction.increment)]), specification: nonnegative
        ) { ScriptedSystem(script: script) }
        #expect(replayed.verdict == .incomplete(.init(code: .isolationNotConfirmed)))
        #expect(replayed.stopReason == .cancelled)
        #expect(replayed.sentStepCount == 0)
        #expect(replayed.isolation == notConfirmed)
    }

    // 1, review: every entry point carries the report.
    @Test func jsonAndChoicesEntriesCarryTheIsolationReport() async throws {
        // `replay(json:)`: a saved trace replayed on a system whose isolation is confirmed.
        let json = Array(
            #"{"format":"statecheck.trace","schemaVersion":1,"steps":[{"kind":"action","name":"add","payload":{"id":"A"}}]}"#.utf8
        )
        let replayed = try await replay(
            json: json, codec: TraceCodec<CartAction>.codable, specification: Cart.specification
        ) { Cart.makeSystem(.fixed) }
        #expect(replayed.verdict == .passed)
        #expect(replayed.stopReason == .completed)
        #expect(replayed.isolation == .isolated)

        // `replay(choices:)`: an unconfirmed isolation turns the passed trial incomplete.
        let generator = ActionGenerator<ScriptedState, ScriptedAction> {
            ActionKind("increment", action: .increment)
        }
        let choices = ChoiceSequence(
            values: [0], stepEnds: [1], metadata: .init(generatorFingerprint: generator.fingerprint)
        )
        let choicesReplay = try await replay(
            choices: choices, specification: nonnegative, actions: generator
        ) { ScriptedSystem(script: .init(isolation: { _ in self.notConfirmed })) }
        #expect(choicesReplay.verdict == .incomplete(.init(code: .isolationNotConfirmed)))
        #expect(choicesReplay.stopReason == .completed)
        #expect(choicesReplay.isolation == notConfirmed)
    }
}
