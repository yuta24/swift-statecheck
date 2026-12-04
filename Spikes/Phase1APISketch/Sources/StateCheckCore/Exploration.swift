// MARK: - Exploration (DESIGN.md §3.4)

public struct ExplorationConfiguration: Sendable, Hashable {
    /// Master seed. Run `r` draws its choices from the `r`-th SplitMix64 output of this seed.
    /// A run seed reported in a result is diagnostic only: passing it here does *not* reproduce
    /// that run. Reproduce a single trial with `replay(choices:)` instead.
    public var seed: UInt64
    /// Number of trials, `>= 1` (`ConfigurationError.invalidRuns`). `passed` requires all of them.
    public var runs: Int
    /// Maximum external steps per trial, `>= 0`. `0` checks the initial state only.
    public var maxSteps: Int
    public var observationBudget: ObservationBudget
    public var shrinking: ShrinkConfiguration
    /// Optional wall-clock cap (monotonic clock) for the whole exploration, checked cooperatively
    /// at checkpoints. Hitting it yields `.incomplete(explorationTimeLimit)` and marks the result
    /// as timing dependent.
    public var timeLimit: Duration?
    public var output: OutputPolicy

    public init(
        seed: UInt64 = 0,
        runs: Int = 100,
        maxSteps: Int = 30,
        observationBudget: ObservationBudget = .default,
        shrinking: ShrinkConfiguration = .init(),
        timeLimit: Duration? = nil,
        output: OutputPolicy = .init()
    ) {
        self.seed = seed
        self.runs = runs
        self.maxSteps = maxSteps
        self.observationBudget = observationBudget
        self.shrinking = shrinking
        self.timeLimit = timeLimit
        self.output = output
    }
}

public struct ShrinkConfiguration: Sendable, Hashable {
    public var isEnabled: Bool
    /// Maximum number of candidate trials, `>= 0`. Deterministic budget.
    public var maxCandidates: Int
    /// Optional wall-clock cap. Results that stop on it are marked as timing dependent.
    public var timeLimit: Duration?

    public init(isEnabled: Bool = true, maxCandidates: Int = 1_000, timeLimit: Duration? = nil) {
        self.isEnabled = isEnabled
        self.maxCandidates = maxCandidates
        self.timeLimit = timeLimit
    }
}

/// Problems in the test setup itself; thrown before any trial runs.
public enum ConfigurationError: Error, Sendable, Hashable {
    case duplicateSpecificationID(SpecificationID)
    case duplicateActionKindName(String)
    case noActionKinds
    /// Weight outside `1...1_000_000`.
    case invalidWeight(kind: String, weight: Int)
    case invalidRuns(Int)
    case invalidMaxSteps(Int)
    /// Negative duration or candidate count.
    case invalidBudget(String)
}

/// Explores the system with seeded random external actions, checks the specification at every
/// observable boundary, and shrinks the first violation.
///
/// `makeSystem` must return a new system with new dependencies on every call (decision D8).
/// Runs entirely on the main actor and touches no process-wide state, so it is safe under
/// Swift Testing's parallel execution.
@MainActor
public func explore<System: TestSystem>(
    _ specification: Specification<System.State, System.Action>,
    actions: ActionGenerator<System.State, System.Action>,
    configuration: ExplorationConfiguration = .init(),
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ExplorationResult<System.State, System.Action> {
    fatalError("API sketch")
}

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
    fatalError("API sketch")
}

/// Re-runs a concrete trace. Needs neither the seed nor the generator.
@MainActor
public func replay<System: TestSystem>(
    _ trace: Trace<System.Action>,
    specification: Specification<System.State, System.Action>,
    observationBudget: ObservationBudget = .default,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action> {
    fatalError("API sketch")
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
    fatalError("API sketch")
}
