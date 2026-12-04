import SketchExamples
import StateCheckCore
import StateCheckTesting
import Testing

// Compile-only: the sketch bodies are `fatalError` stubs, so the tests are disabled.

@Suite(.disabled("API sketch: bodies are unimplemented"))
@MainActor
struct CartTests {
    @Test func correctCartHasNoViolations() async {
        await expectNoViolations(
            cartSpecification,
            actions: cartActions,
            configuration: .init(seed: 42),
            codec: .codable
        ) {
            makeCartSystem(.correct)
        }
    }

    @Test func zeroQuantityIsDetected() async throws {
        let result = try #require(await expectViolation(
            of: "cart.positive-quantity",
            cartSpecification,
            actions: cartActions
        ) {
            makeCartSystem(.allowsZeroQuantity)
        })
        #expect(result.counterexample?.steps.count == 2)
    }

    @Test func savedTraceReplaysWithoutSeed() async throws {
        let found = try await exploreCart(.removesFirstItem)
        let trace = try #require(found.counterexampleTrace)
        let document = try trace.document(codec: .codable)
        let decoded = try Trace(document: document, codec: TraceCodec<CartAction>.codable)
        let replayed = try await replay(decoded, specification: cartSpecification) {
            makeCartSystem(.removesFirstItem)
        }
        #expect(replayed.verdict == found.verdict)
        #expect(replayed.sentStepCount == replayed.inputStepCount)
        #expect(replayed.expectation == .reproduced)
    }

    @Test func nonSendableStateExplores() async throws {
        let result = try await exploreNotes()
        #expect(result.verdict == .passed)
        // The same report `recordIssue` would record, inspectable without Swift Testing internals.
        #expect(result.issueReport(codec: makeNotesCodec(catalog: NotesCatalog())) == nil)
    }
}
