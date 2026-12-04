// MARK: - Choice sequence (DESIGN.md §4)

/// The primary, shrinkable record of one trial: every random decision as a non-negative integer.
///
/// In JSON (`statecheck.choices` v1) every `UInt64` — including `values` — is written as a decimal
/// string so that it round-trips across machines and languages (DESIGN.md §5.3).
public struct ChoiceSequence: Sendable, Hashable, Codable {
    /// Normalized values: each value is the one actually used (already clamped to its range).
    public var values: [UInt64]
    /// End offset (exclusive) into `values` of each executed step. Strictly increasing, the last
    /// element equals `values.count`, and each step consumes exactly what its generator draws.
    /// `replay(choices:)` validates all of this and reports a reason code on mismatch.
    public var stepEnds: [Int]
    public var metadata: ChoiceMetadata

    public init(values: [UInt64], stepEnds: [Int], metadata: ChoiceMetadata) {
        self.values = values
        self.stepEnds = stepEnds
        self.metadata = metadata
    }
}

/// Versioned separately from the concrete trace schema.
public struct ChoiceMetadata: Sendable, Hashable, Codable {
    public var format: String
    public var version: Int
    /// PRNG algorithm and its version, e.g. `"splitmix64/1"`.
    public var prng: String
    /// Integer mapping used by `ChoiceSource.draw(upTo:)`, e.g. `"multiplyHigh/1"`.
    public var drawMapping: String
    public var outOfRangePolicy: OutOfRangePolicy
    public var disabledKindPolicy: DisabledKindPolicy
    /// `ActionGenerator.fingerprint` at recording time (canonical string, not a hash).
    public var generatorFingerprint: String

    public init(generatorFingerprint: String) {
        self.format = "statecheck.choices"
        self.version = 1
        self.prng = "splitmix64/1"
        self.drawMapping = "multiplyHigh/1"
        self.outOfRangePolicy = .clampAndNormalize
        self.disabledKindPolicy = .reject
        self.generatorFingerprint = generatorFingerprint
    }
}

public enum OutOfRangePolicy: String, Sendable, Hashable, Codable {
    /// Shrink candidates: values beyond the current range are clamped to the upper end and the
    /// clamped value is recorded. Public `replay(choices:)` rejects out-of-range values instead,
    /// because a recorded sequence is always normalized.
    case clampAndNormalize
}

public enum DisabledKindPolicy: String, Sendable, Hashable, Codable {
    /// Replaying a kind index that is disabled in the current state invalidates the candidate.
    case reject
}

/// Why generation stopped before producing a value.
public enum GenerationStop: Error, Sendable, Hashable {
    /// The sequence ran out. Shrink candidates: the partial step is not executed. Public
    /// `replay(choices:)`: reported as `invalidTrace(choicesExhausted)`.
    case exhausted
    /// The candidate is invalid (e.g. disabled action kind, payload that no longer exists).
    /// Only meaningful while replaying; thrown during seeded generation it is a generator failure.
    case rejected(reason: String)
    /// The generator itself is broken in this state (empty domain, negative count). Reported as
    /// `systemError(phase: .generate)`; never shrunk.
    case generatorFailure(GeneratorFailure)
}

public struct GeneratorFailure: Sendable, Hashable, Codable {
    public var code: Code
    public var detail: String?

    public init(code: Code, detail: String? = nil) {
        self.code = code
        self.detail = detail
    }

    public struct Code: RawRepresentable, Sendable, Hashable, Codable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let emptyDomain = Code(rawValue: "emptyDomain")
        public static let invalidCount = Code(rawValue: "invalidCount")
        public static let rejectedDuringGeneration = Code(rawValue: "rejectedDuringGeneration")
    }
}

/// Source of choices during generation. Records while generating from a seed; reads while
/// replaying a `ChoiceSequence`.
public struct ChoiceSource: Sendable {
    /// Draws an integer in `0...maxValue` (inclusive, so the full `UInt64` width is expressible).
    /// Seeded generation maps a SplitMix64 output `x` to `x.multipliedFullWidth(by: maxValue + 1).high`
    /// (or `x` itself when `maxValue == .max`). Replay clamps (shrinking) or rejects (public
    /// replay) values above `maxValue`. Shrinks toward 0.
    public mutating func draw(upTo maxValue: UInt64) throws(GenerationStop) -> UInt64 {
        fatalError("API sketch")
    }
}

// MARK: - Value generators

/// A generator of values driven by a `ChoiceSource`. Shrinking happens on the choice sequence,
/// so generators carry no shrinker of their own.
///
/// Closures are `@MainActor @Sendable` (decision D2): they run on the main actor during a trial,
/// so they may capture non-`Sendable` state that lives there (e.g. the `State` passed to
/// `ActionKind.generate`).
public struct Gen<Value>: Sendable {
    @usableFromInline
    let body: @MainActor @Sendable (inout ChoiceSource) throws(GenerationStop) -> Value

    public init(_ run: @escaping @MainActor @Sendable (inout ChoiceSource) throws(GenerationStop) -> Value) {
        self.body = run
    }

    @MainActor
    public func run(_ source: inout ChoiceSource) throws(GenerationStop) -> Value {
        try body(&source)
    }

    public func map<T>(_ transform: @escaping @MainActor @Sendable (Value) -> T) -> Gen<T> {
        let body = self.body
        return Gen<T> { (source: inout ChoiceSource) throws(GenerationStop) -> T in
            transform(try body(&source))
        }
    }

    public func flatMap<T>(_ transform: @escaping @MainActor @Sendable (Value) -> Gen<T>) -> Gen<T> {
        let body = self.body
        return Gen<T> { (source: inout ChoiceSource) throws(GenerationStop) -> T in
            try transform(try body(&source)).run(&source)
        }
    }
}

extension Gen where Value: Sendable {
    public static func always(_ value: Value) -> Gen<Value> {
        Gen { (_: inout ChoiceSource) throws(GenerationStop) -> Value in value }
    }
}

extension Gen {
    /// Picks an element by index; shrinks toward the first element. Empty `elements` is a
    /// generator failure (`emptyDomain`). Main-actor isolated so that non-`Sendable` elements
    /// obtained from the state can be used.
    @MainActor
    public static func element(of elements: [Value]) -> Gen<Value> {
        Gen { (source: inout ChoiceSource) throws(GenerationStop) -> Value in
            guard !elements.isEmpty else { throw .generatorFailure(GeneratorFailure(code: .emptyDomain)) }
            let index = try source.draw(upTo: UInt64(elements.count - 1))
            return elements[Int(index)]
        }
    }

    /// Picks one generator by index, then runs it. Empty `generators` is `emptyDomain`.
    public static func oneOf(_ generators: [Gen<Value>]) -> Gen<Value> {
        Gen { (source: inout ChoiceSource) throws(GenerationStop) -> Value in
            guard !generators.isEmpty else { throw .generatorFailure(GeneratorFailure(code: .emptyDomain)) }
            let index = try source.draw(upTo: UInt64(generators.count - 1))
            return try generators[Int(index)].run(&source)
        }
    }

    /// Draws the length first (offset from `count.lowerBound`), then the elements. A negative
    /// lower bound is `invalidCount`.
    public static func array(of element: Gen<Value>, count: ClosedRange<Int>) -> Gen<[Value]> {
        fatalError("API sketch")
    }
}

extension Gen where Value == Int {
    /// Any range, including `Int.min...Int.max`. The recorded choice `k` is the rank of the value
    /// in the order `t, t+1, t-1, t+2, t-2, …` (values outside the range skipped), where `t` is the
    /// element of the range closest to zero. Shrinks toward `t`.
    public static func int(in range: ClosedRange<Int>) -> Gen<Int> { fatalError("API sketch") }
}

extension Gen where Value == Bool {
    /// Shrinks toward `false`.
    public static var bool: Gen<Bool> { fatalError("API sketch") }
}

// MARK: - Action generator (DESIGN.md §3.3)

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
    public var fingerprint: String { fatalError("API sketch") }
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
