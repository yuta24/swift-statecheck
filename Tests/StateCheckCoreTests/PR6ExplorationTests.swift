import StateCheckFixtures
import Testing
@testable import StateCheckCore

@Suite @MainActor
struct ExplorationTests {
    @Test func detectsZeroQuantity() async throws {
        let example = try await checkCart(.allowsZeroQuantity, id: Cart.positiveQuantityID, kind: .invariant)
        #expect(example.observation.after.items.contains { $0.quantity == 0 })
    }

    @Test func detectsRemovalOfWrongID() async throws {
        let example = try await checkCart(.removesFirstItem, id: Cart.removeDeletesOnlyTargetID, kind: .contract)
        let before = try #require(example.observation.before)
        guard case .remove(let target)? = example.steps.last?.action else {
            Issue.record("The violated contract should be evaluated after a remove.")
            return
        }
        #expect(before.items.count >= 2)
        #expect(example.observation.after.items.contains { $0.id == target })
    }

    @Test func detectsInvalidInitialStateWithoutSending() async throws {
        let example = try await checkCart(
            .invalidInitialState, id: Cart.positiveQuantityID, kind: .invariant, maxSteps: 0
        )
        #expect(example.observation.before == nil)
        #expect(example.originalStepCount == 0)
        #expect(example.steps.isEmpty)
        #expect(example.choices.values.isEmpty)
        #expect(example.choices.stepEnds.isEmpty)
    }

    private func checkCart(
        _ variant: Cart.Variant, id: SpecificationID, kind: SpecificationKind, maxSteps: Int = 20
    ) async throws -> Counterexample<CartState, CartAction> {
        let config = ExplorationConfiguration(seed: 42, runs: 25, maxSteps: maxSteps, shrinking: .init(isEnabled: false))
        let broken = try await explore(Cart.specification, actions: Cart.generator, configuration: config) {
            Cart.makeSystem(variant)
        }
        let fixed = try await explore(Cart.specification, actions: Cart.generator, configuration: config) {
            Cart.makeSystem(.fixed)
        }
        #expect(broken.verdict == .violated(id))
        #expect(broken.verdict.status == .violation)
        #expect(broken.inconclusive == nil)
        let example = try #require(broken.counterexample)
        #expect(example.specificationID == id)
        #expect(example.kind == kind)
        #expect(example.violations.first?.specificationID == id)
        #expect(example.runIndex + 1 == broken.runsExecuted)
        #expect(fixed.verdict == .passed)
        #expect(fixed.runsExecuted == config.runs)
        #expect(fixed.counterexample == nil)
        #expect(fixed.inconclusive == nil)
        return example
    }

    @Test func sameMasterSeedRepeatsFiveTimes() async throws {
        let config = ExplorationConfiguration(seed: 9, runs: 60, maxSteps: 12, shrinking: .init(isEnabled: false))
        var outcomes: [ExplorationResult<SyncSearchState, SyncSearchIndexedAction>] = []
        for _ in 0..<5 {
            outcomes.append(try await explore(SyncSearch.specificationA(), actions: SyncSearch.indexedGenerator, configuration: config) {
                SyncSearch.makeIndexedSystem(.buggy)
            })
        }
        let first = try #require(outcomes.first)
        let original = try #require(first.counterexample)
        #expect(first.verdict == .violated(SyncSearch.displayedResultMatchesQueryID))
        #expect(!first.isTimingDependent)
        #expect(first.timings == nil)

        var master = SplitMix64(seed: config.seed)
        var expectedSeed: UInt64 = 0
        for _ in 0...original.runIndex { expectedSeed = master.next() }
        #expect(original.runSeed == expectedSeed)

        for result in outcomes.dropFirst() {
            let example = try #require(result.counterexample)
            #expect(result.verdict == first.verdict)
            #expect(result.coverage == first.coverage)
            #expect(result.runsExecuted == first.runsExecuted)
            #expect(example.choices == original.choices)
            #expect(example.originalChoices == original.originalChoices)
            #expect(example.steps == original.steps)
            #expect(example.runIndex == original.runIndex)
            #expect(example.runSeed == original.runSeed)
        }

        let choices = original.originalChoices
        let replay = await runTrial(
            plan: TrialPlan(
                input: .generated(actions: SyncSearch.indexedGenerator, choices: .strict(choices)),
                maxSteps: choices.stepEnds.count, observationBudget: .default, clock: .continuous(), deadline: nil
            ),
            specification: SyncSearch.specificationA()
        ) {
            SyncSearch.makeIndexedSystem(.buggy)
        }
        #expect(replay.verdict == first.verdict)
        #expect(replay.steps == original.steps)
        #expect(replay.choices == choices)
    }

    @Test func sendsOnlyDeclaredExternalActions() async throws {
        let generator = ActionGenerator<CartState, CartAction> { Cart.generator.kinds[0] }
        var sent: [CartAction] = []
        let result = try await explore(Cart.specification, actions: generator, configuration: .init(runs: 2, maxSteps: 6)) {
            let reduce = Cart.reducer(.fixed)
            return ReducerSystem(initialState: Cart.initialState(.fixed)) { state, action in
                sent.append(action)
                try reduce(&state, action)
            }
        }
        #expect(result.verdict == .passed)
        #expect(sent.count == 12)
        #expect(sent.allSatisfy { action in
            if case .add(let id) = action { return Cart.itemIDs.contains(id) }
            return false
        })
    }

    @Test func reportsCoverageWarningsInDeclarationOrder() async throws {
        let result = try await explore(
            CoverageGaps.specification, actions: CoverageGaps.generator, configuration: .init(runs: 3, maxSteps: 5)
        ) {
            CoverageGaps.makeSystem()
        }
        #expect(result.verdict == .passed)
        let coverage = result.coverage.exploration
        #expect(coverage.trials == 3)
        #expect(coverage.steps == 15)
        #expect(coverage.selectionBoundaries == 15)
        #expect(coverage.specifications[CoverageGaps.counterNonNegativeID]?.evaluated == 18)
        #expect(coverage.specifications[CoverageGaps.neverAppliedID]?.notApplicable == 15)
        #expect(coverage.actionKinds["tick"] == ActionKindCounts(enabled: 15, generated: 15))
        #expect(coverage.actionKinds["rare"] == ActionKindCounts(enabled: 15, generated: 0))
        #expect(result.coverage.warnings == [
            CoverageWarning(code: .specificationNeverApplied, subject: CoverageGaps.neverAppliedID.rawValue),
            CoverageWarning(code: .actionKindNeverEnabled, subject: "neverOn"),
            CoverageWarning(code: .actionKindNeverGenerated, subject: "rare"),
        ])
        #expect(result.coverage.shrinking == nil)
    }

    @Test func countsSelectionsAndAllEvaluationsAtViolation() async throws {
        let audit = PR6Audit<Int>()
        let actions = ActionGenerator<CoverageGapsState, CoverageGapsAction> {
            ActionKind("tick", isEnabled: { state in
                audit.values.append(state.counter)
                return state.counter < 2
            }, action: .tick)
        }
        let spec = Specification<CoverageGapsState, CoverageGapsAction> {
            Contract("also-fails") { _, _, after in after.counter == 2 ? .violated() : .satisfied }
            Invariant("three-valued", evaluate: { state in
                switch state.counter {
                case 0: .notApplicable
                case 1: .satisfied
                default: .violated(message: "boundary two")
                }
            })
        }
        let failingConfig = ExplorationConfiguration(runs: 1, maxSteps: 4, shrinking: .init(isEnabled: false))
        let failure = try await explore(spec, actions: actions, configuration: failingConfig) {
            CoverageGaps.makeSystem()
        }
        let counts = try #require(failure.coverage.exploration.specifications["three-valued"])
        let example = try #require(failure.counterexample)
        #expect(failure.verdict == .violated("three-valued"))
        #expect(counts == SpecificationCounts(evaluated: 3, satisfied: 1, violated: 1, notApplicable: 1))
        #expect(counts.applied == 2)
        #expect(example.violations.map(\.specificationID) == ["three-valued", "also-fails"])
        #expect(example.violations.first?.message == "boundary two")
        #expect(audit.values == [0, 1])
        #expect(failure.coverage.exploration.selectionBoundaries == 2)
        #expect(failure.coverage.exploration.deadEnds == 0)

        for limit in [2, 4] {
            audit.values = []
            let passed = try await explore(
                CoverageGaps.specification, actions: actions, configuration: .init(runs: 1, maxSteps: limit)
            ) {
                CoverageGaps.makeSystem()
            }
            #expect(passed.verdict == .passed)
            #expect(passed.coverage.exploration.steps == 2)
            if limit == 2 {
                #expect(audit.values == [0, 1])
                #expect(passed.coverage.exploration.selectionBoundaries == 2)
                #expect(passed.coverage.exploration.deadEnds == 0)
            } else {
                #expect(audit.values == [0, 1, 2])
                #expect(passed.coverage.exploration.selectionBoundaries == 3)
                #expect(passed.coverage.exploration.deadEnds == 1)
            }
        }
    }

    @Test func normalizesLenientChoicesAndRejectsInvalidKinds() async throws {
        let actions = SyncSearch.indexedGenerator
        let metadata = ChoiceMetadata(generatorFingerprint: actions.fingerprint)
        let malformedEnds = ChoiceSequence(values: [0, .max, 1, .max, 0], stepEnds: [99], metadata: metadata)

        func trial(_ reading: TrialPlan<SyncSearchState, SyncSearchIndexedAction>.ChoiceReading) async
            -> TrialOutcome<SyncSearchState, SyncSearchIndexedAction>
        {
            await runTrial(
                plan: TrialPlan(
                    input: .generated(actions: actions, choices: reading), maxSteps: 10,
                    observationBudget: .default, clock: .continuous(), deadline: nil
                ),
                specification: SyncSearch.specificationA()
            ) {
                SyncSearch.makeIndexedSystem(.buggy)
            }
        }

        let normalized = await trial(.lenient(malformedEnds))
        let choices = try #require(normalized.choices)
        #expect(normalized.stop == .completed)
        #expect(choices == ChoiceSequence(values: [0, 2, 1, 0, 0], stepEnds: [2, 5], metadata: metadata))
        let lenientAgain = await trial(.lenient(choices))
        let strictAgain = await trial(.strict(choices))
        #expect(lenientAgain.choices == choices)
        #expect(strictAgain.choices == choices)
        #expect(lenientAgain.steps == normalized.steps)
        #expect(strictAgain.steps == normalized.steps)

        var wrongBoundary = choices
        wrongBoundary.stepEnds = [3, 5]
        let mismatched = await trial(.strict(wrongBoundary))
        #expect(mismatched.verdict.status == .invalidTrace)
        if case .invalidTrace(let reason) = mismatched.verdict {
            #expect(reason.code == .choiceBoundaryMismatch)
            #expect(reason.stepIndex == 0)
        }
        #expect(mismatched.sentStepCount == 0)
        #expect(mismatched.choices?.stepEnds.isEmpty == true)

        var outOfRange = malformedEnds
        outOfRange.stepEnds = choices.stepEnds
        let invalidDraw = await trial(.strict(outOfRange))
        #expect(invalidDraw.verdict.status == .invalidTrace)
        if case .invalidTrace(let reason) = invalidDraw.verdict {
            #expect(reason.code == .choiceOutOfRange)
            #expect(reason.stepIndex == 0)
        }
        #expect(invalidDraw.sentStepCount == 0)

        let original = try await explore(
            SyncSearch.specificationA(), actions: actions,
            configuration: .init(seed: 9, runs: 60, maxSteps: 12, shrinking: .init(isEnabled: false))
        ) {
            SyncSearch.makeIndexedSystem(.buggy)
        }
        let violation = try #require(original.counterexample)
        let repeated = await runTrial(
            plan: TrialPlan(
                input: .generated(actions: actions, choices: .lenient(violation.originalChoices)),
                maxSteps: 12, observationBudget: .default, clock: .continuous(), deadline: nil
            ),
            specification: SyncSearch.specificationA()
        ) {
            SyncSearch.makeIndexedSystem(.buggy)
        }
        #expect(repeated.verdict == original.verdict)
        #expect(repeated.choices == violation.originalChoices)
        #expect(repeated.violations.first == violation.violations.first)

        let disabled = ChoiceSequence(values: [1, 0, 0], stepEnds: [3], metadata: metadata)
        let rejected = await trial(.lenient(disabled))
        #expect(rejected.stop == .generationRejected(stepIndex: 0, reason: "Kind index 1 is disabled."))
        #expect(rejected.choices?.values.isEmpty == true)
        #expect(rejected.sentStepCount == 0)
        let strictRejected = await trial(.strict(disabled))
        #expect(strictRejected.verdict.status == .invalidTrace)
        if case .invalidTrace(let reason) = strictRejected.verdict {
            #expect(reason.code == .choiceRejected)
            #expect(reason.stepIndex == 0)
        }

        let truncated = ChoiceSequence(values: [0, 0, 1, 0], stepEnds: [2, 4], metadata: metadata)
        let exhausted = await trial(.lenient(truncated))
        #expect(exhausted.stop == .choicesExhausted(stepIndex: 1))
        #expect(exhausted.sentStepCount == 1)
        #expect(exhausted.choices == ChoiceSequence(values: [0, 0], stepEnds: [2], metadata: metadata))
        let strictExhausted = await trial(.strict(truncated))
        #expect(strictExhausted.verdict == .invalidTrace(.init(code: .choicesExhausted, stepIndex: 1)))
    }

    @Test func retainsSecretsInMemoryUnderRedactedOutputPolicy() async throws {
        let result = try await explore(
            Secrets.specification, actions: Secrets.generator,
            configuration: .init(runs: 10, maxSteps: 10, shrinking: .init(isEnabled: false), output: .init(mode: .redacted))
        ) {
            Secrets.makeSystem()
        }
        let example = try #require(result.counterexample)
        #expect(result.verdict == .violated(Secrets.passwordNotInNotesID))
        #expect(Secrets.secretMarkers.contains(example.observation.after.password))
        #expect(example.violations.first?.message?.contains(example.observation.after.password) == true)
        #expect(!example.choices.values.isEmpty)
    }
}

@MainActor
final class PR6Audit<Value> {
    var values: [Value] = []
}
