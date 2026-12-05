public struct SpecificationCounts: Sendable, Hashable, Codable {
    public var evaluated: Int
    public var satisfied: Int
    public var violated: Int
    public var notApplicable: Int
    /// `satisfied + violated`. `evaluated == applied + notApplicable`.
    public var applied: Int { satisfied + violated }

    init(evaluated: Int = 0, satisfied: Int = 0, violated: Int = 0, notApplicable: Int = 0) {
        self.evaluated = evaluated
        self.satisfied = satisfied
        self.violated = violated
        self.notApplicable = notApplicable
    }

    mutating func record(_ evaluation: Evaluation) {
        evaluated += 1
        switch evaluation {
        case .notApplicable: notApplicable += 1
        case .satisfied: satisfied += 1
        case .violated: violated += 1
        }
    }

    mutating func merge(_ other: Self) {
        evaluated += other.evaluated
        satisfied += other.satisfied
        violated += other.violated
        notApplicable += other.notApplicable
    }
}

public struct ActionKindCounts: Sendable, Hashable, Codable {
    /// Selection boundaries at which the kind was enabled (see `Coverage.selectionBoundaries`).
    public var enabled: Int
    /// Times the kind was chosen and its action sent.
    public var generated: Int

    init(enabled: Int = 0, generated: Int = 0) {
        self.enabled = enabled
        self.generated = generated
    }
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

    /// An empty tally with an entry for every specification ID and action kind name, so that
    /// "never applied / enabled / generated" is a zero count rather than a missing key.
    /// Duplicate IDs or names collapse into one entry instead of trapping; rejecting duplicates
    /// is the caller's job (`ConfigurationError` at the start of `explore` / `replay`).
    init(specificationIDs: [SpecificationID], actionKindNames: [String]) {
        trials = 0
        steps = 0
        selectionBoundaries = 0
        deadEnds = 0
        specifications = Dictionary(
            specificationIDs.map { ($0, SpecificationCounts()) }, uniquingKeysWith: { first, _ in first })
        actionKinds = Dictionary(
            actionKindNames.map { ($0, ActionKindCounts()) }, uniquingKeysWith: { first, _ in first })
    }

    /// Counts the results of one boundary. All results count, including after a violation.
    mutating func recordEvaluations(_ results: [SpecificationResult]) {
        for result in results {
            specifications[result.id, default: SpecificationCounts()].record(result.evaluation)
        }
    }

    /// Counts a boundary at which the explorer tried to choose the next action.
    /// `enabledKinds` are the kinds enabled there; an empty list is a dead end.
    /// Do not call this for the boundary after a violation or one where `maxSteps` was reached
    /// (see `TrialStop.countsAsSelectionBoundary`).
    mutating func recordSelectionBoundary(enabledKinds: [String]) {
        selectionBoundaries += 1
        if enabledKinds.isEmpty { deadEnds += 1 }
        for kind in enabledKinds {
            actionKinds[kind, default: ActionKindCounts()].enabled += 1
        }
    }

    /// Counts a failed selection attempt at a boundary with no enabled kinds.
    mutating func recordSelectionAttemptWithoutEnabledKinds() { selectionBoundaries += 1 }

    /// Counts an action of `kind` chosen and sent.
    mutating func recordGenerated(kind: String) {
        actionKinds[kind, default: ActionKindCounts()].generated += 1
    }

    mutating func recordStep() { steps += 1 }
    mutating func recordTrial() { trials += 1 }

    /// Adds another tally (for example one trial's increment) to this one.
    mutating func merge(_ other: Self) {
        trials += other.trials
        steps += other.steps
        selectionBoundaries += other.selectionBoundaries
        deadEnds += other.deadEnds
        for (id, counts) in other.specifications {
            specifications[id, default: SpecificationCounts()].merge(counts)
        }
        for (kind, counts) in other.actionKinds {
            actionKinds[kind, default: ActionKindCounts()].enabled += counts.enabled
            actionKinds[kind, default: ActionKindCounts()].generated += counts.generated
        }
    }
}

extension TrialStop {
    /// Used by `TrialExecution.complete(at:)` to count a terminal selection boundary that has
    /// yet to be recorded. The runner records attempted selections separately, including those
    /// followed by a generation error, cancellation, or a time limit.
    var countsAsSelectionBoundary: Bool {
        switch self {
        case .deadEnd, .choicesExhausted, .generationRejected: true
        case .completed, .maxSteps, .violation, .notQuiescent, .systemError, .invalidTrace,
             .cancelled, .timeLimit, .isolationNotConfirmed: false
        }
    }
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

    /// Builds the report; warnings are computed from `exploration` only.
    /// `specificationIDs` is in report order and `actionKindNames` in declaration order.
    init(
        exploration: Coverage,
        shrinking: Coverage?,
        specificationIDs: [SpecificationID],
        actionKindNames: [String]
    ) {
        self.exploration = exploration
        self.shrinking = shrinking
        self.warnings = Self.warnings(
            for: exploration, specificationIDs: specificationIDs, actionKindNames: actionKindNames)
    }

    static func warnings(
        for coverage: Coverage,
        specificationIDs: [SpecificationID],
        actionKindNames: [String]
    ) -> [CoverageWarning] {
        var warnings: [CoverageWarning] = []
        for id in specificationIDs where (coverage.specifications[id]?.applied ?? 0) == 0 {
            warnings.append(CoverageWarning(code: .specificationNeverApplied, subject: id.rawValue))
        }
        for name in actionKindNames {
            let counts = coverage.actionKinds[name] ?? ActionKindCounts()
            if counts.enabled == 0 {
                warnings.append(CoverageWarning(code: .actionKindNeverEnabled, subject: name))
            } else if counts.generated == 0 {
                warnings.append(CoverageWarning(code: .actionKindNeverGenerated, subject: name))
            }
        }
        return warnings
    }
}
