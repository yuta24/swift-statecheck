@_spi(SimulationProbe) import StateCheckCore
@testable import StateCheckSimulationProbe
import Testing

@MainActor
struct SimulationProbeTests {
    private let completion = SimulationProbeEvent.complete(requestID: 1, input: 7)
    private let specification = Specification<ProbeSystem.State, ProbeSystem.Action> {
        Contract("start", when: { action in
            switch action {
            case .start(let input): input
            }
        }) { _, input, after in
            after.pendingInput == input
        }
        Contract("completion", transition: { transition in
            guard case let .complete(requestID, input)? = transition.simulationEvent else { return .notApplicable }
            guard transition.action == nil, requestID == 1,
                  transition.before.pendingInput == input,
                  transition.after.completedInput == input, transition.after.pendingInput == nil else {
                return .violated()
            }
            return .satisfied
        })
    }

    @Test
    func explorationEnumeratesAndAppliesTypedCompletion() async throws {
        let system = ProbeSystem()
        let result = try await exploreCompletion(on: system)

        #expect(result.verdict == .passed)
        #expect(result.trace.expectation == nil)
        #expect(result.trace.steps.map(\.kind) == [.action, .simulationCompletion])
        #expect(result.trace.steps.map(\.action) == [.start(input: 7), nil])
        #expect(result.trace.steps.map(\.simulationEvent) == [nil, completion])
        #expect(result.lastObservedState == .init(pendingInput: nil, completedInput: 7))
        #expect(system.boundaryNotifications == [.quiescent, .parkedOnControlledWaits, .quiescent])
        #expect(system.appliedEvents == [completion])
        #expect(system.tearDownCount == 1)
    }

    @Test
    func replayAppliesTheRecordedCompletion() async throws {
        let recorded = try await exploreCompletion(on: ProbeSystem())
        let system = ProbeSystem()
        let result = try await replay(simulationTrace: recorded.trace, specification: specification) { system }

        #expect(result.verdict == .passed)
        #expect(result.inputStepCount == 2)
        #expect(result.sentStepCount == 2)
        #expect(result.observedStepCount == 2)
        #expect(result.steps == recorded.trace.steps)
        #expect(result.steps.last?.simulationEvent == completion)
        #expect(result.lastObservedState == recorded.lastObservedState)
        #expect(system.appliedEvents == [completion])
        #expect(result.coverage.specifications["start"]?.notApplicable == 1)
        #expect(result.coverage.specifications["completion"]?.satisfied == 1)
        #expect(result.coverage.specifications["completion"]?.notApplicable == 1)
    }

    @Test
    func replayNormalizesActionKindName() async throws {
        let action = ProbeSystem.Action.start(input: 7)
        let trace = Trace(steps: [TraceStep(action: action, kindName: "start"), TraceStep(simulationEvent: completion)])
        let result = try await replay(simulationTrace: trace, specification: specification) { ProbeSystem() }

        #expect(result.verdict == .passed)
        #expect(result.steps == [TraceStep(action: action), TraceStep(simulationEvent: completion)])
    }

    @Test(arguments: [
        SimulationProbeEvent.complete(requestID: 2, input: 7),
        SimulationProbeEvent.complete(requestID: 1, input: 8),
    ])
    func replayRejectsAMismatchedCompletion(event: SimulationProbeEvent) async throws {
        let recorded = try await exploreCompletion(on: ProbeSystem())
        var trace = recorded.trace
        trace.steps[1] = TraceStep(simulationEvent: event)
        let system = ProbeSystem()
        let result = try await replay(simulationTrace: trace, specification: specification) { system }

        guard case .invalidTrace(let reason) = result.verdict else {
            Issue.record("Expected an invalid trace, got \(result.verdict)")
            return
        }
        #expect(reason.code.rawValue == "probe.eventMismatch")
        #expect(reason.stepIndex == 1)
        #expect(result.sentStepCount == 1)
        #expect(result.observedStepCount == 1)
        #expect(system.appliedEvents.isEmpty)
        #expect(system.tearDownCount == 1)
    }

    @Test
    func replayPrioritizesCancellationOverAMismatchedCompletion() async throws {
        let action = ProbeSystem.Action.start(input: 7)
        let mismatchedEvent = SimulationProbeEvent.complete(requestID: 2, input: 7)
        let trace = Trace(steps: [TraceStep(action: action), TraceStep(simulationEvent: mismatchedEvent)])
        let system = ProbeSystem()
        let cancellingSpecification = Specification<ProbeSystem.State, ProbeSystem.Action> {
            Contract("cancel after observing the action") { _, _, _ in
                // Cancel after C3, so the next step reaches C2 with cancellation already set.
                withUnsafeCurrentTask { $0?.cancel() }
                return .satisfied
            }
        }
        let result = try await Task { @MainActor in
            try await replay(simulationTrace: trace, specification: cancellingSpecification) { system }
        }.value

        #expect(result.verdict == .incomplete(.init(code: .cancelled)))
        #expect(result.steps == [TraceStep(action: action)])
        #expect(result.sentStepCount == 1)
        #expect(result.observedStepCount == 1)
        #expect(system.appliedEvents.isEmpty)
        #expect(system.tearDownCount == 1)
    }

    @Test
    func replayRejectsAMalformedCompletionBeforeFactory() async throws {
        var step = TraceStep(action: ProbeSystem.Action.start(input: 7))
        step.kind = .simulationCompletion
        try await expectSimulationReplayToReject([step], code: .malformedDocument, at: 0)
    }

    @Test
    func replayRejectsANamedCompletionBeforeFactory() async throws {
        let start = TraceStep(action: ProbeSystem.Action.start(input: 7))
        var step = TraceStep<ProbeSystem.Action>(simulationEvent: completion)
        step.kindName = "completion"
        try await expectSimulationReplayToReject([start, step], code: .malformedDocument, at: 1)
    }

    @Test
    func replayRejectsAnUnknownKindBeforeFactory() async throws {
        let start = TraceStep(action: ProbeSystem.Action.start(input: 7))
        var step = start
        step.kind = TraceStepKind(rawValue: "probe.unknown")
        try await expectSimulationReplayToReject([start, step], code: .unknownStepKind, at: 1)
    }

    private func expectSimulationReplayToReject(
        _ steps: [TraceStep<ProbeSystem.Action>], code: InvalidTraceReason.Code, at index: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        var factoryCalled = false
        let result = try await replay(simulationTrace: Trace(steps: steps), specification: specification) {
            factoryCalled = true
            return ProbeSystem()
        }

        guard case .invalidTrace(let reason) = result.verdict else {
            Issue.record("Expected an invalid trace, got \(result.verdict)", sourceLocation: sourceLocation)
            return
        }
        #expect(reason.code == code, sourceLocation: sourceLocation)
        #expect(reason.stepIndex == index, sourceLocation: sourceLocation)
        #expect(!factoryCalled, sourceLocation: sourceLocation)
    }

    @Test
    func actionOnlyReplayStillRejectsAnEvent() async throws {
        let recorded = try await exploreCompletion(on: ProbeSystem())
        var factoryCalled = false
        let result = try await replay(recorded.trace, specification: specification) {
            factoryCalled = true
            return ProbeSystem()
        }

        guard case .invalidTrace(let reason) = result.verdict else {
            Issue.record("Expected an invalid trace, got \(result.verdict)")
            return
        }
        #expect(reason.code == .unknownStepKind)
        #expect(reason.stepIndex == 1)
        #expect(!factoryCalled)
    }

    @Test
    func taskIdentityMatchesInAnAsyncTask() async {
        if #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) {
            #expect(await currentTaskMatchesItself())
        }
    }

    private func exploreCompletion(on system: ProbeSystem) async throws(ConfigurationError)
        -> SimulationProbeExploration<ProbeSystem.State, ProbeSystem.Action>
    {
        try await explore(specification, simulationActions: [.start(input: 7)], maxSteps: 2) { system }
    }
}
