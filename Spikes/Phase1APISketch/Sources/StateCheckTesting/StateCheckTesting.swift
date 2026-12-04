import StateCheckCore
import Testing

// MARK: - Swift Testing integration (DESIGN.md §7)
//
// The core never calls `Issue.record`. These helpers turn the *final* result into at most one
// issue, recorded from the calling test's task so that Swift Testing attributes it correctly.
// Nothing here changes process-wide settings.

/// Explores and records one issue unless the verdict is `.passed`.
@MainActor
@discardableResult
public func expectNoViolations<System: TestSystem>(
    _ specification: Specification<System.State, System.Action>,
    actions: ActionGenerator<System.State, System.Action>,
    configuration: ExplorationConfiguration = .init(),
    codec: TraceCodec<System.Action>? = nil,
    sourceLocation: SourceLocation = #_sourceLocation,
    makeSystem: @MainActor () async throws -> System
) async -> ExplorationResult<System.State, System.Action>? {
    fatalError("API sketch")
}

/// For detection-power fixtures: records one issue unless the exploration finds a violation of
/// `id` (after shrinking).
@MainActor
@discardableResult
public func expectViolation<System: TestSystem>(
    of id: SpecificationID,
    _ specification: Specification<System.State, System.Action>,
    actions: ActionGenerator<System.State, System.Action>,
    configuration: ExplorationConfiguration = .init(),
    codec: TraceCodec<System.Action>? = nil,
    sourceLocation: SourceLocation = #_sourceLocation,
    makeSystem: @MainActor () async throws -> System
) async -> ExplorationResult<System.State, System.Action>? {
    fatalError("API sketch")
}

/// What `recordIssue` records: built by a pure function so that its content (comment text,
/// attachment bytes) can be unit-tested without inspecting Swift Testing internals.
public struct IssueReport: Sendable, Hashable {
    public var comment: String
    /// UTF-8 JSON of the result document, already filtered by `OutputPolicy`. `nil` when no codec
    /// was given or encoding failed.
    public var attachment: [UInt8]?
    /// Set when the codec failed; mentioned in `comment`. The verdict issue is still recorded.
    public var attachmentFailure: TraceEncodingFailure?
}

extension ExplorationResult {
    /// The report `recordIssue` would record; `nil` for `.passed`.
    @MainActor
    public func issueReport(codec: TraceCodec<Action>? = nil) -> IssueReport? {
        fatalError("API sketch")
    }

    /// Records at most one issue for a non-passing verdict, with the result JSON attached when a
    /// codec is given and encoding succeeds.
    @MainActor
    public func recordIssue(
        codec: TraceCodec<Action>? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let report = issueReport(codec: codec) else { return }
        Issue.record(Comment(rawValue: report.comment), sourceLocation: sourceLocation)
        if let bytes = report.attachment {
            Attachment.record(bytes, named: "statecheck-result.json", sourceLocation: sourceLocation)
        }
    }
}
