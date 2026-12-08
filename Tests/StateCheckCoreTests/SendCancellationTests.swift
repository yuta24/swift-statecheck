@testable import StateCheckCore
import StateCheckFixtures
import Testing

@Suite(.timeLimit(.minutes(1))) @MainActor
struct SendCancellationTests {
    @Test func cancelledSendEndsExplorationAndClosesTheTrialOnce() async throws {
        let gate = ScriptedGate()
        let system = ScriptedSystem(script: .init(send: [1: .wait(gate)]))
        let task = Task { @MainActor in
            try await explore(pr6ScriptedSpec, actions: pr6Increment, configuration: .init(runs: 3, maxSteps: 3)) {
                system
            }
        }
        defer { task.cancel() }
        try #require(await gate.arrived())
        task.cancel()
        let result = try await task.value

        #expect(result.verdict == .incomplete(.init(code: .cancelled)))
        #expect(result.runsExecuted == 1)
        #expect(!result.isTimingDependent)
        #expect(result.coverage.exploration.steps == 2)
        #expect(result.coverage.exploration.actionKinds["increment"]?.generated == 2)
        #expect(system.events.contains(.sendThrew(stepIndex: 1)))
        #expect(system.observations.map(\.stepCount) == [0, 1])
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .cancelled, interruptedOperation: .send(stepIndex: 1), lastObservedStepCount: 1),
        ])
    }

    @Test func cancellationErrorInActiveTaskIsSystemError() async throws {
        let system = ScriptedSystem(script: .init(send: [0: .custom { _, _ in
            #expect(!Task.isCancelled)
            throw CancellationError()
        }]))
        let result = try await explore(pr6ScriptedSpec, actions: pr6Increment, configuration: .init(runs: 1)) { system }

        #expect(result.verdict == .systemError(.init(
            phase: .send, stepIndex: 0, errorType: String(describing: CancellationError.self), errorDescription: nil
        )))
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .systemError, interruptedOperation: .send(stepIndex: 0), lastObservedStepCount: 0),
        ])
    }

    @Test func otherSendErrorInCancelledTaskIsSystemError() async throws {
        let gate = ScriptedGate()
        let system = ScriptedSystem(script: .init(send: [0: .custom { _, _ in
            _ = await gate.pass()
            #expect(Task.isCancelled)
            throw ScriptedError.send(stepIndex: 0)
        }]))
        let task = Task { @MainActor in
            try await explore(pr6ScriptedSpec, actions: pr6Increment, configuration: .init(runs: 1)) { system }
        }
        defer { task.cancel() }
        try #require(await gate.arrived())
        task.cancel()
        let result = try await task.value

        #expect(result.verdict == .systemError(.init(
            phase: .send, stepIndex: 0, errorType: String(describing: ScriptedError.self), errorDescription: nil
        )))
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .systemError, interruptedOperation: .send(stepIndex: 0), lastObservedStepCount: 0),
        ])
    }

    enum ReplayInput: CaseIterable {
        case trace, choices, simulationTrace
    }

    @Test(arguments: ReplayInput.allCases)
    func cancelledSendStopsReplayAtTheLastObservedBoundary(input: ReplayInput) async throws {
        let gate = ScriptedGate()
        let system = ScriptedSystem(script: .init(send: [1: .wait(gate)]))
        let trace = Trace(steps: Array(repeating: TraceStep(action: ScriptedAction.increment), count: 3))
        let task = Task { @MainActor in
            switch input {
            case .trace:
                try await replay(trace, specification: pr6ScriptedSpec) { system }
            case .choices:
                try await replay(
                    choices: .init(values: [0, 0, 0], stepEnds: [1, 2, 3],
                                   metadata: .init(generatorFingerprint: pr6Increment.fingerprint)),
                    specification: pr6ScriptedSpec, actions: pr6Increment
                ) { system }
            case .simulationTrace:
                try await replay(simulationTrace: trace, specification: pr6ScriptedSpec) {
                    SimulationSendSystem(base: system)
                }
            }
        }
        defer { task.cancel() }
        try #require(await gate.arrived())
        task.cancel()
        let result = try await task.value

        #expect(result.verdict == .incomplete(.init(code: .cancelled)))
        #expect(result.stopReason == .cancelled)
        #expect(result.inputStepCount == 3)
        #expect(result.sentStepCount == 2)
        #expect(result.observedStepCount == 1)
        #expect(result.coverage.steps == 2)
        #expect(result.steps.map(\.action) == [.increment, .increment])
        #expect(result.lastObservedState?.value == 1)
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .cancelled, interruptedOperation: .send(stepIndex: 1), lastObservedStepCount: 1),
        ])
    }

    @Test func cancelledCandidateSendStopsShrinkingAndPreservesTheViolation() async throws {
        let gate = ScriptedGate()
        let factory = ScriptedSystemFactory { call in
            // Original and reproduction violate after two sends. The first deletion
            // candidate has zero steps. The next candidate attempts one send.
            call == 3 ? .init(send: [0: .wait(gate)]) : .init()
        }
        let spec = Specification<ScriptedState, ScriptedAction> { Invariant("under-two") { $0.value < 2 } }
        let task = Task { @MainActor in
            try await explore(spec, actions: pr6Increment, configuration: .init(runs: 1, maxSteps: 2)) {
                try factory.makeSystem()
            }
        }
        defer { task.cancel() }
        try #require(await gate.arrived())
        task.cancel()
        let result = try await task.value

        #expect(result.verdict == .violated("under-two"))
        let example = try #require(result.counterexample)
        #expect(example.choices == example.originalChoices)
        #expect(example.steps.map(\.action) == [.increment, .increment])
        #expect(example.shrink.stoppedBy == .cancelled)
        #expect(example.shrink.candidatesTried == 3)
        #expect(example.shrink.candidatesAccepted == 0)
        #expect(example.shrink.rejections == ["passed": 1])
        #expect(result.coverage.exploration.steps == 2)
        #expect(result.coverage.shrinking?.steps == 3)
        #expect(factory.callCount == 4)
        #expect(factory.created.map(\.sentCount) == [2, 2, 0, 1])
        #expect(factory.created.map { $0.tearDownEnds.count } == [1, 1, 1, 1])
        #expect(factory.created.last?.tearDownEnds == [
            TrialEnd(reason: .cancelled, interruptedOperation: .send(stepIndex: 0), lastObservedStepCount: 0),
        ])
    }
}

private struct SimulationSendSystem: SimulationEventSystem {
    let base: ScriptedSystem

    func send(_ action: ScriptedAction) async throws { try await base.send(action) }
    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult { await base.awaitBoundary(budget: budget) }
    func currentBoundary() -> BoundaryResult { base.currentBoundary() }
    func snapshot() throws -> ScriptedState { try base.snapshot() }
    func tearDown(_ end: TrialEnd) async -> IsolationReport { await base.tearDown(end) }

    func simulationBoundary() -> SimulationBoundary {
        .init(now: .zero, requests: [], timers: [], latestIssuedID: nil, latestByEndpoint: [:])
    }
    func applySimulationEvent(_ event: SimulationEvent) throws { Issue.record("Unexpected simulation event") }
    var terminalSimulationDiagnostic: SimulationTerminalDiagnostic? { nil }
}
