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
    let evaluateState: @MainActor @Sendable (State) -> Evaluation

    /// Boolean form: `false` means violated. Always applicable.
    public init(_ id: SpecificationID, _ holds: @escaping @MainActor @Sendable (State) -> Bool) {
        self.id = id
        self.evaluateState = { holds($0) ? .satisfied : .violated() }
    }

    /// Three-valued form, for invariants that only apply in some states.
    public init(_ id: SpecificationID, evaluate: @escaping @MainActor @Sendable (State) -> Evaluation) {
        self.id = id
        self.evaluateState = evaluate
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
    /// Simulation metadata for the two observed boundaries, when running in Simulation mode.
    public let simulation: SimulationTransition?

    init(
        before: State, after: State, action: Action?, stepIndex: Int,
        simulation: SimulationTransition? = nil
    ) {
        self.before = before
        self.after = after
        self.action = action
        self.stepIndex = stepIndex
        self.simulation = simulation
    }
}

/// A relation between the states before and after a step.
public struct Contract<State, Action>: Sendable {
    public let id: SpecificationID
    let evaluateTransition: @MainActor @Sendable (Transition<State, Action>) -> Evaluation

    /// General form.
    public init(
        _ id: SpecificationID,
        transition evaluate: @escaping @MainActor @Sendable (Transition<State, Action>) -> Evaluation
    ) {
        self.id = id
        self.evaluateTransition = evaluate
    }

    /// Action form: steps without an action are `notApplicable` automatically.
    public init(
        _ id: SpecificationID,
        _ evaluate: @escaping @MainActor @Sendable (_ before: State, _ action: Action, _ after: State) -> Evaluation
    ) {
        self.id = id
        self.evaluateTransition = { transition in
            guard let action = transition.action else { return .notApplicable }
            return evaluate(transition.before, action, transition.after)
        }
    }

    /// Pattern form: `match` extracts the relevant case; `nil` means `notApplicable`.
    /// The boolean check therefore never conflates "not applicable" with "satisfied".
    public init<Matched>(
        _ id: SpecificationID,
        when match: @escaping @MainActor @Sendable (Action) -> Matched?,
        _ holds: @escaping @MainActor @Sendable (_ before: State, _ matched: Matched, _ after: State) -> Bool
    ) {
        self.id = id
        self.evaluateTransition = { transition in
            guard let action = transition.action, let matched = match(action) else { return .notApplicable }
            return holds(transition.before, matched, transition.after) ? .satisfied : .violated()
        }
    }
}

/// An ordered set of invariants and contracts.
///
/// Report order at one boundary: invariants in declaration order, then contracts in declaration
/// order. The first violation in this order is the *primary* violation; shrinking preserves it.
public struct Specification<State, Action>: Sendable {
    /// Invariants in declaration order, then contracts in declaration order (report order).
    let items: [SpecificationItem<State, Action>]

    public init(@SpecificationBuilder<State, Action> _ build: () -> [SpecificationItem<State, Action>]) {
        let declared = build()
        // Stable partition: invariants first, contracts second, each in declaration order.
        self.items = declared.filter { $0.kind == .invariant } + declared.filter { $0.kind == .contract }
    }

    /// IDs in report order.
    public var ids: [SpecificationID] { items.map(\.id) }

    /// The first ID (in report order) that appears more than once, or nil.
    /// Uniqueness is across invariants and contracts together.
    /// `explore` / `replay` throw `ConfigurationError.duplicateSpecificationID` for it.
    var firstDuplicateID: SpecificationID? {
        var seen = Set<SpecificationID>()
        for item in items where !seen.insert(item.id).inserted { return item.id }
        return nil
    }

    /// Evaluates the invariants only, in report order (the initial boundary). Every invariant is
    /// evaluated even after a violation.
    @MainActor
    func evaluateInvariants(_ state: State) -> [SpecificationResult] {
        items.compactMap { item in
            guard case let .invariant(evaluate) = item.storage else { return nil }
            return SpecificationResult(id: item.id, kind: .invariant, evaluation: evaluate(state))
        }
    }

    /// Evaluates every invariant on `transition.after`, then every contract on the transition, in
    /// report order (a later boundary). Every specification is evaluated even after a violation.
    @MainActor
    func evaluateBoundary(_ transition: Transition<State, Action>) -> [SpecificationResult] {
        items.map { item in
            switch item.storage {
            case let .invariant(evaluate):
                SpecificationResult(id: item.id, kind: .invariant, evaluation: evaluate(transition.after))
            case let .contract(evaluate):
                SpecificationResult(id: item.id, kind: .contract, evaluation: evaluate(transition))
            }
        }
    }
}

/// Type-erased element produced by `SpecificationBuilder`.
public struct SpecificationItem<State, Action>: Sendable {
    enum Storage: Sendable {
        case invariant(@MainActor @Sendable (State) -> Evaluation)
        case contract(@MainActor @Sendable (Transition<State, Action>) -> Evaluation)
    }

    let storage: Storage
    let itemID: SpecificationID

    public var id: SpecificationID { itemID }
    public var kind: SpecificationKind {
        switch storage {
        case .invariant: .invariant
        case .contract: .contract
        }
    }
}

/// One evaluation result at a boundary.
struct SpecificationResult: Sendable, Hashable {
    let id: SpecificationID
    let kind: SpecificationKind
    let evaluation: Evaluation

    var isViolation: Bool {
        if case .violated = evaluation { true } else { false }
    }

    /// The first violation in a report-ordered list is the primary violation.
    static func primaryViolation(in results: [Self]) -> Self? {
        results.first(where: \.isViolation)
    }
}

@resultBuilder
public enum SpecificationBuilder<State, Action> {
    public static func buildExpression(_ invariant: Invariant<State>) -> [SpecificationItem<State, Action>] {
        [SpecificationItem(storage: .invariant(invariant.evaluateState), itemID: invariant.id)]
    }

    public static func buildExpression(_ contract: Contract<State, Action>) -> [SpecificationItem<State, Action>] {
        [SpecificationItem(storage: .contract(contract.evaluateTransition), itemID: contract.id)]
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
