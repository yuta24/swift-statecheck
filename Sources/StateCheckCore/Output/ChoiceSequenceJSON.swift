extension ChoiceSequence {
    /// Decodes `statecheck.choices` v1 JSON (for example the `Replay choices:` line of an issue).
    /// Metadata that cannot be decoded (an unknown policy, a missing metadata field) is
    /// `choiceMetadataMismatch`. Other malformed sequence data is `malformedDocument`.
    /// Known types with unsupported metadata values (format, version, prng, drawMapping) decode
    /// here and are reported by `replay(choices:)`.
    public init(jsonBytes: [UInt8]) throws(TraceDecodingFailure) {
        do {
            _ = try StateCheckJSON.decode(ChoiceSequenceMetadataCheck.self, from: jsonBytes)
            self = try StateCheckJSON.decode(ChoiceSequence.self, from: jsonBytes)
        } catch let failure as TraceDecodingFailure {
            throw failure
        } catch {
            throw TraceDecodingFailure(reason: .init(code: .malformedDocument))
        }
    }
}

private struct ChoiceSequenceMetadataCheck: Decodable {
    private enum CodingKeys: String, CodingKey {
        case metadata
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard container.contains(.metadata) else {
            throw TraceDecodingFailure(reason: .init(code: .malformedDocument))
        }
        do {
            _ = try container.decode(ChoiceMetadata.self, forKey: .metadata)
        } catch {
            throw TraceDecodingFailure(reason: .init(code: .choiceMetadataMismatch))
        }
    }
}
