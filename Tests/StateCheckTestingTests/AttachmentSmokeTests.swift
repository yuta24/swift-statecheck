import StateCheckFixtures
import StateCheckTesting
import Testing
@testable import StateCheckCore

/// Records one issue with the result JSON attached. The attached file itself is checked by hand
/// with `swift test --attachments-path` (card PR-9 §6); `syntheticViolation` is shared from
/// `IssueTextTests.swift`.
@MainActor
struct AttachmentSmokeTests {
    @Test func resultJSONIsAttached() {
        let log = IssueLog()
        withKnownIssue {
            syntheticViolation().recordIssue(codec: .codable)
        } matching: { issue in
            log.append(issue)
            return true
        }
        #expect(log.statecheckIssues.count == 1)
    }
}
