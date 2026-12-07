#if TCA
import StateCheckCore
import StateCheckTCA
import Testing

@Suite
@MainActor
struct StoreInputTests {
    private typealias Fixture = StoreInputFixture
    private typealias State = Fixture.State
    private typealias Action = Fixture.Action

    @Test(arguments: [UInt64(0), 2])
    func t03GeneratesStateDependentExternalActions(seed: UInt64) async throws {
        let run = Fixture.Run()
        let specification = run.specification
        let actions = Fixture.actions
        let configuration = ExplorationConfiguration(
            seed: seed, runs: 1, maxSteps: 3, shrinking: .init(isEnabled: false)
        )
        let store = try await explore(specification, actions: actions, configuration: configuration) {
            run.makeStore(response: .matching)
        }
        let plain = try await explore(specification, actions: actions, configuration: configuration) {
            run.makePlain(response: .matching)
        }

        let noted = seed == 2
        let value = noted ? 2 : 1
        let external: [Action] = noted ? [.note, .submit(2)] : [.submit(1)]
        let intermediate: [State] = noted ? [State(noted: true)] : []
        let observed = [State()] + intermediate + [State(noted: noted, requested: value, received: value)]
        #expect(actions.kinds.map(\.name) == ["note", "submit"])
        #expect(store.coverage == plain.coverage)
        for result in [store, plain] {
            #expect(result.verdict == .passed)
            #expect(result.runsExecuted == 1)
            let coverage = result.coverage.exploration
            #expect(coverage.steps == external.count)
            #expect(coverage.deadEnds == 1)
            #expect(Set(coverage.actionKinds.keys) == ["note", "submit"])
            #expect(coverage.actionKinds["note"]?.enabled == 1)
            #expect(coverage.actionKinds["note"]?.generated == (noted ? 1 : 0))
            #expect(coverage.actionKinds["submit"]?.enabled == external.count)
            #expect(coverage.actionKinds["submit"]?.generated == 1)
        }
        try #require(run.trials.count == 2)
        for trial in run.trials {
            #expect(trial.inputs == external)
            #expect(trial.arrivals == external + [.receipt(value)])
            #expect(trial.requests == [value])
            #expect(trial.observations == observed)
        }
        #expect(run.trials[0].isolation == .isolated)
    }

    @Test func t03ConcreteReplayRejectsAnInternalActionBeforeDelivery() async throws {
        let run = Fixture.Run()
        let specification = run.specification
        let invalidTrace = Trace<Action>(steps: [.init(action: .receipt(1))])
        let invalidJSON = try invalidTrace.document(codec: Fixture.codec).jsonBytes()
        let rejected = try await replay(json: invalidJSON, codec: Fixture.codec, specification: specification) {
            run.makeStore(response: .matching)
        }
        checkInputError(rejected.verdict, description: nil)
        #expect(rejected.stopReason == .systemError)
        #expect(rejected.inputStepCount == 1)
        #expect(rejected.sentStepCount == 1)
        #expect(rejected.observedStepCount == 0)
        #expect(rejected.steps == [.init(action: .receipt(1))])
        #expect(rejected.lastObservedState == State())
        let rejectedTrial = try #require(run.trials.first)
        checkRejectedTrial(rejectedTrial)

        let validTrace = Trace<Action>(steps: [.init(action: .submit(1))])
        let validJSON = try validTrace.document(codec: Fixture.codec).jsonBytes()
        let accepted = try await replay(json: validJSON, codec: Fixture.codec, specification: specification) {
            run.makeStore(response: .matching)
        }
        let final = State(requested: 1, received: 1)
        #expect(accepted.verdict == .passed)
        #expect(accepted.stopReason == .completed)
        #expect(accepted.inputStepCount == 1)
        #expect(accepted.sentStepCount == 1)
        #expect(accepted.observedStepCount == 1)
        #expect(accepted.steps == [.init(action: .submit(1))])
        #expect(accepted.lastObservedState == final)
        try #require(run.trials.count == 2)
        let acceptedTrial = run.trials[1]
        #expect(acceptedTrial.inputs == [.submit(1)])
        #expect(acceptedTrial.arrivals == [.submit(1), .receipt(1)])
        #expect(acceptedTrial.requests == [1])
        #expect(acceptedTrial.observations == [State(), final])
        #expect(acceptedTrial.isolation == .isolated)
    }

    @Test(arguments: [false, true])
    func t03GeneratedInternalActionReportsOnlyOptedInDescriptions(includeDescription: Bool) async throws {
        let run = Fixture.Run()
        let configuration = ExplorationConfiguration(
            seed: 0, runs: 1, maxSteps: 1, shrinking: .init(isEnabled: false),
            output: includeDescription ? OutputPolicy(includeErrorDescriptions: true) : .init()
        )
        let actions = ActionGenerator<State, Action> {
            ActionKind("receipt", action: .receipt(1))
        }
        let result = try await explore(run.specification, actions: actions, configuration: configuration) {
            run.makeStore(response: .matching)
        }
        checkInputError(
            result.verdict,
            description: includeDescription ? "外部 Action として宣言されていない Action が入力に含まれる" : nil
        )
        #expect(result.runsExecuted == 1)
        #expect(result.coverage.exploration.steps == 1)
        let inconclusive = try #require(result.inconclusive)
        #expect(inconclusive.steps == [.init(action: .receipt(1), kindName: "receipt")])
        #expect(inconclusive.lastObservedState == State())
        #expect(inconclusive.interruptedOperation == .send(stepIndex: 0))
        try #require(run.trials.count == 1)
        checkRejectedTrial(run.trials[0])
    }

    private func checkInputError(
        _ verdict: Verdict, description: String?, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard case .systemError(let error) = verdict else {
            Issue.record("Expected a system error, got \(verdict)", sourceLocation: sourceLocation)
            return
        }
        #expect(error.phase == .send, sourceLocation: sourceLocation)
        #expect(error.stepIndex == 0, sourceLocation: sourceLocation)
        #expect(error.errorType == "NonExternalActionError", sourceLocation: sourceLocation)
        #expect(error.errorDescription == description, sourceLocation: sourceLocation)
    }

    private func checkRejectedTrial(_ trial: Fixture.Trial, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(trial.inputs == [.receipt(1)], sourceLocation: sourceLocation)
        #expect(trial.arrivals.isEmpty, sourceLocation: sourceLocation)
        #expect(trial.requests.isEmpty, sourceLocation: sourceLocation)
        #expect(trial.observations == [State()], sourceLocation: sourceLocation)
        #expect(trial.isolation == .isolated, sourceLocation: sourceLocation)
    }
}
#endif
