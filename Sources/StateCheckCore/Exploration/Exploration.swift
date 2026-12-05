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
/// The explorer detects reused class instances. Callers are responsible for isolating value
/// systems and any dependencies they hold.
/// Runs entirely on the main actor and touches no process-wide state, so it is safe under
/// Swift Testing's parallel execution.
@MainActor
public func explore<System: TestSystem>(
    _ specification: Specification<System.State, System.Action>,
    actions: ActionGenerator<System.State, System.Action>,
    configuration: ExplorationConfiguration = .init(),
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ExplorationResult<System.State, System.Action> {
    try await explore(
        specification, actions: actions, configuration: configuration,
        clock: .continuous(), makeSystem: makeSystem
    )
}

@MainActor
func explore<System: TestSystem>(
    _ specification: Specification<System.State, System.Action>,
    actions: ActionGenerator<System.State, System.Action>,
    configuration: ExplorationConfiguration,
    clock: TrialClock,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ExplorationResult<System.State, System.Action> {
    try configuration.validate()
    try actions.validate()
    if let duplicate = specification.firstDuplicateID { throw .duplicateSpecificationID(duplicate) }

    let started = clock.now()
    let deadline = configuration.timeLimit.map { started + $0 }
    let tracker = TrialIsolationTracker()
    let specificationIDs = specification.ids
    let kindNames = actions.kinds.map(\.name)
    var master = SplitMix64(seed: configuration.seed)
    var coverage = Coverage(specificationIDs: specificationIDs, actionKindNames: kindNames)
    var shrinkCoverage: Coverage?
    var verdict = Verdict.passed
    var counterexample: Counterexample<System.State, System.Action>?
    var inconclusive: InconclusiveTrial<System.State, System.Action>?
    var isTimingDependent = false
    var shrinkStarted: TrialClock.Instant?

    func run(_ choices: TrialPlan<System.State, System.Action>.ChoiceReading, deadline: TrialClock.Instant?) async
        -> TrialOutcome<System.State, System.Action>
    {
        let plan = TrialPlan(
            input: .generated(actions: actions, choices: choices), maxSteps: configuration.maxSteps,
            observationBudget: configuration.observationBudget, clock: clock, deadline: deadline
        )
        return await runTrial(
            plan: plan, specification: specification, isolationTracker: tracker,
            includeErrorDescriptions: configuration.output.includeErrorDescriptions, makeSystem: makeSystem
        )
    }

    for index in 0..<configuration.runs {
        let seed = master.next()
        let trial = await run(.seed(seed), deadline: deadline)
        coverage.merge(trial.coverage)
        verdict = trial.verdict

        switch trial.verdict {
        case .passed:
            continue
        case .violated:
            let shrunk: ShrinkOutcome<System.State, System.Action>
            if trial.isolation == .isolated {
                if configuration.output.includeTimings { shrinkStarted = clock.now() }
                shrunk = await shrink(
                    original: trial,
                    runCandidate: { choices, deadline in await run(.lenient(choices), deadline: deadline) },
                    configuration: configuration.shrinking, clock: clock, explorationDeadline: deadline,
                    checkpoint: { clock.interruption(at: $0) }
                )
            } else {
                shrunk = ShrinkOutcome(
                    best: trial,
                    statistics: ShrinkStatistics(
                        candidatesTried: 0, candidatesAccepted: 0, rejections: [:], timingDependentRejections: 0,
                        stoppedBy: .isolationNotConfirmed, acceptedByPass: [:]
                    ),
                    coverage: nil, isTimingDependent: false
                )
            }
            counterexample = makeCounterexample(original: trial, shrunk: shrunk, runIndex: index, runSeed: seed)
            shrinkCoverage = shrunk.coverage
            isTimingDependent = shrunk.isTimingDependent || shrunk.statistics.timingDependentRejections > 0
                || shrunk.statistics.stoppedBy == .timeLimit
        case .notQuiescent, .systemError, .invalidTrace:
            if case .notQuiescent(let reason) = trial.verdict { isTimingDependent = reason.isTimingDependent }
            if case .invalidTrace(let reason) = trial.verdict {
                assertionFailure("Seeded exploration has no trace input.")
                verdict = .systemError(.init(
                    phase: .generate, stepIndex: reason.stepIndex,
                    errorType: String(describing: InvalidTraceReason.self),
                    errorDescription: configuration.output.includeErrorDescriptions ? String(describing: reason) : nil
                ))
            }
            if let choices = trial.choices {
                inconclusive = InconclusiveTrial(
                    steps: trial.steps, runIndex: index, runSeed: seed,
                    lastObservedState: trial.lastObservedState, choices: choices,
                    interruptedOperation: trial.end?.interruptedOperation
                )
            }
        case .incomplete(let reason):
            isTimingDependent = reason.code == .explorationTimeLimit || trial.end?.reason == .timeLimit
        }
        break
    }

    let timings: ExplorationResult<System.State, System.Action>.Timings?
    if configuration.output.includeTimings {
        let ended = clock.now()
        timings = .init(exploration: (shrinkStarted ?? ended) - started, shrinking: ended - (shrinkStarted ?? ended))
    } else {
        timings = nil
    }
    return ExplorationResult(
        verdict: verdict, configuration: configuration, runsExecuted: coverage.trials,
        counterexample: counterexample, inconclusive: inconclusive,
        coverage: CoverageReport(
            exploration: coverage, shrinking: shrinkCoverage, specificationIDs: specificationIDs, actionKindNames: kindNames
        ),
        isTimingDependent: isTimingDependent, timings: timings
    )
}

private extension ExplorationConfiguration {
    func validate() throws(ConfigurationError) {
        guard runs >= 1 else { throw .invalidRuns(runs) }
        guard maxSteps >= 0 else { throw .invalidMaxSteps(maxSteps) }
        guard observationBudget.wallClock >= .zero else { throw .invalidBudget("observationBudget.wallClock") }
        guard shrinking.maxCandidates >= 0 else { throw .invalidBudget("shrinking.maxCandidates") }
        if let timeLimit, timeLimit < .zero { throw .invalidBudget("timeLimit") }
        if let limit = shrinking.timeLimit, limit < .zero { throw .invalidBudget("shrinking.timeLimit") }
    }
}

private func makeCounterexample<State, Action>(
    original: TrialOutcome<State, Action>, shrunk: ShrinkOutcome<State, Action>, runIndex: Int, runSeed: UInt64
) -> Counterexample<State, Action> {
    let best = shrunk.best
    guard let primary = best.violations.first, let observation = best.violationObservation,
          let choices = best.choices, let originalChoices = original.choices else {
        preconditionFailure("A generated violation has observations and a recorded choice sequence.")
    }
    return Counterexample(
        specificationID: primary.specificationID, kind: primary.kind, violations: best.violations,
        steps: best.steps, originalStepCount: original.sentStepCount, choices: choices,
        originalChoices: originalChoices, runIndex: runIndex, runSeed: runSeed,
        observation: observation, shrink: shrunk.statistics
    )
}
