@_spi(SimulationProbe)
public enum SimulationProbeEvent: Sendable, Hashable {
    case complete(requestID: Int, input: Int)
}

@_spi(SimulationProbe)
@MainActor
public protocol SimulationEventSystem<State, Action>: TestSystem {
    func availableSimulationEvents() -> [SimulationProbeEvent]
    func applySimulationEvent(_ event: SimulationProbeEvent) async throws
}

@_spi(SimulationProbe)
public struct SimulationProbeExploration<State, Action> {
    public let verdict: Verdict
    public let trace: Trace<Action>
    public let lastObservedState: State?
}

@_spi(SimulationProbe)
@MainActor
public func explore<System: SimulationEventSystem>(
    _ specification: Specification<System.State, System.Action>,
    simulationActions: [System.Action],
    maxSteps: Int,
    observationBudget: ObservationBudget = .default,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> SimulationProbeExploration<System.State, System.Action> {
    guard maxSteps >= 0 else { throw .invalidMaxSteps(maxSteps) }
    try validateReplayConfiguration(specification: specification, actions: nil, observationBudget: observationBudget)
    let plan = TrialPlan<System.State, System.Action>(
        input: .simulationExplore(actions: simulationActions), maxSteps: maxSteps,
        observationBudget: observationBudget, clock: .continuous(), deadline: nil
    )
    let outcome = await runTrial(plan: plan, specification: specification, makeSystem: makeSystem)
    return SimulationProbeExploration(
        verdict: outcome.verdict, trace: Trace(steps: outcome.steps), lastObservedState: outcome.lastObservedState
    )
}

@_spi(SimulationProbe)
@MainActor
public func replay<System: SimulationEventSystem>(
    simulationTrace: Trace<System.Action>,
    specification: Specification<System.State, System.Action>,
    observationBudget: ObservationBudget = .default,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action> {
    try validateReplayConfiguration(specification: specification, actions: nil, observationBudget: observationBudget)
    if let reason = invalidSimulationTrace(simulationTrace) {
        return invalidReplayResult(
            reason, inputStepCount: simulationTrace.steps.count, specificationIDs: specification.ids
        )
    }
    return await runReplay(
        input: .simulationReplay(simulationTrace), inputStepCount: simulationTrace.steps.count,
        expectation: simulationTrace.expectation, specification: specification,
        observationBudget: observationBudget, makeSystem: makeSystem
    )
}

private func invalidSimulationTrace<Action>(_ trace: Trace<Action>) -> InvalidTraceReason? {
    for (index, step) in trace.steps.enumerated() {
        let hasExpectedPayload: Bool
        switch step.kind {
        case .action:
            hasExpectedPayload = step.action != nil && step.simulationEvent == nil
        case .simulationCompletion:
            hasExpectedPayload = step.action == nil && step.simulationEvent != nil && step.kindName == nil
        default:
            return InvalidTraceReason(code: .unknownStepKind, stepIndex: index)
        }
        if !hasExpectedPayload {
            return InvalidTraceReason(code: .malformedDocument, stepIndex: index)
        }
    }
    return nil
}
