#if TCA
import StateCheckCore
@testable import StateCheckTCA
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct StoreParallelTrialTests {
    @Test(arguments: [false, true])
    func t12OverlappingReplaysKeepTheirOwnDependenciesAndBoundaries(cancelA: Bool) async throws {
        let a = StoreResponseTrial(token: 11)
        let b = StoreResponseTrial(token: 22)
        let aTask = startReplay(a)
        let bTask = startReplay(b)

        do {
            let deadline = ContinuousClock.now + .seconds(15)
            try #require(await a.waitUntilReady(by: deadline))
            try #require(await b.waitUntilReady(by: deadline))
            try checkPending(a)
            try checkPending(b)
            let aCopy = try #require(a.copy)
            let bCopy = try #require(b.copy)
            #expect(try await aCopy(.checkCopy) == 11)
            #expect(try await bCopy(.checkCopy) == 22)

            if cancelA { aTask.cancel() } else { a.openGate() }
            let aResult = try await aTask.value
            if cancelA {
                #expect(aResult.verdict == .incomplete(.init(code: .cancelled)))
                #expect(aResult.stopReason == .cancelled)
                #expect(aResult.observedStepCount == 0)
                #expect(aResult.lastObservedState == .init())
                #expect(a.observations == [nil])
                #expect(a.responses.isEmpty)
                #expect(a.trialClosedCount == 1)
                #expect(a.probe.store.tracker.cancellationRequestedIDs == [1])
                #expect(a.probe.store.tracker.permittedDeliveries == 0)
                #expect(a.probe.store.tracker.reducerArrivals == 0)
                #expect(a.probe.ends == [StoreResponseTrial.cancelledEnd])
                checkFinished(a, aResult)
            } else {
                checkCompleted(a, aResult)
            }

            try checkPending(b)
            await #expect(throws: StoreDependencyError.trialClosed) { try await aCopy(.checkCopy) }
            #expect(try await bCopy(.checkCopy) == 22)
            b.openGate()
            checkCompleted(b, try await bTask.value)
            await #expect(throws: StoreDependencyError.trialClosed) { try await bCopy(.checkCopy) }
        } catch {
            aTask.cancel()
            bTask.cancel()
            a.openGate()
            b.openGate()
            _ = await aTask.result
            _ = await bTask.result
            throw error
        }
    }

    private typealias Result = ReplayResult<StoreResponseTrial.State, StoreResponseTrial.Action>

    private func startReplay(_ trial: StoreResponseTrial) -> Task<Result, any Error> {
        Task {
            let trace = Trace(steps: [TraceStep(action: StoreResponseTrial.Action.start)])
            return try await replay(trace, specification: trial.specification, observationBudget: StoreResponseTrial.budget) {
                trial.probe
            }
        }
    }

    private func checkPending(_ trial: StoreResponseTrial) throws {
        let probe = trial.probe
        let tracker = probe.store.tracker
        #expect(trial.timerStarted)
        #expect(trial.requests == [trial.token])
        #expect(trial.observations == [nil])
        #expect(try probe.snapshot().token == nil)
        #expect(tracker.registeredCount == 1)
        #expect(tracker.startedCount == 1)
        #expect(tracker.pendingIDs == [1])
        #expect(tracker.cancellationRequestedIDs == nil)
        #expect(tracker.permittedDeliveries == 0)
        #expect(tracker.reducerArrivals == 0)
        #expect(tracker.endedCount == 0)
        #expect(probe.ends.isEmpty)
        #expect(probe.isolations.isEmpty)
        #expect(trial.responses.isEmpty)
        #expect(trial.trialClosedCount == 0)
    }

    private func checkCompleted(_ trial: StoreResponseTrial, _ result: Result) {
        let probe = trial.probe
        #expect(result.verdict == .passed)
        #expect(result.stopReason == .completed)
        #expect(result.observedStepCount == 1)
        #expect(result.lastObservedState?.token == trial.token)
        #expect(trial.observations == [nil, trial.token])
        #expect(trial.responses == [trial.token])
        #expect(trial.trialClosedCount == 0)
        #expect(probe.store.tracker.permittedDeliveries == 1)
        #expect(probe.store.tracker.reducerArrivals == 1)
        #expect(probe.ends == [StoreResponseTrial.completedEnd])
        checkFinished(trial, result)
    }

    private func checkFinished(_ trial: StoreResponseTrial, _ result: Result) {
        let probe = trial.probe
        #expect(result.inputStepCount == 1)
        #expect(result.sentStepCount == 1)
        #expect(!result.isTimingDependent)
        #expect(result.steps.map(\.action) == [.start])
        #expect(probe.sends == [.start])
        #expect(trial.requests == [trial.token])
        #expect(probe.store.tracker.endedCount == 1)
        #expect(probe.store.tracker.pendingIDs.isEmpty)
        #expect(probe.isolations == [.isolated])
    }
}
#endif
