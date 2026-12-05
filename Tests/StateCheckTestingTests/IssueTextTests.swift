import Foundation
import StateCheckFixtures
import StateCheckTesting
import Testing
@testable import StateCheckCore

struct Boom: Error {}

/// A fixed violation result that does not depend on the explorer or the shrinker.
func syntheticViolation(
    choiceCount: Int = 4,
    output: OutputPolicy = .init(),
    rejections: [String: Int] = [:],
    extraViolation: Bool = false
) -> ExplorationResult<CartState, CartAction> {
    let kindNames = ["add", "decrement", "remove"]
    let coverage = CoverageReport(
        exploration: Coverage(specificationIDs: Cart.specification.ids, actionKindNames: kindNames),
        shrinking: nil,
        specificationIDs: Cart.specification.ids,
        actionKindNames: kindNames
    )
    var violations = [
        Violation(specificationID: "cart.positive-quantity", kind: .invariant, message: "quantity 0 for A")
    ]
    if extraViolation {
        violations.append(Violation(specificationID: "cart.unique-ids", kind: .invariant, message: nil))
    }
    let metadata = ChoiceMetadata(generatorFingerprint: Cart.generator.fingerprint)
    let choices: ChoiceSequence
    if choiceCount == 4 {
        choices = ChoiceSequence(values: [0, 0, 1, 0], stepEnds: [2, 4], metadata: metadata)
    } else {
        choices = ChoiceSequence(
            values: Array(repeating: 0, count: choiceCount), stepEnds: [choiceCount], metadata: metadata
        )
    }
    let counterexample = Counterexample<CartState, CartAction>(
        specificationID: "cart.positive-quantity",
        kind: .invariant,
        violations: violations,
        steps: [
            TraceStep(action: .add(id: "A"), kindName: "add"),
            TraceStep(action: .decrement(id: "A"), kindName: "decrement"),
        ],
        originalStepCount: 5,
        choices: choices,
        originalChoices: choices,
        runIndex: 2,
        runSeed: 7,
        observation: Observation(
            before: CartState(), after: CartState(items: [CartItem(id: "A", quantity: 0)])
        ),
        shrink: ShrinkStatistics(
            candidatesTried: 10, candidatesAccepted: 2, rejections: rejections,
            timingDependentRejections: 0, stoppedBy: .fixpoint, acceptedByPass: [:]
        )
    )
    return ExplorationResult(
        verdict: .violated("cart.positive-quantity"),
        configuration: ExplorationConfiguration(seed: 42, output: output),
        runsExecuted: 3,
        counterexample: counterexample,
        inconclusive: nil,
        coverage: coverage,
        isTimingDependent: false,
        timings: nil
    )
}

@MainActor
struct IssueTextTests {
    private func lines(_ report: IssueReport?) -> [String] {
        (report?.comment ?? "").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    private var expectedTextA: String {
        let choices = syntheticViolation().counterexample!.choices
        return [
            "StateCheck: Specification \"cart.positive-quantity\" (invariant) was violated.",
            "Status: violation",
            "Seed: 42; runs executed: 3 of 100",
            "Failing run: 2 (run seed 7; diagnostic only, it does not reproduce the run)",
            "Steps: 5 -> 2 after shrinking (10 candidates tried, stopped by fixpoint)",
            "Timing dependent: no",
            "Message: quantity 0 for A",
            "Replay choices: " + String(decoding: choices.jsonBytes(), as: UTF8.self),
        ].joined(separator: "\n")
    }

    @Test func fullViolationCommentIsExact() {
        let report = syntheticViolation().issueReport()
        #expect(report?.comment == expectedTextA)
        // The literal JSON of card §5.1 (kept in sync with PR-8a's choice-sequence wire format).
        let expectedLast =
            #"Replay choices: {"metadata":{"disabledKindPolicy":"reject","drawMapping":"multiplyHigh/1","format":"statecheck.choices","generatorFingerprint":"gen/1;1:1;3:add;9:decrement;6:remove","outOfRangePolicy":"clampAndNormalize","prng":"splitmix64/1","version":1},"stepEnds":[2,4],"values":["0","0","1","0"]}"#
        #expect(lines(report).last == expectedLast)
        #expect(report?.attachment == nil)
        #expect(report?.attachmentFailure == nil)
    }

    @Test func passedHasNoReport() {
        var result = syntheticViolation()
        result.verdict = .passed
        #expect(result.issueReport() == nil)
    }

    @Test func limitIs256Values() {
        let at256 = lines(syntheticViolation(choiceCount: 256).issueReport())
        #expect(at256.filter { $0.hasPrefix("Replay choices: ") }.count == 1)

        let at257 = lines(syntheticViolation(choiceCount: 257).issueReport())
        #expect(!at257.contains { $0.hasPrefix("Replay choices: ") })
        // Without a codec there is no attachment, so the text must not point at one.
        #expect(
            at257.contains(
                "The choice sequence has 257 values (more than 256), so it is not shown here; pass a codec to include \"choices\" in the result JSON."
            ))
        #expect(!at257.contains { $0.contains("attachment") })

        // With a codec the attachment exists and is mentioned.
        let withCodec = syntheticViolation(choiceCount: 257).issueReport(codec: .codable)
        #expect(withCodec?.attachment != nil)
        #expect(
            lines(withCodec).contains(
                "The choice sequence has 257 values (more than 256), so it is not shown here; use \"choices\" in the result JSON attachment."
            ))

        // With a codec whose encoding throws, the line states only why the choices are omitted;
        // the existing attachment-failure line explains the missing attachment.
        let throwingCodec = TraceCodec<CartAction>(encode: { _ in throw Boom() }, decode: { _ in throw Boom() })
        let withFailure = syntheticViolation(choiceCount: 257).issueReport(codec: throwingCodec)
        #expect(withFailure?.attachment == nil)
        #expect(withFailure?.attachmentFailure?.code == .codecThrew)
        let failureLines = lines(withFailure)
        #expect(
            failureLines.contains(
                "The choice sequence has 257 values (more than 256), so it is not shown here."
            ))
        #expect(!failureLines.contains { $0.contains("pass a codec") })
        #expect(!failureLines.contains { $0.contains("use \"choices\"") })
        #expect(failureLines.filter { $0.contains("attachment") }.count == 1)
        #expect(
            failureLines.contains("The result JSON attachment could not be created (codecThrew, step index 0)."))
    }

    @Test func redactedPolicyHidesChoicesAndFreeText() {
        let redactedMode = lines(syntheticViolation(output: OutputPolicy(mode: .redacted)).issueReport())
        #expect(!redactedMode.contains { $0.hasPrefix("Replay choices: ") })
        #expect(!redactedMode.contains { $0.hasPrefix("Message: ") })

        let noChoices = lines(syntheticViolation(output: OutputPolicy(includeChoices: false)).issueReport())
        #expect(!noChoices.contains { $0.hasPrefix("Replay choices: ") })
        #expect(noChoices.contains("Message: quantity 0 for A"))

        let redactingCodec = TraceCodec<CartAction>.codable.redacting { _ in true }
        let byCodec = lines(syntheticViolation().issueReport(codec: redactingCodec))
        #expect(!byCodec.contains { $0.hasPrefix("Replay choices: ") })
        #expect(!byCodec.contains { $0.hasPrefix("Message: ") })
    }

    @Test func notReproducedSentence() {
        let sentence =
            "The original counterexample did not reproduce on a fresh system (or its primary violation changed), so it was not shrunk. Check that the system, its dependencies, the generators and the specification are deterministic."
        #expect(lines(syntheticViolation(rejections: ["originalNotReproduced": 1]).issueReport()).contains(sentence))
        #expect(lines(syntheticViolation(rejections: ["originalChanged": 1]).issueReport()).contains(sentence))
        #expect(!lines(syntheticViolation().issueReport()).contains(sentence))
    }

    @Test func alsoViolatedLine() {
        let report = syntheticViolation(extraViolation: true).issueReport()
        #expect(lines(report).contains("Also violated at the same boundary: cart.unique-ids"))
    }

    @Test func attachmentIsResultJSON() throws {
        let report = try #require(syntheticViolation().issueReport(codec: .codable))
        let bytes = try #require(report.attachment)
        let document = try JSONDecoder().decode(ResultDocument.self, from: Data(bytes))
        #expect(document.status == .violation)
        #expect(document.format == "statecheck.result")
        #expect(report.attachmentFailure == nil)
    }

    @Test func codecFailureKeepsTheVerdictText() {
        let codec = TraceCodec<CartAction>(encode: { _ in throw Boom() }, decode: { _ in throw Boom() })
        let report = syntheticViolation().issueReport(codec: codec)
        #expect(report?.attachment == nil)
        #expect(report?.attachmentFailure?.code == .codecThrew)
        let all = lines(report)
        #expect(all.last == "The result JSON attachment could not be created (codecThrew, step index 0).")
        #expect(all.first == lines(syntheticViolation().issueReport()).first)
    }

    @Test func generatorFailureNoticeIsShownRegardlessOfPolicy() {
        let notice = "A generator failure cannot be reproduced from a choice sequence, so no replay choices are shown."
        for output in [OutputPolicy(), OutputPolicy(mode: .redacted), OutputPolicy(includeChoices: false)] {
            var result = syntheticViolation(output: output)
            result.counterexample = nil
            result.verdict = .systemError(
                SystemErrorInfo(phase: .generate, stepIndex: 1, errorType: "E", errorDescription: nil))
            let all = lines(result.issueReport())
            #expect(all.filter { $0 == notice }.count == 1)
            #expect(!all.contains { $0.hasPrefix("Replay choices:") })
        }
    }

    @Test func headlines() {
        var notQuiescent = syntheticViolation()
        notQuiescent.counterexample = nil
        notQuiescent.verdict = .notQuiescent(NotQuiescentReason(code: .observationBudgetExceeded, detail: "d"))
        #expect(lines(notQuiescent.issueReport()).first
            == "StateCheck: A boundary could not be observed (observationBudgetExceeded).")

        var systemError = syntheticViolation()
        systemError.counterexample = nil
        systemError.verdict = .systemError(
            SystemErrorInfo(phase: .send, stepIndex: 3, errorType: "E", errorDescription: "x"))
        let systemErrorLines = lines(systemError.issueReport())
        #expect(systemErrorLines.first == "StateCheck: The system under test failed during send at step index 3.")
        #expect(systemErrorLines.contains("Error type: E"))
        #expect(!systemErrorLines.contains { $0.hasPrefix("Error description: ") })

        var incomplete = syntheticViolation()
        incomplete.counterexample = nil
        incomplete.verdict = .incomplete(IncompleteReason(code: .cancelled))
        #expect(lines(incomplete.issueReport()).first
            == "StateCheck: The exploration stopped before finishing (cancelled).")
    }
}
