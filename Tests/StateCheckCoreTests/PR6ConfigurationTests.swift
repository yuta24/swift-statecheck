import StateCheckFixtures
import Testing
@testable import StateCheckCore

extension ExplorationTests {
    @Test func rejectsInvalidConfigurationsBeforeCallingFactory() async {
        typealias Actions = ActionGenerator<ScriptedState, ScriptedAction>
        let factory = ScriptedSystemFactory()
        let invalid: [(ExplorationConfiguration, ConfigurationError)] = [
            (.init(runs: 0), .invalidRuns(0)),
            (.init(maxSteps: -1), .invalidMaxSteps(-1)),
            (.init(observationBudget: .init(wallClock: .seconds(-1))), .invalidBudget("observationBudget.wallClock")),
            (.init(shrinking: .init(isEnabled: false, maxCandidates: -1)), .invalidBudget("shrinking.maxCandidates")),
            (.init(shrinking: .init(timeLimit: .seconds(-1))), .invalidBudget("shrinking.timeLimit")),
            (.init(timeLimit: .seconds(-1)), .invalidBudget("timeLimit")),
        ]
        for (configuration, expected) in invalid {
            await #expect(throws: expected) {
                try await explore(pr6ScriptedSpec, actions: pr6Increment, configuration: configuration) {
                    try factory.makeSystem()
                }
            }
        }

        let invalidActions: [(Actions, ConfigurationError)] = [
            (Actions {}, .noActionKinds),
            (Actions {
                ActionKind("same", action: .increment)
                ActionKind("same", action: .decrement)
            }, .duplicateActionKindName("same")),
            (Actions { ActionKind("zero", weight: 0, action: .increment) }, .invalidWeight(kind: "zero", weight: 0)),
            (Actions { ActionKind("high", weight: 1_000_001, action: .increment) }, .invalidWeight(kind: "high", weight: 1_000_001)),
            (Actions {
                for index in 0...10_000 { ActionKind("kind-\(index)", action: .increment) }
            }, .invalidBudget("actionKinds.count")),
        ]
        for (actions, expected) in invalidActions {
            await #expect(throws: expected) {
                try await explore(pr6ScriptedSpec, actions: actions) { try factory.makeSystem() }
            }
        }
        let duplicateSpec = Specification<ScriptedState, ScriptedAction> {
            Contract("duplicate") { _, _, _ in .satisfied }
            Invariant("duplicate") { _ in true }
        }
        await #expect(throws: ConfigurationError.duplicateSpecificationID("duplicate")) {
            try await explore(duplicateSpec, actions: pr6Increment) { try factory.makeSystem() }
        }
        #expect(factory.callCount == 0)
    }

    @Test func zeroStepsEvaluatesInitialInvariantsOnly() async throws {
        let factory = ScriptedSystemFactory()
        let actions = ActionGenerator<ScriptedState, ScriptedAction> {
            ActionKind("never-selected", isEnabled: { _ in
                Issue.record("The initial boundary must not select an action.")
                return true
            }, action: .increment)
        }
        let spec = Specification<ScriptedState, ScriptedAction> {
            Invariant("initial") { $0.revision == 0 }
            Contract("transition") { _, _, _ in
                Issue.record("The initial boundary must not evaluate contracts.")
                return .violated()
            }
        }
        let result = try await explore(
            spec, actions: actions, configuration: .init(
                runs: 2, maxSteps: 0, observationBudget: .init(wallClock: .zero),
                shrinking: .init(maxCandidates: 0, timeLimit: .zero)
            )
        ) { try factory.makeSystem() }
        #expect(result.verdict == .passed)
        #expect(factory.callCount == 2)
        #expect(factory.created.allSatisfy { $0.sentCount == 0 && $0.observations.count == 1 })
        #expect(result.coverage.exploration.selectionBoundaries == 0)
        #expect(result.coverage.exploration.specifications["initial"]?.satisfied == 2)
        #expect(result.coverage.exploration.specifications["transition"]?.evaluated == 0)
    }

    @Test func reportsSeededGeneratorFailuresWithoutSending() async throws {
        let gens: [Gen<ScriptedAction>] = [
            .element(of: []),
            .oneOf([]),
            Gen.array(of: .always(ScriptedAction.increment), count: -1...0).map { _ in .increment },
            Gen { _ throws(GenerationStop) in throw .rejected(reason: "invalid in seeded generation") },
            Gen { _ throws(GenerationStop) in throw .exhausted },
        ]
        for gen in gens {
            let system = ScriptedSystem()
            let actions = ActionGenerator<ScriptedState, ScriptedAction> { ActionKind("broken") { _ in gen } }
            let result = try await explore(
                pr6ScriptedSpec, actions: actions, configuration: .init(runs: 3, maxSteps: 2)
            ) { system }
            let trial = try #require(result.inconclusive)
            #expect(result.verdict == .systemError(.init(
                phase: .generate, stepIndex: 0, errorType: String(describing: GenerationStop.self), errorDescription: nil
            )))
            #expect(result.runsExecuted == 1)
            #expect(trial.choices.values.isEmpty)
            #expect(trial.choices.stepEnds.isEmpty)
            #expect(trial.lastObservedState == ScriptedState())
            #expect(trial.interruptedOperation == nil)
            #expect(result.coverage.exploration.selectionBoundaries == 1)
            #expect(result.coverage.exploration.actionKinds["broken"]?.generated == 0)
            #expect(system.sentCount == 0)
            #expect(system.tearDownEnds == [
                TrialEnd(reason: .systemError, interruptedOperation: nil, lastObservedStepCount: 0),
            ])
        }
    }

    @Test func replaysFullWidthIntegerChoicesIndependentlyOfWeights() async throws {
        func actions(weightA: Int, weightB: Int) -> ActionGenerator<PR6IntegerState, Int> {
            ActionGenerator {
                ActionKind("first", weight: weightA) { _ in .int(in: Int.min...Int.max) }
                ActionKind("second", weight: weightB) { _ in .int(in: Int.min...Int.max) }
            }
        }
        let first = actions(weightA: 1_000_000, weightB: 1)
        let second = actions(weightA: 1, weightB: 1_000_000)
        #expect(first.fingerprint == second.fingerprint)
        let width = UInt64(Int.max) * 2 + 1
        let choices = ChoiceSequence(
            values: [1, width, 0, width - 2], stepEnds: [2, 4],
            metadata: .init(generatorFingerprint: first.fingerprint)
        )
        let spec = Specification<PR6IntegerState, Int> {}
        for generator in [first, second] {
            let trial = await runTrial(
                plan: TrialPlan(
                    input: .generated(actions: generator, choices: .strict(choices)), maxSteps: 2,
                    observationBudget: .default, clock: .continuous(), deadline: nil
                ),
                specification: spec
            ) {
                ReducerSystem(initialState: PR6IntegerState()) { $0.values.append($1) }
            }
            #expect(trial.stop == .completed)
            #expect(trial.steps.map(\.kindName) == ["second", "first"])
            #expect(trial.lastObservedState?.values == [Int.min, Int.max])
            #expect(trial.choices == choices)
        }
    }

    @Test func validatesReplayInputBeforeFactoryAndBeforeSending() async throws {
        let factory = ScriptedSystemFactory()
        let choices = ChoiceSequence(
            values: [0], stepEnds: [2], metadata: .init(generatorFingerprint: pr6Increment.fingerprint)
        )
        let invalidChoices = await runTrial(
            plan: TrialPlan(
                input: .generated(actions: pr6Increment, choices: .strict(choices)), maxSteps: 1,
                observationBudget: .default, clock: .continuous(), deadline: nil
            ),
            specification: pr6ScriptedSpec
        ) { try factory.makeSystem() }
        #expect(invalidChoices.verdict == .invalidTrace(.init(code: .choiceBoundaryMismatch, stepIndex: 0)))

        var invalidStep = TraceStep(action: ScriptedAction.decrement)
        invalidStep.kind = .init(rawValue: "unknown")
        let trace = Trace(steps: [TraceStep(action: .increment), invalidStep])
        let invalidTrace = await runTrial(
            plan: TrialPlan(input: .trace(trace), maxSteps: 2, observationBudget: .default, clock: .continuous(), deadline: nil),
            specification: pr6ScriptedSpec
        ) { try factory.makeSystem() }
        #expect(invalidTrace.verdict == .invalidTrace(.init(code: .unknownStepKind, stepIndex: 1)))
        #expect(factory.callCount == 0)
    }

    @Test func executesConcreteTraceWithOptionalStateAndActions() async throws {
        let spec = Specification<Int?, Int?> {
            Contract("assigned") { _, action, after in after == action ? .satisfied : .violated() }
        }
        let trace = Trace(steps: [TraceStep<Int?>(action: nil, kindName: "generated"), TraceStep(action: 4)])
        let trial = await runTrial(
            plan: TrialPlan(input: .trace(trace), maxSteps: 2, observationBudget: .default, clock: .continuous(), deadline: nil),
            specification: spec
        ) {
            ReducerSystem(initialState: nil as Int?) { $0 = $1 }
        }
        #expect(trial.stop == .completed)
        #expect(trial.steps == [TraceStep<Int?>(action: nil), TraceStep(action: 4)])
        #expect(trial.sentStepCount == 2)
        #expect(trial.end?.lastObservedStepCount == 2)
        #expect(trial.choices == nil)
        #expect(trial.coverage.specifications["assigned"]?.satisfied == 2)
    }

    @Test func exploresWithNonSendableStateAndAction() async throws {
        let generator = ActionGenerator<PR6NotesState, PR6NotesAction> {
            ActionKind("add") { state in
                Gen { (source: inout ChoiceSource) throws(GenerationStop) -> PR6NotesAction in
                    let title = ["inbox", "todo"][Int(try source.draw(upTo: 1))]
                    return .add(title: title, formatter: state.formatter)
                }
            }
        }
        let spec = Specification<PR6NotesState, PR6NotesAction> {
            Invariant("title-prefix") { state in
                state.notes.allSatisfy { $0.hasPrefix(state.formatter.prefix) }
            }
            Contract("one-new-note") { before, action, after in
                switch action {
                case .add(let title, let formatter):
                    after.notes == before.notes + [formatter.format(title)] ? .satisfied : .violated()
                }
            }
        }
        let result = try await explore(spec, actions: generator, configuration: .init(runs: 3, maxSteps: 2)) {
            ReducerSystem(initialState: PR6NotesState(formatter: PR6TitleFormatter(prefix: "# "))) { state, action in
                switch action {
                case .add(let title, let formatter):
                    state.notes.append(formatter.format(title))
                }
            }
        }
        #expect(result.verdict == .passed)
        #expect(result.coverage.exploration.specifications["one-new-note"]?.satisfied == 6)
    }
}

private struct PR6IntegerState {
    var values: [Int] = []
}

private final class PR6TitleFormatter {
    let prefix: String
    init(prefix: String) { self.prefix = prefix }
    func format(_ title: String) -> String { prefix + title }
}

private struct PR6NotesState {
    let formatter: PR6TitleFormatter
    var notes: [String] = []
}

private enum PR6NotesAction {
    case add(title: String, formatter: PR6TitleFormatter)
}
