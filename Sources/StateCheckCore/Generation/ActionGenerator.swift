/// One kind of external action. The list of kinds is a fixed enumeration: the kind choice is the
/// index in `ActionGenerator.kinds`, independent of the current state.
public struct ActionKind<State, Action>: Sendable {
    public let name: String
    /// Relative weight among the kinds enabled at a boundary. Must be in `1...1_000_000`
    /// (`ConfigurationError.invalidWeight`). Affects seeded generation only, never replay.
    public let weight: Int
    let isEnabled: @MainActor @Sendable (State) -> Bool
    let generate: @MainActor @Sendable (State) -> Gen<Action>

    /// - Parameters:
    ///   - isEnabled: reviewable precondition. Disabled kinds are never generated; replaying one
    ///     rejects the candidate.
    ///   - generate: builds the action (and its payload) from the current state. The user who
    ///     writes it is responsible for producing only *external* actions (DESIGN.md §3.3).
    public init(
        _ name: String,
        weight: Int = 1,
        isEnabled: @escaping @MainActor @Sendable (State) -> Bool = { _ in true },
        generate: @escaping @MainActor @Sendable (State) -> Gen<Action>
    ) {
        self.name = name
        self.weight = weight
        self.isEnabled = isEnabled
        self.generate = generate
    }
}

extension ActionKind where Action: Sendable {
    /// Payload-free kind.
    public init(
        _ name: String,
        weight: Int = 1,
        isEnabled: @escaping @MainActor @Sendable (State) -> Bool = { _ in true },
        action: Action
    ) {
        fatalError("PR-4")
    }
}

/// Generates only the external actions that are listed explicitly (CONCEPT §7). There is no
/// automatic enumeration of all cases of `Action`.
public struct ActionGenerator<State, Action>: Sendable {
    public let kinds: [ActionKind<State, Action>]
    /// Bump whenever the meaning of recorded choices changes: kinds added, removed or reordered,
    /// a catalog or `Gen` changed, a weight-independent draw added. The fingerprint detects only
    /// changes to `version` and the kind names; everything else is the author's responsibility.
    public let version: String

    public init(version: String = "1", @ActionKindBuilder<State, Action> _ kinds: () -> [ActionKind<State, Action>]) {
        fatalError("PR-4")
    }

    /// Canonical, length-prefixed string: `"gen/1;" + len(version) + ":" + version` followed by
    /// `";" + len(name) + ":" + name` for each kind in order (lengths in UTF-8 bytes). Stable
    /// across processes and platforms; recorded verbatim in `ChoiceMetadata`.
    public var fingerprint: String { fatalError("PR-4") }
}

@resultBuilder
public enum ActionKindBuilder<State, Action> {
    public static func buildExpression(_ kind: ActionKind<State, Action>) -> [ActionKind<State, Action>] { fatalError("PR-4") }
    public static func buildBlock(_ components: [ActionKind<State, Action>]...) -> [ActionKind<State, Action>] {
        fatalError("PR-4")
    }
    public static func buildOptional(_ component: [ActionKind<State, Action>]?) -> [ActionKind<State, Action>] {
        fatalError("PR-4")
    }
    public static func buildArray(_ components: [[ActionKind<State, Action>]]) -> [ActionKind<State, Action>] {
        fatalError("PR-4")
    }
}
