// MARK: - Executable specifications (DESIGN.md §3.2)

/// Stable identifier of an invariant or a contract. Unique within a `Specification`.
public struct SpecificationID: RawRepresentable, Sendable, Hashable, Codable, CodingKeyRepresentable,
    ExpressibleByStringLiteral, CustomStringConvertible
{
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public var description: String { rawValue }
}

public enum SpecificationKind: String, Sendable, Hashable, Codable {
    case invariant
    case contract
}

/// Three-valued evaluation. `notApplicable` is counted separately in the coverage report.
public enum Evaluation: Sendable, Hashable {
    case notApplicable
    case satisfied
    case violated(message: String? = nil)
}

/// A property that must hold at the initial boundary and at every later observable boundary.
public struct Invariant<State>: Sendable {
    public let id: SpecificationID

    /// Boolean form: `false` means violated. Always applicable.
    public init(_ id: SpecificationID, _ holds: @escaping @MainActor @Sendable (State) -> Bool) {
        fatalError("API sketch")
    }

    /// Three-valued form, for invariants that only apply in some states.
    public init(_ id: SpecificationID, evaluate: @escaping @MainActor @Sendable (State) -> Evaluation) {
        fatalError("API sketch")
    }
}

/// What a contract sees for one step.
///
/// New properties (e.g. runtime events in Phase 3) are added here without breaking contracts.
public struct Transition<State, Action> {
    public let before: State
    public let after: State
    /// The external action of this step. `nil` for non-action steps (Phase 3 events).
    public let action: Action?
    /// Zero-based index of the step within the trial.
    public let stepIndex: Int
}

/// A relation between the states before and after a step.
public struct Contract<State, Action>: Sendable {
    public let id: SpecificationID

    /// General form.
    public init(
        _ id: SpecificationID,
        transition evaluate: @escaping @MainActor @Sendable (Transition<State, Action>) -> Evaluation
    ) {
        fatalError("API sketch")
    }

    /// Action form: steps without an action are `notApplicable` automatically.
    public init(
        _ id: SpecificationID,
        _ evaluate: @escaping @MainActor @Sendable (_ before: State, _ action: Action, _ after: State) -> Evaluation
    ) {
        fatalError("API sketch")
    }

    /// Pattern form: `match` extracts the relevant case; `nil` means `notApplicable`.
    /// The boolean check therefore never conflates "not applicable" with "satisfied".
    public init<Matched>(
        _ id: SpecificationID,
        when match: @escaping @MainActor @Sendable (Action) -> Matched?,
        _ holds: @escaping @MainActor @Sendable (_ before: State, _ matched: Matched, _ after: State) -> Bool
    ) {
        fatalError("API sketch")
    }
}

/// An ordered set of invariants and contracts.
///
/// Report order at one boundary: invariants in declaration order, then contracts in declaration
/// order. The first violation in this order is the *primary* violation; shrinking preserves it.
public struct Specification<State, Action>: Sendable {
    public init(@SpecificationBuilder<State, Action> _ build: () -> [SpecificationItem<State, Action>]) {
        fatalError("API sketch")
    }

    /// IDs in report order.
    public var ids: [SpecificationID] { fatalError("API sketch") }
}

/// Type-erased element produced by `SpecificationBuilder`.
public struct SpecificationItem<State, Action>: Sendable {
    public var id: SpecificationID { fatalError("API sketch") }
    public var kind: SpecificationKind { fatalError("API sketch") }
}

@resultBuilder
public enum SpecificationBuilder<State, Action> {
    public static func buildExpression(_ invariant: Invariant<State>) -> [SpecificationItem<State, Action>] {
        fatalError("API sketch")
    }

    public static func buildExpression(_ contract: Contract<State, Action>) -> [SpecificationItem<State, Action>] {
        fatalError("API sketch")
    }

    public static func buildBlock(_ components: [SpecificationItem<State, Action>]...) -> [SpecificationItem<State, Action>] {
        components.flatMap { $0 }
    }

    public static func buildOptional(_ component: [SpecificationItem<State, Action>]?) -> [SpecificationItem<State, Action>] {
        component ?? []
    }

    public static func buildArray(_ components: [[SpecificationItem<State, Action>]]) -> [SpecificationItem<State, Action>] {
        components.flatMap { $0 }
    }
}
