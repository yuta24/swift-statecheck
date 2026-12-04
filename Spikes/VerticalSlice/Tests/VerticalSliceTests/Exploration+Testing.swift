import Testing
@testable import VerticalSlice

func expectPassed(
    _ report: ExplorationReport,
    sourceLocation: SourceLocation = #_sourceLocation,
    recordIssue: (String, SourceLocation) -> Void = { message, location in
        Issue.record(Comment(rawValue: message), sourceLocation: location)
    }
) {
    guard report.status != .passed else { return }
    let detail = report.specificationID ?? report.invalidTraceReason
        ?? report.observationFailure.map { String(describing: $0.reason) } ?? report.status.rawValue
    recordIssue("Exploration ended with \(report.status.rawValue) (\(detail)) after \(report.trace.count) steps",
                sourceLocation)
}
