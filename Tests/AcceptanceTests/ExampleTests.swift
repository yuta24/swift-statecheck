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

/// T17: every snippet in README.md is identical to the code between the markers here and in
/// Sources/Examples/CartExample/CartExample.swift.
struct ExampleSnippetTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // AcceptanceTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // repository root

    static func read(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Lines strictly between "// snippet:begin <name>" and "// snippet:end <name>".
    static func sourceSnippet(_ name: String, in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let begin = lines.firstIndex(of: "// snippet:begin \(name)"),
              let end = lines.firstIndex(of: "// snippet:end \(name)"),
              begin < end else { return nil }
        return lines[(begin + 1)..<end].joined(separator: "\n")
    }

    /// The first ```swift block after the line "<!-- snippet: <name> -->".
    static func readmeSnippet(_ name: String, in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let marker = lines.firstIndex(of: "<!-- snippet: \(name) -->"),
              let open = lines[marker...].firstIndex(of: "```swift"),
              let close = lines[(open + 1)...].firstIndex(of: "```") else { return nil }
        return lines[(open + 1)..<close].joined(separator: "\n")
    }

    @Test(arguments: [
        ("cart-model", "Sources/Examples/CartExample/CartExample.swift"),
        ("cart-specification", "Sources/Examples/CartExample/CartExample.swift"),
        ("cart-actions", "Sources/Examples/CartExample/CartExample.swift"),
        ("cart-tests", "Tests/AcceptanceTests/ExampleTests.swift"),
        ("cart-replay", "Tests/AcceptanceTests/ExampleTests.swift"),
    ])
    func readmeMatchesSource(name: String, sourcePath: String) throws {
        let readme = try Self.read("README.md")
        let source = try Self.read(sourcePath)
        let expected = try #require(Self.sourceSnippet(name, in: source), "missing markers for \(name)")
        let actual = try #require(Self.readmeSnippet(name, in: readme), "missing README snippet \(name)")
        #expect(actual == expected)
    }
}
