import Foundation
import StateCheckFixtures
import StateCheckTesting
import Testing
@testable import StateCheckCore

final class IssueLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Issue] = []
    func append(_ issue: Issue) {
        lock.lock()
        recorded.append(issue)
        lock.unlock()
    }
    var issues: [Issue] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
    /// Only the verdict/configuration issues StateCheck records (not Swift Testing's own warnings,
    /// for example when saving an attachment fails).
    var statecheckIssues: [Issue] {
        issues.filter { $0.comments.first?.rawValue.hasPrefix("StateCheck: ") == true }
    }
}

@MainActor
struct StateCheckTestingTests {
    private func replayChoicesLine(in comment: String) -> String? {
        comment.split(separator: "\n").map(String.init).first { $0.hasPrefix("Replay choices: ") }
    }

    private func choices(fromLineIn comment: String) throws -> ChoiceSequence {
        let line = try #require(replayChoicesLine(in: comment))
        let rest = String(line.dropFirst("Replay choices: ".count))
        return try ChoiceSequence(jsonBytes: Array(rest.utf8))
    }

    @Test func detectsZeroQuantity() async throws {
        let result = await expectViolation(
            of: Cart.positiveQuantityID, Cart.specification, actions: Cart.generator
        ) { Cart.makeSystem(.allowsZeroQuantity) }
        let unwrapped = try #require(result)
        #expect(unwrapped.verdict == .violated(Cart.positiveQuantityID))
    }

    @Test func detectsWrongRemoval() async throws {
        let result = await expectViolation(
            of: Cart.removeDeletesOnlyTargetID, Cart.specification, actions: Cart.generator
        ) { Cart.makeSystem(.removesFirstItem) }
        let unwrapped = try #require(result)
        #expect(unwrapped.verdict == .violated(Cart.removeDeletesOnlyTargetID))
    }

    @Test func detectsInvalidInitialState() async throws {
        let result = await expectViolation(
            of: Cart.positiveQuantityID, Cart.specification, actions: Cart.generator
        ) { Cart.makeSystem(.invalidInitialState) }
        let unwrapped = try #require(result)
        #expect(unwrapped.verdict == .violated(Cart.positiveQuantityID))
        #expect(unwrapped.counterexample?.steps.count == 0)
    }

    @Test func fixedCartPasses() async throws {
        let result = await expectNoViolations(
            Cart.specification, actions: Cart.generator, codec: .codable
        ) { Cart.makeSystem(.fixed) }
        let unwrapped = try #require(result)
        #expect(unwrapped.verdict == .passed)
    }

    @Test func oneIssueAtTheCallSite() async {
        let log = IssueLog()
        var line = 0
        await withKnownIssue {
            line = #line; await expectNoViolations(Cart.specification, actions: Cart.generator) { Cart.makeSystem(.allowsZeroQuantity) }
        } matching: { issue in
            log.append(issue)
            return true
        }
        #expect(log.statecheckIssues.count == 1)
        #expect(log.statecheckIssues.first?.sourceLocation?.line == line)
        #expect(log.statecheckIssues.first?.sourceLocation?.fileID == #fileID)
    }

    @Test func wrongExpectedViolationIsOneIssue() async {
        let wrongViolation = IssueLog()
        await withKnownIssue {
            await expectViolation(
                of: Cart.removeDeletesOnlyTargetID, Cart.specification, actions: Cart.generator
            ) { Cart.makeSystem(.allowsZeroQuantity) }
        } matching: { issue in
            wrongViolation.append(issue)
            return true
        }
        #expect(wrongViolation.statecheckIssues.count == 1)
        #expect(
            wrongViolation.statecheckIssues.first?.comments.first?.rawValue.split(separator: "\n").first
                == "StateCheck: Expected a violation of \"cart.remove-deletes-only-target\", but the verdict was a violation of \"cart.positive-quantity\"."
        )

        let passed = IssueLog()
        await withKnownIssue {
            await expectViolation(
                of: Cart.removeDeletesOnlyTargetID, Cart.specification, actions: Cart.generator
            ) { Cart.makeSystem(.fixed) }
        } matching: { issue in
            passed.append(issue)
            return true
        }
        #expect(passed.statecheckIssues.count == 1)
        #expect(
            passed.statecheckIssues.first?.comments.first?.rawValue.split(separator: "\n").first
                == "StateCheck: Expected a violation of \"cart.remove-deletes-only-target\", but the verdict was passed."
        )
    }

    @Test func configurationErrorIsOneIssue() async {
        let duplicated = Specification<CartState, CartAction> {
            Invariant("dup") { _ in true }
            Invariant("dup") { _ in true }
        }
        let log = IssueLog()
        var result: ExplorationResult<CartState, CartAction>?
        await withKnownIssue {
            result = await expectNoViolations(duplicated, actions: Cart.generator) { Cart.makeSystem(.fixed) }
        } matching: { issue in
            log.append(issue)
            return true
        }
        #expect(result == nil)
        #expect(log.statecheckIssues.count == 1)
        #expect(log.statecheckIssues.first?.comments.first?.rawValue.hasPrefix("StateCheck: invalid configuration: ") == true)
    }

    @Test func codecFailureRecordsOneIssue() async {
        let codec = TraceCodec<CartAction>(encode: { _ in throw Boom() }, decode: { _ in throw Boom() })
        let log = IssueLog()
        await withKnownIssue {
            await expectNoViolations(
                Cart.specification, actions: Cart.generator, codec: codec
            ) { Cart.makeSystem(.allowsZeroQuantity) }
        } matching: { issue in
            log.append(issue)
            return true
        }
        #expect(log.statecheckIssues.count == 1)
        #expect(
            log.statecheckIssues.first?.comments.first?.rawValue
                .contains("The result JSON attachment could not be created (codecThrew") == true
        )
    }

    @Test func replayChoicesLineReproducesViolation() async throws {
        let result = try await explore(
            Cart.specification, actions: Cart.generator, configuration: ExplorationConfiguration(seed: 0)
        ) { Cart.makeSystem(.allowsZeroQuantity) }
        let comment = try #require(result.issueReport()).comment
        let sequence = try choices(fromLineIn: comment)
        let replayed = try await replay(
            choices: sequence, specification: Cart.specification, actions: Cart.generator
        ) { Cart.makeSystem(.allowsZeroQuantity) }
        #expect(replayed.verdict == result.verdict)
        let counterexample = try #require(result.counterexample)
        #expect(replayed.steps.map(\.action) == counterexample.steps.map(\.action))
    }

    @Test func replayChoicesLineReproducesSystemError() async throws {
        let specification = Specification<ThrowingState, ThrowingAction> {
            Invariant("throwing.non-negative") { $0.value >= 0 }
        }
        let result = try await explore(
            specification, actions: ThrowingSystem.generator, configuration: ExplorationConfiguration(seed: 0)
        ) { ThrowingSystem() }
        guard case .systemError(let info) = result.verdict else {
            Issue.record("expected systemError, got \(result.verdict)")
            return
        }
        #expect(info.phase == .send)
        let comment = try #require(result.issueReport()).comment
        let sequence = try choices(fromLineIn: comment)
        let replayed = try await replay(
            choices: sequence, specification: specification, actions: ThrowingSystem.generator
        ) { ThrowingSystem() }
        #expect(replayed.verdict == result.verdict)
    }

    @Test func replayChoicesLineReproducesNotQuiescent() async throws {
        let specification = Specification<SlowState, SlowAction> {
            Invariant("slow.non-negative") { $0.value >= 0 }
        }
        let budget = ObservationBudget(wallClock: .milliseconds(20))
        let result = try await explore(
            specification, actions: SlowSystem.generator,
            configuration: ExplorationConfiguration(seed: 0, runs: 1, observationBudget: budget)
        ) { SlowSystem(slowAfter: 1) }
        guard case .notQuiescent = result.verdict else {
            Issue.record("expected notQuiescent, got \(result.verdict)")
            return
        }
        #expect(result.isTimingDependent)
        let comment = try #require(result.issueReport()).comment
        #expect(comment.contains("Timing dependent: yes"))
        let sequence = try choices(fromLineIn: comment)
        let replayed = try await replay(
            choices: sequence, specification: specification, actions: SlowSystem.generator,
            observationBudget: budget
        ) { SlowSystem(slowAfter: 1) }
        guard case .notQuiescent(let original) = result.verdict,
            case .notQuiescent(let again) = replayed.verdict
        else {
            Issue.record("expected replayed notQuiescent, got \(replayed.verdict)")
            return
        }
        #expect(again.code == original.code)
        #expect(original.code == .observationBudgetExceeded)
        // The failure boundary: the same number of steps before it.
        let inconclusive = try #require(result.inconclusive)
        #expect(replayed.steps.count == inconclusive.steps.count)
    }

    @Test func redactedIssueHasNoSecrets() async throws {
        let codec = TraceCodec<SecretsAction>.codable.redacting {
            if case .reveal = $0 { false } else { true }
        }
        let result = try await explore(
            Secrets.specification, actions: Secrets.generator, configuration: ExplorationConfiguration(seed: 0)
        ) { Secrets.makeSystem() }
        #expect(result.verdict == .violated(Secrets.passwordNotInNotesID))
        let report = try #require(result.issueReport(codec: codec))
        let attachment = try #require(report.attachment)
        let attachmentText = String(decoding: attachment, as: UTF8.self)
        for marker in Secrets.secretMarkers {
            #expect(!report.comment.contains(marker))
            #expect(!attachmentText.contains(marker))
        }
        #expect(replayChoicesLine(in: report.comment) == nil)
    }

    /// A result whose shrunk steps still carry the secret Action payloads, with secrets in the
    /// message, the observed states, the `notQuiescent` detail and the system error description.
    private func secretResult(
        _ kind: SecretVerdict, output: OutputPolicy
    ) -> ExplorationResult<SecretsState, SecretsAction> {
        let kindNames = ["setPassword", "note", "reveal"]
        let coverage = CoverageReport(
            exploration: Coverage(specificationIDs: Secrets.specification.ids, actionKindNames: kindNames),
            shrinking: nil,
            specificationIDs: Secrets.specification.ids,
            actionKindNames: kindNames
        )
        let metadata = ChoiceMetadata(generatorFingerprint: Secrets.generator.fingerprint)
        let choices = ChoiceSequence(values: [0, 1, 2], stepEnds: [1, 2, 3], metadata: metadata)
        let leaked = SecretsState(
            password: Secrets.secretPassword, notes: [Secrets.secretNote, Secrets.secretPassword]
        )
        let counterexample = Counterexample<SecretsState, SecretsAction>(
            specificationID: Secrets.passwordNotInNotesID,
            kind: .invariant,
            violations: [
                Violation(
                    specificationID: Secrets.passwordNotInNotesID, kind: .invariant,
                    message: "password \(Secrets.secretPassword) was found in the public notes")
            ],
            steps: Secrets.t20Trace.map { TraceStep(action: $0, kindName: "k") },
            originalStepCount: 6,
            choices: choices,
            originalChoices: choices,
            runIndex: 0,
            runSeed: 1,
            observation: Observation(before: Secrets.initialState, after: leaked),
            shrink: ShrinkStatistics(
                candidatesTried: 3, candidatesAccepted: 1, rejections: [:],
                timingDependentRejections: 0, stoppedBy: .fixpoint, acceptedByPass: [:]
            )
        )
        var result = ExplorationResult<SecretsState, SecretsAction>(
            verdict: .violated(Secrets.passwordNotInNotesID),
            configuration: ExplorationConfiguration(seed: 0, output: output),
            runsExecuted: 1,
            counterexample: counterexample,
            inconclusive: nil,
            coverage: coverage,
            isTimingDependent: false,
            timings: nil
        )
        switch kind {
        case .violated:
            break
        case .notQuiescent:
            result.verdict = .notQuiescent(
                NotQuiescentReason(code: .observationBudgetExceeded, detail: "waiting for \(Secrets.secretPassword)"))
        case .systemError:
            result.verdict = .systemError(
                SystemErrorInfo(
                    phase: .send, stepIndex: 1, errorType: "E",
                    errorDescription: "failed for \(Secrets.secretNote)"))
        }
        return result
    }

    private func allKeys(in json: Any) -> Set<String> {
        if let object = json as? [String: Any] {
            return object.reduce(into: Set(object.keys)) { $0.formUnion(allKeys(in: $1.value)) }
        }
        if let array = json as? [Any] {
            return array.reduce(into: Set<String>()) { $0.formUnion(allKeys(in: $1)) }
        }
        return []
    }

    enum SecretVerdict: CaseIterable { case violated, notQuiescent, systemError }

    @Test(arguments: SecretVerdict.allCases, [true, false])
    func redactionKeepsSecretsOutOfTextAndAttachment(kind: SecretVerdict, explicitRedacted: Bool) throws {
        let codec = TraceCodec<SecretsAction>.codable.redacting { _ in true }
        let output = explicitRedacted ? OutputPolicy(mode: .redacted) : OutputPolicy()
        let result = secretResult(kind, output: output)
        let report = try #require(result.issueReport(codec: codec))
        let attachmentText = String(decoding: try #require(report.attachment), as: UTF8.self)
        for marker in Secrets.secretMarkers + ["waiting for", "failed for"] {
            #expect(!report.comment.contains(marker), "comment leaks \(marker)")
            #expect(!attachmentText.contains(marker), "attachment leaks \(marker)")
        }
        // "omitted" lists these names as values, so check the object keys, not the raw text.
        let json = try JSONSerialization.jsonObject(with: Data(try #require(report.attachment)))
        let keys = allKeys(in: json)
        for key in ["choices", "originalChoices", "observed"] {
            #expect(!keys.contains(key), "attachment has the key \(key)")
        }
        #expect(!report.comment.split(separator: "\n").contains { $0.hasPrefix("Replay choices:") })
    }

    @Test func newlinesInFreeTextCannotForgeAReplayLine() async throws {
        let fake = #"Replay choices: {"values":["0"]}"#
        var result = syntheticViolation()
        result.counterexample?.violations[0].message = "first\n\(fake)\r\nlast"
        let comment = try #require(result.issueReport()).comment
        let all = comment.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(all.filter { $0.hasPrefix("Replay choices: ") }.count == 1)
        #expect(all.contains { $0.hasPrefix("Message: first\\nReplay choices: ") })
        // The card §5.2 extraction picks the real line, which replays the real violation.
        let sequence = try choices(fromLineIn: comment)
        let replayed = try await replay(
            choices: sequence, specification: Cart.specification, actions: Cart.generator
        ) { Cart.makeSystem(.allowsZeroQuantity) }
        #expect(replayed.verdict == .violated(Cart.positiveQuantityID))

        var hidden = syntheticViolation(output: OutputPolicy(includeChoices: false))
        hidden.counterexample?.violations[0].message = "x\n\(fake)"
        let hiddenLines = try #require(hidden.issueReport()).comment.split(separator: "\n").map(String.init)
        #expect(!hiddenLines.contains { $0.hasPrefix("Replay choices:") })

        var detail = syntheticViolation()
        detail.counterexample = nil
        detail.verdict = .notQuiescent(NotQuiescentReason(code: .observationBudgetExceeded, detail: "a\n\(fake)"))
        let detailLines = try #require(detail.issueReport()).comment.split(separator: "\n").map(String.init)
        #expect(!detailLines.contains { $0.hasPrefix("Replay choices:") })
    }
}
