#if TCA
import Foundation
import StateCheckCore
import StateCheckTCA
import Testing

@Suite
@MainActor
struct StoreCoreIntegrationTests {
    private typealias Fixture = StoreInputFixture
    private typealias State = Fixture.State
    private typealias Action = Fixture.Action

    @Test func t10ExploresShrinksAndReplaysWithTheSameSpecification() async throws {
        let run = Fixture.Run()
        let specification = run.specification
        let actions = Fixture.actions
        let configuration = ExplorationConfiguration(seed: 2, runs: 1, maxSteps: 2)

        let normalStore = try await explore(specification, actions: actions, configuration: configuration) {
            run.makeStore(response: .matching)
        }
        let normalPlain = try await explore(specification, actions: actions, configuration: configuration) {
            run.makePlain(response: .matching)
        }
        for result in [normalStore, normalPlain] {
            #expect(result.verdict == .passed)
            #expect(result.counterexample == nil)
            #expect(result.coverage.exploration.steps == 2)
            #expect(!result.isTimingDependent)
        }
        try #require(run.trials.count == 2)
        for trial in run.trials {
            checkOriginalTrial(trial, reply: 2)
        }
        #expect(run.trials[0].isolation == .isolated)

        let bugStore = try await explore(specification, actions: actions, configuration: configuration) {
            run.makeStore(response: .offByOne)
        }
        let storeTrials = Array(run.trials.dropFirst(2))
        let plainStart = run.trials.count
        let bugPlain = try await explore(specification, actions: actions, configuration: configuration) {
            run.makePlain(response: .offByOne)
        }
        let plainTrials = Array(run.trials.dropFirst(plainStart))

        for result in [bugStore, bugPlain] {
            #expect(result.verdict == .violated(Fixture.specificationID))
            #expect(!result.isTimingDependent)
            #expect(result.coverage.exploration.steps == 2)
            let counterexample = try #require(result.counterexample)
            #expect(counterexample.specificationID == Fixture.specificationID)
            #expect(counterexample.kind == .invariant)
            #expect(counterexample.originalStepCount == 2)
            #expect(counterexample.originalChoices.values == [0, 1, 1])
            #expect(counterexample.originalChoices.stepEnds == [1, 3])
            #expect(counterexample.steps.map(\.action) == [.submit(1)])
            #expect(counterexample.choices.values == [1, 0])
            #expect(counterexample.choices.stepEnds == [2])
            #expect(counterexample.shrink.candidatesAccepted > 0)
            #expect(counterexample.shrink.stoppedBy == .fixpoint)
            #expect(counterexample.shrink.timingDependentRejections == 0)
            #expect(counterexample.shrink.rejections["notQuiescent", default: 0] == 0)
            #expect(counterexample.observation.after == State(requested: 1, received: 2))
        }

        let storeCounterexample = try #require(bugStore.counterexample)
        let plainCounterexample = try #require(bugPlain.counterexample)
        #expect(storeCounterexample.originalChoices == plainCounterexample.originalChoices)
        #expect(storeCounterexample.choices == plainCounterexample.choices)
        #expect(storeCounterexample.steps == plainCounterexample.steps)
        #expect(storeCounterexample.violations == plainCounterexample.violations)

        for trials in [storeTrials, plainTrials] {
            checkOriginalTrial(try #require(trials.first), reply: 3)
            let shrunkTrial = try #require(trials.dropFirst().first {
                $0.inputs == [.submit(1)] && $0.arrivals.contains(.receipt(2))
            })
            #expect(shrunkTrial.arrivals == [.submit(1), .receipt(2)])
            #expect(shrunkTrial.requests == [1])
            #expect(shrunkTrial.observations == [State(), State(requested: 1, received: 2)])
        }
        #expect(storeTrials.allSatisfy { $0.isolation == .isolated })

        let trace = try #require(bugStore.counterexampleTrace)
        try await checkSavedReplay(trace, specification: specification, run: run)
    }

    private func checkOriginalTrial(_ trial: Fixture.Trial, reply: Int) {
        #expect(trial.inputs == [.note, .submit(2)])
        #expect(trial.arrivals == [.note, .submit(2), .receipt(reply)])
        #expect(trial.requests == [2])
        #expect(trial.observations == [
            State(), State(noted: true), State(noted: true, requested: 2, received: reply),
        ])
    }

    private func checkSavedReplay(
        _ trace: Trace<Action>, specification: Specification<State, Action>, run: Fixture.Run
    ) async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do {
                try files.removeItem(at: directory)
            } catch {
                Issue.record(error)
            }
        }

        let file = directory.appendingPathComponent("receipt.json")
        let document = try trace.document(codec: Fixture.codec)
        try Data(document.jsonBytes()).write(to: file)
        let bytes = try Data(contentsOf: file)
        let saved = try JSONDecoder().decode(TraceDocument.self, from: bytes)
        let json = Array(bytes)
        #expect(saved.format == "statecheck.trace")
        #expect(saved.schemaVersion == 1)
        #expect(saved.steps.map(\.kind) == [.action])
        #expect(saved.steps.map(\.name) == ["submit"])
        #expect(saved.expectation == TraceExpectation(
            status: .violation, specificationID: Fixture.specificationID, stepCount: 1
        ))
        let restored = try Trace(document: saved, codec: Fixture.codec)
        #expect(restored.steps.map(\.action) == [.submit(1)])

        let responses: [Fixture.Response] = [.offByOne, .matching]
        for response in responses {
            let start = run.trials.count
            let store = try await replay(json: json, codec: Fixture.codec, specification: specification) {
                run.makeStore(response: response)
            }
            let plain = try await replay(json: json, codec: Fixture.codec, specification: specification) {
                run.makePlain(response: response)
            }
            let isBug = response == .offByOne
            let reply = isBug ? 2 : 1
            let final = State(requested: 1, received: reply)
            for result in [store, plain] {
                #expect(result.verdict == (isBug ? .violated(Fixture.specificationID) : .passed))
                #expect(result.stopReason == (isBug ? .violation : .completed))
                #expect(result.expectation == (isBug ? .reproduced : .notReproduced(.differentStatus)))
                #expect(result.inputStepCount == 1)
                #expect(result.sentStepCount == 1)
                #expect(result.observedStepCount == 1)
                #expect(result.steps == restored.steps)
                #expect(result.lastObservedState == final)
                #expect(!result.isTimingDependent)
            }
            let replayTrials = run.trials.dropFirst(start)
            try #require(replayTrials.count == 2)
            for trial in replayTrials {
                #expect(trial.inputs == [.submit(1)])
                #expect(trial.arrivals == [.submit(1), .receipt(reply)])
                #expect(trial.requests == [1])
                #expect(trial.observations == [State(), final])
            }
            #expect(run.trials[start].isolation == .isolated)
        }
    }
}
#endif
