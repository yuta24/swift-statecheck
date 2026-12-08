import StateCheckCore
@testable import StateCheckSimulationProbe
import Testing

@Suite(.timeLimit(.minutes(1))) @MainActor
struct SimulationProbeTests {
    private typealias Step = TraceStep<ProbeSystem.Action>
    private let start = TraceStep(action: ProbeSystem.Action.start(input: 7))
    private let emptySpecification = Specification<ProbeSystem.State, ProbeSystem.Action> {}
    private let later = SimulationInstant(tick: 10)!
    private let otherID = SimulationEventID(effectID: 9, ordinal: 1)!

    private func completion(
        id: SimulationEventID = ProbeSystem.requestID, endpoint: String = ProbeSystem.endpoint,
        algorithm: String = "probe", profile: String = "byte", token: [UInt8] = [7],
        outcome: SimulationOutcome = ProbeSystem.outcome, at: SimulationInstant = .zero
    ) -> SimulationEvent {
        .dependencyCompletion(
            requestID: id, endpoint: endpoint, inputMatch: .init(algorithm: algorithm, profile: profile, token: token),
            outcome: outcome, at: at
        )
    }

    @MainActor
    private final class EvaluationLog {
        var order: [String] = []
        var transitions: [Transition<ProbeSystem.State, ProbeSystem.Action>] = []
    }

    @Test func mixedTraceObservesMetadataAndSpecificationsInOrder() async throws {
        let system = ProbeSystem()
        let log = EvaluationLog()
        let specification = Specification<ProbeSystem.State, ProbeSystem.Action> {
            Contract("transition", transition: { transition in
                log.order.append("transition")
                log.transitions.append(transition)
                return .satisfied
            })
            Invariant("first") { _ in
                log.order.append("first")
                return true
            }
            Contract("action") { _, _, _ in
                log.order.append("action")
                return .satisfied
            }
            Invariant("second") { _ in
                log.order.append("second")
                return true
            }
            Contract("pattern", when: { action -> Int? in
                log.order.append("match")
                guard case .start(let input) = action else { return nil }
                return input
            }) { _, input, after in
                log.order.append("pattern")
                return after.pendingInput == input
            }
        }
        let event = completion()
        let trace = Trace(
            steps: [Step(action: .start(input: 7), kindName: "start"), Step(event: event)],
            expectation: .init(status: .passed, stepCount: 2)
        )
        let result = try await replay(simulationTrace: trace, specification: specification) { system }

        #expect(result.verdict == .passed)
        #expect(result.expectation == .reproduced)
        #expect(result.inputStepCount == 2)
        #expect(result.sentStepCount == 2)
        #expect(result.observedStepCount == 2)
        #expect(result.steps == [start, Step(event: event)])
        #expect(result.steps.map(\.kind) == [.action, .dependencyCompletion])
        #expect(result.coverage.steps == 2)
        #expect(result.lastObservedState == .init(pendingInput: nil, completedInput: 7))
        #expect(system.sentActions == [.start(input: 7)])
        #expect(system.appliedEvents == [event])
        #expect(system.boundaryNotifications == [.quiescent, .parkedOnControlledWaits, .quiescent])
        #expect(system.tearDownEnds == [.init(reason: .completed, interruptedOperation: nil, lastObservedStepCount: 2)])
        #expect(system.operations == [
            .notifyBoundary, .recheckBoundary, .snapshot, .readSimulationBoundary,
            .send(.start(input: 7)), .notifyBoundary, .recheckBoundary, .snapshot, .readSimulationBoundary,
            .reserve(event), .internalResponse(7), .notifyBoundary, .recheckBoundary, .snapshot, .readSimulationBoundary,
            .tearDown,
        ])

        #expect(log.order == [
            "first", "second",
            "first", "second", "transition", "action", "match", "pattern",
            "first", "second", "transition",
        ])
        #expect(result.coverage.specifications["action"]?.notApplicable == 1)
        #expect(result.coverage.specifications["pattern"]?.notApplicable == 1)
        try #require(log.transitions.count == 2)
        let action = log.transitions[0]
        let applied = log.transitions[1]
        let actionMetadata = try #require(action.simulation)
        let appliedMetadata = try #require(applied.simulation)
        let id = ProbeSystem.requestID
        let endpoint = ProbeSystem.endpoint
        let initial = SimulationBoundary(now: .zero, requests: [], timers: [], latestIssuedID: nil, latestByEndpoint: [:])
        let pending = SimulationBoundary(
            now: .zero,
            requests: [.init(id: id, endpoint: endpoint, inputMatch: ProbeSystem.inputMatch(7), outcomes: [ProbeSystem.outcome])],
            timers: [], latestIssuedID: id, latestByEndpoint: [endpoint: .init(id: id, succeeded: false)]
        )
        let completed = SimulationBoundary(
            now: .zero, requests: [], timers: [], latestIssuedID: id, latestByEndpoint: [endpoint: .init(id: id, succeeded: true)]
        )
        #expect(action.action == .start(input: 7))
        #expect(action.stepIndex == 0)
        #expect(actionMetadata.before == initial)
        #expect(actionMetadata.after == pending)
        #expect(actionMetadata.event == nil)
        #expect(applied.action == nil)
        #expect(applied.stepIndex == 1)
        #expect(applied.before.pendingInput == 7)
        #expect(applied.after.completedInput == 7)
        #expect(appliedMetadata.before == pending)
        #expect(appliedMetadata.after == completed)
        #expect(appliedMetadata.event == event)
    }

    @Test func advancingTimeThenWakingATimer() async throws {
        let timer = SimulationBoundary.Timer(id: ProbeSystem.timerID, deadline: ProbeSystem.deadline)
        let system = ProbeSystem(timers: [timer])
        let log = EvaluationLog()
        let specification = Specification<ProbeSystem.State, ProbeSystem.Action> {
            Contract("clock", transition: { transition in
                log.transitions.append(transition)
                return .satisfied
            })
        }
        let advance = SimulationEvent.advanceTime(from: .zero, to: timer.deadline)
        let wake = SimulationEvent.timerWake(timerID: timer.id, deadline: timer.deadline, at: timer.deadline)
        let result = try await replay(simulationTrace: Trace(steps: [Step(event: advance), Step(event: wake)]),
                                      specification: specification) { system }

        #expect(result.verdict == .passed)
        #expect(result.sentStepCount == 2)
        #expect(result.observedStepCount == 2)
        #expect(system.sentActions.isEmpty)
        #expect(system.appliedEvents == [advance, wake])
        #expect(result.lastObservedState?.wokenTimers == [timer.id])
        #expect(system.tearDownEnds.count == 1)
        try #require(log.transitions.count == 2)
        let advancing = try #require(log.transitions[0].simulation)
        let waking = try #require(log.transitions[1].simulation)
        #expect(advancing.before.now == .zero)
        #expect(advancing.before.timers == [timer])
        #expect(advancing.after.now == timer.deadline)
        #expect(advancing.after.timers == [timer])
        #expect(waking.before == advancing.after)
        #expect(waking.after.now == timer.deadline)
        #expect(waking.after.timers.isEmpty)
    }

    @Test func externalSendRejectsAnInternalResponseBeforeChangingState() async throws {
        let system = ProbeSystem()
        let response = Step(action: .internalResponse(input: 7))
        let result = try await replay(simulationTrace: Trace(steps: [start, response]), specification: emptySpecification) {
            system
        }
        expectSystemError(result.verdict, phase: .send, at: 1, error: ProbeSystem.ProbeError.self)
        #expect(result.sentStepCount == 2)
        #expect(result.observedStepCount == 1)
        #expect(result.lastObservedState?.completedInput == nil)
        let state = system.snapshot()
        #expect(state.pendingInput == 7)
        #expect(state.completedInput == nil)
        #expect(!system.operations.contains(.internalResponse(7)))
        #expect(system.tearDownEnds.count == 1)
    }

    @Test func ordinaryReplayDoesNotReadSimulationMetadata() async throws {
        let system = ProbeSystem()
        let log = EvaluationLog()
        let specification = Specification<ProbeSystem.State, ProbeSystem.Action> {
            Contract("transition", transition: { transition in
                log.transitions.append(transition)
                return .satisfied
            })
        }
        let result = try await replay(Trace(steps: [start]), specification: specification) { system }
        #expect(result.verdict == .passed)
        #expect(system.simulationBoundaryReads == 0)
        try #require(log.transitions.count == 1)
        #expect(log.transitions[0].simulation == nil)
    }

    enum InvalidShape: CaseIterable {
        case unknown, wrongEventKind, missingEvent, missingAction, eventWithAction, eventWithName, actionWithEvent
    }

    @Test(arguments: InvalidShape.allCases)
    func invalidStepsAreRejectedBeforeFactory(shape: InvalidShape) async throws {
        var step = Step(event: completion())
        var code = InvalidTraceReason.Code.malformedDocument
        switch shape {
        case .unknown:
            step.kind = .init(rawValue: "probe.unknown")
            code = .unknownStepKind
        case .wrongEventKind:
            step.kind = .timerWake
        case .missingEvent:
            step = start
            step.kind = .dependencyCompletion
            step.action = nil
        case .missingAction:
            step = start
            step.action = nil
        case .eventWithAction:
            step.action = .start(input: 7)
        case .eventWithName:
            step.kindName = "completion"
        case .actionWithEvent:
            step.kind = .action
            step.action = .start(input: 7)
        }
        try await expectRejection(Trace(steps: [start, step]), code: code, at: 1)
    }

    @Test(arguments: [
        TraceExpectation(status: .passed, stepCount: -1),
        TraceExpectation(status: .passed, stepCount: 2),
        TraceExpectation(status: .violation, stepCount: 1),
    ])
    func invalidExpectationsAreRejectedBeforeFactory(expectation: TraceExpectation) async throws {
        var malformedStep = start
        malformedStep.kind = .init(rawValue: "unknown")
        try await expectRejection(Trace(steps: [malformedStep], expectation: expectation), code: .malformedDocument, at: nil)
    }

    @Test func invalidConfigurationThrowsBeforeTraceValidation() async {
        var malformedStep = start
        malformedStep.kind = .init(rawValue: "unknown")
        do {
            _ = try await replay(
                simulationTrace: Trace(steps: [malformedStep]), specification: emptySpecification,
                observationBudget: .init(wallClock: .nanoseconds(-1))
            ) {
                Issue.record("Unexpected factory")
                return ProbeSystem()
            }
            Issue.record("Expected a configuration error")
        } catch {
            guard case .invalidBudget("observationBudget.wallClock") = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }
    }

    @Test(arguments: [false, true])
    func ordinaryReplayRejectsEventsEvenWhenDisguised(asAction: Bool) async throws {
        var step = Step(event: completion())
        if asAction {
            step.kind = .action
            step.action = .start(input: 7)
        }
        try await expectRejection(
            Trace(steps: [start, step]), code: asAction ? .malformedDocument : .unknownStepKind, at: 1, ordinary: true
        )
    }

    private func expectRejection(
        _ trace: Trace<ProbeSystem.Action>, code: InvalidTraceReason.Code, at index: Int?, ordinary: Bool = false
    ) async throws {
        var factoryCalls = 0
        let factory: @MainActor () async throws -> ProbeSystem = {
            factoryCalls += 1
            return ProbeSystem()
        }
        let result: ReplayResult<ProbeSystem.State, ProbeSystem.Action>
        if ordinary {
            result = try await replay(trace, specification: emptySpecification, makeSystem: factory)
        } else {
            result = try await replay(simulationTrace: trace, specification: emptySpecification, makeSystem: factory)
        }
        expectInvalidTrace(result.verdict, code: code, at: index)
        #expect(result.stopReason == .invalidTrace)
        #expect(result.inputStepCount == trace.steps.count)
        #expect(result.sentStepCount == 0)
        #expect(result.observedStepCount == 0)
        #expect(result.coverage.trials == 0)
        #expect(result.coverage.steps == 0)
        #expect(result.lastObservedState == nil)
        #expect(factoryCalls == 0)
    }

    enum RequestMismatch: CaseIterable {
        case id, endpoint, algorithm, profile, token, outcomeKind, outcomeID, version, time, endpointAndToken
    }

    @Test(arguments: RequestMismatch.allCases)
    func requestMismatchPreservesTheObservedPrefix(mismatch: RequestMismatch) async throws {
        let event: SimulationEvent
        let code: InvalidTraceReason.Code
        switch mismatch {
        case .id:
            (event, code) = (completion(id: otherID), .eventNotPending)
        case .endpoint:
            (event, code) = (completion(endpoint: "wrong"), .eventEndpointMismatch)
        case .algorithm:
            (event, code) = (completion(algorithm: "other"), .eventInputProfileMismatch)
        case .profile:
            (event, code) = (completion(profile: "other"), .eventInputProfileMismatch)
        case .token:
            (event, code) = (completion(token: [8]), .eventInputMismatch)
        case .outcomeKind:
            (event, code) = (completion(outcome: .init(kind: .failure, id: "ok", catalogVersion: 1)!), .eventOutcomeUnavailable)
        case .outcomeID:
            (event, code) = (completion(outcome: .init(kind: .success, id: "other", catalogVersion: 1)!), .eventOutcomeUnavailable)
        case .version:
            (event, code) = (completion(outcome: .init(kind: .success, id: "ok", catalogVersion: 2)!), .eventOutcomeUnavailable)
        case .time:
            (event, code) = (completion(at: later), .virtualTimeMismatch)
        case .endpointAndToken:
            (event, code) = (completion(endpoint: "wrong", token: [8]), .eventEndpointMismatch)
        }
        try await expectMismatch(event, code: code, system: ProbeSystem())
    }

    enum ClockMismatch: CaseIterable {
        case timerID, deadline, notDue, wakeTime, wrongOrigin, skipDeadline, dueTimer, noTimer
    }

    @Test(arguments: ClockMismatch.allCases)
    func clockMismatchPreservesTheObservedPrefix(mismatch: ClockMismatch) async throws {
        let timer = SimulationBoundary.Timer(id: ProbeSystem.timerID, deadline: ProbeSystem.deadline)
        let next = SimulationBoundary.Timer(id: otherID, deadline: later)
        let advance = Step(event: .advanceTime(from: .zero, to: timer.deadline))
        var prefix: [Step] = [start]
        var timers = [timer, next]
        var code = InvalidTraceReason.Code.virtualTimeMismatch
        let event: SimulationEvent
        switch mismatch {
        case .timerID:
            code = .eventNotPending
            event = .timerWake(timerID: ProbeSystem.requestID, deadline: timer.deadline, at: .zero)
        case .deadline:
            prefix.append(advance)
            event = .timerWake(timerID: timer.id, deadline: .zero, at: timer.deadline)
        case .notDue:
            event = .timerWake(timerID: timer.id, deadline: timer.deadline, at: .zero)
        case .wakeTime:
            prefix.append(advance)
            event = .timerWake(timerID: timer.id, deadline: timer.deadline, at: later)
        case .wrongOrigin:
            event = .advanceTime(from: later, to: timer.deadline)
        case .skipDeadline:
            event = .advanceTime(from: .zero, to: later)
        case .dueTimer:
            prefix.append(advance)
            event = .advanceTime(from: timer.deadline, to: later)
        case .noTimer:
            timers = []
            event = .advanceTime(from: .zero, to: timer.deadline)
        }
        try await expectMismatch(event, code: code, system: ProbeSystem(timers: timers), prefix: prefix)
    }

    private func expectMismatch(
        _ event: SimulationEvent, code: InvalidTraceReason.Code, system: ProbeSystem, prefix: [Step]? = nil
    ) async throws {
        let prefix = prefix ?? [start]
        let trace = Trace(steps: prefix + [Step(event: event), Step(action: .start(input: 8))])
        let result = try await replay(simulationTrace: trace, specification: emptySpecification) { system }
        expectInvalidTrace(result.verdict, code: code, at: prefix.count)
        #expect(result.stopReason == .invalidTrace)
        #expect(result.inputStepCount == trace.steps.count)
        #expect(result.sentStepCount == prefix.count)
        #expect(result.observedStepCount == prefix.count)
        #expect(result.coverage.steps == prefix.count)
        #expect(result.steps == prefix)
        #expect(system.sentActions == [.start(input: 7)])
        #expect(system.appliedEvents == prefix.compactMap(\.event))
        #expect(!system.operations.contains(.reserve(event)))
        #expect(system.tearDownEnds == [.init(
            reason: .completed, interruptedOperation: nil, lastObservedStepCount: prefix.count
        )])
    }

    @Test func c2CancellationWinsOverAnEventMismatch() async throws {
        let event = completion(id: otherID)
        let trace = Trace(steps: [start, Step(event: event)])
        let system = ProbeSystem()
        let specification = Specification<ProbeSystem.State, ProbeSystem.Action> {
            Contract("cancel after action") { _, _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return .satisfied
            }
        }
        let result = try await Task { @MainActor in
            try await replay(simulationTrace: trace, specification: specification) { system }
        }.value

        #expect(result.verdict == .incomplete(.init(code: .cancelled)))
        #expect(result.steps == [start])
        #expect(result.sentStepCount == 1)
        #expect(result.observedStepCount == 1)
        #expect(!system.operations.contains(.reserve(event)))
        #expect(system.tearDownEnds == [.init(reason: .cancelled, interruptedOperation: nil, lastObservedStepCount: 1)])
    }

    @Test func cancellationErrorFromEventCountsAsFailedApplication() async throws {
        let event = completion()
        let trace = Trace(steps: [start, Step(event: event), start])
        let system = ProbeSystem()
        system.onApply = {
            withUnsafeCurrentTask { $0?.cancel() }
            throw CancellationError()
        }
        let specification = emptySpecification
        let result = try await Task { @MainActor in
            try await replay(simulationTrace: trace, specification: specification) { system }
        }.value

        expectSystemError(result.verdict, phase: .send, at: 1, error: CancellationError.self)
        #expect(result.sentStepCount == 2)
        #expect(result.observedStepCount == 1)
        #expect(result.coverage.steps == 2)
        #expect(result.steps == [start, Step(event: event)])
        #expect(system.sentActions == [.start(input: 7)])
        #expect(system.operations.contains(.reserve(event)))
        #expect(system.appliedEvents.isEmpty)
        #expect(system.tearDownEnds == [.init(
            reason: .systemError, interruptedOperation: .send(stepIndex: 1), lastObservedStepCount: 1
        )])
    }

    @Test(arguments: [false, true], [false, true])
    func fixedTerminalDiagnosticWinsAtC3(afterEvent: Bool, systemError: Bool) async throws {
        let timer = SimulationBoundary.Timer(id: ProbeSystem.timerID, deadline: ProbeSystem.deadline)
        let event = SimulationEvent.advanceTime(from: .zero, to: timer.deadline)
        let system = ProbeSystem(timers: [timer])
        let reason = NotQuiescentReason(code: .init(rawValue: "probe.fixed"), detail: "fixed failure")
        let diagnostic: SimulationTerminalDiagnostic =
            systemError ? .systemError(ProbeSystem.ProbeError.unexpectedCompletion) : .notQuiescent(reason)
        if afterEvent {
            system.onApply = { [weak system] in system?.fixedDiagnostic = diagnostic }
        } else {
            system.fixedDiagnostic = diagnostic
        }
        system.boundaryHint = { _ in .notQuiescent(.init(code: .observationBudgetExceeded)) }

        let log = EvaluationLog()
        let specification = Specification<ProbeSystem.State, ProbeSystem.Action> {
            Invariant("invariant") { _ in
                log.order.append("invariant")
                return true
            }
            Contract("contract", transition: { _ in
                log.order.append("contract")
                return .satisfied
            })
        }
        let trace = Trace(steps: [Step(event: event), start])
        let result = try await replay(
            simulationTrace: trace, specification: specification, observationBudget: .init(wallClock: .zero)
        ) { system }

        if systemError {
            expectSystemError(
                result.verdict, phase: afterEvent ? .send : .makeSystem, at: afterEvent ? 0 : nil,
                error: ProbeSystem.ProbeError.self
            )
        } else {
            #expect(result.verdict == .notQuiescent(reason))
        }
        #expect(!result.isTimingDependent)
        #expect(result.sentStepCount == (afterEvent ? 1 : 0))
        #expect(result.observedStepCount == 0)
        #expect(system.snapshotCount == (afterEvent ? 1 : 0))
        #expect(system.simulationBoundaryReads == (afterEvent ? 1 : 0))
        #expect(log.order == (afterEvent ? ["invariant"] : []))
        #expect(system.tearDownEnds == [.init(
            reason: systemError ? .systemError : .notQuiescent,
            interruptedOperation: .awaitBoundary(stepCount: afterEvent ? 1 : 0),
            lastObservedStepCount: afterEvent ? 0 : nil
        )])
    }

    @Test func c3UsesTheCurrentBoundaryInsteadOfAStaleHint() async throws {
        let system = ProbeSystem()
        system.boundaryHint = { _ in .notQuiescent(.init(code: .observerCancelled)) }
        let result = try await replay(
            simulationTrace: Trace(steps: [start]), specification: emptySpecification, observationBudget: .init(wallClock: .zero)
        ) { system }

        #expect(result.verdict == .passed)
        #expect(result.observedStepCount == 1)
        #expect(system.snapshotCount == 2)
        #expect(system.tearDownEnds.count == 1)
    }

    private func expectInvalidTrace(_ verdict: Verdict, code: InvalidTraceReason.Code, at index: Int?) {
        guard case .invalidTrace(let reason) = verdict else {
            Issue.record("Expected an invalid trace, got \(verdict)")
            return
        }
        #expect(reason.code == code)
        #expect(reason.stepIndex == index)
    }

    private func expectSystemError(_ verdict: Verdict, phase: SystemErrorInfo.Phase, at index: Int?, error: any Error.Type) {
        guard case .systemError(let info) = verdict else {
            Issue.record("Expected a system error, got \(verdict)")
            return
        }
        #expect(info.phase == phase)
        #expect(info.stepIndex == index)
        #expect(info.errorType == String(describing: error))
        #expect(info.errorDescription == nil)
    }

    @Test func taskIdentityMatchesInAnAsyncTask() async {
        if #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) {
            #expect(await currentTaskMatchesItself())
        }
    }
}
