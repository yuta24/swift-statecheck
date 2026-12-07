#if TCA
import ComposableArchitecture
import StateCheckCore
@testable import StateCheckTCA
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct StoreIsolationTests {
    @Test func expiredSenderDiagnosticTakesPrecedenceForAnExternalAction() async throws {
        var expired: StoreEffect<Action>.Send?
        let system = makeSystem(configure: { _, scope in scope.declareNoDependencies() }) { _ in
            .run { expired = $0 }
        }
        try await system.send(.start)
        try #require(await system.awaitBoundary(budget: .default) == .quiescent)
        let send = try #require(expired)

        send(.unexpected)

        #expect(await system.awaitBoundary(budget: .init(wallClock: .zero)) == .notQuiescent(.init(
            code: .observationBudgetExceeded, detail: "invalidEffectSender, unfinishedEffectIDs=[]"
        )))
        #expect(system.tracker.permittedDeliveries == 0)
        #expect(system.tracker.reducerArrivals == 0)
    }

    @Test func expiredSenderDuringIsolationConfirmation() async throws {
        let hold = BodyHold()
        defer { hold.release() }
        let clock = IsolationClock()
        var expired: StoreEffect<Action>.Send?
        let system = makeSystem(clock: clock.clock, configure: { _, scope in scope.declareNoDependencies() }) { action in
            switch action {
            case .start: .run { expired = $0 }
            case .checkpoint: .run { _ in await hold.wait() }
            default: .none
            }
        }
        try await system.send(.start)
        let firstTask = try #require(system.tasks.first)
        await firstTask.finish()
        #expect(system.tracker.endedCount == 1)
        let send = try #require(expired)

        try await system.send(.checkpoint)
        await hold.waitForArrival()
        let ending = Task { await system.tearDown(interrupted) }
        await clock.timer.waitForArrival()
        #expect(clock.deadline == .seconds(2))
        #expect(system.tracker.cancellationRequestedIDs == [2])
        let waiting = BoundaryResult.notQuiescent(.init(
            code: .init(rawValue: "tcaBoundaryPending"), detail: "trialTearDown, unfinishedEffectIDs=[2]"
        ))
        #expect(system.currentBoundary() == waiting)
        send(.response)
        #expect(system.currentBoundary() == waiting)
        hold.release()

        let isolation = await ending.value
        #expect(isolation == .notConfirmed(reason: "effectSenderOutlivedBody"))
        #expect(system.tracker.endedCount == 2)
        #expect(system.tracker.permittedDeliveries == 0)
        #expect(system.tracker.reducerArrivals == 0)
    }

    @Test func expiredSenderAfterFinalObservation() async throws {
        var expired: StoreEffect<Action>.Send?
        let system = makeSystem(configure: { _, scope in scope.declareNoDependencies() }) { _ in
            .run { expired = $0 }
        }
        let probe = StoreTrialProbe(store: system)
        probe.beforeTearDown = {
            #expect(system.currentBoundary() == .quiescent)
            guard let expired else {
                Issue.record("The finished body did not leave a sender")
                return
            }
            expired(.response)
        }
        let result = try await explore(
            passingSpecification, actions: startAction, configuration: .init(seed: 0, runs: 1, maxSteps: 1)
        ) { probe }

        #expect(probe.ends == [completed])
        #expect(probe.isolations == [.notConfirmed(reason: "effectSenderOutlivedBody")])
        #expect(result.verdict == .incomplete(.init(code: .isolationNotConfirmed)))
        #expect(!result.isTimingDependent)
        #expect(system.tracker.permittedDeliveries == 0)
        #expect(system.tracker.reducerArrivals == 0)
    }

    @Test func expiredSenderAfterIsolationReport() async throws {
        var expired: StoreEffect<Action>.Send?
        let system = makeSystem(configure: { _, scope in scope.declareNoDependencies() }) { _ in
            .run { expired = $0 }
        }
        try await system.send(.start)
        #expect(await system.awaitBoundary(budget: .default) == .quiescent)
        let send = try #require(expired)
        #expect(await system.tearDown(completed) == .isolated)

        send(.response)

        #expect(system.tracker.effectSenderOutlivedBody)
        #expect(await system.tearDown(completed) == .isolated)
        #expect(system.tracker.permittedDeliveries == 0)
        #expect(system.tracker.reducerArrivals == 0)
    }

    @Test(arguments: [0, 1])
    func naturallyEscapedSender(yields: Int) async throws {
        var store: System?
        var escape: Task<Bool, Never>?
        let result = try await explore(
            passingSpecification, actions: startAction, configuration: .init(
                seed: 0, runs: 1, maxSteps: 2, observationBudget: .init(wallClock: .seconds(1))
            )
        ) {
            let system = System(
                initialState: State(), isExternalAction: { $0.isExternal },
                configureDependencies: { _, scope in scope.declareNoDependencies() }
            ) { state, action in
                state.actions.append(action)
                guard state.actions == [.start] else { return .none }
                return .run { send in
                    escape = Task { @MainActor in
                        for _ in 0..<yields { await Task.yield() }
                        let wasOpen = store?.tracker.isOpen == true
                        send(.response)
                        return wasOpen
                    }
                }
            }
            store = system
            return system
        }

        let task = try #require(escape)
        let system = try #require(store)
        let wasOpen = await task.value
        let isolation = await system.tearDown(completed)
        #expect(system.tracker.permittedDeliveries == 0)
        #expect(system.tracker.reducerArrivals == 0)
        if yields == 0 {
            // This canary relies on MainActor job ordering. The escaped send must run after
            // the body ends and before the trial resumes from observation, with the real-time
            // budget still open.
            #expect(wasOpen)
            #expect(result.verdict == .notQuiescent(.init(
                code: .observationBudgetExceeded, detail: "invalidEffectSender, unfinishedEffectIDs=[]"
            )))
            #expect(isolation == .notConfirmed(reason: "effectSenderOutlivedBody"))
            #expect(result.isTimingDependent)
        } else {
            #expect(!wasOpen)
            #expect(result.coverage.exploration.steps == 2)
            #expect(!result.isTimingDependent)
            // The yield leaves the delivery gate closed. The escaped task and the isolation
            // check can then run in either order on MainActor.
            switch isolation {
            case .isolated:
                #expect(result.verdict == .passed)
            case .notConfirmed(let reason):
                #expect(reason == "effectSenderOutlivedBody")
                #expect(result.verdict == .incomplete(.init(code: .isolationNotConfirmed)))
            }
        }
    }

    @Test(arguments: [false, true])
    func t08CancellationClosesTheDependencyBeforeTheBodyCanUseIt(started: Bool) async throws {
        let gate = Fixture.Gate()
        defer { gate.open() }
        let probe = DependencyProbe()
        let system = makeSystem(configure: { values, scope in
            let operation = scope.wrapAsync { (_: Void, _) in
                probe.calls += 1
                return 1
            }
            values.isolationDependency = { try await operation(()) }
            scope.declareAllDependenciesWrapped()
        }) { _ in
            @Dependency(\.isolationDependency) var dependency
            let operation = dependency
            return .run { send in
                if started { await gate.wait() }
                #expect(Task.isCancelled)
                await probe.invoke(operation)
                send(.response)
            }
        }

        try await system.send(.start)
        #expect(system.tracker.startedCount == 0)
        if started {
            await gate.waitForArrival()
            #expect(system.tracker.startedCount == 1)
        }
        #expect(await system.tearDown(interrupted) == .isolated)
        #expect(system.tracker.cancellationRequestedIDs == [1])
        #expect(system.tracker.startedCount == 1)
        #expect(system.tracker.endedCount == 1)
        #expect(probe.entries == 1)
        #expect(probe.closed == 1)
        #expect(probe.calls == 0)
        #expect(system.tracker.permittedDeliveries == 0)
        #expect(system.tracker.reducerArrivals == 0)
        #expect(throws: StoreSystemError.tornDown) { try system.snapshot() }
    }

    @Test(arguments: [false, true])
    func t08AsyncDependencyRechecksAfterSuspension(checkBeforeWriting: Bool) async throws {
        let hold = BodyHold()
        defer { hold.release() }
        let clock = IsolationClock()
        let probe = DependencyProbe()
        var copy: (@Sendable () async throws -> Int)?
        let system = makeSystem(clock: clock.clock, configure: { values, scope in
            let operation = scope.wrapAsync { (_: Void, scope) in
                probe.calls += 1
                await hold.wait()
                if checkBeforeWriting {
                    try scope.checkOpen()
                    probe.writes += 1
                }
                return 1
            }
            values.isolationDependency = { try await operation(()) }
            copy = values.isolationDependency
            scope.declareAllDependenciesWrapped()
        }) { _ in
            @Dependency(\.isolationDependency) var dependency
            let operation = dependency
            return .run { send in
                await probe.invoke(operation)
                send(.response)
            }
        }
        let copied = try #require(copy)
        try await system.send(.start)
        await hold.waitForArrival()
        let ending = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            #expect(Task.isCancelled)
            return await system.tearDown(interrupted)
        }
        await clock.timer.waitForArrival()
        #expect(clock.deadline == .seconds(2))
        await #expect(throws: StoreDependencyError.trialClosed) { try await copied() }
        hold.release()
        #expect(await ending.value == .isolated)
        #expect(probe.entries == 1)
        #expect(probe.calls == 1)
        #expect(probe.writes == 0)
        #expect(probe.closed == 1)
        #expect(system.tracker.endedCount == 1)
        #expect(system.tracker.permittedDeliveries == 0)
        #expect(system.tracker.reducerArrivals == 0)
    }

    @Test(arguments: [false, true])
    func t08CancelledTearDownKeepsDeadlineEvidence(bodyExitsAtDeadline: Bool) async throws {
        let hold = BodyHold()
        defer { hold.release() }
        let clock = IsolationClock()
        let system = makeSystem(clock: clock.clock, configure: { _, scope in
            scope.markIsolationUnconfirmed(reason: "escaped callback")
        }) { _ in .run { _ in await hold.wait() } }
        try await system.send(.start)
        await hold.waitForArrival()
        let handles = system.tasks
        let ending = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            #expect(Task.isCancelled)
            return await system.tearDown(interrupted)
        }
        await clock.timer.waitForArrival()
        #expect(system.tracker.pendingIDs == [1])
        #expect(clock.deadline == .seconds(2))
        let expected = IsolationReport.notConfirmed(
            reason: "effectBodiesUnfinished: [1]; dependencyOutsideGate: escaped callback"
        )
        clock.now = .seconds(2)
        if bodyExitsAtDeadline {
            hold.release()
        } else {
            clock.timer.open()
        }
        #expect(await ending.value == expected)
        if !bodyExitsAtDeadline { #expect(system.tracker.endedCount == 0) }
        hold.release()
        for handle in handles { await handle.finish() }
        #expect(system.tracker.endedCount == 1)
        #expect(await system.tearDown(interrupted) == expected)
    }

    @Test func t08ObservationBudgetAndIsolationDeadlineStopExploration() async throws {
        let hold = BodyHold()
        defer { hold.release() }
        let clock = IsolationClock()
        let observationTimer = Fixture.Gate()
        let observationBudget = Duration.seconds(5)
        let isolationClock = clock.clock
        let sharedClock = EffectTracker.ObservationClock(now: isolationClock.now, sleep: { deadline in
            if deadline == observationBudget {
                await observationTimer.wait()
                try Task.checkCancellation()
            } else {
                try await isolationClock.sleep(deadline)
            }
        })
        let system = makeSystem(clock: sharedClock, configure: { _, scope in scope.declareNoDependencies() }) { _ in
            .run { _ in await hold.wait() }
        }
        var factoryCalls = 0
        let exploration = Task {
            try await explore(passingSpecification, actions: startAction, configuration: .init(
                seed: 0, runs: 2, maxSteps: 1, observationBudget: .init(wallClock: observationBudget)
            )) {
                factoryCalls += 1
                return system
            }
        }
        await hold.waitForArrival()
        await observationTimer.waitForArrival()
        clock.now = observationBudget
        observationTimer.open()
        await clock.timer.waitForArrival()
        #expect(clock.deadline == .seconds(7))
        clock.now = .seconds(7)
        clock.timer.open()
        let result = try await exploration.value
        #expect(result.verdict == .notQuiescent(.init(
            code: .observationBudgetExceeded, detail: "effectBodiesPending, unfinishedEffectIDs=[1]"
        )))
        #expect(factoryCalls == 1)
        #expect(await system.tearDown(interrupted) == .notConfirmed(reason: "effectBodiesUnfinished: [1]"))
        hold.release()
        await hold.waitForReturn()
        #expect(system.tracker.endedCount == 1)
    }

    @Test func t08ExplorationCancellationDoesNotCreateObservationBudgetFailure() async throws {
        let observationTimer = Fixture.Gate()
        let isolationTimer = Fixture.Gate()
        let hold = Fixture.Gate()
        defer { hold.open() }
        let clock = EffectTracker.ObservationClock(now: { .zero }, sleep: { deadline in
            await (deadline == .seconds(2) ? isolationTimer : observationTimer).wait()
            throw CancellationError()
        })
        let system = makeSystem(clock: clock, configure: { _, scope in scope.declareNoDependencies() }) { _ in
            .run { _ in await hold.wait() }
        }
        let exploration = Task {
            try await explore(passingSpecification, actions: startAction, configuration: .init(
                seed: 0, runs: 1, maxSteps: 1, observationBudget: .init(wallClock: .seconds(30))
            )) { system }
        }
        await hold.waitForArrival()
        await observationTimer.waitForArrival()
        exploration.cancel()
        #expect(try await exploration.value.verdict == .incomplete(.init(code: .cancelled)))
        #expect(system.currentBoundary() == .notQuiescent(.init(
            code: .init(rawValue: "tcaBoundaryPending"), detail: "trialTearDown, unfinishedEffectIDs=[]"
        )))
        #expect(await system.tearDown(interrupted) == .isolated)
    }

    @Test func t08EveryTrialHasAFreshSystemAndScope() async throws {
        var systems: [System] = []
        var scopes: [StoreDependencyScope] = []
        let result = try await explore(passingSpecification, actions: startAction, configuration: .init(
            seed: 0, runs: 2, maxSteps: 1
        )) {
            let system = makeSystem(configure: { _, scope in
                if let previous = scopes.last {
                    #expect(throws: StoreDependencyError.trialClosed) { try previous.checkOpen() }
                }
                #expect(throws: Never.self) { try scope.checkOpen() }
                scope.declareNoDependencies()
                scopes.append(scope)
            }) { _ in .none }
            systems.append(system)
            return system
        }
        #expect(result.verdict == .passed)
        #expect(Set(systems.map(ObjectIdentifier.init)).count == 2)
        #expect(Set(scopes.map(ObjectIdentifier.init)).count == 2)
    }

    @Test func t08CreatingAWrapperDoesNotDeclareIsolation() async throws {
        var scope: StoreDependencyScope?
        var copy: (@MainActor @Sendable (Int) throws -> Int)?
        let system = makeSystem(configure: { _, dependencyScope in
            scope = dependencyScope
            copy = dependencyScope.wrap { $0 + 1 }
        }) { _ in .none }
        let operation = try #require(copy)
        #expect(try operation(1) == 2)
        let expected = IsolationReport.notConfirmed(reason: "dependenciesUndeclared")
        #expect(await system.tearDown(completed) == expected)
        #expect(throws: StoreDependencyError.trialClosed) { try operation(1) }
        scope?.declareAllDependenciesWrapped()
        scope?.markIsolationUnconfirmed(reason: "after the report")
        #expect(await system.tearDown(completed) == expected)
    }

    @Test func t08OutsideGateKeepsFirstReasonAndStopsBeforeShrinking() async throws {
        var systems: [System] = []
        let result = try await explore(
            Specification<State, Action> { Invariant("no-start") { $0.actions.isEmpty } },
            actions: startAction, configuration: .init(seed: 0, runs: 2, maxSteps: 1)
        ) {
            let system = makeSystem(configure: { _, scope in
                scope.markIsolationUnconfirmed(reason: "shared callback")
                scope.declareAllDependenciesWrapped()
                scope.declareNoDependencies()
                scope.markIsolationUnconfirmed(reason: "later reason")
            }) { _ in .run { _ in } }
            systems.append(system)
            return system
        }
        #expect(result.verdict == .violated("no-start"))
        let example = try #require(result.counterexample)
        #expect(example.shrink.stoppedBy == .isolationNotConfirmed)
        #expect(example.shrink.candidatesTried == 0)
        #expect(systems.count == 1)
        let system = try #require(systems.first)
        #expect(system.tracker.endedCount == 1)
        #expect(await system.tearDown(completed) == .notConfirmed(reason: "dependencyOutsideGate: shared callback"))
    }
}

private typealias Fixture = StoreEffectFixture
private typealias State = Fixture.State
private typealias Action = Fixture.Action
private typealias System = StoreSystem<State, Action>

@MainActor
private func makeSystem(
    clock: EffectTracker.ObservationClock = .continuous(),
    configure: @escaping @MainActor (inout DependencyValues, StoreDependencyScope) -> Void,
    effect: @escaping (Action) -> StoreEffect<Action>
) -> System {
    System(initialState: State(), isExternalAction: { $0.isExternal }, observationClock: clock,
           configureDependencies: configure, reduce: Fixture.transition(effect))
}

private let interrupted = TrialEnd(reason: .cancelled, interruptedOperation: .awaitBoundary(stepCount: 1),
                                   lastObservedStepCount: 0)
private let completed = TrialEnd(reason: .completed, interruptedOperation: nil, lastObservedStepCount: 1)

@MainActor private var passingSpecification: Specification<State, Action> {
    Specification { Invariant("pass") { _ in true } }
}

@MainActor private var startAction: ActionGenerator<State, Action> {
    ActionGenerator { ActionKind("start", action: .start) }
}

@MainActor
private final class DependencyProbe {
    var entries = 0
    var calls = 0
    var writes = 0
    var closed = 0

    func invoke(_ operation: @Sendable () async throws -> Int) async {
        entries += 1
        do {
            _ = try await operation()
            Issue.record("The dependency returned a value after trial closure")
        } catch StoreDependencyError.trialClosed {
            closed += 1
        } catch {
            Issue.record(error)
        }
    }
}

@MainActor
private final class IsolationClock {
    let timer = Fixture.Gate()
    var now: Duration = .zero
    private(set) var deadline: Duration?

    var clock: EffectTracker.ObservationClock {
        .init(now: { self.now }, sleep: { deadline in
            self.deadline = deadline
            if self.now < deadline { await self.timer.wait() }
            try Task.checkCancellation()
        })
    }
}

@MainActor
private final class BodyHold {
    private let entered = AsyncStream<Void>.makeStream()
    private let returned = AsyncStream<Void>.makeStream()
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    func wait() async {
        if !released {
            await withCheckedContinuation {
                continuation = $0
                entered.continuation.finish()
            }
        }
        returned.continuation.finish()
    }

    func waitForArrival() async { for await _ in entered.stream {} }

    func waitForReturn() async { for await _ in returned.stream {} }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}
#endif
