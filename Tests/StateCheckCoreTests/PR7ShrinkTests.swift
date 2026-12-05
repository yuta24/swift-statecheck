import StateCheckFixtures
import Testing
@testable import StateCheckCore

@Suite @MainActor
struct PR7ShrinkTests {
    // T6
    @Test func keepsPrimaryViolationAndStoresNormalizedChoices() async throws {
        let actions = ActionGenerator<[Int], Int> {
            ActionKind("record") { state in Gen.int(in: 0...(state.isEmpty ? 3 : 15)) }
        }
        let spec = Specification<[Int], Int> {
            Invariant("target") { $0.last != 3 && $0.last != 8 }
            Invariant("alternate") { $0.last != 0 }
        }

        let (result, attempts) = await shrinkFrom([0, 1, 0, 8], ends: [2, 4], using: actions, spec: spec) {
            ReducerSystem(initialState: []) { $0.append($1) }
        }

        #expect(result.best.verdict == .violated("target"))
        #expect(result.best.steps.map(\.action) == [3])
        #expect(result.best.choices?.values == [0, 3])
        #expect(result.best.choices?.stepEnds == [2])
        #expect(attempts.contains([0, 8]))
        #expect(attempts.contains([0, 0]))
        #expect(!attempts.contains([0, 3]))
        #expect(result.statistics.acceptedByPass == ["stepBlockDeletion": 1])
        #expect(result.statistics.rejections["differentSpecification"] == 1)
        #expect(result.statistics.rejections["duplicate", default: 0] > 0)
    }

    // T6
    @Test func comparesTheNormalizedStepCountBeforeRawValues() async throws {
        let actions = ActionGenerator<Int, Int> {
            ActionKind("add") { _ in
                Gen.oneOf([
                    Gen.always(1),
                    Gen.int(in: 0...0).flatMap { _ in Gen.int(in: 0...0).map { _ in 2 } }
                ])
            }
        }
        let spec = Specification<Int, Int> { Invariant("under-two") { $0 < 2 } }

        let (result, attempts) = await ShrinkPassOverride.$passNames.withValue(["valueMinimization"]) {
            await shrinkFrom([0, 1, 0, 0], ends: [4], using: actions, spec: spec) {
                ReducerSystem(initialState: 0) { $0 += $1 }
            }
        }

        // Changing the branch to 0 yields two actions of 1, both from the same four input values.
        #expect(attempts == [[0, 1, 0, 0], [0, 0, 0, 0]])
        #expect(result.statistics.rejections == ["notSmaller": 1])
        #expect(result.best.choices?.values == [0, 1, 0, 0])
        #expect(result.best.choices?.stepEnds == [4])
    }

    // T19
    @Test(.timeLimit(.minutes(1))) func waitsForOriginalTearDownBeforeStartingShrink() async throws {
        let gate = ScriptedGate()
        var systems: [TeardownSystem] = []
        let task = Task { @MainActor in
            try await explore(twoStepSpec, actions: pr6Increment, configuration: .init(runs: 1, maxSteps: 2)) {
                let system = TeardownSystem(gate: systems.isEmpty ? gate : nil)
                systems.append(system)
                return system
            }
        }
        defer {
            task.cancel()
            gate.open()
        }
        try #require(await gate.arrived())
        #expect(systems.count == 1)
        #expect(!systems[0].didFinishTearDown)
        gate.open()
        let result = try await task.value

        #expect(result.verdict == .violated("target"))
        #expect(systems.count > 2)
        #expect(systems.allSatisfy { $0.didFinishTearDown && $0.base.tearDownEnds.count == 1 })
        #expect(systems.first?.base.tearDownEnds.first?.reason == .violation)
    }

    // T19, T26(6)
    @Test(arguments: [2, 3]) func stopsAfterUnconfirmedIsolation(call: Int) async throws {
        let factory = ScriptedSystemFactory { index in
            .init(isolation: { _ in index == call - 1 ? .notConfirmed(reason: "pending work") : .isolated })
        }
        let result = try await explore(twoStepSpec, actions: pr6Increment, configuration: .init(runs: 2, maxSteps: 2)) {
            try factory.makeSystem()
        }

        let example = try #require(result.counterexample)
        #expect(result.verdict == .violated("target"))
        #expect(example.choices == example.originalChoices)
        #expect(example.shrink.stoppedBy == .isolationNotConfirmed)
        #expect(example.shrink.candidatesTried == call - 1)
        #expect(factory.callCount == call)
        #expect(factory.created.allSatisfy { $0.tearDownEnds.count == 1 })
    }

    // T19
    @Test(arguments: [2, 3]) func stopsWhenFactoryReusesSystemDuringShrinking(reuseOnCall: Int) async throws {
        let original = ScriptedSystem()
        var calls = 0
        let result = try await explore(twoStepSpec, actions: pr6Increment, configuration: .init(runs: 2, maxSteps: 2)) {
            calls += 1
            return calls == 1 || calls >= reuseOnCall ? original : ScriptedSystem()
        }

        let example = try #require(result.counterexample)
        #expect(result.verdict == .violated("target"))
        #expect(example.choices == example.originalChoices)
        #expect(example.shrink.stoppedBy == .isolationNotConfirmed)
        #expect(example.shrink.candidatesTried == reuseOnCall - 1)
        #expect(calls == reuseOnCall)
        #expect(original.sentCount == 2)
        #expect(original.tearDownEnds.map(\.reason) == [.violation])
    }

    // T21
    @Test func seedNineShrinksByDeletingAndAdjusting() async throws {
        let (first, firstAttempts) = await seedNine()
        let (second, secondAttempts) = await seedNine()

        #expect(first.best.verdict == .violated(SyncSearch.displayedResultMatchesQueryID))
        #expect(first.best.steps.count == 4)
        #expect(first.best.choices?.values == [0, 1, 0, 0, 1, 1, 0, 1, 0, 0])
        #expect(first.best.choices?.stepEnds == [2, 4, 7, 10])
        #expect(first.statistics.stoppedBy == .fixpoint)
        #expect(first.statistics.candidatesTried == 82)
        #expect(first.statistics.acceptedByPass["deleteAndAdjust", default: 0] >= 1)
        #expect(first.statistics == second.statistics)
        #expect(first.best.choices == second.best.choices)
        #expect(firstAttempts == secondAttempts)
        #expect(first.statistics.candidatesTried == firstAttempts.count)
    }

    // Also exercise the P4/P5 experiments with the same four-step choice sequence.
    @Test(arguments: ["adjacentStepSwap", "pairAdjustment"])
    func experimentalPassesCanCanonicalizeSeedNine(pass: String) async throws {
        let (result, _) = await ShrinkPassOverride.$passNames.withValue([pass]) {
            await shrinkFrom(
                [0, 1, 0, 0, 1, 1, 0, 1, 0, 0], ends: [2, 4, 7, 10],
                using: SyncSearch.indexedGenerator, spec: SyncSearch.specificationA()
            ) { SyncSearch.makeIndexedSystem(.buggy) }
        }

        #expect(result.best.verdict == .violated(SyncSearch.displayedResultMatchesQueryID))
        #expect(result.best.choices?.values == [0, 0, 0, 1, 1, 1, 0, 1, 0, 0])
        #expect(result.statistics.acceptedByPass[pass, default: 0] >= 1)
    }

    @Test func deleteAndAdjustSkipsTheClampedValueAndHigher() async {
        let choices = ChoiceSequence(values: [0, 9, 0, 4], stepEnds: [2, 4], metadata: .init(generatorFingerprint: ""))
        var attempts: [[UInt64]] = []

        let accepted = await ShrinkPass.deleteAndAdjust.tryCandidates(of: choices) { values in
            attempts.append(values)
            return .rejected(values == [0, 5] ? [0, 2] : values)
        }

        #expect(!accepted)
        #expect(attempts == [[0, 5], [0, 0], [0, 1]])
    }

    @Test func deleteAndAdjustDoesNotRepeatDecrementFromSmallValues() async {
        let choices = ChoiceSequence(values: [0, 0, 0, 8], stepEnds: [2, 4], metadata: .init(generatorFingerprint: ""))
        var attempts: [[UInt64]] = []

        let accepted = await ShrinkPass.deleteAndAdjust.tryCandidates(of: choices) { values in
            attempts.append(values)
            return .rejected(nil)
        }

        #expect(!accepted)
        #expect(attempts == [[0, 9], [0, 0], [0, 1], [0, 2], [0, 3], [0, 4], [0, 5], [0, 6], [0, 7]])
    }

    @Test func experimentalPairAdjustmentStopsAtItsPassBudget() async {
        let values = (1...16).map(UInt64.init)
        let choices = ChoiceSequence(values: values, stepEnds: [values.count], metadata: .init(generatorFingerprint: ""))
        var attempts = 0

        let accepted = await ShrinkPass.pairAdjustment.tryCandidates(of: choices) { _ in
            attempts += 1
            return .rejected(nil)
        }

        #expect(!accepted)
        #expect(attempts == 64)
    }

    // T21
    @Test func nonMonotonicValueMinimizationUsesSmallValuesInOrder() async throws {
        let spec = Specification<Pair?, Pair> { Invariant("non-monotonic") { $0?.b != 1 && $0?.b != 8 } }
        let first = await ShrinkPassOverride.$passNames.withValue(["valueMinimization"]) {
            await shrinkPair(spec)
        }
        let second = await ShrinkPassOverride.$passNames.withValue(["valueMinimization"]) {
            await shrinkPair(spec)
        }

        #expect(first.0.best.choices?.values == [0, 0, 1])
        #expect(first.1 == [[0, 0, 8], [0, 0, 0], [0, 0, 1]])
        #expect(first.1 == second.1)
        #expect(first.0.statistics == second.0.statistics)
    }

    @Test func valueMinimizationDoesNotGenerateTheOriginalSequence() async {
        let choices = ChoiceSequence(values: [0, 0, 8], stepEnds: [3], metadata: .init(generatorFingerprint: ""))
        var attempts: [[UInt64]] = []

        let accepted = await ShrinkPass.valueMinimization.tryCandidates(of: choices) { values in
            attempts.append(values)
            return .rejected(nil)
        }

        #expect(!accepted)
        #expect(attempts.contains([0, 0, 1]))
        #expect(!attempts.contains(choices.values))
    }

    // T23
    @Test(arguments: [false, true]) func c4StopsBeforeReproduction(cancelled: Bool) async throws {
        let gate = ScriptedGate()
        let clock = PR6Clock()
        var calls = 0
        let task = Task { @MainActor in
            try await explore(
                twoStepSpec, actions: pr6Increment,
                configuration: .init(runs: 1, maxSteps: 2, shrinking: .init(timeLimit: .seconds(10)), timeLimit: .seconds(1)),
                clock: clock.value
            ) {
                calls += 1
                return TeardownSystem(gate: gate)
            }
        }
        defer {
            task.cancel()
            gate.open()
        }
        try #require(await gate.arrived())
        clock.advance(by: .seconds(1))
        if cancelled { task.cancel() }
        gate.open()
        let result = try await task.value

        let example = try #require(result.counterexample)
        #expect(result.verdict == .violated("target"))
        #expect(example.shrink.stoppedBy == (cancelled ? .cancelled : .timeLimit))
        #expect(example.shrink.candidatesTried == 0)
        #expect(result.coverage.shrinking == nil)
        #expect(result.isTimingDependent == !cancelled)
        #expect(calls == 1)
    }

    // T23 and PR-6 review, medium 3.
    @Test(arguments: [false, true]) func candidateDeadlineIsTimingDependent(unconfirmed: Bool) async throws {
        let gate = ScriptedGate()
        let clock = PR6Clock()
        let factory = ScriptedSystemFactory { call in
            guard call == 2 else { return .init() }
            return .init(
                boundary: [0: [.wait(gate)]],
                isolation: { _ in unconfirmed ? .notConfirmed(reason: "pending work") : .isolated }
            )
        }

        let task = Task { @MainActor in
            try await explore(
                twoStepSpec, actions: pr6Increment,
                configuration: .init(runs: 2, maxSteps: 2, observationBudget: .init(wallClock: .seconds(5)),
                                     shrinking: .init(timeLimit: .seconds(2)), timeLimit: .seconds(20)),
                clock: clock.value
            ) { try factory.makeSystem() }
        }
        defer {
            task.cancel()
            gate.open()
        }
        try #require(await gate.arrived())
        clock.advance(by: .seconds(2))
        gate.open()
        let result = try await task.value

        let example = try #require(result.counterexample)
        #expect(result.verdict == .violated("target"))
        #expect(example.choices == example.originalChoices)
        #expect(example.shrink.stoppedBy == (unconfirmed ? .isolationNotConfirmed : .timeLimit))
        #expect(example.shrink.candidatesTried == 2)
        #expect(example.shrink.timingDependentRejections == 0)
        #expect(result.isTimingDependent)
        #expect(factory.callCount == 3)
        #expect(factory.created.last?.tearDownEnds.map(\.reason) == [.timeLimit])
    }

    // T26(1)
    @Test func chargesReproductionAndKeepsExplorationCoverageSeparate() async throws {
        let factory = ScriptedSystemFactory()
        let result = try await explore(twoStepSpec, actions: pr6Increment, configuration: .init(runs: 1, maxSteps: 2)) {
            try factory.makeSystem()
        }

        let example = try #require(result.counterexample)
        #expect(example.shrink.candidatesTried == 3) // Reproduction, then deletion of two steps and of one step.
        #expect(example.shrink.candidatesAccepted == 0)
        #expect(example.shrink.acceptedByPass.isEmpty)
        #expect(example.shrink.rejections["passed"] == 2)
        #expect(result.coverage.exploration.trials == 1)
        #expect(result.coverage.exploration.steps == 2)
        #expect(result.coverage.shrinking?.trials == 3)
        #expect(result.coverage.shrinking?.steps == 3)
        #expect(result.coverage.shrinking?.specifications["target"]?.violated == 1)
        #expect(factory.created.map(\.sentCount) == [2, 2, 0, 1])
    }

    // T26(2) and (3)
    @Test(arguments: ReproductionChange.allCases) func stopsWhenOriginalChanges(change: ReproductionChange) async throws {
        let spec = Specification<ScriptedState, ScriptedAction> {
            Invariant("target") { $0.value != 2 }
            Invariant("alternate") { $0.value != 3 }
        }
        let factory = ScriptedSystemFactory { call in
            guard call == 1 else { return .init() }
            return .init(initialState: .init(value: change.initialValue))
        }
        let result = try await explore(spec, actions: pr6Increment, configuration: .init(runs: 2, maxSteps: 2)) {
            try factory.makeSystem()
        }

        try checkFailedReproduction(result, reason: change.rejection)
        #expect(factory.callCount == 2)
        #expect(factory.created.last?.tearDownEnds.map(\.reason) == [change == .passes ? .completed : .violation])
        if change == .normalizesDifferently {
            #expect(factory.created.last?.sentCount == 1)
        }
    }

    // T26(2), with identical values and different step boundaries.
    @Test func reproductionRequiresTheSameStepBoundaries() async throws {
        struct State {
            var sum = 0
            let increment: Int
        }
        let actions = ActionGenerator<State, Int> {
            ActionKind("add") { state in
                if state.increment == 1 { return .always(1) }
                return Gen.int(in: 0...0).map { _ in 2 }
            }
        }
        let spec = Specification<State, Int> { Invariant("target") { $0.sum < 2 } }
        var calls = 0
        let result = try await explore(spec, actions: actions, configuration: .init(runs: 1, maxSteps: 2)) {
            calls += 1
            return ReducerSystem(initialState: State(increment: calls == 1 ? 2 : 1)) { $0.sum += $1 }
        }

        try checkFailedReproduction(result, reason: "originalNotReproduced")
        #expect(result.counterexample?.choices.values == [0, 0])
        #expect(result.counterexample?.choices.stepEnds == [2])
        #expect(result.coverage.shrinking?.steps == 2)
        #expect(result.coverage.shrinking?.specifications["target"]?.violated == 1)
        #expect(calls == 2)
    }

    // T26(4)
    @Test func observationBudgetRejectionDuringReproductionPropagates() async throws {
        let clock = PR6Clock()
        let spec = Specification<SlowState, SlowAction> { Invariant("target") { $0.value < 1 } }
        var calls = 0
        let result = try await explore(
            spec, actions: SlowSystem.generator,
            configuration: .init(runs: 2, maxSteps: 1, observationBudget: .init(wallClock: .seconds(4))),
            clock: clock.value
        ) {
            calls += 1
            return SlowSystem(
                slowAfter: calls == 1 ? 2 : 1, now: { clock.now }, sleep: { clock.advance(by: $0) }
            )
        }

        try checkFailedReproduction(result, reason: "originalNotReproduced")
        #expect(result.counterexample?.shrink.timingDependentRejections == 1)
        #expect(result.isTimingDependent)
        #expect(calls == 2)
    }

    // T26(5), and the same budget after the confirmation has used the last candidate.
    @Test(arguments: [0, 1]) func reproductionRespectsCandidateBudget(maxCandidates: Int) async throws {
        let factory = ScriptedSystemFactory()
        let result = try await explore(
            twoStepSpec, actions: pr6Increment,
            configuration: .init(runs: 1, maxSteps: 2, shrinking: .init(maxCandidates: maxCandidates))
        ) { try factory.makeSystem() }

        let example = try #require(result.counterexample)
        #expect(result.verdict == .violated("target"))
        #expect(example.choices == example.originalChoices)
        #expect(example.shrink.stoppedBy == .candidateBudget)
        #expect(example.shrink.candidatesTried == maxCandidates)
        #expect(example.shrink.candidatesAccepted == 0)
        #expect(example.shrink.acceptedByPass.isEmpty)
        #expect(result.coverage.shrinking?.trials == (maxCandidates == 0 ? nil : 1))
        #expect(factory.callCount == maxCandidates + 1)
    }

    // A throwing factory creates no candidate instance that needs isolation.
    @Test func factoryFailureDuringReproductionPreservesTheViolation() async throws {
        let factory = ScriptedSystemFactory(failingCalls: [1])
        let result = try await explore(twoStepSpec, actions: pr6Increment, configuration: .init(runs: 2, maxSteps: 2)) {
            try factory.makeSystem()
        }

        try checkFailedReproduction(result, reason: "originalNotReproduced")
        #expect(factory.callCount == 2)
        #expect(factory.created.count == 1)
    }

    // T27
    @Test func valuesAfterZeroPositionsShrinkWithoutRetryingEitherBest() async throws {
        let spec = Specification<Pair?, Pair> { Invariant("b-zero") { ($0?.b ?? 0) == 0 } }
        let (first, attempts) = await shrinkPair(spec)
        let (second, repeatedAttempts) = await shrinkPair(spec)

        #expect(first.best.choices?.values == [0, 0, 1])
        // The 10 charged candidates are the reproduction (1), P1's [] (1), P2's [0], [8], [0, 0], and [0, 8] (4),
        // P3's [0, 0, 0] and [0, 0, 1] (2), and P2's [1] and [0, 1] after acceptance (2).
        // The repeated [0, 8] does not use the candidate budget.
        #expect(first.statistics.candidatesTried <= 10)
        #expect(first.statistics.candidatesTried == attempts.count)
        #expect(first.statistics.acceptedByPass == ["valueMinimization": 1])
        #expect(attempts.first == [0, 0, 8])
        #expect(attempts.filter { $0 == [0, 0, 8] }.count == 1)
        #expect(attempts.filter { $0 == [0, 0, 1] }.count == 1)
        #expect(Set(attempts).count == attempts.count)
        #expect(attempts == repeatedAttempts)
        #expect(first.statistics == second.statistics)
    }

    private var twoStepSpec: Specification<ScriptedState, ScriptedAction> {
        Specification { Invariant("target") { $0.value < 2 } }
    }

    private func seedNine() async -> (ShrinkOutcome<SyncSearchState, SyncSearchIndexedAction>, [[UInt64]]) {
        await shrinkFrom(
            [0, 1, 0, 0, 0, 1, 1, 0, 0, 1, 0, 0], ends: [2, 4, 6, 9, 12],
            using: SyncSearch.indexedGenerator, spec: SyncSearch.specificationA()
        ) { SyncSearch.makeIndexedSystem(.buggy) }
    }

    private struct Pair: Sendable {
        let a: Int
        let b: Int
    }

    private func shrinkPair(_ spec: Specification<Pair?, Pair>) async -> (ShrinkOutcome<Pair?, Pair>, [[UInt64]]) {
        let actions = ActionGenerator<Pair?, Pair> {
            ActionKind("record") { _ in
                Gen.int(in: 0...15).flatMap { a in Gen.int(in: 0...15).map { b in Pair(a: a, b: b) } }
            }
        }
        return await shrinkFrom([0, 0, 8], ends: [3], using: actions, spec: spec) {
            ReducerSystem(initialState: nil) { $0 = $1 }
        }
    }

    private func shrinkFrom<System: TestSystem>(
        _ values: [UInt64], ends: [Int],
        using actions: ActionGenerator<System.State, System.Action>,
        spec: Specification<System.State, System.Action>,
        makeSystem: @MainActor () -> System
    ) async -> (ShrinkOutcome<System.State, System.Action>, [[UInt64]]) {
        let clock = PR6Clock().value
        let sequence = ChoiceSequence(
            values: values, stepEnds: ends, metadata: .init(generatorFingerprint: actions.fingerprint)
        )
        let tracker = TrialIsolationTracker()

        func run(_ reading: TrialPlan<System.State, System.Action>.ChoiceReading, deadline: Duration?) async
            -> TrialOutcome<System.State, System.Action>
        {
            await runTrial(
                plan: .init(input: .generated(actions: actions, choices: reading), maxSteps: ends.count + 1,
                            observationBudget: .default, clock: clock, deadline: deadline),
                specification: spec, isolationTracker: tracker, makeSystem: makeSystem
            )
        }

        let original = await run(.strict(sequence), deadline: nil)
        #expect(original.verdict.status == .violation)
        #expect(original.choices == sequence)
        var attempts: [[UInt64]] = []
        let result = await shrink(
            original: original,
            runCandidate: { choices, deadline in
                attempts.append(choices.values)
                return await run(.lenient(choices), deadline: deadline)
            },
            configuration: .init(maxCandidates: 200), clock: clock, explorationDeadline: nil,
            checkpoint: { clock.interruption(at: $0) }
        )
        return (result, attempts)
    }

    private func checkFailedReproduction<State, Action>(_ result: ExplorationResult<State, Action>, reason: String) throws {
        let example = try #require(result.counterexample)
        #expect(result.verdict == .violated("target"))
        #expect(example.choices == example.originalChoices)
        #expect(example.shrink.candidatesTried == 1)
        #expect(example.shrink.candidatesAccepted == 0)
        #expect(example.shrink.acceptedByPass.isEmpty)
        #expect(example.shrink.rejections == [reason: 1])
        #expect(example.shrink.stoppedBy == .fixpoint)
        #expect(result.coverage.shrinking?.trials == 1)
    }

    enum ReproductionChange: CaseIterable {
        case passes, normalizesDifferently, differentSpecification

        var initialValue: Int {
            switch self {
            case .passes: -2
            case .normalizesDifferently: 1
            case .differentSpecification: 3
            }
        }

        var rejection: String { self == .differentSpecification ? "originalChanged" : "originalNotReproduced" }
    }
}

@MainActor
private final class TeardownSystem: TestSystem {
    let base = ScriptedSystem()
    private let gate: ScriptedGate?
    private(set) var didFinishTearDown = false

    init(gate: ScriptedGate?) { self.gate = gate }

    func send(_ action: ScriptedAction) async throws { try await base.send(action) }
    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult { await base.awaitBoundary(budget: budget) }
    func currentBoundary() -> BoundaryResult { base.currentBoundary() }
    func snapshot() throws -> ScriptedState { try base.snapshot() }

    func tearDown(_ end: TrialEnd) async -> IsolationReport {
        if let gate { _ = await gate.pass() }
        let report = await base.tearDown(end)
        didFinishTearDown = true
        return report
    }
}
