// MARK: - Choice sequence (DESIGN.md §4)

/// The primary, shrinkable record of one trial: every random decision as a non-negative integer.
///
/// In JSON (`statecheck.choices` v1) every `UInt64` — including `values` — is written as a decimal
/// string so that it round-trips across machines and languages (DESIGN.md §5.3).
/// The decoder accepts leading zeros and the encoder emits the shortest decimal representation.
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

    private enum CodingKeys: String, CodingKey {
        case values, stepEnds, metadata
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var encodedValues = try container.nestedUnkeyedContainer(forKey: .values)
        var values: [UInt64] = []
        while !encodedValues.isAtEnd {
            let valueDecoder = try encodedValues.superDecoder()
            let valueContainer = try valueDecoder.singleValueContainer()
            let digits = try valueContainer.decode(String.self)
            guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = UInt64(digits) else {
                throw DecodingError.dataCorruptedError(
                    in: valueContainer, debugDescription: "Expected an unsigned 64-bit decimal string."
                )
            }
            values.append(value)
        }
        self.values = values
        self.stepEnds = try container.decode([Int].self, forKey: .stepEnds)
        self.metadata = try container.decode(ChoiceMetadata.self, forKey: .metadata)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        var encodedValues = container.nestedUnkeyedContainer(forKey: .values)
        for value in values {
            try encodedValues.encode(String(value))
        }
        try container.encode(stepEnds, forKey: .stepEnds)
        try container.encode(metadata, forKey: .metadata)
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
