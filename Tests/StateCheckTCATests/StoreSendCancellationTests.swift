#if TCA
import ComposableArchitecture
import struct StateCheckCore.ActionGenerator
import struct StateCheckCore.ActionKind
import func StateCheckCore.explore
import struct StateCheckCore.ExplorationResult
import struct StateCheckCore.Invariant
import func StateCheckCore.replay
import struct StateCheckCore.ReplayResult
import struct StateCheckCore.Specification
import struct StateCheckCore.Trace
import struct StateCheckCore.TraceStep
import struct StateCheckCore.TrialEnd
import enum StateCheckCore.Verdict
@testable import StateCheckTCA
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct StoreSendCancellationTests {
    enum SendMode: CaseIterable {
        case cancel, noCancellation, wrapCancellation

        var sends: Int { self == .noCancellation ? 3 : 2 }
        var observations: Int { self == .noCancellation ? 3 : 1 }

        func checkVerdict(_ verdict: Verdict) {
            switch self {
            case .cancel:
                #expect(verdict == .incomplete(.init(code: .cancelled)))
            case .noCancellation:
                #expect(verdict == .passed)
            case .wrapCancellation:
                guard case .systemError(let error) = verdict else {
                    Issue.record("Expected a system error for the wrapped cancellation, got \(verdict)")
                    return
                }
                #expect(error.phase == .send)
                #expect(error.stepIndex == 1)
                #expect(error.errorType == "WrappedSendCancellation")
                #expect(error.errorDescription == nil)
            }
        }

        var end: TrialEnd {
            switch self {
            case .cancel:
                .init(reason: .cancelled, interruptedOperation: .send(stepIndex: 1), lastObservedStepCount: 1)
            case .noCancellation:
                .init(reason: .completed, interruptedOperation: nil, lastObservedStepCount: 3)
            case .wrapCancellation:
                .init(reason: .systemError, interruptedOperation: .send(stepIndex: 1), lastObservedStepCount: 1)
            }
        }
    }

    @Test(arguments: SendMode.allCases)
    func t09ExplorationDuringSynchronousSend(mode: SendMode) async throws {
        let trial = SyncTrial(mode: mode)
        let result = try await trial.run { try await trial.explore() }

        mode.checkVerdict(result.verdict)
        #expect(result.runsExecuted == 1)
        #expect(!result.isTimingDependent)
        #expect(result.coverage.exploration.steps == mode.sends)
        #expect(result.coverage.exploration.actionKinds["increment"]?.generated == mode.sends)
        #expect(result.counterexample == nil)
        #expect(result.coverage.shrinking == nil)
        trial.check()
    }

    @Test(arguments: SendMode.allCases)
    func t09ConcreteReplayDuringSynchronousSend(mode: SendMode) async throws {
        let trial = SyncTrial(mode: mode)
        let result = try await trial.run { try await trial.replay() }

        mode.checkVerdict(result.verdict)
        switch mode {
        case .cancel: #expect(result.stopReason == .cancelled)
        case .noCancellation: #expect(result.stopReason == .completed)
        case .wrapCancellation: #expect(result.stopReason == .systemError)
        }
        #expect(result.inputStepCount == 3)
        #expect(result.sentStepCount == mode.sends)
        #expect(result.observedStepCount == mode.observations)
        #expect(result.steps.map(\.action) == Array(repeating: .increment, count: mode.sends))
        #expect(result.lastObservedState?.count == mode.observations)
        trial.check()
    }

    @Test func t09EntryCancellationSkipsTheFactoryAndRejectsDirectSend() async throws {
        let trial = SyncTrial(mode: .cancel)
        let exploration = try await trial.run(cancelBeforeEntry: true) { try await trial.explore() }
        let replay = try await trial.run(cancelBeforeEntry: true) { try await trial.replay() }

        #expect(exploration.verdict == .incomplete(.init(code: .cancelled)))
        #expect(exploration.coverage.exploration.steps == 0)
        #expect(replay.verdict == .incomplete(.init(code: .cancelled)))
        #expect(replay.stopReason == .cancelled)
        #expect(replay.inputStepCount == 3)
        #expect(replay.sentStepCount == 0)
        #expect(replay.observedStepCount == 0)
        #expect(trial.probes.isEmpty)
        #expect(trial.observed.isEmpty)

        let probe = trial.makeProbe()
        await #expect(throws: CancellationError.self) {
            try await trial.run(cancelBeforeEntry: true) { try await probe.send(.increment) }
        }
        #expect(probe.sendFailures == [.init(
            type: "CancellationError", cancelled: true, state: .init(), taskCount: 0
        )])
        #expect(try probe.snapshot().count == 0)
        #expect(probe.store.tasks.isEmpty)
        #expect(trial.reducerCalls == 0)
        #expect(trial.dependencyCalls == 0)
        let end = TrialEnd(reason: .cancelled, interruptedOperation: .send(stepIndex: 0), lastObservedStepCount: nil)
        #expect(await probe.tearDown(end) == .isolated)
        #expect(probe.ends == [end])
    }

    @Test(arguments: [true, false])
    func t09ExplorationDuringObservation(cancel: Bool) async throws {
        let trial = StoreResponseTrial(token: 11)
        let probe = trial.probe
        let task = Task {
            try await explore(
                trial.specification, actions: ActionGenerator { ActionKind("start", action: .start) },
                configuration: .init(runs: 1, maxSteps: 1, observationBudget: StoreResponseTrial.budget)
            ) { probe }
        }

        do {
            try #require(await trial.waitUntilReady(by: ContinuousClock.now + .seconds(15)))
            #expect(probe.store.tracker.pendingIDs == [1])
            #expect(trial.observations == [nil])
            #expect(probe.ends.isEmpty)
            if cancel { task.cancel() } else { trial.openGate() }
            let result = try await task.value

            #expect(result.verdict == (cancel ? .incomplete(.init(code: .cancelled)) : .passed))
            #expect(!result.isTimingDependent)
            #expect(result.coverage.exploration.steps == 1)
            #expect(probe.sends == [.start])
            #expect(trial.observations == (cancel ? [nil] : [nil, 11]))
            #expect(probe.ends == [cancel ? StoreResponseTrial.cancelledEnd : StoreResponseTrial.completedEnd])
            #expect(probe.isolations == [.isolated])
            #expect(probe.store.tracker.permittedDeliveries == (cancel ? 0 : 1))
            #expect(probe.store.tracker.reducerArrivals == (cancel ? 0 : 1))
            #expect(probe.store.tracker.endedCount == 1)
            #expect(!probe.boundaryHints.contains { hint in
                if case .notQuiescent(let reason) = hint { return reason.code == .observationBudgetExceeded }
                return false
            })
        } catch {
            task.cancel()
            trial.openGate()
            _ = await task.result
            throw error
        }
    }
}

private struct WrappedSendCancellation: Error {
    let underlying: any Error
}

private enum StopOnSecondSendKey: DependencyKey {
    static let liveValue: @MainActor @Sendable (()) throws -> Void = { _ in
        preconditionFailure("Install a trial-local cancellation dependency before using it")
    }
}

private extension DependencyValues {
    var stopOnSecondSend: @MainActor @Sendable (()) throws -> Void {
        get { self[StopOnSecondSendKey.self] }
        set { self[StopOnSecondSendKey.self] = newValue }
    }
}

@MainActor
private final class SyncTrial {
    @ObservableState
    struct State: Equatable, Sendable {
        var count = 0
    }

    enum Action: Equatable, Sendable { case increment }

    let mode: StoreSendCancellationTests.SendMode
    private(set) var dependencyCalls = 0
    private(set) var reducerCalls = 0
    private(set) var observed: [Int] = []
    private(set) var probes: [StoreTrialProbe<State, Action>] = []
    private var cancelTask: (() -> Void)?

    init(mode: StoreSendCancellationTests.SendMode) { self.mode = mode }

    var specification: Specification<State, Action> {
        Specification {
            Invariant("increment.nonnegative") { state in
                self.observed.append(state.count)
                return state.count >= 0
            }
        }
    }

    func makeProbe() -> StoreTrialProbe<State, Action> {
        let store = StoreSystem<State, Action>(
            initialState: State(), isExternalAction: { $0 == .increment },
            configureDependencies: { [unowned self] values, scope in
                values.stopOnSecondSend = scope.wrap { [unowned self] (_: Void) in
                    dependencyCalls += 1
                    if mode != .noCancellation { cancelTask?() }
                }
                scope.declareAllDependenciesWrapped()
            },
            reduce: { [unowned self] state, _ in
                @Dependency(\.stopOnSecondSend) var stopOnSecondSend
                state.count += 1
                let count = state.count
                MainActor.assumeIsolated {
                    reducerCalls += 1
                    if count == 2 {
                        do { try stopOnSecondSend(()) }
                        catch { Issue.record("Unexpected synchronous dependency error: \(error)") }
                    }
                }
                return .none
            }
        )
        let mode = self.mode
        let probe = StoreTrialProbe(store: store, mapSendError: { error in
            guard mode == .wrapCancellation, error is CancellationError else { return error }
            return WrappedSendCancellation(underlying: error)
        })
        probes.append(probe)
        return probe
    }

    func run<Value: Sendable>(
        cancelBeforeEntry: Bool = false, _ operation: @escaping @MainActor () async throws -> Value
    ) async throws -> Value {
        let task = Task { try await operation() }
        // MainActor cannot start the task until this synchronous setup has finished.
        cancelTask = { task.cancel() }
        defer { cancelTask = nil }
        if cancelBeforeEntry { task.cancel() }
        return try await task.value
    }

    func explore() async throws -> ExplorationResult<State, Action> {
        try await StateCheckCore.explore(
            specification, actions: ActionGenerator { ActionKind("increment", action: .increment) },
            configuration: .init(runs: mode == .noCancellation ? 1 : 3, maxSteps: 3)
        ) { self.makeProbe() }
    }

    func replay() async throws -> ReplayResult<State, Action> {
        let trace = Trace(steps: Array(repeating: TraceStep(action: Action.increment), count: 3))
        return try await StateCheckCore.replay(trace, specification: specification) { self.makeProbe() }
    }

    func check() {
        #expect(probes.count == 1)
        guard let probe = probes.first else { return }
        #expect(reducerCalls == mode.sends)
        #expect(dependencyCalls == 1)
        #expect(probe.sends == Array(repeating: .increment, count: mode.sends))
        #expect(observed == Array(0...mode.observations))
        #expect(probe.ends == [mode.end])
        #expect(probe.isolations == [.isolated])
        let failure = StoreTrialProbe<State, Action>.SendFailure(
            type: "CancellationError", cancelled: true, state: .init(count: 2), taskCount: 2
        )
        #expect(probe.sendFailures == (mode == .noCancellation ? [] : [failure]))
    }
}
#endif
