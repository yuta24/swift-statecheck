import ComposableArchitecture
import Phase2StoreProbe
import StateCheckCore
import Testing

@Suite
@MainActor
struct StoreProbeTests {
    @Test func effectFreeActionExercisesCore() async throws {
        let correct = StoreSystem()
        let passed = try await explore(
            StoreProbe.specification, actions: StoreProbe.effectFreeActions, configuration: configuration()
        ) { correct }
        #expect(passed.verdict == .passed)
        #expect(correct.tracker.startedCount == 0)
        #expect(correct.tracker.endedCount == 0)

        let failed = try await explore(
            StoreProbe.specification, actions: StoreProbe.effectFreeActions, configuration: configuration()
        ) { StoreSystem(variant: .allowsNegative) }
        #expect(failed.verdict == .violated(StoreProbe.countNonNegativeID))
        let counterexample = try #require(failed.counterexample)
        #expect(counterexample.steps.map(\.action) == [.decrement])
    }

    @Test func effectResponseIsObservedButNeverGenerated() async throws {
        var systems: [RecordingStoreSystem] = []
        let result = try await explore(
            StoreProbe.specification, actions: StoreProbe.workActions, configuration: configuration(runs: 3)
        ) {
            let system = RecordingStoreSystem(system: StoreSystem())
            systems.append(system)
            return system
        }

        #expect(result.verdict == .passed)
        #expect(result.runsExecuted == 3)
        #expect(systems.count == 3)
        for recorded in systems {
            let snapshot = try #require(recorded.lastSnapshot)
            #expect(snapshot.pending == 0)
            #expect(snapshot.completed == 1)
            let system = recorded.system
            #expect(system.sentActions == [.startWork])
            #expect(system.tracker.startedCount == 1)
            #expect(system.tracker.endedCount == 1)
            #expect(system.tearDownReport == .isolated)
        }
    }

    @Test func boundaryWaitsForTheTrackedEffect() async throws {
        let (gate, release) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        let system = StoreSystem {
            var iterator = gate.makeAsyncIterator()
            return await iterator.next() != nil
        }

        try await system.send(.startWork)
        #expect(system.currentBoundary() == .notQuiescent(.init(code: .probeEffectInFlight)))
        let before = try system.snapshot()
        #expect(before.pending == 1)
        #expect(before.completed == 0)
        #expect(system.tracker.startedCount == 1)
        #expect(system.tracker.endedCount == 0)

        release.yield(())
        release.finish()
        #expect(await system.awaitBoundary(budget: .default) == .quiescent)
        #expect(system.currentBoundary() == .quiescent)
        let after = try system.snapshot()
        #expect(after.pending == 0)
        #expect(after.completed == 1)
        #expect(before.pending == 1)
        #expect(before.completed == 0)
        let end = TrialEnd(reason: .completed, interruptedOperation: nil, lastObservedStepCount: 1)
        #expect(await system.tearDown(end) == .isolated)
        #expect(system.tracker.endedCount == 1)
    }

    @Test func effectResponseBugIsFound() async throws {
        let result = try await explore(
            StoreProbe.specification, actions: StoreProbe.workActions, configuration: configuration()
        ) { StoreSystem(variant: .doubleCompletion) }

        #expect(result.verdict == .violated(StoreProbe.startWorkCompletesOnceID))
        let counterexample = try #require(result.counterexample)
        #expect(counterexample.steps.map(\.action) == [.startWork])
        #expect(counterexample.observation.after.pending == 0)
        #expect(counterexample.observation.after.completed == 2)
    }

    @Test func blockedEffectIsNotQuiescentAndIsCancelled() async throws {
        let (gate, release) = AsyncStream<Void>.makeStream()
        let (arrival, signalArrival) = AsyncStream<Void>.makeStream()
        let (cancellation, signalCancellation) = AsyncStream<Void>.makeStream()
        defer {
            release.finish()
            signalCancellation.finish()
        }
        let system = StoreSystem {
            await withTaskCancellationHandler {
                var iterator = gate.makeAsyncIterator()
                signalArrival.yield(())
                signalArrival.finish()
                return await iterator.next() != nil
            } onCancel: {
                release.finish()
                signalCancellation.yield(())
                signalCancellation.finish()
            }
        }
        let synchronized = RecordingStoreSystem(system: system, arrival: arrival)
        let result = try await explore(
            StoreProbe.specification, actions: StoreProbe.workActions, configuration: configuration(budget: .zero)
        ) { synchronized }

        guard case let .notQuiescent(reason) = result.verdict else {
            Issue.record("Expected an unobservable boundary, got \(result.verdict)")
            return
        }
        #expect(reason.code == .observationBudgetExceeded)
        #expect(result.isTimingDependent)
        let trial = try #require(result.inconclusive)
        #expect(trial.steps.map(\.action) == [.startWork])
        #expect(trial.lastObservedState == ProbeFeature.State())
        #expect(system.tracker.startedCount == 1)
        #expect(system.tracker.endedCount == 1)
        #expect(system.tearDownReport == .isolated)
        signalCancellation.finish()
        var cancellationIterator = cancellation.makeAsyncIterator()
        #expect(await cancellationIterator.next() != nil)
    }

    @Test func cancelledExplorationConfirmsIsolation() async throws {
        let gate = ContinuationGate()
        let system = StoreSystem { await gate.wait() }
        let synchronized = RecordingStoreSystem(system: system, arrival: gate.arrival, cancelAfterArrival: true)
        let exploration = cancelledExploration(using: synchronized)

        var cancellationIterator = gate.cancellation.makeAsyncIterator()
        #expect(await cancellationIterator.next() != nil)
        gate.release()
        let result = try await exploration.value

        #expect(synchronized.end?.reason == .cancelled)
        #expect(system.tracker.startedCount == 1)
        #expect(system.tracker.endedCount == 1)
        #expect(system.tearDownReport == .isolated)
        #expect(result.verdict == .incomplete(.init(code: .cancelled)))
    }

    @Test func cancelledExplorationTimesOutWaitingForIsolation() async throws {
        let gate = ContinuationGate()
        let system = StoreSystem { await gate.wait() }
        let synchronized = RecordingStoreSystem(system: system, arrival: gate.arrival, cancelAfterArrival: true)
        let exploration = cancelledExploration(using: synchronized)
        defer { gate.release() }
        let result = try await exploration.value

        #expect(synchronized.end?.reason == .cancelled)
        #expect(system.tracker.startedCount == 1)
        #expect(system.tracker.endedCount == 0)
        let duration = try #require(synchronized.tearDownDuration)
        #expect(duration >= .seconds(2))
        guard case .notConfirmed? = system.tearDownReport else {
            Issue.record("Expected isolation to be unconfirmed, got \(String(describing: system.tearDownReport))")
            return
        }
        #expect(result.verdict == .incomplete(.init(code: .isolationNotConfirmed)))

        gate.release()
        #expect(await system.awaitBoundary(budget: .default) == .quiescent)
        #expect(system.tracker.endedCount == 1)
    }

    @Test func storeTaskCancelledBeforeEffectStartsStillRecordsEnd() async {
        let tracker = EffectTracker()
        var arrivals = 0
        let store = Store(initialState: ProbeFeature.State()) {
            ProbeFeature(tracker: tracker, variant: .correct) {
                arrivals += 1
                return false
            }
        }

        let task = store.send(.startWork)
        #expect(arrivals == 0)
        task.cancel()
        await task.finish()

        #expect(tracker.startedCount == 1)
        #expect(arrivals == 1)
        #expect(tracker.endedCount == 1)
    }

    private func configuration(runs: Int = 1, budget: Duration = ObservationBudget.default.wallClock)
        -> ExplorationConfiguration
    {
        ExplorationConfiguration(
            seed: 0, runs: runs, maxSteps: 1, observationBudget: .init(wallClock: budget),
            shrinking: .init(isEnabled: false)
        )
    }

    private func cancelledExploration(using system: RecordingStoreSystem)
        -> Task<ExplorationResult<ProbeFeature.State, ProbeFeature.Action>, any Error>
    {
        Task {
            try await explore(
                StoreProbe.specification, actions: StoreProbe.workActions, configuration: configuration(budget: .seconds(30))
            ) { system }
        }
    }
}

@MainActor
private final class RecordingStoreSystem: TestSystem {
    typealias Action = ProbeFeature.Action
    typealias State = ProbeFeature.State

    let system: StoreSystem
    private let arrival: AsyncStream<Void>?
    private let cancelAfterArrival: Bool
    private(set) var lastSnapshot: State?
    private(set) var end: TrialEnd?
    private(set) var tearDownDuration: Duration?

    init(system: StoreSystem, arrival: AsyncStream<Void>? = nil, cancelAfterArrival: Bool = false) {
        self.system = system
        self.arrival = arrival
        self.cancelAfterArrival = cancelAfterArrival
    }

    func send(_ action: Action) async throws {
        try await system.send(action)
        guard action == .startWork, let arrival else { return }
        var iterator = arrival.makeAsyncIterator()
        _ = await iterator.next()
        if cancelAfterArrival {
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }

    func currentBoundary() -> BoundaryResult { system.currentBoundary() }
    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult { await system.awaitBoundary(budget: budget) }
    func snapshot() throws -> State {
        let snapshot = try system.snapshot()
        lastSnapshot = snapshot
        return snapshot
    }

    func tearDown(_ end: TrialEnd) async -> IsolationReport {
        self.end = end
        let start = ContinuousClock.now
        let report = await system.tearDown(end)
        tearDownDuration = start.duration(to: .now)
        return report
    }
}

/// A test gate that reports cancellation and stays closed until explicitly released.
@MainActor
private final class ContinuationGate {
    let arrival: AsyncStream<Void>
    let cancellation: AsyncStream<Void>
    private let signalArrival: AsyncStream<Void>.Continuation
    private let signalCancellation: AsyncStream<Void>.Continuation
    private var waiter: CheckedContinuation<Bool, Never>?

    init() {
        (arrival, signalArrival) = AsyncStream<Void>.makeStream()
        (cancellation, signalCancellation) = AsyncStream<Void>.makeStream()
    }

    func wait() async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiter = continuation
                signalArrival.yield(())
                signalArrival.finish()
            }
        } onCancel: { [signalCancellation] in
            signalCancellation.yield(())
            signalCancellation.finish()
        }
    }

    func release() {
        let continuation = waiter
        waiter = nil
        continuation?.resume(returning: false)
    }
}
