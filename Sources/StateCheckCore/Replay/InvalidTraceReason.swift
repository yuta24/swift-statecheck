public struct InvalidTraceReason: Sendable, Hashable, Codable {
    public var code: Code
    /// Zero-based step (or choice-sequence step) at which the problem was found, if any.
    public var stepIndex: Int?
    public var detail: String?

    /// Phase 1 codes only. Phase 3 adds event-specific codes with its acceptance tests.
    public struct Code: RawRepresentable, Sendable, Hashable, Codable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        // Document level (checked first).
        public static let malformedDocument = Code(rawValue: "malformedDocument")
        public static let unsupportedSchemaVersion = Code(rawValue: "unsupportedSchemaVersion")
        // Concrete trace steps (all steps are decoded before anything is sent).
        public static let unknownStepKind = Code(rawValue: "unknownStepKind")
        public static let unknownActionName = Code(rawValue: "unknownActionName")
        public static let actionDecodingFailed = Code(rawValue: "actionDecodingFailed")
        public static let redactedPayload = Code(rawValue: "redactedPayload")
        // Choice sequences.
        public static let choiceMetadataMismatch = Code(rawValue: "choiceMetadataMismatch")
        public static let generatorMismatch = Code(rawValue: "generatorMismatch")
        public static let choiceBoundaryMismatch = Code(rawValue: "choiceBoundaryMismatch")
        public static let choiceOutOfRange = Code(rawValue: "choiceOutOfRange")
        public static let choicesExhausted = Code(rawValue: "choicesExhausted")
        public static let choiceRejected = Code(rawValue: "choiceRejected")
    }
}
