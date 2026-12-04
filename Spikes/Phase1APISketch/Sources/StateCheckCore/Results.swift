// MARK: - Results (DESIGN.md §3.5)

/// Top-level outcome. The set of cases is frozen for schema v1; finer distinctions are carried
/// by string-backed reason codes.
///
/// Priority when several outcomes arrive at the same checkpoint (DESIGN.md §3.4):
/// violation > systemError > notQuiescent > incomplete(isolationNotConfirmed)
/// > incomplete(cancelled) > incomplete(explorationTimeLimit) > passed.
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

public struct InvalidTraceReason: Sendable, Hashable, Codable {
    public var code: Code
    /// Zero-based step (or choice-sequence step) at which the problem was found, if any.
    public var stepIndex: Int?
    public var detail: String?

    /// Phase 1 codes only. Phase 3 adds event-specific codes with its acceptance tests.
    public struct Code: RawRepresentable, Sendable, Hashable, Codable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        // Document level (checked first).
        public static let malformedDocument = Code(rawValue: "malformedDocument")
        public static let unsupportedSchemaVersion = Code(rawValue: "unsupportedSchemaVersion")
        // Concrete trace steps (all steps are decoded before anything is sent).
        public static let unknownStepKind = Code(rawValue: "unknownStepKind")
        public static let unknownActionName = Code(rawValue: "unknownActionName")
        public static let actionDecodingFailed = Code(rawValue: "actionDecodingFailed")
        public static let redactedPayload = Code(rawValue: "redactedPayload")
        // Choice sequences.
        public static let choiceMetadataMismatch = Code(rawValue: "choiceMetadataMismatch")
        public static let generatorMismatch = Code(rawValue: "generatorMismatch")
        public static let choiceBoundaryMismatch = Code(rawValue: "choiceBoundaryMismatch")
        public static let choiceOutOfRange = Code(rawValue: "choiceOutOfRange")
        public static let choicesExhausted = Code(rawValue: "choicesExhausted")
        public static let choiceRejected = Code(rawValue: "choiceRejected")
    }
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
    public var choices: ChoiceSequence
    public var interruptedOperation: InterruptedOperation?
}

public struct ShrinkStatistics: Sendable, Hashable, Codable {
    public var candidatesTried: Int
    public var candidatesAccepted: Int
    /// Rejections by reason (`passed`, `differentSpecification`, `differentKind`,
    /// `generationRejected`, `exhausted`, `notQuiescent`, `systemError`, `notSmaller`,
    /// `duplicate`). Encoded with sorted keys.
    public var rejections: [String: Int]
    /// Candidates rejected because of a timing-dependent `notQuiescent`. Non-zero makes the whole
    /// result timing dependent.
    public var timingDependentRejections: Int
    public var stoppedBy: StopReason
    /// Candidates accepted per pass name.
    public var acceptedByPass: [String: Int]

    public enum StopReason: String, Sendable, Hashable, Codable {
        case fixpoint, candidateBudget, timeLimit, cancelled, isolationNotConfirmed, disabled
    }
}

public struct SpecificationCounts: Sendable, Hashable, Codable {
    public var evaluated: Int
    public var satisfied: Int
    public var violated: Int
    public var notApplicable: Int
    /// `satisfied + violated`. `evaluated == applied + notApplicable`.
    public var applied: Int { satisfied + violated }
}

public struct ActionKindCounts: Sendable, Hashable, Codable {
    /// Selection boundaries at which the kind was enabled (see `Coverage.selectionBoundaries`).
    public var enabled: Int
    /// Times the kind was chosen and its action sent.
    public var generated: Int
}

public struct Coverage: Sendable, Hashable, Codable {
    public var trials: Int
    public var steps: Int
    /// Boundaries at which the explorer tried to choose the next action: every observed boundary
    /// except those after a violation and those where `maxSteps` was already reached. Dead-end
    /// boundaries are included. This is the denominator of `ActionKindCounts.enabled`.
    public var selectionBoundaries: Int
    /// Selection boundaries where no kind was enabled (the trial ended normally).
    public var deadEnds: Int
    public var specifications: [SpecificationID: SpecificationCounts]
    public var actionKinds: [String: ActionKindCounts]
}

public struct CoverageWarning: Sendable, Hashable, Codable {
    public var code: Code
    /// Specification ID or action kind name.
    public var subject: String

    public struct Code: RawRepresentable, Sendable, Hashable, Codable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let specificationNeverApplied = Code(rawValue: "specificationNeverApplied")
        /// Never enabled at any selection boundary.
        public static let actionKindNeverEnabled = Code(rawValue: "actionKindNeverEnabled")
        /// Enabled at least once but never chosen.
        public static let actionKindNeverGenerated = Code(rawValue: "actionKindNeverGenerated")
    }
}

/// Mandatory coverage output. Exploration and shrinking are kept apart.
public struct CoverageReport: Sendable, Hashable, Codable {
    public var exploration: Coverage
    public var shrinking: Coverage?
    /// Computed from `exploration` only, in declaration order (specifications, then kinds).
    public var warnings: [CoverageWarning]
}

public struct ExplorationResult<State, Action> {
    public var verdict: Verdict
    public var configuration: ExplorationConfiguration
    public var runsExecuted: Int
    public var counterexample: Counterexample<State, Action>?
    public var inconclusive: InconclusiveTrial<State, Action>?
    public var coverage: CoverageReport
    /// `true` when wall-clock time influenced the result anywhere: an observation budget ran out
    /// (in exploration or in a shrink candidate), or a time limit stopped exploration/shrinking.
    public var isTimingDependent: Bool
    /// Present only when `OutputPolicy.includeTimings` is on.
    public var timings: Timings?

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
    /// Steps whose `send` was called (a step that threw counts as sent).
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
