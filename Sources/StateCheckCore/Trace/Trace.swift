#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

// MARK: - Concrete trace and codecs (DESIGN.md §5)

/// One executed action or simulation event.
public struct TraceStep<Action> {
    public var kind: TraceStepKind
    /// The action of an action step; `nil` for other step kinds.
    public var action: Action?
    /// Name of the `ActionKind` that produced the step; `nil` when replayed from a trace.
    public var kindName: String?
    /// The event of a simulation step.
    public private(set) var event: SimulationEvent?

    public init(action: Action, kindName: String? = nil) {
        self.kind = .action
        self.action = action
        self.kindName = kindName
        self.event = nil
    }

    public init(event: SimulationEvent) {
        self.kind = event.stepKind
        self.action = nil
        self.kindName = nil
        self.event = event
    }
}

extension TraceStep: Sendable where Action: Sendable {}
extension TraceStep: Equatable where Action: Equatable {}

/// Open set of step kinds. v1 readers reject anything but `action` with `unknownStepKind`.
public struct TraceStepKind: RawRepresentable, Sendable, Hashable, Codable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let action = TraceStepKind(rawValue: "action")
    public static let dependencyCompletion = Self(rawValue: "dependencyCompletion")
    public static let advanceTime = Self(rawValue: "advanceTime")
    public static let timerWake = Self(rawValue: "timerWake")

    var isSimulationEvent: Bool {
        self == .dependencyCompletion || self == .advanceTime || self == .timerWake
    }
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

extension TraceExpectation {
    /// Whether the expectation is consistent with an input that has `inputStepCount` steps:
    /// `stepCount` must be within `0...inputStepCount` (`0` = the initial boundary), and a
    /// `.violation` expectation must name a `specificationID`. Every replay entry point checks this
    /// (with a `malformedDocument` failure) before creating a system; the check lives here so the
    /// condition is written once for `replay(_ trace:)`, `replay(simulationTrace:)` and
    /// `Trace(document:codec:)`.
    func isConsistent(withInputStepCount inputStepCount: Int) -> Bool {
        (0...inputStepCount).contains(stepCount) && (status != .violation || specificationID != nil)
    }
}

/// JSON-compatible value used for payloads (DESIGN.md §5.3).
///
/// - Integer JSON numbers decode exactly into `.int` (fits `Int64`) or `.uint` (fits only
///   `UInt64`); larger integers are `malformedDocument`. There is no `Double` fallback.
/// - A number is first read as a `Decimal`. If that succeeds and the value is an integer it is
///   `.int`/`.uint` as above; otherwise it is a finite `.double`. If it cannot be read as a
///   `Decimal` (exponent beyond its range, e.g. `1e-200`), it is a `.double` when finite with
///   magnitude below 1, and rejected otherwise (`1e200` is an integer outside the range).
/// - Limit: a number with more than 38 significant digits is rounded to `Decimal` precision
///   before the integer check (e.g. `1.00000000000000000000000000000000000000000001` becomes
///   `.int(1)`). StateCheck's own writers never emit such values.
/// - `.double` must be finite; encoding a non-finite value fails.
/// - Readers in other languages lose precision above 2^53; codecs that need portable IDs should
///   encode them as strings.
/// - 状態と Action の入れ子は浅いことを前提とする。数百段を超える入れ子は符号化中にプロセスが
///   停止しうる（Phase 1 の制限）。
public enum TraceValue: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case double(Double)
    case string(String)
    case array([TraceValue])
    case object([String: TraceValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let decimal = try? container.decode(Decimal.self) {
            // Integer-ness and range are judged on the exact decimal value, before any rounding to Double.
            // `Decimal.description` writes plain digits without an exponent, so the value is an
            // integer exactly when there is no fractional part. (`NSDecimalRound` is not available
            // in FoundationEssentials on Linux.)
            let digits = decimal.description
            if !digits.contains(".") {
                if let exact = Int64(digits) {
                    self = .int(exact)
                } else if let exact = UInt64(digits) {
                    self = .uint(exact)
                } else {
                    throw DecodingError.dataCorruptedError(
                        in: container, debugDescription: "Integer outside the Int64/UInt64 range."
                    )
                }
            } else if let value = try? container.decode(Double.self), value.isFinite {
                self = .double(value)
            } else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported number.")
            }
        } else if let value = try? container.decode(Double.self) {
            // Not representable as a Decimal (e.g. 1e-200, 1e200, 0e200). A zero written with an
            // out-of-range exponent is the integer 0, as `0` and `-0.0` are. Any other finite
            // magnitude below 1 is not an integer; anything larger is an integer outside the
            // supported range. Non-zero values below the Double range fail to decode as Double.
            if value == 0 {
                self = .int(0)
            } else if value.isFinite && abs(value) < 1 {
                self = .double(value)
            } else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported number.")
            }
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([TraceValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: TraceValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value.")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .uint(let value): try container.encode(value)
        case .double(let value):
            guard value.isFinite else {
                throw EncodingError.invalidValue(value, EncodingError.Context(
                    codingPath: encoder.codingPath, debugDescription: "Non-finite number."
                ))
            }
            try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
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
        var action = EncodedAction(name: name, payload: nil)
        action.isRedacted = true
        return action
    }
}

/// User-supplied (or `Codable`-derived) codec for actions. Arbitrary actions are never assumed
/// to be serializable. Closures are `@MainActor @Sendable` so that they may read main-actor
/// state (decision D2).
public struct TraceCodec<Action>: Sendable {
    let encodeAction: @MainActor @Sendable (Action) throws -> EncodedAction
    let decodeAction: @MainActor @Sendable (EncodedAction) throws -> Action
    let redactsPayloadsFlag: Bool

    public init(
        encode: @escaping @MainActor @Sendable (Action) throws -> EncodedAction,
        decode: @escaping @MainActor @Sendable (EncodedAction) throws -> Action
    ) {
        self.encodeAction = encode
        self.decodeAction = decode
        self.redactsPayloadsFlag = false
    }

    private init(
        encodeAction: @escaping @MainActor @Sendable (Action) throws -> EncodedAction,
        decodeAction: @escaping @MainActor @Sendable (EncodedAction) throws -> Action,
        redactsPayloadsFlag: Bool
    ) {
        self.encodeAction = encodeAction
        self.decodeAction = decodeAction
        self.redactsPayloadsFlag = redactsPayloadsFlag
    }

    /// Returns a codec that redacts the payloads of the actions `shouldRedact` selects. A codec
    /// built this way switches `OutputPolicy` to its redacted defaults.
    public func redacting(_ shouldRedact: @escaping @MainActor @Sendable (Action) -> Bool) -> TraceCodec<Action> {
        let original = encodeAction
        return TraceCodec(
            encodeAction: { action in
                let encoded = try original(action)
                return shouldRedact(action) ? EncodedAction.redacted(name: encoded.name) : encoded
            },
            decodeAction: decodeAction,
            redactsPayloadsFlag: true
        )
    }

    /// `true` when produced by `redacting(_:)`.
    public var redactsPayloads: Bool { redactsPayloadsFlag }
}

extension TraceCodec where Action: Codable {
    /// For enums using the synthesized `Codable` form (SE-0295), whose encoding is a single-key
    /// object `{"caseName": {...}}`: the key is `name`, its value is `payload`. Any other encoding
    /// fails with `TraceEncodingFailure.unsupportedActionEncoding`. Keys are sorted; the payload
    /// is deterministic only if the action's own encoding is (e.g. no `Set`).
    public static var codable: TraceCodec<Action> {
        TraceCodec(
            encode: { @MainActor @Sendable (action: Action) throws -> EncodedAction in
                let value = try encodeToValue(action)
                guard case .object(let entries) = value, entries.count == 1, let entry = entries.first else {
                    throw TraceEncodingFailure(code: .unsupportedActionEncoding, stepIndex: nil)
                }
                return EncodedAction(name: entry.key, payload: entry.value)
            },
            decode: { @MainActor @Sendable (encoded: EncodedAction) throws -> Action in
                if encoded.isRedacted {
                    throw TraceDecodingFailure(reason: InvalidTraceReason(code: .redactedPayload))
                }
                let wrapped = TraceValue.object([encoded.name: encoded.payload ?? .object([:])])
                do {
                    return try wrapped.decode(as: Action.self)
                } catch let error as DecodingError {
                    let isUnknownName = error.codingPathIsEmpty
                    throw TraceDecodingFailure(
                        reason: InvalidTraceReason(code: isUnknownName ? .unknownActionName : .actionDecodingFailed)
                    )
                } catch {
                    throw TraceDecodingFailure(reason: InvalidTraceReason(code: .actionDecodingFailed))
                }
            }
        )
    }

    /// For any `Codable` action: `name` gives a stable name, the whole encoding is the payload.
    public static func codable(name: @escaping @MainActor @Sendable (Action) -> String) -> TraceCodec<Action> {
        TraceCodec(
            encode: { @MainActor @Sendable (action: Action) throws -> EncodedAction in
                EncodedAction(name: name(action), payload: try encodeToValue(action))
            },
            decode: { @MainActor @Sendable (encoded: EncodedAction) throws -> Action in
                // A redacted action has no payload, so it reports `actionDecodingFailed` here (card §4.5);
                // the replay entry point maps redacted steps to `redactedPayload` before calling the codec.
                guard let payload = encoded.payload else {
                    throw TraceDecodingFailure(reason: InvalidTraceReason(code: .actionDecodingFailed))
                }
                if encoded.isRedacted {
                    throw TraceDecodingFailure(reason: InvalidTraceReason(code: .redactedPayload))
                }
                let action: Action
                do {
                    action = try payload.decode(as: Action.self)
                } catch {
                    throw TraceDecodingFailure(reason: InvalidTraceReason(code: .actionDecodingFailed))
                }
                guard name(action) == encoded.name else {
                    throw TraceDecodingFailure(reason: InvalidTraceReason(code: .unknownActionName))
                }
                return action
            }
        )
    }
}

/// Maps the `EncodingError` that `JSONEncoder` throws (non-finite doubles) to the public failure.
/// Any other error (e.g. one thrown by the action's own `encode(to:)`) propagates unchanged, so that
/// `DocumentWriter` reports it as `codecThrew`.
private func encodeToValue<T: Encodable>(_ value: T) throws -> TraceValue {
    do {
        return try TraceValue(encoding: value)
    } catch is EncodingError {
        throw TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: nil)
    }
}

private extension DecodingError {
    var codingPathIsEmpty: Bool {
        switch self {
        case .typeMismatch(_, let context), .valueNotFound(_, let context),
             .keyNotFound(_, let context), .dataCorrupted(let context):
            context.codingPath.isEmpty
        @unknown default:
            false
        }
    }
}

public struct TraceEncodingFailure: Error, Sendable, Hashable {
    public var code: Code
    public var stepIndex: Int?

    public struct Code: RawRepresentable, Sendable, Hashable, Codable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let unsupportedActionEncoding = Code(rawValue: "unsupportedActionEncoding")
        public static let unsupportedStepKind = Code(rawValue: "unsupportedStepKind")
        public static let nonFiniteNumber = Code(rawValue: "nonFiniteNumber")
        public static let codecThrew = Code(rawValue: "codecThrew")
    }
}

/// Opt-in encoding of observed states. Without it, states are not written to JSON.
public struct StateCodec<State>: Sendable {
    let encodeState: @MainActor @Sendable (State) throws -> TraceValue

    public init(encode: @escaping @MainActor @Sendable (State) throws -> TraceValue) {
        self.encodeState = encode
    }
}

extension StateCodec where State: Encodable {
    public static var encodable: StateCodec<State> {
        StateCodec { @MainActor @Sendable (state: State) throws -> TraceValue in
            try TraceValue(encoding: state)
        }
    }
}
