#if TCA
import Combine
import ComposableArchitecture
import Foundation
import StateCheckCore
@testable import StateCheckTCA
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct StoreEffectTests {
    @Test func t04RegistersBeforeStartAndFollowsInternalResponsesInBothStores() async throws {
        let first = Fixture.Gate()
        let second = Fixture.Gate()
        let system = makeSystem { Fixture.chain($0, first: first, second: second) }
        try await system.send(.start)
        #expect(system.tracker.pendingIDs == [1])
        #expect(system.tracker.startedCount == 0)
        #expect(!system.currentBoundary().isObservable)

        await first.waitForArrival()
        first.open()
        await second.waitForArrival()
        #expect(system.tracker.pendingIDs == [2])
        #expect(system.tracker.endedCount == 1)
        #expect(!system.currentBoundary().isObservable)

        second.open()
        #expect(await system.awaitBoundary(budget: .default) == .quiescent)
        #expect(system.currentBoundary() == .quiescent)
        #expect(try system.snapshot().actions == [.start, .response, .finished])
        #expect(system.tracker.startedCount == 2)
        #expect(system.tracker.endedCount == 2)
        #expect(system.tracker.permittedDeliveries == 2)
        #expect(system.tracker.reducerArrivals == 2)

        let productFirst = Fixture.Gate()
        let productSecond = Fixture.Gate()
        let product = Fixture.product(Fixture.transition {
            Fixture.chain($0, first: productFirst, second: productSecond)
        })
        let task = product.send(.start)
        await productFirst.waitForArrival()
        productFirst.open()
        await productSecond.waitForArrival()
        productSecond.open()
        await task.finish()
        #expect(try product.state == system.snapshot())
    }

    @Test func t04SynchronousSendMatchesNativeStoreOrder() async throws {
        let system = makeSystem { $0 == .synchronize ? .send(.response) : .none }
        let product = Store(initialState: State()) {
            Reduce<State, Action> { state, action in
                state.actions.append(action)
                return action == .synchronize ? .send(.response) : .none
            }
        }

        let onMainQueue = isOnStoreMainQueue()
        #expect(onMainQueue, "UIScheduler inline delivery requires the main queue specific value")
        await #expect(throws: NonExternalActionError.self) { try await system.send(.response) }
        try await system.send(.synchronize)
        #expect(try system.snapshot().actions == [.synchronize, .response])
        try await system.send(.checkpoint)
        product.send(.synchronize)
        product.send(.checkpoint)
        #expect(try system.snapshot().actions == [.synchronize, .response, .checkpoint])
        #expect(try system.snapshot() == product.state)
        #expect(system.tracker.registeredCount == 0)
        #expect(system.tracker.permittedDeliveries == 1)
        #expect(system.tracker.reducerArrivals == 1)
        #expect(system.currentBoundary() == .quiescent)
    }

    @Test func t04ClosedGateDropsLateResponseWhileStoreIsStillAlive() async throws {
        let gate = Fixture.Gate()
        let system = makeSystem { action in
            guard action == .start else { return .none }
            return .run { send in
                await gate.wait()
                #expect(!Task.isCancelled)
                send(.response)
            }
        }
        try await system.send(.start)
        await gate.waitForArrival()
        system.tracker.stopDelivery(reason: "testDeliveryStopped")
        gate.open()
        for task in system.tasks { await task.finish() }
        #expect(system.tracker.endedCount == 1)
        #expect(system.tracker.permittedDeliveries == 0)
        #expect(system.tracker.reducerArrivals == 0)
        #expect(try system.snapshot().actions == [.start])
        await #expect(throws: StoreSystemError.deliveryClosed) { try await system.send(.checkpoint) }
    }

    @Test func t04CoreRechecksAfterQuiescentHintBeforeEvaluatingSpecification() async throws {
        let gate = Fixture.Gate()
        let clock = TestObservationClock()
        let system = makeSystem(clock: clock.clock) { action in
            guard action == .start else { return .none }
            return .run { _ in await gate.wait() }
        }
        let wrapper = ExplorationSystem(system, release: { gate.open() })
        wrapper.afterFirstQuiescent = { try await system.send(.start) }
        let audit = Observations()
        let exploration = Task {
            try await explore(
                audit.specification, actions: actions(.checkpoint),
                configuration: .init(seed: 0, runs: 1, maxSteps: 1,
                                     observationBudget: .init(wallClock: .seconds(30)))
            ) { wrapper }
        }

        await clock.waitForTimer()
        #expect(system.tracker.pendingIDs == [1])
        #expect(!system.currentBoundary().isObservable)
        #expect(audit.values.isEmpty)
        clock.advance(to: .seconds(30))
        let result = try await exploration.value
        #expect(result.verdict == .notQuiescent(.init(
            code: .observationBudgetExceeded, detail: "effectBodiesPending, unfinishedEffectIDs=[1]"
        )))
        #expect(result.inconclusive?.lastObservedState == nil)
        #expect(audit.values.isEmpty)
    }

    @Test(arguments: RawEffect.allCases, [OutputPolicy.Mode.full, .redacted])
    func t05UnobservedNeverCreatesRawEffect(kind: RawEffect, mode: OutputPolicy.Mode) async throws {
        try await confirmation("raw effect generation", expectedCount: 0) { generated in
            try await confirmation("raw effect body or subscription", expectedCount: 0) { started in
                let system = makeSystem { _ in
                    .unobserved(.unsupportedEffect) {
                        generated()
                        return kind.makeEffect(started: started)
                    }
                }
                let result = try await failedExploration(system, mode: mode)
                let reason = NotQuiescentReason(
                    code: .observationBudgetExceeded, detail: "unsupportedEffect, unfinishedEffectIDs=[]"
                )
                #expect(result.verdict == .notQuiescent(reason))
                #expect(system.tracker.registeredCount == 0)
                try checkSavedReason(result, detail: mode == .full ? reason.detail : nil)
            }
        }
    }

    @Test func t05UnobservedKeepsFirstDiagnosticAndSortedUnfinishedIDs() async throws {
        let first = Fixture.Gate()
        let second = Fixture.Gate()
        let system = makeSystem { action in
            if action == .checkpoint {
                return .unobserved(.unsupportedEffect) { .none }
            }
            let gate = action == .start ? first : second
            return .run { send in
                await gate.wait()
                send(.unexpected)
            }
        }
        try await system.send(.start)
        try await system.send(.synchronize)
        try await system.send(.checkpoint)
        let expected = BoundaryResult.notQuiescent(.init(
            code: .observationBudgetExceeded, detail: "unsupportedEffect, unfinishedEffectIDs=[1, 2]"
        ))
        #expect(await system.awaitBoundary(budget: .init(wallClock: .zero)) == expected)
        #expect(system.currentBoundary() == expected)
        first.open()
        second.open()
        for task in system.tasks { await task.finish() }
        #expect(system.tracker.endedCount == 2)
        #expect(system.tracker.permittedDeliveries == 0)
        #expect(system.tracker.reducerArrivals == 0)
        #expect(system.currentBoundary() == expected)
    }

    @Test(arguments: [true, false])
    func t06ZeroBudgetRetainsOnlyInitialObservation(declaredLongLived: Bool) async throws {
        let gate = Fixture.Gate()
        let system = makeSystem { _ in
            if declaredLongLived { return .unobserved(.longLivedEffect) { .none } }
            return .run { _ in await gate.wait() }
        }
        let detail = declaredLongLived
            ? "longLivedEffect, unfinishedEffectIDs=[]"
            : "effectBodiesPending, unfinishedEffectIDs=[1]"
        let result = try await failedExploration(system, release: { gate.open() })
        #expect(result.verdict == .notQuiescent(.init(code: .observationBudgetExceeded, detail: detail)))
        try checkSavedReason(result, detail: detail)
    }

    @Test func t06StateChangesDoNotExtendDeadlineOrLoseUnfinishedIDs() async throws {
        let first = Fixture.Gate()
        let second = Fixture.Gate()
        let clock = TestObservationClock()
        let system = makeSystem(clock: clock.clock) { Fixture.chain($0, first: first, second: second) }
        try await system.send(.start)
        let observation = Task { await system.awaitBoundary(budget: .init(wallClock: .seconds(5))) }
        await clock.waitForTimer()

        clock.advance(to: .seconds(2))
        first.open()
        await second.waitForArrival()
        #expect(system.tracker.pendingIDs == [2])
        #expect(system.currentBoundary() == .notQuiescent(.init(
            code: .init(rawValue: "tcaBoundaryPending"), detail: "effectBodiesPending, unfinishedEffectIDs=[2]"
        )))
        #expect(clock.deadlines == [.seconds(5)])

        clock.advance(to: .seconds(5))
        let expected = BoundaryResult.notQuiescent(.init(
            code: .observationBudgetExceeded, detail: "effectBodiesPending, unfinishedEffectIDs=[2]"
        ))
        #expect(await observation.value == expected)
        #expect(system.currentBoundary() == expected)
        second.open()
        for task in system.tasks { await task.finish() }
        #expect(system.tracker.endedCount == 2)
        #expect(system.currentBoundary() == expected)
    }

    @Test func t06BodyEndingAtDeadlinePreservesUnfinishedIDs() async throws {
        let gate = Fixture.Gate()
        let clock = TestObservationClock()
        let system = makeSystem(clock: clock.clock) { _ in
            .run { _ in
                await gate.wait()
                // Keep the timer parked so end(_:) must detect the deadline.
                clock.advance(to: .seconds(5), notifyTimer: false)
            }
        }
        try await system.send(.start)
        await gate.waitForArrival()
        let budget = ObservationBudget(wallClock: .seconds(5))
        let observation = Task { await system.awaitBoundary(budget: budget) }
        await clock.waitForTimer()
        #expect(system.tracker.pendingIDs == [1])
        #expect(clock.deadlines == [.seconds(5)])

        gate.open()
        for task in system.tasks { await task.finish() }
        let expected = BoundaryResult.notQuiescent(.init(
            code: .observationBudgetExceeded, detail: "effectBodiesPending, unfinishedEffectIDs=[1]"
        ))
        #expect(system.tracker.endedCount == 1)
        #expect(system.tracker.pendingIDs.isEmpty)
        #expect(await observation.value == expected)
        #expect(system.currentBoundary() == expected)
        #expect(await system.awaitBoundary(budget: budget) == expected)
    }

    @Test func t06CallerCancellationDoesNotCreateBudgetFailure() async throws {
        let clock = TestObservationClock()
        let system = makeSystem(clock: clock.clock) { _ in .unobserved(.longLivedEffect) { .none } }
        try await system.send(.start)
        let observation = Task { await system.awaitBoundary(budget: .init(wallClock: .seconds(5))) }
        await clock.waitForTimer()
        let pending = system.currentBoundary()
        observation.cancel()
        clock.advance(to: .seconds(5))
        #expect(await observation.value == pending)
        #expect(system.currentBoundary() == pending)
    }

    @Test func t06ObserverCancellationIsOnlyAnObservationHint() async throws {
        let clock = TestObservationClock()
        let system = makeSystem(clock: clock.clock) { _ in .unobserved(.longLivedEffect) { .none } }
        try await system.send(.start)
        let observation = Task { await system.awaitBoundary(budget: .init(wallClock: .seconds(5))) }
        await clock.waitForTimer()
        let pending = system.currentBoundary()
        clock.cancelTimer()
        #expect(await observation.value == .notQuiescent(.init(code: .observerCancelled)))
        #expect(system.currentBoundary() == pending)
    }

    @Test func t06UnexpectedClockErrorIsOnlyAnObservationHint() async throws {
        struct ClockFailure: Error {}
        let clock = EffectTracker.ObservationClock(now: { .zero }, sleep: { _ in throw ClockFailure() })
        let system = makeSystem(clock: clock) { _ in .unobserved(.longLivedEffect) { .none } }
        try await system.send(.start)
        let pending = system.currentBoundary()

        let hint = await system.awaitBoundary(budget: .init(wallClock: .seconds(5)))
        #expect(hint == .notQuiescent(.init(
            code: .init(rawValue: "tcaObservationClockFailed"),
            detail: String(reflecting: ClockFailure.self)
        )))
        #expect(system.currentBoundary() == pending)
    }

    @Test(arguments: [true, false])
    func t07ExternalResponsesAreNeitherPermittedNorDelivered(synchronous: Bool) async throws {
        let system = makeSystem { _ in
            if synchronous { return .send(.unexpected) }
            return .run { $0(.unexpected) }
        }
        try await system.send(.start)
        for task in system.tasks { await task.finish() }
        #expect(try system.snapshot().actions == [.start])
        #expect(system.tracker.permittedDeliveries == 0)
        #expect(system.tracker.reducerArrivals == 0)
        #expect(await system.awaitBoundary(budget: .init(wallClock: .zero)) == .notQuiescent(.init(
            code: .observationBudgetExceeded, detail: "externalActionFromEffect, unfinishedEffectIDs=[]"
        )))
    }

    @Test func t07UnattributedDeclarationAndExpiredSendHaveDifferentDiagnostics() async throws {
        let unattributed = makeSystem { _ in .unobserved(.unattributedEffect) { .none } }
        try await unattributed.send(.start)
        #expect(await unattributed.awaitBoundary(budget: .init(wallClock: .zero)) == .notQuiescent(.init(
            code: .observationBudgetExceeded, detail: "unattributedEffect, unfinishedEffectIDs=[]"
        )))

        let capture = CapturedSend()
        let expired = makeSystem { _ in .run { capture.send = $0 } }
        try await expired.send(.start)
        #expect(await expired.awaitBoundary(budget: .default) == .quiescent)
        let send = try #require(capture.send)
        send(.response)
        #expect(expired.tracker.endedCount == 1)
        #expect(expired.tracker.permittedDeliveries == 0)
        #expect(expired.tracker.reducerArrivals == 0)
        #expect(await expired.awaitBoundary(budget: .init(wallClock: .zero)) == .notQuiescent(.init(
            code: .observationBudgetExceeded, detail: "invalidEffectSender, unfinishedEffectIDs=[]"
        )))
        capture.send = nil
    }

    @Test func t07OneBodyMustReturnFromBothGatesBeforeObserving() async throws {
        let first = Fixture.Gate()
        let second = Fixture.Gate()
        let system = makeSystem { _ in
            .run { _ in
                await first.wait()
                await second.wait()
            }
        }
        try await system.send(.start)
        await first.waitForArrival()
        first.open()
        await second.waitForArrival()
        #expect(system.tracker.pendingIDs == [1])
        #expect(system.tracker.endedCount == 0)
        #expect(!system.currentBoundary().isObservable)
        second.open()
        #expect(await system.awaitBoundary(budget: .default) == .quiescent)
        #expect(system.tracker.endedCount == 1)
    }
}

private typealias Fixture = StoreEffectFixture
private typealias State = Fixture.State
private typealias Action = Fixture.Action
private typealias System = StoreSystem<State, Action>

@MainActor
private func makeSystem(
    clock: EffectTracker.ObservationClock = .continuous(), effect: @escaping (Action) -> StoreEffect<Action>
) -> System {
    System(initialState: State(), isExternalAction: { $0.isExternal }, observationClock: clock,
           reduce: Fixture.transition(effect))
}

private func actions(_ action: Action) -> ActionGenerator<State, Action> {
    ActionGenerator { ActionKind(action.rawValue, action: action) }
}

@MainActor
private final class Observations {
    var values: [State] = []

    var specification: Specification<State, Action> {
        Specification {
            Invariant("observed") { state in
                self.values.append(state)
                return true
            }
        }
    }
}

@MainActor
private func failedExploration(
    _ system: System, mode: OutputPolicy.Mode = .full, release: @escaping () -> Void = {}
) async throws -> ExplorationResult<State, Action> {
    let audit = Observations()
    let wrapper = ExplorationSystem(system, release: release)
    let result = try await explore(
        audit.specification, actions: actions(.start),
        configuration: .init(seed: 0, runs: 1, maxSteps: 1, observationBudget: .init(wallClock: .zero),
                             output: OutputPolicy(mode: mode))
    ) { wrapper }
    #expect(result.isTimingDependent)
    #expect(audit.values == [State()])
    #expect(wrapper.end?.lastObservedStepCount == 0)
    let trial = try #require(result.inconclusive)
    #expect(trial.steps.map(\.action) == [.start])
    #expect(trial.choices.values == [0])
    #expect(trial.choices.stepEnds == [1])
    #expect(trial.lastObservedState == State())
    #expect(trial.interruptedOperation == .awaitBoundary(stepCount: 1))
    return result
}

@MainActor
private func checkSavedReason(_ result: ExplorationResult<State, Action>, detail: String?) throws {
    let document = try result.document(codec: TraceCodec<Action>.codable(name: { $0.rawValue }))
    let decoded = try JSONDecoder().decode(ResultDocument.self, from: Data(document.jsonBytes()))
    #expect(decoded.notQuiescent == .init(code: .observationBudgetExceeded, detail: detail))
    #expect(decoded.timingDependent)
}

@MainActor
private final class ExplorationSystem: TestSystem {
    let system: System
    let release: () -> Void
    private(set) var end: TrialEnd?
    var afterFirstQuiescent: (() async throws -> Void)?

    init(_ system: System, release: @escaping () -> Void) {
        self.system = system
        self.release = release
    }

    func send(_ action: Action) async throws { try await system.send(action) }

    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        let hint = await system.awaitBoundary(budget: budget)
        if hint == .quiescent, let afterFirstQuiescent {
            self.afterFirstQuiescent = nil
            do { try await afterFirstQuiescent() } catch { Issue.record(error) }
        }
        return hint
    }

    func currentBoundary() -> BoundaryResult { system.currentBoundary() }
    func snapshot() throws -> State { try system.snapshot() }

    func tearDown(_ end: TrialEnd) async -> IsolationReport {
        // Test fixtures own every gate and have no external dependencies.
        self.end = end
        system.tracker.stopDelivery(reason: "trialTearDown")
        release()
        for task in system.tasks { await task.finish() }
        return .isolated
    }
}

@MainActor
private final class CapturedSend {
    var send: StoreEffect<Action>.Send?
}

@MainActor
private final class TestObservationClock {
    private var now: Duration = .zero
    private let timerStarted = AsyncStream<Void>.makeStream()
    private let ticks = AsyncStream<Void>.makeStream()
    private(set) var deadlines: [Duration] = []

    var clock: EffectTracker.ObservationClock {
        .init(now: { self.now }, sleep: { deadline in
            self.deadlines.append(deadline)
            self.timerStarted.continuation.finish()
            if self.now >= deadline { return }
            for await _ in self.ticks.stream {
                if self.now >= deadline { return }
            }
            throw CancellationError()
        })
    }

    func waitForTimer() async {
        for await _ in timerStarted.stream {}
    }

    func advance(to instant: Duration, notifyTimer: Bool = true) {
        precondition(instant >= now)
        now = instant
        if notifyTimer { ticks.continuation.yield(()) }
    }

    func cancelTimer() { ticks.continuation.finish() }
}

enum RawEffect: CaseIterable {
    case run, publisher, stream

    func makeEffect(started: Confirmation) -> Effect<StoreEffectFixture.Action> {
        switch self {
        case .run:
            .run { _ in started() }
        case .publisher:
            .publisher {
                Deferred {
                    started()
                    return Just(StoreEffectFixture.Action.response)
                }
            }
        case .stream:
            .run { send in
                let (stream, continuation) = AsyncStream.makeStream(of: StoreEffectFixture.Action.self)
                started()
                continuation.yield(.response)
                continuation.finish()
                for await action in stream { await send(action) }
            }
        }
    }
}
#endif
