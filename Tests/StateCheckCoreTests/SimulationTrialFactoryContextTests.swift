@testable import StateCheckCore
import Testing

@Suite(.timeLimit(.minutes(1))) @MainActor
struct SimulationTrialFactoryContextTests {
    private let specification = Specification<Int, Int> {}
    private enum FactoryError: Error { case refused }

    private func plan(
        steps: [TraceStep<Int>] = [], maxSteps: Int? = nil, deadline: Duration? = nil
    ) -> TrialPlan<Int, Int> {
        .init(
            input: .simulationReplay(Trace(steps: steps)), maxSteps: maxSteps ?? steps.count, observationBudget: .default,
            clock: .init(now: { .zero }), deadline: deadline
        )
    }

    @MainActor
    private final class System: SynchronousTestSystem, SimulationEventSystem {
        private(set) var sentActions: [Int] = []
        private(set) var observationCount = 0
        private(set) var tearDownCount = 0

        func send(_ action: Int) async throws {
            #expect(SimulationFactoryContext.captureIsolationHandle() == nil)
            sentActions.append(action)
        }

        func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
            #expect(SimulationFactoryContext.captureIsolationHandle() == nil)
            observationCount += 1
            return .quiescent
        }

        func tearDown(_ end: TrialEnd) async -> IsolationReport {
            #expect(SimulationFactoryContext.captureIsolationHandle() == nil)
            tearDownCount += 1
            return .isolated
        }

        func snapshot() -> Int { 0 }

        func simulationBoundary() -> SimulationBoundary {
            .init(now: .zero, requests: [], timers: [], latestIssuedID: nil, latestByEndpoint: [:])
        }

        func applySimulationEvent(_ event: SimulationEvent) throws { Issue.record("Unexpected event") }
        var terminalSimulationDiagnostic: SimulationTerminalDiagnostic? { nil }
    }

    @Test func runnerBindsTheGivenHandleAndRestoresTheOuterScope() async {
        let outer = SimulationIsolationHandle(trialID: 1) { _ in }
        let inner = SimulationIsolationHandle(trialID: 2) { _ in }
        await SimulationFactoryContext.withIsolationHandle(outer) {
            let result = await runTrial(plan: plan(), specification: specification, isolationHandle: inner) {
                #expect(SimulationFactoryContext.captureIsolationHandle() === inner)
                return System()
            }
            #expect(result.verdict == .passed)
            #expect(SimulationFactoryContext.captureIsolationHandle() === outer)

            let nested = await runTrial(plan: plan(), specification: specification) {
                #expect(SimulationFactoryContext.captureIsolationHandle() == nil)
                return System()
            }
            #expect(nested.verdict == .passed)
            #expect(SimulationFactoryContext.captureIsolationHandle() === outer)
        }
        #expect(SimulationFactoryContext.captureIsolationHandle() == nil)
    }

    @Test func nestedReplayMasksTheOuterHandleDuringSendObservationAndTearDown() async throws {
        let outer = SimulationIsolationHandle(trialID: 1) { _ in Issue.record("Unexpected notification") }
        let system = System()
        try await SimulationFactoryContext.withIsolationHandle(outer) {
            let result = try await replay(simulationTrace: Trace(steps: [.init(action: 1)]), specification: specification) {
                #expect(SimulationFactoryContext.captureIsolationHandle() == nil)
                return system
            }
            #expect(result.verdict == .passed)
            #expect(SimulationFactoryContext.captureIsolationHandle() === outer)
        }
        #expect(SimulationFactoryContext.captureIsolationHandle() == nil)
        #expect(system.sentActions == [1])
        #expect(system.observationCount == 2)
        #expect(system.tearDownCount == 1)
    }

    @Test(arguments: [0, 1, 2])
    func simulationReplayHonorsThePlanStepLimit(limit: Int) async {
        let steps = [TraceStep(action: 1), TraceStep(action: 2)]
        let system = System()
        let result = await runTrial(plan: plan(steps: steps, maxSteps: limit), specification: specification) { system }

        #expect(result.verdict == .passed)
        #expect(result.stop == (limit < steps.count ? .maxSteps : .completed))
        #expect(result.steps == Array(steps.prefix(limit)))
        #expect(result.sentStepCount == limit)
        #expect(result.end?.lastObservedStepCount == limit)
        #expect(system.sentActions == Array([1, 2].prefix(limit)))
        #expect(system.tearDownCount == 1)
    }

    @MainActor
    private final class UnexpectedCalls {
        var factoryCalls = 0
        var notifications: [UInt64] = []

        func makeSystem() -> System {
            factoryCalls += 1
            return System()
        }
    }

    @Test func deadlineShortCircuitsBeforeFactory() async {
        let calls = UnexpectedCalls()
        let handle = SimulationIsolationHandle(trialID: 1) { calls.notifications.append($0) }
        let result = await runTrial(plan: plan(deadline: .zero), specification: specification, isolationHandle: handle) {
            calls.makeSystem()
        }
        #expect(result.stop == .timeLimit)
        #expect(result.end == nil)
        #expect(calls.factoryCalls == 0)
        #expect(calls.notifications.isEmpty)
    }

    @Test func cancellationShortCircuitsBeforeFactory() async {
        let calls = UnexpectedCalls()
        let handle = SimulationIsolationHandle(trialID: 1) { calls.notifications.append($0) }
        let stop = await Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            let result = await runTrial(plan: plan(), specification: specification, isolationHandle: handle) {
                calls.makeSystem()
            }
            #expect(result.end == nil)
            return result.stop
        }.value
        #expect(stop == .cancelled)
        #expect(calls.factoryCalls == 0)
        #expect(calls.notifications.isEmpty)
    }

    @Test func invalidTraceShortCircuitsBeforeFactoryEvenWithExpiredDeadline() async {
        let calls = UnexpectedCalls()
        let handle = SimulationIsolationHandle(trialID: 1) { calls.notifications.append($0) }
        var step = TraceStep(action: 1)
        step.kind = .advanceTime
        let result = await runTrial(plan: plan(steps: [step], deadline: .zero), specification: specification, isolationHandle: handle) {
            calls.makeSystem()
        }
        #expect(result.verdict == .invalidTrace(.init(code: .malformedDocument, stepIndex: 0)))
        #expect(result.end == nil)
        #expect(result.coverage.trials == 0)
        #expect(calls.factoryCalls == 0)
        #expect(calls.notifications.isEmpty)
    }

    @Test func throwingFactoryClosesTheScopeInheritedByItsChildTask() async throws {
        let childEntered = AsyncStream<Void>.makeStream()
        let childMayContinue = AsyncStream<Void>.makeStream()
        var child: Task<SimulationIsolationHandle?, Never>?
        let handle = SimulationIsolationHandle(trialID: 1) { _ in Issue.record("Unexpected notification") }
        let result = await runTrial(plan: plan(), specification: specification, isolationHandle: handle) { () async throws -> System in
            #expect(SimulationFactoryContext.captureIsolationHandle() === handle)
            child = Task { @MainActor in
                #expect(SimulationFactoryContext.captureIsolationHandle() === handle)
                childEntered.continuation.finish()
                var gate = childMayContinue.stream.makeAsyncIterator()
                _ = await gate.next()
                return SimulationFactoryContext.captureIsolationHandle()
            }
            var entered = childEntered.stream.makeAsyncIterator()
            _ = await entered.next()
            throw FactoryError.refused
        }
        childMayContinue.continuation.finish()
        let inherited = try #require(child)
        #expect(result.stop == .systemError)
        #expect(result.end == nil)
        #expect(await inherited.value == nil)
    }

    @Test func simulationWaitsForAnotherNotificationWithTheRemainingBudget() async {
        let system = WaitingSystem()
        let plan = TrialPlan<Int, Int>(
            input: .simulationReplay(Trace(steps: [])), maxSteps: 0,
            observationBudget: .init(wallClock: .seconds(4)), clock: .init(now: { system.elapsed }), deadline: nil
        )
        let task = Task { @MainActor in
            let result = await runTrial(plan: plan, specification: specification) { system }
            return result.verdict
        }
        defer { system.releaseSecondWait.continuation.finish() }
        var waiting = system.enteredSecondWait.stream.makeAsyncIterator()
        _ = await waiting.next()
        #expect(system.budgets == [.seconds(4), .seconds(3)])
        #expect(system.snapshots == 0)
        system.releaseSecondWait.continuation.finish()
        #expect(await task.value == .passed)
        #expect(system.snapshots == 1)
    }

    /// Exercises retry fairness with an adapter that violates the `SimulationEventSystem`
    /// contract for `awaitBoundary(budget:)`. It relies on FIFO scheduling on MainActor
    /// to run the queued work after the retry yields. Swift does not guarantee that ordering.
    @Test func simulationRetryLetsQueuedMainActorWorkRun() async throws {
        let system = ImmediatelyNotifyingSystem()
        let clock = ContinuousClock()
        let started = clock.now
        let result = try await replay(simulationTrace: Trace(steps: [.init(action: 1)]), specification: specification) {
            system
        }
        let elapsed = started.duration(to: clock.now)
        let diagnostic: Comment = "Replay verdict \(result.verdict) after \(elapsed)"
        #expect(system.checkedWhileBusy, diagnostic)
        #expect(result.verdict == .passed, diagnostic)
        #expect(result.observedStepCount == 1, diagnostic)
    }

    /// Deliberately violates the `SimulationEventSystem` contract for the retry fairness test.
    /// The inherited `awaitBoundary(budget:)` returns immediately while the boundary is unobservable.
    @MainActor
    private final class ImmediatelyNotifyingSystem: SynchronousTestSystem, SimulationEventSystem {
        private var busy = false
        private(set) var checkedWhileBusy = false

        func send(_ action: Int) async throws {
            busy = true
            Task { @MainActor in busy = false }
        }

        func currentBoundary() -> BoundaryResult {
            if busy {
                checkedWhileBusy = true
                return .notQuiescent(.init(code: .init(rawValue: "probe.busy")))
            }
            return .quiescent
        }

        func snapshot() -> Int { 0 }

        func simulationBoundary() -> SimulationBoundary {
            .init(now: .zero, requests: [], timers: [], latestIssuedID: nil, latestByEndpoint: [:])
        }

        func applySimulationEvent(_ event: SimulationEvent) throws { Issue.record("Unexpected event") }
        var terminalSimulationDiagnostic: SimulationTerminalDiagnostic? { nil }
    }

    @MainActor
    private final class WaitingSystem: SimulationEventSystem {
        let enteredSecondWait = AsyncStream<Void>.makeStream()
        let releaseSecondWait = AsyncStream<Void>.makeStream()
        private(set) var elapsed: Duration = .zero
        private(set) var budgets: [Duration] = []
        private(set) var snapshots = 0
        private var observable = false

        func send(_ action: Int) async throws { Issue.record("Unexpected send") }

        func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
            budgets.append(budget.wallClock)
            if budgets.count == 1 {
                elapsed = .seconds(1)
            } else {
                enteredSecondWait.continuation.finish()
                var signal = releaseSecondWait.stream.makeAsyncIterator()
                _ = await signal.next()
                observable = true
            }
            return .quiescent
        }

        func currentBoundary() -> BoundaryResult {
            observable ? .quiescent : .notQuiescent(.init(code: .init(rawValue: "probe.running")))
        }

        func snapshot() -> Int {
            snapshots += 1
            return 0
        }

        func simulationBoundary() -> SimulationBoundary {
            .init(now: .zero, requests: [], timers: [], latestIssuedID: nil, latestByEndpoint: [:])
        }

        func applySimulationEvent(_ event: SimulationEvent) throws { Issue.record("Unexpected event") }
        func tearDown(_ end: TrialEnd) async -> IsolationReport { .isolated }
        var terminalSimulationDiagnostic: SimulationTerminalDiagnostic? { nil }
    }
}
