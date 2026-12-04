import ComposableArchitecture
import IssueReporting
import Testing

@testable import TCAAdapterSpike

/// Collects issues instead of letting them fail the test (CONCEPT.md §10 item 5).
///
/// `IssueReporting` is a *transitive* dependency of TCA and is **not** declared in `Package.swift`.
/// It is importable here only because SwiftPM puts every product of the dependency graph on the
/// import search path. That is a public API of a public package (not TCA internal/SPI), but relying
/// on an undeclared module is fragile: see the report's "constraints" section.
final class IssueCollector: IssueReporter {
  private let storage = LockedBox<[String]>([])

  var messages: [String] { self.storage.withLock { $0 } }

  func reportIssue(
    _ message: @autoclosure () -> String?,
    severity: IssueSeverity,
    fileID: StaticString,
    filePath: StaticString,
    line: UInt,
    column: UInt
  ) {
    let text = message() ?? ""
    self.storage.withLock { $0.append(text) }
  }
}

@MainActor
@Suite("Issue collection", .serialized)
struct IssueCollectionTests {
  @Test("TestStore failures are collected, not reported, under withIssueReporters")
  func collectsTestStoreIssues() async {
    let collector = IssueCollector()
    await withIssueReporters([collector]) {
      let store = TestStore(initialState: 0) {
        Reduce<Int, Void> { state, _ in
          state += 1
          return .none
        }
      }
      // Exhaustive (`.on`) by default: with the default reporter this fails the test.
      await store.send(()) { $0 = 999 }
    }
    #expect(collector.messages.count == 1)
    #expect(collector.messages.first?.contains("state change does not match expectation") == true)
  }

  @Test("An empty reporter list silences TestStore entirely")
  func emptyReportersSilence() async {
    await withIssueReporters([]) {
      let store = TestStore(initialState: 0) {
        Reduce<Int, Void> { state, _ in
          state += 1
          return .none
        }
      }
      await store.send(()) { $0 = 999 }
      #expect(store.state == 1)
    }
  }

  @Test("Collected issues do not leak out of the withIssueReporters scope")
  func scopeIsLocal() async {
    let collector = IssueCollector()
    await withIssueReporters([collector]) {
      let store = TestStore(initialState: 0) {
        Reduce<Int, Void> { state, _ in
          state += 1
          return .none
        }
      }
      await store.send(()) { $0 = 1 }
    }
    #expect(collector.messages.isEmpty)
  }
}
