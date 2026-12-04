/// `statecheck.result` v1. See DESIGN.md §5.2 for the fields.
public struct ResultDocument: Sendable, Hashable, Codable {
    public static let format = "statecheck.result"
    public static let currentVersion = 1
    // PR-8 adds the schema fields and their encoding.
}

/// `statecheck.trace` v1: the minimal document needed to replay.
public struct TraceDocument: Sendable, Hashable, Codable {
    public static let format = "statecheck.trace"
    public static let currentVersion = 1
    // PR-8 adds the schema fields and their encoding.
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
    public var counterexampleTrace: Trace<Action>? { fatalError("PR-8") }
}

extension Trace {
    @MainActor
    public func document(codec: TraceCodec<Action>) throws(TraceEncodingFailure) -> TraceDocument {
        try DocumentWriter.trace(self, codec: codec)
    }

    /// Decodes every step before returning; the first failing step (in order) is reported.
    @MainActor
    public init(document: TraceDocument, codec: TraceCodec<Action>) throws(TraceDecodingFailure) {
        fatalError("PR-8")
    }
}
