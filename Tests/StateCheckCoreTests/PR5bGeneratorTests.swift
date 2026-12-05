import StateCheckFixtures
import Testing

@testable import StateCheckCore

@MainActor
struct PR5bGeneratorTests {
    @Test func fixtureGeneratorsValidate() throws {
        try Cart.generator.validate()
        try SyncSearch.indexedGenerator.validate()
        try SyncSearch.ordinalGenerator(maxSteps: 0).validate()
        try SyncSearch.ordinalGenerator(maxSteps: 9_999).validate()
        try ThrowingSystem.generator.validate()
        try CoverageGaps.generator.validate()
        try Secrets.generator.validate()
        try SlowSystem.generator.validate()

        #expect(throws: ConfigurationError.invalidMaxSteps(-1)) {
            try SyncSearch.ordinalGenerator(maxSteps: -1)
        }
        #expect(throws: ConfigurationError.invalidBudget("actionKinds.count")) {
            try SyncSearch.ordinalGenerator(maxSteps: 10_000)
        }
    }

    @Test func indexedSearchDecodesFiveStepCounterexample() async throws {
        try await checkIndexedSearchCounterexample(
            values: [0, 1, 0, 0, 0, 1, 1, 0, 0, 1, 0, 0],
            stepEnds: [2, 4, 6, 9, 12],
            expectedActions: [
                .queryChanged("ab"), .queryChanged("a"), .queryChanged("ab"),
                .deliver(position: 0, outcome: .success), .deliver(position: 0, outcome: .success),
            ],
            displayedOrdinals: [nil, nil, nil, 1, 2]
        )
    }

    @Test func indexedSearchDecodesFourStepCounterexample() async throws {
        try await checkIndexedSearchCounterexample(
            values: [0, 1, 0, 0, 1, 1, 0, 1, 0, 0],
            stepEnds: [2, 4, 7, 10],
            expectedActions: SyncSearch.minimalIndexedTraceA,
            displayedOrdinals: [nil, nil, 2, 1]
        )
    }

    @Test func ordinalSearchKindsFollowPendingRequests() async throws {
        let generator = try SyncSearch.ordinalGenerator(maxSteps: 4)
        #expect(generator.kinds.map(\.name) == ["queryChanged", "deliver#1", "deliver#2", "deliver#3", "deliver#4"])
        #expect(generator.enabledKindIndices(in: SyncSearch.initialState) == [0])

        let sequence = ChoiceSequence(
            values: [0, 1, 0, 0, 2, 1, 1, 0],
            stepEnds: [2, 4, 6, 8],
            metadata: ChoiceMetadata(generatorFingerprint: generator.fingerprint)
        )
        var enabledAfterSend: [[Int]] = []
        let actions = try await replay(sequence, with: generator, on: SyncSearch.makeOrdinalSystem(.buggy)) { state in
            enabledAfterSend.append(generator.enabledKindIndices(in: state))
        }
        #expect(actions == [
            .queryChanged("ab"), .queryChanged("a"),
            .deliver(ordinal: 2, outcome: .failure), .deliver(ordinal: 1, outcome: .success),
        ])
        #expect(enabledAfterSend == [[0, 1], [0, 1, 2], [0, 1], [0]])
    }

    @Test func coverageGapsHasDisabledAndEnabledButUnselectedKinds() async throws {
        let generator = CoverageGaps.generator
        // Use the first trial of an exploration configured with master seed 0.
        var master = SplitMix64(seed: 0)
        var source = ChoiceSource(seed: master.next(), generatorFingerprint: generator.fingerprint)
        #expect(generator.kinds.map(\.name) == ["tick", "neverOn", "rare"])
        #expect(generator.enabledKindIndices(in: CoverageGaps.initialState) == [0, 2])
        let system = CoverageGaps.makeSystem()
        let actions = try await sendGeneratedActions(with: generator, using: &source, steps: 30, on: system) { state in
            #expect(generator.enabledKindIndices(in: state) == [0, 2])
        }
        #expect(actions == Array(repeating: .tick, count: 30))
        #expect(system.snapshot().counter == 30)

        let rare = ChoiceSequence(values: [2], stepEnds: [1], metadata: source.recordedSequence.metadata)
        #expect(try await replay(rare, with: generator, on: CoverageGaps.makeSystem()) == [.rare])
    }

    @Test(arguments: [UInt64(0), 1, 9, .max])
    func allFixtureGeneratorsStrictlyReplaySeededChoices(seed: UInt64) async throws {
        let steps = 30
        try await checkSeededReplay(Cart.generator, seed: seed, steps: steps) { Cart.makeSystem(.fixed) }
        try await checkSeededReplay(SyncSearch.indexedGenerator, seed: seed, steps: steps) {
            SyncSearch.makeIndexedSystem(.buggy)
        }
        try await checkSeededReplay(SyncSearch.ordinalGenerator(maxSteps: steps), seed: seed, steps: steps) {
            SyncSearch.makeOrdinalSystem(.buggy)
        }
        try await checkSeededReplay(ThrowingSystem.generator, seed: seed, steps: steps) { ThrowingSystem() }
        try await checkSeededReplay(CoverageGaps.generator, seed: seed, steps: steps) { CoverageGaps.makeSystem() }
        try await checkSeededReplay(Secrets.generator, seed: seed, steps: steps) { Secrets.makeSystem() }
        try await checkSeededReplay(SlowSystem.generator, seed: seed, steps: steps) { SlowSystem(slowAfter: steps + 1) }
    }

    private func checkIndexedSearchCounterexample(
        values: [UInt64],
        stepEnds: [Int],
        expectedActions: [SyncSearchIndexedAction],
        displayedOrdinals: [Int?]
    ) async throws {
        let generator = SyncSearch.indexedGenerator
        #expect(generator.kinds.map(\.name) == ["queryChanged", "deliver"])
        #expect(generator.enabledKindIndices(in: SyncSearch.initialState) == [0])

        let sequence = ChoiceSequence(
            values: values, stepEnds: stepEnds, metadata: ChoiceMetadata(generatorFingerprint: generator.fingerprint)
        )
        let specification = SyncSearch.specificationA(SyncSearchIndexedAction.self)
        var shown: [Int?] = []
        var violations: [SpecificationID?] = []
        let actions = try await replay(sequence, with: generator, on: SyncSearch.makeIndexedSystem(.buggy)) { state in
            shown.append(state.displayedResult?.ordinal)
            violations.append(SpecificationResult.primaryViolation(in: specification.evaluateInvariants(state))?.id)
        }
        #expect(actions == expectedActions)
        #expect(shown == displayedOrdinals)
        #expect(violations.dropLast().allSatisfy { $0 == nil })
        #expect(violations.last == .some(SyncSearch.displayedResultMatchesQueryID))
    }

    private func checkSeededReplay<System: TestSystem>(
        _ generator: ActionGenerator<System.State, System.Action>,
        seed: UInt64,
        steps: Int,
        makeSystem: () -> System
    ) async throws where System.Action: Equatable {
        var source = ChoiceSource(seed: seed, generatorFingerprint: generator.fingerprint)
        let generated = try await sendGeneratedActions(with: generator, using: &source, steps: steps, on: makeSystem())
        let actions = try await replay(source.recordedSequence, with: generator, on: makeSystem())
        #expect(actions == generated)
    }

    private func replay<System: TestSystem>(
        _ sequence: ChoiceSequence,
        with generator: ActionGenerator<System.State, System.Action>,
        on system: System,
        afterSend: (System.State) -> Void = { _ in }
    ) async throws -> [System.Action] {
        var source = ChoiceSource(strict: sequence, generatorFingerprint: generator.fingerprint)
        try #require(source.invalidTraceReason == nil)
        let actions = try await sendGeneratedActions(
            with: generator, using: &source, steps: sequence.stepEnds.count, on: system, afterSend: afterSend
        )
        #expect(!source.hasRemainingInput)
        #expect(source.recordedSequence == sequence)
        return actions
    }

    private func sendGeneratedActions<System: TestSystem>(
        with generator: ActionGenerator<System.State, System.Action>,
        using source: inout ChoiceSource,
        steps: Int,
        on system: System,
        afterSend: (System.State) -> Void = { _ in }
    ) async throws -> [System.Action] {
        var actions: [System.Action] = []
        for index in 0..<steps {
            let state = try system.snapshot()
            let enabled = generator.enabledKindIndices(in: state)
            let step = try #require(generator.generate(in: state, enabledKindIndices: enabled, using: &source))
            try source.finishStep()
            actions.append(step.action)
            do {
                try await system.send(step.action)
            } catch let error as ThrowingError {
                #expect(error == .rejected(stepIndex: index))
                #expect(step.action as? ThrowingAction == .explode)
                break
            }
            afterSend(try system.snapshot())
        }
        return actions
    }
}
