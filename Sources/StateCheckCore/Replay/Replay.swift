/// Re-runs one recorded trial from its choice sequence (same generator required). The sequence
/// is validated strictly (metadata, fingerprint, `stepEnds`, ranges, per-step consumption);
/// problems are reported as `invalidTrace` with a reason code, never as a normal trial end.
@MainActor
public func replay<System: TestSystem>(
    choices: ChoiceSequence,
    specification: Specification<System.State, System.Action>,
    actions: ActionGenerator<System.State, System.Action>,
    observationBudget: ObservationBudget = .default,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action> {
    try validateReplayConfiguration(
        specification: specification, actions: actions, observationBudget: observationBudget
    )
    let inputStepCount = choices.stepEnds.count
    if let reason = ChoiceSource(strict: choices, generatorFingerprint: actions.fingerprint).invalidTraceReason {
        return invalidReplayResult(
            reason, inputStepCount: inputStepCount, specificationIDs: specification.ids,
            actionKindNames: actions.kinds.map(\.name)
        )
    }
    return await runReplay(
        input: .generated(actions: actions, choices: .strict(choices)), inputStepCount: inputStepCount,
        expectation: nil, specification: specification, observationBudget: observationBudget, makeSystem: makeSystem
    )
}

/// Re-runs a concrete trace. Needs neither the seed nor the generator.
@MainActor
public func replay<System: TestSystem>(
    _ trace: Trace<System.Action>,
    specification: Specification<System.State, System.Action>,
    observationBudget: ObservationBudget = .default,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action> {
    try validateReplayConfiguration(specification: specification, actions: nil, observationBudget: observationBudget)
    // The expectation is validated before creating a system, like every other replay entry point.
    if let expectation = trace.expectation,
       !expectation.isConsistent(withInputStepCount: trace.steps.count) {
        return invalidReplayResult(
            .init(code: .malformedDocument), inputStepCount: trace.steps.count, specificationIDs: specification.ids
        )
    }
    if let index = trace.steps.firstIndex(where: { $0.kind != .action || $0.action == nil || $0.event != nil }) {
        let code: InvalidTraceReason.Code = trace.steps[index].kind == .action ? .malformedDocument : .unknownStepKind
        return invalidReplayResult(
            .init(code: code, stepIndex: index), inputStepCount: trace.steps.count, specificationIDs: specification.ids
        )
    }
    return await runReplay(
        input: .trace(trace), inputStepCount: trace.steps.count, expectation: trace.expectation,
        specification: specification, observationBudget: observationBudget, makeSystem: makeSystem
    )
}

/// Public JSON entry: decodes a `statecheck.trace` (or the `trace` member of a `statecheck.result`)
/// and replays it. Decoding problems are returned as `invalidTrace` results (with zero steps
/// sent), not thrown, so that a saved regression test reports them like any other verdict.
@MainActor
public func replay<System: TestSystem>(
    json: [UInt8],
    codec: TraceCodec<System.Action>,
    specification: Specification<System.State, System.Action>,
    observationBudget: ObservationBudget = .default,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action> {
    try validateReplayConfiguration(specification: specification, actions: nil, observationBudget: observationBudget)
    let document: TraceDocument
    do {
        document = try decodeTraceDocument(fromJSON: json)
    } catch {
        return invalidReplayResult(error.reason, inputStepCount: 0, specificationIDs: specification.ids)
    }
    let trace: Trace<System.Action>
    do {
        trace = try Trace(document: document, codec: codec)
    } catch {
        return invalidReplayResult(
            error.reason, inputStepCount: document.steps.count, specificationIDs: specification.ids
        )
    }
    return await runReplay(
        input: .trace(trace), inputStepCount: trace.steps.count, expectation: trace.expectation,
        specification: specification, observationBudget: observationBudget, makeSystem: makeSystem
    )
}
