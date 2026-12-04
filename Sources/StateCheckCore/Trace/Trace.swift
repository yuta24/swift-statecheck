// MARK: - Concrete trace and codecs (DESIGN.md §5)

/// One executed step. Phase 1 steps are always actions. Phase 3 adds event steps through a
/// Core-owned, typed event description; `action` stays as the accessor for action steps.
public struct TraceStep<Action> {
    public var kind: TraceStepKind
    /// The action of an action step; `nil` for other step kinds.
    public var action: Action?
    /// Name of the `ActionKind` that produced the step; `nil` when replayed from a trace.
    public var kindName: String?

    public init(action: Action, kindName: String? = nil) {
        self.kind = .action
        self.action = action
        self.kindName = kindName
    }
}

extension TraceStep: Sendable where Action: Sendable {}
extension TraceStep: Equatable where Action: Equatable {}

/// Open set of step kinds. v1 readers reject anything but `action` with `unknownStepKind`.
public struct TraceStepKind: RawRepresentable, Sendable, Hashable, Codable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let action = TraceStepKind(rawValue: "action")
}

/// A concrete, seed-free sequence of steps plus the outcome it is expected to reproduce.
public struct Trace<Action> {
    public var steps: [TraceStep<Action>]
    public var expectation: TraceExpectation?

    public init(steps: [TraceStep<Action>], expectation: TraceExpectation? = nil) {
        self.steps = steps
        self.expectation = expectation
    }
}

extension Trace: Sendable where Action: Sendable {}

/// What replaying the trace should produce (DESIGN.md §5.4). Reproduced iff status, specification
/// ID (violation), reason code (notQuiescent / systemError phase) and `stepCount` all match *and*
/// the replay stopped after the last input step.
public struct TraceExpectation: Sendable, Hashable, Codable {
    public var status: Verdict.Status
    /// Required when `status == .violation`.
    public var specificationID: SpecificationID?
    /// `NotQuiescentReason.Code` or `SystemErrorInfo.Phase` raw value, when applicable.
    public var reasonCode: String?
    /// Number of steps after which the outcome occurs. `0` = initial state.
    public var stepCount: Int

    public init(status: Verdict.Status, specificationID: SpecificationID? = nil, reasonCode: String? = nil, stepCount: Int) {
        self.status = status
        self.specificationID = specificationID
        self.reasonCode = reasonCode
        self.stepCount = stepCount
    }
}

/// JSON-compatible value used for payloads (DESIGN.md §5.3).
///
/// - Integer JSON numbers decode exactly into `.int` (fits `Int64`) or `.uint` (fits only
///   `UInt64`); larger integers are `malformedDocument`. There is no `Double` fallback.
/// - `.double` must be finite; encoding a non-finite value fails.
/// - Readers in other languages lose precision above 2^53; codecs that need portable IDs should
///   encode them as strings.
public enum TraceValue: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case double(Double)
    case string(String)
    case array([TraceValue])
    case object([String: TraceValue])
}

/// Encoded form of one action.
///
/// - `payload == nil && !isRedacted`: the action has no payload (`payload` absent in JSON).
/// - `payload == .null`: the payload is JSON `null`.
/// - `isRedacted`: the payload was removed; `payload` must be `nil`. Not replayable.
public struct EncodedAction: Sendable, Hashable {
    public var name: String
    public var payload: TraceValue?
    public var isRedacted: Bool

    public init(name: String, payload: TraceValue?) {
        self.name = name
        self.payload = payload
        self.isRedacted = false
    }

    public static func redacted(name: String) -> EncodedAction {
        fatalError("PR-8")
    }
}

/// User-supplied (or `Codable`-derived) codec for actions. Arbitrary actions are never assumed
/// to be serializable. Closures are `@MainActor @Sendable` so that they may read main-actor
/// state (decision D2).
public struct TraceCodec<Action>: Sendable {
    public init(
        encode: @escaping @MainActor @Sendable (Action) throws -> EncodedAction,
        decode: @escaping @MainActor @Sendable (EncodedAction) throws -> Action
    ) {
        fatalError("PR-8")
    }

    /// Returns a codec that redacts the payloads of the actions `shouldRedact` selects. A codec
    /// built this way switches `OutputPolicy` to its redacted defaults.
    public func redacting(_ shouldRedact: @escaping @MainActor @Sendable (Action) -> Bool) -> TraceCodec<Action> {
        fatalError("PR-8")
    }

    /// `true` when produced by `redacting(_:)`.
    public var redactsPayloads: Bool { fatalError("PR-8") }
}

extension TraceCodec where Action: Codable {
    /// For enums using the synthesized `Codable` form (SE-0295), whose encoding is a single-key
    /// object `{"caseName": {...}}`: the key is `name`, its value is `payload`. Any other encoding
    /// fails with `TraceEncodingFailure.unsupportedActionEncoding`. Keys are sorted; the payload
    /// is deterministic only if the action's own encoding is (e.g. no `Set`).
    public static var codable: TraceCodec<Action> { fatalError("PR-8") }

    /// For any `Codable` action: `name` gives a stable name, the whole encoding is the payload.
    public static func codable(name: @escaping @MainActor @Sendable (Action) -> String) -> TraceCodec<Action> {
        fatalError("PR-8")
    }
}

public struct TraceEncodingFailure: Error, Sendable, Hashable {
    public var code: Code
    public var stepIndex: Int?

    public struct Code: RawRepresentable, Sendable, Hashable, Codable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let unsupportedActionEncoding = Code(rawValue: "unsupportedActionEncoding")
        public static let nonFiniteNumber = Code(rawValue: "nonFiniteNumber")
        public static let codecThrew = Code(rawValue: "codecThrew")
    }
}

/// Opt-in encoding of observed states. Without it, states are not written to JSON.
public struct StateCodec<State>: Sendable {
    public init(encode: @escaping @MainActor @Sendable (State) throws -> TraceValue) {
        fatalError("PR-8")
    }
}

extension StateCodec where State: Encodable {
    public static var encodable: StateCodec<State> { fatalError("PR-8") }
}
