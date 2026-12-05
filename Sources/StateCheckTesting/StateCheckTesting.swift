import StateCheckCore
import Testing

// MARK: - Swift Testing integration (DESIGN.md §7)
//
// The core never calls `Issue.record`. These helpers turn the *final* result into at most one
// issue, recorded from the calling test's task so that Swift Testing attributes it correctly.
// Nothing here changes process-wide settings.

/// Explores and records one issue unless the verdict is `.passed`.
///
/// StateCheck records one issue per verdict (a configuration error also yields one issue and a
/// `nil` result). If saving the attachment fails, Swift Testing may record a separate warning
/// issue of its own.
///
/// When a `codec` is given, the result JSON is built from the trace; Core limits the nesting depth
/// of the values a codec may produce (see `TraceValue`), and a codec that exceeds it is outside
/// the supported contract.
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
    let result: ExplorationResult<System.State, System.Action>
    do throws(ConfigurationError) {
        result = try await explore(
            specification, actions: actions, configuration: configuration, makeSystem: makeSystem
        )
    } catch {
        Issue.record(Comment(rawValue: configurationErrorComment(error)), sourceLocation: sourceLocation)
        return nil
    }
    result.recordIssue(codec: codec, sourceLocation: sourceLocation)
    return result
}

/// For detection-power fixtures: records one issue unless the exploration finds a violation of
/// `id` (after shrinking).
///
/// StateCheck records one issue per verdict. If saving the attachment fails, Swift Testing may
/// record a separate warning issue of its own. The nesting-depth limit of codec values
/// (see `TraceValue`) applies to `codec` as well.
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
    let result: ExplorationResult<System.State, System.Action>
    do throws(ConfigurationError) {
        result = try await explore(
            specification, actions: actions, configuration: configuration, makeSystem: makeSystem
        )
    } catch {
        Issue.record(Comment(rawValue: configurationErrorComment(error)), sourceLocation: sourceLocation)
        return nil
    }
    if result.verdict == .violated(id) { return result }
    let report = makeIssueReport(
        for: result,
        codec: codec,
        headline: "Expected a violation of \"\(id)\", but the verdict was \(verdictDescription(result.verdict))."
    )
    record(report, sourceLocation: sourceLocation)
    return result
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
    ///
    /// Core limits the nesting depth of the values a codec produces (see `TraceValue`); a codec
    /// that exceeds the limit is outside the supported contract.
    @MainActor
    public func issueReport(codec: TraceCodec<Action>? = nil) -> IssueReport? {
        if verdict == .passed { return nil }
        return makeIssueReport(for: self, codec: codec, headline: defaultHeadline(for: self))
    }

    /// Records at most one issue for a non-passing verdict, with the result JSON attached when a
    /// codec is given and encoding succeeds.
    ///
    /// StateCheck records one issue per verdict. If saving the attachment fails, Swift Testing may
    /// record a separate warning issue of its own. See `issueReport(codec:)` for the codec's
    /// nesting-depth limit (`TraceValue`).
    @MainActor
    public func recordIssue(
        codec: TraceCodec<Action>? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let report = issueReport(codec: codec) else { return }
        record(report, sourceLocation: sourceLocation)
    }
}

/// Records exactly one issue, then the attachment. Called synchronously from the caller's task.
@MainActor
private func record(_ report: IssueReport, sourceLocation: SourceLocation) {
    Issue.record(Comment(rawValue: report.comment), sourceLocation: sourceLocation)
    if let bytes = report.attachment {
        Attachment.record(bytes, named: "statecheck-result.json", sourceLocation: sourceLocation)
    }
}
