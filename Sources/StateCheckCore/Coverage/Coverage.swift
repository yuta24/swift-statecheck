public struct SpecificationCounts: Sendable, Hashable, Codable {
    public var evaluated: Int
    public var satisfied: Int
    public var violated: Int
    public var notApplicable: Int
    /// `satisfied + violated`. `evaluated == applied + notApplicable`.
    public var applied: Int { fatalError("PR-2") }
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
