/// `statecheck.result` v1. See DESIGN.md §5.2 for the fields.
public struct ResultDocument: Sendable, Hashable, Codable {
    public static let format = "statecheck.result"
    public static let currentVersion = 1
    public static let schemaID = "https://yuta24.github.io/swift-statecheck/schemas/result/v1.json"

    public var format: String
    public var schemaVersion: Int
    public var producer: Producer
    public var status: Verdict.Status
    public var timingDependent: Bool
    /// The primary violation. Present only when `status == .violation`.
    public var specification: PrimaryViolation?
    /// All violations at the failing boundary, in report order. Empty unless `status == .violation`.
    public var violations: [Violation]
    public var notQuiescent: NotQuiescentReason?
    public var incomplete: IncompleteReason?
    public var systemError: SystemErrorInfo?
    public var invalidTrace: InvalidTraceReason?
    public var exploration: Exploration
    public var originalStepCount: Int?
    public var shrunkStepCount: Int?
    public var shrink: ShrinkStatistics?
    public var trace: TraceDocument?
    public var choices: ChoiceSequence?
    public var originalChoices: ChoiceSequence?
    public var observed: ObservedStates?
    /// Names of the items left out by `OutputPolicy`, in the fixed order
    /// `choices`, `originalChoices`, `freeText`, `observed`.
    public var omitted: [String]
    public var coverage: CoverageReport
    public var timings: Timings?

    public struct Producer: Sendable, Hashable, Codable {
        public var name: String
        public var version: String
    }

    public struct PrimaryViolation: Sendable, Hashable, Codable {
        public var id: SpecificationID
        public var kind: SpecificationKind
        public var message: String?
    }

    public struct Exploration: Sendable, Hashable, Codable {
        /// JSON: decimal string.
        public var seed: UInt64
        public var runsConfigured: Int
        public var runsExecuted: Int
        public var failingRunIndex: Int?
        /// JSON: decimal string.
        public var runSeed: UInt64?
        public var maxSteps: Int
        public var observationBudgetMilliseconds: Int64

        private enum CodingKeys: String, CodingKey {
            case seed, runsConfigured, runsExecuted, failingRunIndex, runSeed, maxSteps, observationBudgetMilliseconds
        }

        init(
            seed: UInt64, runsConfigured: Int, runsExecuted: Int, failingRunIndex: Int?, runSeed: UInt64?,
            maxSteps: Int, observationBudgetMilliseconds: Int64
        ) {
            self.seed = seed
            self.runsConfigured = runsConfigured
            self.runsExecuted = runsExecuted
            self.failingRunIndex = failingRunIndex
            self.runSeed = runSeed
            self.maxSteps = maxSteps
            self.observationBudgetMilliseconds = observationBudgetMilliseconds
        }

        private static func decimal(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> UInt64 {
            guard container.contains(key) else {
                throw DecodingError.keyNotFound(
                    key, DecodingError.Context(codingPath: container.codingPath, debugDescription: "Missing required key.")
                )
            }
            guard let digits = try? container.decode(String.self, forKey: key) else {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: container, debugDescription: "Expected an unsigned 64-bit decimal string."
                )
            }
            guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = UInt64(digits) else {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: container, debugDescription: "Expected an unsigned 64-bit decimal string."
                )
            }
            return value
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.seed = try Self.decimal(container, .seed)
            self.runsConfigured = try container.decode(Int.self, forKey: .runsConfigured)
            self.runsExecuted = try container.decode(Int.self, forKey: .runsExecuted)
            self.failingRunIndex = try container.decodeIfPresent(Int.self, forKey: .failingRunIndex)
            if !container.contains(.runSeed) {
                self.runSeed = nil
            } else if try container.decodeNil(forKey: .runSeed) {
                self.runSeed = nil
            } else {
                self.runSeed = try Self.decimal(container, .runSeed)
            }
            self.maxSteps = try container.decode(Int.self, forKey: .maxSteps)
            self.observationBudgetMilliseconds = try container.decode(Int64.self, forKey: .observationBudgetMilliseconds)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(String(seed), forKey: .seed)
            try container.encode(runsConfigured, forKey: .runsConfigured)
            try container.encode(runsExecuted, forKey: .runsExecuted)
            try container.encodeIfPresent(failingRunIndex, forKey: .failingRunIndex)
            if let runSeed {
                try container.encode(String(runSeed), forKey: .runSeed)
            }
            try container.encode(maxSteps, forKey: .maxSteps)
            try container.encode(observationBudgetMilliseconds, forKey: .observationBudgetMilliseconds)
        }
    }

    public struct ObservedStates: Sendable, Hashable, Codable {
        /// `nil` = key absent. `.null` = JSON `null`.
        public var before: TraceValue?
        public var after: TraceValue

        private enum CodingKeys: String, CodingKey {
            case before, after
        }

        init(before: TraceValue?, after: TraceValue) {
            self.before = before
            self.after = after
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.before = container.contains(.before) ? try container.decode(TraceValue.self, forKey: .before) : nil
            self.after = try container.decode(TraceValue.self, forKey: .after)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(before, forKey: .before)
            try container.encode(after, forKey: .after)
        }
    }

    public struct Timings: Sendable, Hashable, Codable {
        public var explorationMilliseconds: Int64
        public var shrinkingMilliseconds: Int64
    }
}

extension ResultDocument.Producer {
    static let current = Self(name: "swift-statecheck", version: "0.1.0")
}

/// `statecheck.trace` v1: the minimal document needed to replay.
public struct TraceDocument: Sendable, Hashable, Codable {
    public static let format = "statecheck.trace"
    public static let currentVersion = 1
    public static let schemaID = "https://yuta24.github.io/swift-statecheck/schemas/trace/v1.json"

    public var format: String
    public var schemaVersion: Int
    public var expectation: TraceExpectation?
    public var steps: [Step]

    /// Sets `format` and `schemaVersion` to the current values.
    public init(expectation: TraceExpectation?, steps: [Step]) {
        self.format = Self.format
        self.schemaVersion = Self.currentVersion
        self.expectation = expectation
        self.steps = steps
    }

    public struct Step: Sendable, Hashable, Codable {
        public var kind: TraceStepKind
        /// Required when `kind == .action`.
        public var name: String?
        /// Name of the `ActionKind` that produced the step. Informational.
        public var actionKind: String?
        /// `nil` = no payload (key absent). `.null` = JSON `null`.
        public var payload: TraceValue?
        /// Written as `"redacted": true`; absent when `false`.
        public var isRedacted: Bool

        public init(kind: TraceStepKind, name: String?, actionKind: String?, payload: TraceValue?, isRedacted: Bool) {
            self.kind = kind
            self.name = name
            self.actionKind = actionKind
            self.payload = payload
            self.isRedacted = isRedacted
        }

        private enum CodingKeys: String, CodingKey {
            case kind, name, actionKind, payload, redacted
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.kind = try container.decode(TraceStepKind.self, forKey: .kind)
            self.name = try container.decodeIfPresent(String.self, forKey: .name)
            self.actionKind = try container.decodeIfPresent(String.self, forKey: .actionKind)
            let hasPayload = container.contains(.payload)
            self.payload = hasPayload ? try container.decode(TraceValue.self, forKey: .payload) : nil
            if container.contains(.redacted) {
                guard let flag = try? container.decode(Bool.self, forKey: .redacted), flag else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .redacted, in: container, debugDescription: "`redacted` must be `true` when present."
                    )
                }
                guard !hasPayload else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .payload, in: container, debugDescription: "A redacted step has no payload."
                    )
                }
                self.isRedacted = true
            } else {
                self.isRedacted = false
            }
            if kind == .action && name == nil {
                throw DecodingError.keyNotFound(
                    CodingKeys.name,
                    DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "An action step needs a name.")
                )
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(kind, forKey: .kind)
            try container.encodeIfPresent(name, forKey: .name)
            try container.encodeIfPresent(actionKind, forKey: .actionKind)
            if isRedacted {
                // A redacted step never carries a payload, even when the memberwise initializer was given one.
                try container.encode(true, forKey: .redacted)
            } else {
                try container.encodeIfPresent(payload, forKey: .payload)
            }
        }
    }
}

/// Failure to turn a JSON document into a `Trace`. `replay(json:)` maps it to
/// `Verdict.invalidTrace` with zero steps sent.
public struct TraceDecodingFailure: Error, Sendable, Hashable {
    public var reason: InvalidTraceReason
}

extension ExplorationResult {
    /// Builds the machine-readable result document, applying `configuration.output`.
    @MainActor
    public func document(
        codec: TraceCodec<Action>,
        stateCodec: StateCodec<State>? = nil
    ) throws(TraceEncodingFailure) -> ResultDocument {
        try DocumentWriter.result(self, codec: codec, stateCodec: stateCodec)
    }

    /// The shrunk counterexample (or the inconclusive trial) as a replayable trace whose
    /// expectation is this result.
    public var counterexampleTrace: Trace<Action>? {
        let reasonCode: String
        switch verdict {
        case .violated(let id):
            guard let counterexample else { return nil }
            return Trace(steps: counterexample.steps, expectation: .init(
                status: .violation, specificationID: id, stepCount: counterexample.steps.count
            ))
        case .notQuiescent(let reason):
            reasonCode = reason.code.rawValue
        case .systemError(let error) where error.phase != .generate:
            reasonCode = error.phase.rawValue
        case .passed, .incomplete, .systemError, .invalidTrace:
            return nil
        }
        guard let inconclusive else { return nil }
        return Trace(steps: inconclusive.steps, expectation: .init(
            status: verdict.status, reasonCode: reasonCode, stepCount: inconclusive.steps.count
        ))
    }
}

extension Trace {
    @MainActor
    public func document(codec: TraceCodec<Action>) throws(TraceEncodingFailure) -> TraceDocument {
        try DocumentWriter.trace(self, codec: codec)
    }

    /// Decodes every step before returning; the first failing step (in order) is reported.
    @MainActor
    public init(document: TraceDocument, codec: TraceCodec<Action>) throws(TraceDecodingFailure) {
        guard document.format == TraceDocument.format, document.schemaVersion == TraceDocument.currentVersion else {
            throw TraceDecodingFailure(reason: .init(code: .unsupportedSchemaVersion))
        }
        if let expectation = document.expectation,
           expectation.stepCount < 0 || expectation.stepCount > document.steps.count
               || (expectation.status == .violation && expectation.specificationID == nil) {
            throw TraceDecodingFailure(reason: .init(code: .malformedDocument))
        }
        // Validate every step's structure before asking the codec to decode any action.
        for (index, step) in document.steps.enumerated() {
            if (step.kind == .action && step.name == nil) || (step.isRedacted && step.payload != nil) {
                throw TraceDecodingFailure(reason: .init(code: .malformedDocument, stepIndex: index))
            }
        }
        var steps: [TraceStep<Action>] = []
        steps.reserveCapacity(document.steps.count)
        for (index, step) in document.steps.enumerated() {
            guard step.kind == .action else {
                throw TraceDecodingFailure(reason: .init(code: .unknownStepKind, stepIndex: index))
            }
            guard !step.isRedacted else {
                throw TraceDecodingFailure(reason: .init(code: .redactedPayload, stepIndex: index))
            }
            do {
                // The structural check above guarantees the name for action steps.
                let action = try codec.decodeAction(EncodedAction(name: step.name!, payload: step.payload))
                steps.append(TraceStep(action: action))
            } catch let failure as TraceDecodingFailure {
                throw TraceDecodingFailure(reason: .init(code: failure.reason.code, stepIndex: index))
            } catch {
                throw TraceDecodingFailure(reason: .init(code: .actionDecodingFailed, stepIndex: index))
            }
        }
        self.init(steps: steps, expectation: document.expectation)
    }
}
