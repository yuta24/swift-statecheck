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
        self.init(name, weight: weight, isEnabled: isEnabled) { _ in Gen.always(action) }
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
        self.version = version
        self.kinds = kinds()
    }

    /// Canonical, length-prefixed string: `"gen/1;" + len(version) + ":" + version` followed by
    /// `";" + len(name) + ":" + name` for each kind in order (lengths in UTF-8 bytes). Stable
    /// across processes and platforms; recorded verbatim in `ChoiceMetadata`.
    public var fingerprint: String {
        var result = "gen/1;\(version.utf8.count):\(version)"
        for kind in kinds {
            result += ";\(kind.name.utf8.count):\(kind.name)"
        }
        return result
    }

    /// Validate once at the start of exploration or choice replay, before creating any system.
    func validate() throws(ConfigurationError) {
        guard !kinds.isEmpty else { throw .noActionKinds }
        guard kinds.count <= 10_000 else { throw .invalidBudget("actionKinds.count") }

        var names = Set<String>()
        for kind in kinds {
            guard names.insert(kind.name).inserted else { throw .duplicateActionKindName(kind.name) }
            guard (1...1_000_000).contains(kind.weight) else {
                throw .invalidWeight(kind: kind.name, weight: kind.weight)
            }
        }
    }

    /// Evaluate eligibility once per selection boundary, in declaration order, for generation and coverage.
    @MainActor
    func enabledKindIndices(in state: State) -> [Int] {
        kinds.indices.filter { kinds[$0].isEnabled(state) }
    }

    /// Generate using the enabled indices for this state after validating the configuration.
    /// A seeded dead end returns nil. Replay still rejects a recorded disabled kind.
    /// The caller commits the choices with `finishStep()` immediately before sending.
    @MainActor
    func generate(
        in state: State,
        enabledKindIndices: [Int],
        using source: inout ChoiceSource
    ) throws(GenerationStop) -> (kindIndex: Int, action: Action)? {
        var isSeeded = false
        let index = try source.drawKind(count: kinds.count, isEnabled: enabledKindIndices.contains) { random in
            // ChoiceSource calls the selector only when generating from a seed.
            isSeeded = true
            guard let last = enabledKindIndices.last else { return nil }

            // Validation bounds the total by 10,000 * 1,000,000.
            let totalWeight = enabledKindIndices.reduce(UInt64(0)) { $0 + UInt64(kinds[$1].weight) }
            var ticket = random.next(upTo: totalWeight - 1)
            for index in enabledKindIndices.dropLast() {
                let weight = UInt64(kinds[index].weight)
                if ticket < weight { return index }
                ticket -= weight
            }
            return last
        }
        guard let index else { return nil }

        do {
            let action = try kinds[index].generate(state).run(&source)
            return (index, action)
        } catch .rejected(let reason) where isSeeded {
            throw .generatorFailure(GeneratorFailure(code: .rejectedDuringGeneration, detail: reason))
        }
    }
}

@resultBuilder
public enum ActionKindBuilder<State, Action> {
    public static func buildExpression(_ kind: ActionKind<State, Action>) -> [ActionKind<State, Action>] { [kind] }
    public static func buildBlock(_ components: [ActionKind<State, Action>]...) -> [ActionKind<State, Action>] {
        components.flatMap { $0 }
    }
    public static func buildOptional(_ component: [ActionKind<State, Action>]?) -> [ActionKind<State, Action>] {
        component ?? []
    }
    public static func buildArray(_ components: [[ActionKind<State, Action>]]) -> [ActionKind<State, Action>] {
        components.flatMap { $0 }
    }
}
