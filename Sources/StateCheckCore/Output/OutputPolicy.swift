/// Controls what leaves the process: the result JSON, the trace JSON, the Swift Testing issue
/// text and attachments (DESIGN.md §5.3). In-memory results always keep everything.
public struct OutputPolicy: Sendable, Hashable {
    public enum Mode: String, Sendable, Hashable, Codable {
        /// Default unless the codec redacts payloads.
        case full
        /// Applied automatically when the codec redacts payloads, or set explicitly.
        case redacted
    }

    /// `nil` = `.redacted` if the codec redacts payloads, otherwise `.full`.
    public var mode: Mode?
    /// Choice sequences can reconstruct redacted values (e.g. an index into a fixed ID catalog).
    /// `nil` = included in `.full`, omitted in `.redacted`.
    public var includeChoices: Bool?
    /// Specification messages and reason `detail` strings. `nil` = included in `.full`, omitted
    /// in `.redacted`.
    public var includeFreeText: Bool?
    /// Observed states, written only through a `StateCodec`. `nil` = included in `.full` when a
    /// state codec is given, omitted in `.redacted`.
    public var includeObservedStates: Bool?
    /// `String(describing: error)` for system errors. Off unless set, in every mode.
    public var includeErrorDescriptions: Bool
    /// Wall-clock timings. Off by default so that results stay byte-identical.
    public var includeTimings: Bool

    public init(
        mode: Mode? = nil,
        includeChoices: Bool? = nil,
        includeFreeText: Bool? = nil,
        includeObservedStates: Bool? = nil,
        includeErrorDescriptions: Bool = false,
        includeTimings: Bool = false
    ) {
        self.mode = mode
        self.includeChoices = includeChoices
        self.includeFreeText = includeFreeText
        self.includeObservedStates = includeObservedStates
        self.includeErrorDescriptions = includeErrorDescriptions
        self.includeTimings = includeTimings
    }
}

extension OutputPolicy {
    /// The policy with every `nil` replaced by its effective value once the codec is known.
    /// Writing an observed state also requires a `StateCodec`.
    public func resolved(codecRedactsPayloads: Bool) -> OutputPolicy {
        let mode = mode ?? (codecRedactsPayloads ? .redacted : .full)
        let includeByDefault = mode == .full
        return OutputPolicy(
            mode: mode,
            includeChoices: includeChoices ?? includeByDefault,
            includeFreeText: includeFreeText ?? includeByDefault,
            includeObservedStates: includeObservedStates ?? includeByDefault,
            includeErrorDescriptions: includeErrorDescriptions,
            includeTimings: includeTimings
        )
    }

    /// Names for `ResultDocument.omitted`, in the fixed order.
    func omittedItems(codecRedactsPayloads: Bool) -> [String] {
        let policy = resolved(codecRedactsPayloads: codecRedactsPayloads)
        var items: [String] = []
        if policy.includeChoices == false { items += ["choices", "originalChoices"] }
        if policy.includeFreeText == false { items.append("freeText") }
        if policy.includeObservedStates == false { items.append("observed") }
        return items
    }
}
