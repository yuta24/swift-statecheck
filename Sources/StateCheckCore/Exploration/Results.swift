// MARK: - Results (DESIGN.md §3.5)

/// Top-level outcome. The set of cases is frozen for schema v1; finer distinctions are carried
/// by string-backed reason codes.
///
/// Priority when several outcomes arrive at the same checkpoint (DESIGN.md §3.4):
/// violation > systemError > notQuiescent > incomplete(isolationNotConfirmed)
/// > incomplete(cancelled) > incomplete(explorationTimeLimit) > passed.
/// If `TestSystem.send` throws `CancellationError` while the task is cancelled, the trial
/// treats it as task cancellation, so the `incomplete(cancelled)` priority applies.
public enum Verdict: Sendable, Hashable {
    /// All configured runs finished with every boundary observable and no violation.
    case passed
    /// The primary violation (after shrinking, the same ID is preserved).
    case violated(SpecificationID)
    /// A boundary could not be observed. Not "no violation".
    case notQuiescent(NotQuiescentReason)
    /// The exploration stopped early (time limit, cancellation, unconfirmed isolation).
    case incomplete(IncompleteReason)
    /// The system, the factory or a generator failed.
    case systemError(SystemErrorInfo)
    /// Replay only: the trace or choice sequence could not be applied.
    case invalidTrace(InvalidTraceReason)

    public var status: Status {
        switch self {
        case .passed: .passed
        case .violated: .violation
        case .notQuiescent: .notQuiescent
        case .incomplete: .incomplete
        case .systemError: .systemError
        case .invalidTrace: .invalidTrace
        }
    }

    public enum Status: String, Sendable, Hashable, Codable {
        case passed, violation, notQuiescent, incomplete, systemError, invalidTrace
    }
}

public struct IncompleteReason: Sendable, Hashable, Codable {
    public var code: Code
    public init(code: Code) { self.code = code }

    public struct Code: RawRepresentable, Sendable, Hashable, Codable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let explorationTimeLimit = Code(rawValue: "explorationTimeLimit")
        public static let cancelled = Code(rawValue: "cancelled")
        /// `tearDown` could not confirm isolation, or the factory returned a live instance again.
        public static let isolationNotConfirmed = Code(rawValue: "isolationNotConfirmed")
    }
}

public struct SystemErrorInfo: Sendable, Hashable, Codable {
    public enum Phase: String, Sendable, Hashable, Codable {
        case makeSystem, generate, send, snapshot
    }

    public var phase: Phase
    /// Index of the step being applied; `nil` for the initial boundary and for `makeSystem`.
    public var stepIndex: Int?
    public var errorType: String
    /// Only when `OutputPolicy.includeErrorDescriptions` is on.
    public var errorDescription: String?
}

/// One evaluated violation at a boundary.
public struct Violation: Sendable, Hashable, Codable {
    public var specificationID: SpecificationID
    public var kind: SpecificationKind
    /// Free text from the specification; written to shared outputs only when allowed by
    /// `OutputPolicy`.
    public var message: String?
}

/// State observed around the failing step. Kept in memory; written to JSON only through a
/// `StateCodec` and only when `OutputPolicy` allows it.
public struct Observation<State> {
    public var before: State?
    public var after: State
}

public struct Counterexample<State, Action> {
    /// Primary violation; equals `violations.first`.
    public var specificationID: SpecificationID
    public var kind: SpecificationKind
    /// All violations at the failing boundary, in report order.
    public var violations: [Violation]
    /// Shrunk steps (or the original steps if shrinking was disabled or found nothing smaller).
    public var steps: [TraceStep<Action>]
    public var originalStepCount: Int
    /// Replay with `replay(choices:)` to reproduce the shrunk trial.
    public var choices: ChoiceSequence
    /// Replay with `replay(choices:)` to reproduce the original trial.
    public var originalChoices: ChoiceSequence
    /// Zero-based run index within the exploration.
    public var runIndex: Int
    /// Diagnostic only (see `ExplorationConfiguration.seed`).
    public var runSeed: UInt64
    public var observation: Observation<State>
    public var shrink: ShrinkStatistics
}

/// The trace up to the point where observation (or the system) failed.
public struct InconclusiveTrial<State, Action> {
    public var steps: [TraceStep<Action>]
    public var runIndex: Int
    public var runSeed: UInt64
    public var lastObservedState: State?
    /// A `systemError` in phase `.generate` cannot be reproduced from these choices because
    /// the failing step's values are still uncommitted when generation fails.
    public var choices: ChoiceSequence
    public var interruptedOperation: InterruptedOperation?
}

public struct ShrinkStatistics: Sendable, Hashable, Codable {
    public var candidatesTried: Int
    public var candidatesAccepted: Int
    /// Rejections by reason (`passed`, `differentSpecification`, `differentKind`,
    /// `generationRejected`, `exhausted`, `notQuiescent`, `systemError`, `notSmaller`,
    /// `duplicate`). `originalNotReproduced` and `originalChanged` record a failed
    /// reproduction check before the passes start. Encoded with sorted keys.
    public var rejections: [String: Int]
    /// Candidates rejected because of a timing-dependent `notQuiescent`. Non-zero makes the whole
    /// result timing dependent.
    public var timingDependentRejections: Int
    /// `fixpoint` also covers returning the original counterexample after a failed reproduction check.
    public var stoppedBy: StopReason
    /// Candidates accepted per pass name.
    public var acceptedByPass: [String: Int]

    public enum StopReason: String, Sendable, Hashable, Codable {
        case fixpoint, candidateBudget, timeLimit, cancelled, isolationNotConfirmed, disabled
    }
}

public struct ExplorationResult<State, Action> {
    public var verdict: Verdict
    public var configuration: ExplorationConfiguration
    /// Number of trials that called `makeSystem`, including calls that threw or returned a reused
    /// instance. A trial stopped at checkpoint C1, before the factory call, contributes zero.
    /// When there is a recorded failing trial, `failingRunIndex == runsExecuted - 1`.
    public var runsExecuted: Int
    public var counterexample: Counterexample<State, Action>?
    public var inconclusive: InconclusiveTrial<State, Action>?
    public var coverage: CoverageReport
    /// `true` when wall-clock time influenced the result anywhere: an observation budget ran out
    /// (in exploration or in a shrink candidate), or a time limit stopped exploration/shrinking.
    public var isTimingDependent: Bool
    /// Present only when `OutputPolicy.includeTimings` is on.
    public var timings: Timings?

    init(
        verdict: Verdict,
        configuration: ExplorationConfiguration,
        runsExecuted: Int,
        counterexample: Counterexample<State, Action>?,
        inconclusive: InconclusiveTrial<State, Action>?,
        coverage: CoverageReport,
        isTimingDependent: Bool,
        timings: Timings?
    ) {
        self.verdict = verdict
        self.configuration = configuration
        self.runsExecuted = runsExecuted
        self.counterexample = counterexample
        self.inconclusive = inconclusive
        self.coverage = coverage
        self.isTimingDependent = isTimingDependent
        self.timings = timings
    }

    public struct Timings: Sendable, Hashable, Codable {
        public var exploration: Duration
        public var shrinking: Duration
    }
}

extension ExplorationResult: Sendable where State: Sendable, Action: Sendable {}
extension Counterexample: Sendable where State: Sendable, Action: Sendable {}
extension InconclusiveTrial: Sendable where State: Sendable, Action: Sendable {}
extension Observation: Sendable where State: Sendable {}

public struct ReplayResult<State, Action> {
    public var verdict: Verdict
    /// Steps in the input (trace steps, or choice-sequence steps).
    public var inputStepCount: Int
    /// Actions sent and simulation events applied. An attempt that threw counts as a step.
    public var sentStepCount: Int
    /// Steps followed by an observed boundary. The initial boundary is not counted.
    public var observedStepCount: Int
    public var stopReason: StopReason
    /// `nil` when the input has no expectation.
    public var expectation: ExpectationMatch?
    public var steps: [TraceStep<Action>]
    public var lastObservedState: State?
    public var coverage: Coverage
    public var isTimingDependent: Bool
    /// The report of the single `tearDown` call, carried over unchanged from the trial
    /// (`TrialOutcome.isolation`): `.notConfirmed(reason:)` warns that work of the replayed trial
    /// may still be running, even when the verdict and `stopReason` look clean.
    ///
    /// `nil` when `makeSystem` was never called (an `invalidTrace` found while validating the
    /// input, or a cancellation before the factory) or when it threw, so `tearDown` was never
    /// called. An `invalidTrace` discovered after the system was created (a simulation event
    /// mismatch, a choice boundary mismatch, ...) still carries the report of the `tearDown`
    /// call that followed.
    ///
    /// Replay does not use the exploration's instance tracker: a factory that returns the same
    /// instance still gets exactly one `tearDown` call per replay, and the field carries that
    /// call's report (an exploration instead stops with `incomplete(isolationNotConfirmed)`
    /// when it sees a reused instance).
    public var isolation: IsolationReport?

    init(
        verdict: Verdict,
        inputStepCount: Int,
        sentStepCount: Int,
        observedStepCount: Int,
        stopReason: StopReason,
        expectation: ExpectationMatch?,
        steps: [TraceStep<Action>],
        lastObservedState: State?,
        coverage: Coverage,
        isTimingDependent: Bool,
        isolation: IsolationReport?
    ) {
        self.verdict = verdict
        self.inputStepCount = inputStepCount
        self.sentStepCount = sentStepCount
        self.observedStepCount = observedStepCount
        self.stopReason = stopReason
        self.expectation = expectation
        self.steps = steps
        self.lastObservedState = lastObservedState
        self.coverage = coverage
        self.isTimingDependent = isTimingDependent
        self.isolation = isolation
    }

    public enum StopReason: String, Sendable, Hashable, Codable {
        /// Every input step was sent and observed without violation.
        case completed
        case violation, notQuiescent, invalidTrace, systemError, cancelled
    }
}

/// How the replay compares with `TraceExpectation` (DESIGN.md §5.4).
public enum ExpectationMatch: Sendable, Hashable {
    case reproduced
    case notReproduced(Mismatch)

    public enum Mismatch: String, Sendable, Hashable, Codable {
        case differentStatus
        case differentSpecification
        case differentReasonCode
        /// Same outcome, but before the last input step (e.g. 5 steps given, stopped after 4).
        case stoppedBeforeEnd
        /// The expectation's `stepCount` differs from where the replay stopped.
        case differentStepCount
    }
}

extension ReplayResult: Sendable where State: Sendable, Action: Sendable {}
