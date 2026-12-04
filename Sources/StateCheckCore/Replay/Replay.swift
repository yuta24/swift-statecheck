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
    fatalError("PR-8")
}

/// Re-runs a concrete trace. Needs neither the seed nor the generator.
@MainActor
public func replay<System: TestSystem>(
    _ trace: Trace<System.Action>,
    specification: Specification<System.State, System.Action>,
    observationBudget: ObservationBudget = .default,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action> {
    fatalError("PR-8")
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
    fatalError("PR-8")
}
