import CartExample
import Foundation
import StateCheckCore
import StateCheckTesting
import Testing

// Do not import StateCheckFixtures in this file: it also declares CartItem, CartState and
// CartAction.

// snippet:begin cart-tests
@MainActor
struct CartExampleTests {
    @Test func correctCartHasNoViolations() async {
        await expectNoViolations(cartSpecification, actions: cartActions, codec: .codable) {
            makeCartSystem(.correct)
        }
    }

    @Test func zeroQuantityBugIsFound() async throws {
        let result = try #require(await expectViolation(
            of: "cart.positive-quantity",
            cartSpecification,
            actions: cartActions
        ) {
            makeCartSystem(.allowsZeroQuantity)
        })
        #expect(result.counterexample?.steps.count == 2)
    }
}
// snippet:end cart-tests

// snippet:begin cart-replay
@MainActor
struct CartReplayTests {
    @Test func savedTraceReplaysWithoutSeed() async throws {
        let result = try await explore(cartSpecification, actions: cartActions) {
            makeCartSystem(.allowsZeroQuantity)
        }
        let trace = try #require(try result.document(codec: .codable).trace)
        let bytes = try trace.jsonBytes() // Save these bytes as a regression file.

        let replayed = try await replay(
            json: bytes,
            codec: TraceCodec<CartAction>.codable,
            specification: cartSpecification
        ) {
            makeCartSystem(.allowsZeroQuantity)
        }
        #expect(replayed.expectation == .reproduced)
    }
}
// snippet:end cart-replay

/// T17: published snippets match the marked excerpts in the runnable examples.
struct ExampleSnippetTests {
    private static let tcaSource =
        "Examples/TCAAdoption/Tests/SearchFeatureStateCheckTests/SearchFeatureStateCheckTests.swift"
    private static let snippets: [(name: String, docPath: String, sourcePath: String)] = [
        ("cart-model", "README.md", "Sources/Examples/CartExample/CartExample.swift"),
        ("cart-specification", "README.md", "Sources/Examples/CartExample/CartExample.swift"),
        ("cart-actions", "README.md", "Sources/Examples/CartExample/CartExample.swift"),
        ("cart-tests", "README.md", "Tests/AcceptanceTests/ExampleTests.swift"),
        ("cart-replay", "README.md", "Tests/AcceptanceTests/ExampleTests.swift"),
        ("tca-trial-factory", "README.md", tcaSource),
        ("tca-trial-factory", "docs/phase2/MIGRATION.md", tcaSource),
        ("tca-search-specification", "docs/phase2/MIGRATION.md", tcaSource),
    ]
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // AcceptanceTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // repository root

    static func read(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private static func uniqueIndex(of marker: String, in lines: [String]) -> Int? {
        guard let index = lines.firstIndex(of: marker), index == lines.lastIndex(of: marker) else { return nil }
        return index
    }

    /// Lines strictly between "// snippet:begin <name>" and "// snippet:end <name>".
    static func sourceSnippet(_ name: String, in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let begin = uniqueIndex(of: "// snippet:begin \(name)", in: lines),
              let end = uniqueIndex(of: "// snippet:end \(name)", in: lines),
              begin < end else { return nil }
        let snippet = lines[(begin + 1)..<end].joined(separator: "\n")
        return snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : snippet
    }

    /// A single Swift fence immediately inside the matching Markdown markers.
    static func markdownSnippet(_ name: String, in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let begin = uniqueIndex(of: "<!-- snippet: \(name) -->", in: lines),
              let end = uniqueIndex(of: "<!-- /snippet: \(name) -->", in: lines),
              begin + 2 < end,
              lines[begin + 1] == "```swift",
              lines[(begin + 2)..<end].firstIndex(of: "```") == end - 1 else { return nil }
        let snippet = lines[(begin + 2)..<(end - 1)].joined(separator: "\n")
        return snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : snippet
    }

    @Test(arguments: ["README.md", "docs/phase2/MIGRATION.md"])
    func documentationMarkersAreCovered(docPath: String) throws {
        let documentation = try #require(try? Self.read(docPath), "could not read \(docPath)")
        let actual = documentation.components(separatedBy: "\n").filter {
            $0.contains("<!-- snippet:") || $0.contains("<!-- /snippet:")
        }
        let expected = Self.snippets.filter { $0.docPath == docPath }.flatMap { snippet in
            ["<!-- snippet: \(snippet.name) -->", "<!-- /snippet: \(snippet.name) -->"]
        }
        #expect(actual.sorted() == expected.sorted(), "snippet markers in \(docPath)")
    }

    @Test(arguments: snippets)
    func documentationMatchesSource(name: String, docPath: String, sourcePath: String) throws {
        let documentation = try #require(try? Self.read(docPath), "could not read \(docPath) for \(name)")
        let source = try #require(try? Self.read(sourcePath), "could not read \(sourcePath) for \(name)")
        let expected = try #require(
            Self.sourceSnippet(name, in: source), "expected one nonempty \(name) excerpt in \(sourcePath)"
        )
        let actual = try #require(
            Self.markdownSnippet(name, in: documentation), "expected one nonempty fenced \(name) snippet in \(docPath)"
        )
        #expect(actual == expected, "\(name) in \(docPath) differs from \(sourcePath)")
    }
}
