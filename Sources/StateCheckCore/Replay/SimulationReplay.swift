/// Replays a concrete in-memory trace of external actions and simulation events.
/// Event descriptors are matched against the last observed boundary before application.
@MainActor
public func replay<System: SimulationEventSystem>(
    simulationTrace: Trace<System.Action>,
    specification: Specification<System.State, System.Action>,
    observationBudget: ObservationBudget = .default,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action> {
    try validateReplayConfiguration(specification: specification, actions: nil, observationBudget: observationBudget)
    let inputStepCount = simulationTrace.steps.count
    if let reason = invalidSimulationTrace(simulationTrace) {
        return invalidReplayResult(reason, inputStepCount: inputStepCount, specificationIDs: specification.ids)
    }
    return await runReplay(
        input: .simulationReplay(simulationTrace), inputStepCount: inputStepCount,
        expectation: simulationTrace.expectation, specification: specification,
        observationBudget: observationBudget, makeSystem: makeSystem
    )
}

func invalidSimulationTrace<Action>(_ trace: Trace<Action>) -> InvalidTraceReason? {
    if let expectation = trace.expectation {
        guard (0...trace.steps.count).contains(expectation.stepCount),
              expectation.status != .violation || expectation.specificationID != nil else {
            return .init(code: .malformedDocument)
        }
    }

    for (index, step) in trace.steps.enumerated() {
        let hasExpectedPayload: Bool
        if step.kind == .action {
            hasExpectedPayload = step.action != nil && step.event == nil
        } else if step.kind.isSimulationEvent {
            hasExpectedPayload = step.event?.stepKind == step.kind && step.action == nil && step.kindName == nil
        } else {
            return .init(code: .unknownStepKind, stepIndex: index)
        }
        if !hasExpectedPayload {
            return .init(code: .malformedDocument, stepIndex: index)
        }
    }
    return nil
}

extension SimulationBoundary {
    func mismatch(for event: SimulationEvent) -> InvalidTraceReason.Code? {
        switch event {
        case let .dependencyCompletion(id, endpoint, input, outcome, at):
            guard let request = requests.first(where: { $0.id == id }) else { return .eventNotPending }
            guard request.endpoint == endpoint else { return .eventEndpointMismatch }
            guard request.inputMatch.algorithm == input.algorithm, request.inputMatch.profile == input.profile else {
                return .eventInputProfileMismatch
            }
            guard request.inputMatch.token == input.token else { return .eventInputMismatch }
            guard request.outcomes.contains(outcome) else { return .eventOutcomeUnavailable }
            guard at == now else { return .virtualTimeMismatch }
        case let .timerWake(id, deadline, at):
            guard let timer = timers.first(where: { $0.id == id }) else { return .eventNotPending }
            guard deadline == timer.deadline, at == now, deadline <= now else { return .virtualTimeMismatch }
        case let .advanceTime(from, to):
            let nextDeadline = timers.min { $0.deadline < $1.deadline }?.deadline
            guard from == now, to > now, to == nextDeadline else { return .virtualTimeMismatch }
        }
        return nil
    }
}
