import StateCheckCore
import StateCheckFixtures
import Testing

// PR-3: TestSystem contract, ReducerSystem and the ScriptedSystem fixture (DESIGN.md §3.1, T18, T19).

@MainActor
@Suite("SystemTests")
struct SystemTests {
    // MARK: Helpers

    /// The explorer's boundary procedure of DESIGN.md §3.1, reduced to what these tests need:
    /// wait, then re-check and read in one synchronous section; wait again while not observable.
    struct ObservedBoundary {
        var waits: Int
        var boundary: BoundaryResult
        var state: ScriptedState?
    }

    func observe(_ system: ScriptedSystem, maxWaits: Int = 4) async throws -> ObservedBoundary {
        var waits = 0
        while true {
            _ = await system.awaitBoundary(budget: .default)
            waits += 1
            // Synchronous section: no suspension between the re-check and the read.
            let boundary = system.currentBoundary()
            if boundary.isObservable {
                return ObservedBoundary(waits: waits, boundary: boundary, state: try system.snapshot())
            }
            if waits == maxWaits {
                return ObservedBoundary(waits: waits, boundary: boundary, state: nil)
            }
        }
    }

    // MARK: Core value types

    @Test func boundaryObservability() {
        #expect(BoundaryResult.quiescent.isObservable)
        #expect(BoundaryResult.parkedOnControlledWaits.isObservable)
        #expect(!BoundaryResult.notQuiescent(NotQuiescentReason(code: .observationBudgetExceeded)).isObservable)
        #expect(!BoundaryResult.notQuiescent(NotQuiescentReason(code: .observerCancelled)).isObservable)
    }

    @Test func onlyBudgetExhaustionIsTimingDependent() {
        #expect(NotQuiescentReason(code: .observationBudgetExceeded).isTimingDependent)
        #expect(NotQuiescentReason(code: .observationBudgetExceeded, detail: "x").isTimingDependent)
        #expect(!NotQuiescentReason(code: .observerCancelled).isTimingDependent)
        #expect(!NotQuiescentReason(code: .scriptedPendingEffects).isTimingDependent)
        #expect(!NotQuiescentReason(code: NotQuiescentReason.Code(rawValue: "phase3.unknown")).isTimingDependent)
    }

    @Test func reasonCodesAreStringBacked() {
        #expect(NotQuiescentReason.Code.observationBudgetExceeded.rawValue == "observationBudgetExceeded")
        #expect(NotQuiescentReason.Code.observerCancelled.rawValue == "observerCancelled")
        #expect(NotQuiescentReason.Code(rawValue: "observerCancelled") == .observerCancelled)
    }

    @Test(arguments: [
        InterruptedOperation.send(stepIndex: 0),
        .awaitBoundary(stepCount: 2),
        .snapshot(stepCount: 3),
    ])
    func trialEndIsInterruptedWhenAnOperationWasInProgress(operation: InterruptedOperation) {
        let end = TrialEnd(reason: .cancelled, interruptedOperation: operation, lastObservedStepCount: nil)
        #expect(end.isInterrupted)
    }

    @Test(arguments: [TrialEnd.Reason.completed, .violation, .notQuiescent, .systemError, .cancelled, .timeLimit])
    func trialEndAtABoundaryIsNotInterrupted(reason: TrialEnd.Reason) {
        let end = TrialEnd(reason: reason, interruptedOperation: nil, lastObservedStepCount: 1)
        #expect(!end.isInterrupted)
    }

    // MARK: SynchronousTestSystem and ReducerSystem

    @MainActor
    final class Counter: SynchronousTestSystem {
        var value = 0
        func send(_ action: Int) async throws { value += action }
        func snapshot() throws -> Int { value }
    }

    @Test func synchronousSystemDefaults() async throws {
        let system = Counter()
        try await system.send(3)
        #expect(await system.awaitBoundary(budget: ObservationBudget(wallClock: .zero)) == .quiescent)
        #expect(system.currentBoundary() == .quiescent)
        #expect(try system.snapshot() == 3)
        let interrupted = TrialEnd(reason: .cancelled, interruptedOperation: .send(stepIndex: 0), lastObservedStepCount: nil)
        #expect(await system.tearDown(interrupted) == .isolated)
    }

    struct Cart: Equatable {
        var items: [String: Int] = [:]
    }

    enum CartAction {
        case add(String)
        case remove(String)
    }

    struct CartError: Error, Equatable {}

    static func reduceCart(_ state: inout Cart, _ action: CartAction) throws {
        switch action {
        case let .add(id):
            state.items[id, default: 0] += 1
        case let .remove(id):
            guard state.items[id] != nil else { throw CartError() }
            state.items[id] = nil
        }
    }

    @Test func reducerSystemAppliesActionsSynchronously() async throws {
        let system = ReducerSystem(initialState: Cart(), reduce: Self.reduceCart)
        #expect(system.snapshot() == Cart())
        try await system.send(.add("a"))
        try await system.send(.add("a"))
        try await system.send(.add("b"))
        #expect(system.currentBoundary() == .quiescent)
        #expect(system.snapshot() == Cart(items: ["a": 2, "b": 1]))
        #expect(system.state == system.snapshot())
        try await system.send(.remove("a"))
        #expect(system.snapshot() == Cart(items: ["b": 1]))
    }

    @Test func reducerSnapshotIsAValueCopy() async throws {
        let system = ReducerSystem(initialState: Cart(), reduce: Self.reduceCart)
        var copy = system.snapshot()
        copy.items["x"] = 9
        try await system.send(.add("a"))
        #expect(copy == Cart(items: ["x": 9]))
        #expect(system.snapshot() == Cart(items: ["a": 1]))
    }

    @Test func reducerErrorPropagatesAndKeepsPartialMutation() async throws {
        let system = ReducerSystem<[Int], Int>(initialState: []) { state, action in
            state.append(action)
            if action < 0 { throw CartError() }
        }
        try await system.send(1)
        await #expect(throws: CartError.self) { try await system.send(-1) }
        #expect(system.snapshot() == [1, -1])
    }

    @MainActor
    final class SystemBox {
        var system: ReducerSystem<[Int], Int>?
        var seen: [[Int]] = []
    }

    /// Review medium 4: the reducer reads the same system. No exclusive-access violation; the
    /// read sees the state committed before this `send`, and a throw keeps the partial mutation.
    @Test func reducerMayReadItsOwnSystem() async throws {
        let box = SystemBox()
        let system = ReducerSystem<[Int], Int>(initialState: []) { state, action in
            box.seen.append(box.system?.snapshot() ?? [-99])
            state.append(action)
            if action < 0 { throw CartError() }
        }
        box.system = system
        try await system.send(1)
        await #expect(throws: CartError.self) { try await system.send(-1) }
        try await system.send(2)
        #expect(box.seen == [[], [1], [1, -1]])
        #expect(system.snapshot() == [1, -1, 2])
        #expect(system.state == [1, -1, 2])
    }

    @Test func reducerSystemIsSynchronousAndIsolated() async throws {
        let system = ReducerSystem(initialState: Cart(), reduce: Self.reduceCart)
        try await system.send(.add("a"))
        #expect(await system.awaitBoundary(budget: .default) == .quiescent)
        #expect(system.currentBoundary() == .quiescent)
        for reason in [TrialEnd.Reason.completed, .violation, .systemError, .cancelled, .timeLimit] {
            let end = TrialEnd(reason: reason, interruptedOperation: nil, lastObservedStepCount: 1)
            #expect(await system.tearDown(end) == .isolated)
        }
    }

    /// A non-`Sendable` state that holds an immutable reference (DESIGN.md §3.1, D2).
    final class Formatter {
        let prefix: String
        init(prefix: String) { self.prefix = prefix }
    }

    struct Notes {
        var titles: [String] = []
        let formatter: Formatter
    }

    func drive<System: TestSystem>(_ system: System, _ actions: [System.Action]) async throws -> System.State {
        for action in actions {
            try await system.send(action)
            _ = await system.awaitBoundary(budget: .default)
            #expect(system.currentBoundary().isObservable)
        }
        return try system.snapshot()
    }

    @Test func reducerSystemAcceptsNonSendableStateThroughTheGenericContract() async throws {
        let formatter = Formatter(prefix: "# ")
        let system = ReducerSystem<Notes, String>(initialState: Notes(formatter: formatter)) { state, title in
            state.titles.append(state.formatter.prefix + title)
        }
        let state = try await drive(system, ["a", "b"])
        #expect(state.titles == ["# a", "# b"])
        #expect(state.formatter === formatter)
    }

    // MARK: ScriptedSystem: T18 boundary atomicity

    /// DESIGN-review.md critical 1: the adapter classifies, suspends, the state advances, and the
    /// stale classification is returned. Trusting the hint pairs revision 0 with a revision 1
    /// state; the re-check in the synchronous section pairs the same instant.
    @Test func classifyThenAdvanceReproducesTheStaleHint() async throws {
        let system = ScriptedSystem(script: .init(boundary: [0: [.classifyThenApply(.increment)]]))

        let hint = await system.awaitBoundary(budget: .default)
        #expect(hint == .quiescent)
        let recheck = system.currentBoundary()
        let state = try system.snapshot()

        #expect(recheck == .quiescent)
        #expect(state.value == 1)
        let observation = try #require(system.observations.only)
        #expect(observation.hint == .init(revision: 0, result: .quiescent))
        #expect(observation.recheck == .init(revision: 1, result: .quiescent))
        #expect(observation.snapshotRevision == 1)
        #expect(observation.stateAdvancedAfterHint)  // classifiedAt=0 snapshot=1
        #expect(observation.isSameInstantAsRecheck)
    }

    @Test func classifyThenAdvanceCanBeHeldAtAGate() async throws {
        let gate = ScriptedGate()
        let system = ScriptedSystem(script: .init(boundary: [0: [.classifyThenApply(.decrement, suspendingAt: gate)]]))
        let waiting = Task { await system.awaitBoundary(budget: .default) }
        await gate.arrived()
        #expect(system.state.value == 0)
        #expect(gate.waiterCount == 1)
        gate.open()
        #expect(await waiting.value == .quiescent)
        #expect(system.state == ScriptedState(value: -1, pendingEffects: 0, revision: 1))
    }

    /// T18 (2): the hint says quiescent, but an effect started during the suspension, so the
    /// re-check is not observable and the procedure waits again.
    @Test func staleQuiescentHintIsCaughtByTheRecheck() async throws {
        let system = ScriptedSystem(script: .init(boundary: [0: [.classifyThenApply(.startEffect)]]))

        let observed = try await observe(system)

        #expect(observed.waits == 2)
        #expect(observed.boundary == .quiescent)
        #expect(observed.state == ScriptedState(value: 10, pendingEffects: 0, revision: 2))
        let rechecks = system.events.compactMap { event -> BoundaryResult? in
            if case let .currentBoundary(_, _, result) = event { return result }
            return nil
        }
        #expect(rechecks == [
            .notQuiescent(NotQuiescentReason(code: .scriptedPendingEffects, detail: "pendingEffects=1")),
            .quiescent,
        ])
        let observation = try #require(system.observations.only)
        #expect(observation.isSameInstantAsRecheck)
        #expect(!observation.stateAdvancedAfterHint)
    }

    @Test func pendingEffectsAreNotObservableUntilSettled() async throws {
        let system = ScriptedSystem(script: .init(boundary: [1: [.immediate, .immediate]]))
        try await system.send(.startEffect)
        try await system.send(.increment)
        // `boundary` is keyed by the step count at the start of the wait.
        #expect(system.sentCount == 2)
        #expect(!system.currentBoundary().isObservable)
        let observed = try await observe(system)
        #expect(observed.waits == 1)  // the default `.settle` completes the effect
        #expect(observed.state?.value == 11)
    }

    @Test func boundaryQueueIsConsumedPerCallAtTheSameStepCount() async throws {
        let parked = BoundaryResult.parkedOnControlledWaits
        let budgetExceeded = BoundaryResult.notQuiescent(NotQuiescentReason(code: .observationBudgetExceeded))
        let system = ScriptedSystem(script: .init(
            initialState: ScriptedState(pendingEffects: 1),
            boundary: [0: [.report(budgetExceeded), .report(parked)]],
            defaultBoundary: .immediate
        ))
        system.boundaryOverride = parked

        #expect(await system.awaitBoundary(budget: ObservationBudget(wallClock: .seconds(2))) == budgetExceeded)
        #expect(await system.awaitBoundary(budget: ObservationBudget(wallClock: .seconds(1))) == parked)
        #expect(await system.awaitBoundary(budget: .default) == parked)  // default, from the override
        #expect(system.currentBoundary() == parked)

        let budgets = system.events.compactMap { event -> Duration? in
            if case let .awaitBoundaryStarted(_, budget) = event { return budget.wallClock }
            return nil
        }
        #expect(budgets == [.seconds(2), .seconds(1), .seconds(2)])
    }

    /// T18 (3): the exploring task is cancelled while the adapter waits for a boundary.
    @Test func cancellationWhileWaitingForABoundary() async throws {
        let gate = ScriptedGate()
        let system = ScriptedSystem(script: .init(boundary: [0: [.wait(gate)]]))
        let waiting = Task { () -> (BoundaryResult, Bool) in
            let result = await system.awaitBoundary(budget: .default)
            return (result, Task.isCancelled)
        }
        await gate.arrived()
        waiting.cancel()
        let (result, cancelled) = await waiting.value
        #expect(cancelled)
        #expect(result == .notQuiescent(NotQuiescentReason(code: .observerCancelled)))
        #expect(gate.waiterCount == 0)
        #expect(system.state.revision == 0)
    }

    /// Review medium 1: a cancelled observation must not advance the state, also when the gate is
    /// opened right after the cancellation in the same main-actor section.
    @Test(arguments: [false, true])
    func cancelledClassifyThenApplyDoesNotDeliver(openRightAfterCancel: Bool) async throws {
        let gate = ScriptedGate()
        let system = ScriptedSystem(script: .init(boundary: [0: [.classifyThenApply(.increment, suspendingAt: gate)]]))
        let waiting = Task { await system.awaitBoundary(budget: .default) }
        #expect(await gate.arrived())
        waiting.cancel()
        if openRightAfterCancel { gate.open() }
        #expect(await waiting.value == .notQuiescent(NotQuiescentReason(code: .observerCancelled)))
        #expect(system.state == ScriptedState())
        #expect(!system.events.contains { if case .applied = $0 { true } else { false } })
    }

    @Test func cancelledClassifyThenApplyWithoutAGateDoesNotDeliver() async throws {
        let system = ScriptedSystem(script: .init(boundary: [0: [.classifyThenApply(.increment)]]))
        let waiting = Task { () -> BoundaryResult in
            withUnsafeCurrentTask { $0?.cancel() }
            return await system.awaitBoundary(budget: .default)
        }
        #expect(await waiting.value == .notQuiescent(NotQuiescentReason(code: .observerCancelled)))
        #expect(system.state == ScriptedState())
    }

    @Test func cancelledSettleDoesNotCompleteEffects() async throws {
        let system = ScriptedSystem(script: .init(initialState: ScriptedState(pendingEffects: 2)))
        let waiting = Task { () -> BoundaryResult in
            withUnsafeCurrentTask { $0?.cancel() }
            return await system.awaitBoundary(budget: .default)
        }
        #expect(await waiting.value == .notQuiescent(NotQuiescentReason(code: .observerCancelled)))
        #expect(system.state == ScriptedState(pendingEffects: 2))
    }

    /// Review medium 2: a read that follows a state-preserving `send` without its own re-check
    /// is not paired with the earlier re-check, and a re-check pairs with one read only.
    @Test func observationsPairEachRecheckWithOneReadAtTheSameStep() async throws {
        let system = ScriptedSystem(script: .init(send: [0: .fail]))
        _ = await system.awaitBoundary(budget: .default)
        #expect(system.currentBoundary() == .quiescent)
        #expect(try system.snapshot() == ScriptedState())
        #expect(try system.snapshot() == ScriptedState())  // second read, same re-check
        await #expect(throws: ScriptedError.send(stepIndex: 0)) { try await system.send(.increment) }
        #expect(system.currentBoundary() == .quiescent)
        #expect(try system.snapshot() == ScriptedState())
        let observations = system.observations
        #expect(observations.map(\.stepCount) == [0, 0, 1])
        #expect(observations.map(\.isSameInstantAsRecheck) == [true, false, true])
        #expect(observations[1].recheck == nil)

        let skipped = ScriptedSystem(script: .init(send: [0: .fail]))
        _ = await skipped.awaitBoundary(budget: .default)
        #expect(skipped.currentBoundary() == .quiescent)
        await #expect(throws: ScriptedError.send(stepIndex: 0)) { try await skipped.send(.increment) }
        #expect(try skipped.snapshot() == ScriptedState())  // no re-check at step 1
        let only = try #require(skipped.observations.only)
        #expect(only.stepCount == 1)
        #expect(only.recheck == nil)
        #expect(!only.isSameInstantAsRecheck)
    }

    @Test func failedReadConsumesTheRecheck() async throws {
        let system = ScriptedSystem(script: .init(snapshotFailures: [0]))
        #expect(system.currentBoundary() == .quiescent)
        #expect(throws: ScriptedError.snapshot(stepCount: 0)) { try system.snapshot() }
        system.script.snapshotFailures = []
        _ = try system.snapshot()
        let observation = try #require(system.observations.only)
        #expect(observation.recheck == nil)
    }

    @Test func waitContinuesWhenTheGateOpens() async throws {
        let gate = ScriptedGate()
        let system = ScriptedSystem(script: .init(
            initialState: ScriptedState(pendingEffects: 2),
            boundary: [0: [.wait(gate, then: .settle)]]
        ))
        let waiting = Task { await system.awaitBoundary(budget: .default) }
        await gate.arrived()
        gate.open()
        #expect(await waiting.value == .quiescent)
        #expect(system.state.value == 20)
    }

    @Test func customBoundaryBehaviorReceivesTheSystemAndBudget() async throws {
        var seen: [Duration] = []
        let system = ScriptedSystem(script: .init(defaultBoundary: .custom { system, budget in
            seen.append(budget.wallClock)
            system.deliver(.increment)
            return system.currentBoundary()
        }))
        #expect(await system.awaitBoundary(budget: ObservationBudget(wallClock: .milliseconds(5))) == .quiescent)
        #expect(seen == [.milliseconds(5)])
        #expect(system.state.value == 1)
    }

    // MARK: ScriptedSystem: send and snapshot

    @Test func sendBehaviorsByStepIndex() async throws {
        let system = ScriptedSystem(script: .init(send: [1: .fail, 2: .applyThenFail]))
        try await system.send(.increment)
        await #expect(throws: ScriptedError.send(stepIndex: 1)) { try await system.send(.increment) }
        #expect(system.state.value == 1)
        await #expect(throws: ScriptedError.send(stepIndex: 2)) { try await system.send(.increment) }
        #expect(system.state.value == 2)
        #expect(system.sentCount == 3)
        #expect(system.events.filter { if case .sendThrew = $0 { true } else { false } }.count == 2)
    }

    @Test func cancellationWhileSending() async throws {
        let gate = ScriptedGate()
        let system = ScriptedSystem(script: .init(send: [0: .wait(gate)]))
        let sending = Task { try await system.send(.increment) }
        await gate.arrived()
        sending.cancel()
        await #expect(throws: CancellationError.self) { try await sending.value }
        #expect(system.state == ScriptedState())
        #expect(system.events.last == .sendThrew(stepIndex: 0))
    }

    @Test func sendWaitsForTheGate() async throws {
        let gate = ScriptedGate()
        let system = ScriptedSystem(script: .init(send: [0: .wait(gate, then: .applyThenFail)]))
        let sending = Task { try await system.send(.startEffect) }
        await gate.arrived()
        #expect(system.state.pendingEffects == 0)
        gate.open()
        await #expect(throws: ScriptedError.send(stepIndex: 0)) { try await sending.value }
        #expect(system.state.pendingEffects == 1)
    }

    /// Review minor 3: a failed `send` still counts, so the next wait consumes the queue keyed by
    /// the step count after it.
    @Test func failedSendAdvancesTheBoundaryKey() async throws {
        let parked = BoundaryResult.parkedOnControlledWaits
        let system = ScriptedSystem(script: .init(send: [0: .fail], boundary: [1: [.report(parked)]]))
        await #expect(throws: ScriptedError.send(stepIndex: 0)) { try await system.send(.increment) }
        #expect(await system.awaitBoundary(budget: .default) == parked)
        #expect(system.script.boundary[1]?.isEmpty == true)
        #expect(await system.awaitBoundary(budget: .default) == .quiescent)  // default `.settle`
        #expect(system.state == ScriptedState())
    }

    /// Review minor 1: arithmetic end points are rejected and reported instead of trapping.
    @Test func overflowingActionsAreRejected() async throws {
        let system = ScriptedSystem(script: .init(initialState: ScriptedState(value: .max)))
        await #expect(throws: ScriptedError.arithmeticOverflow(stepIndex: 0)) { try await system.send(.increment) }
        #expect(system.state == ScriptedState(value: .max))
        try await system.send(.decrement)
        #expect(system.state.value == .max - 1)

        let low = ScriptedSystem(script: .init(initialState: ScriptedState(value: .min)))
        #expect(!low.deliver(.decrement))
        #expect(low.events == [.rejectedOverflow(.decrement)])

        let revision = ScriptedSystem(script: .init(initialState: ScriptedState(revision: .max)))
        await #expect(throws: ScriptedError.arithmeticOverflow(stepIndex: 0)) { try await revision.send(.startEffect) }
        #expect(revision.state == ScriptedState(revision: .max))
    }

    @Test func overflowingEffectOutputStaysPending() async throws {
        let system = ScriptedSystem(script: .init(initialState: ScriptedState(value: .max - 5, pendingEffects: 1)))
        let result = await system.awaitBoundary(budget: .default)
        #expect(!result.isObservable)
        #expect(system.state == ScriptedState(value: .max - 5, pendingEffects: 1))
        #expect(system.events.contains(.effectRejectedOverflow))
    }

    @Test func snapshotFailsAtTheScriptedStepCount() async throws {
        let system = ScriptedSystem(script: .init(snapshotFailures: [1]))
        #expect(try system.snapshot() == ScriptedState())
        try await system.send(.increment)
        #expect(throws: ScriptedError.snapshot(stepCount: 1)) { try system.snapshot() }
        try await system.send(.increment)
        #expect(try system.snapshot().value == 2)
        #expect(system.observations.map(\.stepCount) == [0, 2])
    }

    // MARK: ScriptedSystem: T19 tear-down and isolation

    @Test func tearDownIsRecordedAndReportsTheScriptedIsolation() async throws {
        let system = ScriptedSystem(script: .init(isolation: { end in
            end.isInterrupted ? .notConfirmed(reason: "uncooperative task") : .isolated
        }))
        let atBoundary = TrialEnd(reason: .completed, interruptedOperation: nil, lastObservedStepCount: 0)
        #expect(await system.tearDown(atBoundary) == .isolated)
        let interrupted = TrialEnd(reason: .timeLimit, interruptedOperation: .awaitBoundary(stepCount: 0), lastObservedStepCount: 0)
        #expect(await system.tearDown(interrupted) == .notConfirmed(reason: "uncooperative task"))
        // A second call is recorded so that callers can detect it; the contract allows one.
        #expect(system.tearDownEnds == [atBoundary, interrupted])
    }

    func tearDownTrace(_ system: ScriptedSystem) -> [ScriptedEvent] {
        system.events.filter {
            switch $0 {
            case .tearDownStep, .tearDown: true
            default: false
            }
        }
    }

    /// Review critical 1: an interrupted `send` parked before a `.custom` step. `tearDown` stops
    /// delivery, detaches, then cancels the parked wait, without the test opening the gate; the
    /// `.custom` body never runs, so nothing it captured is written after `.isolated`.
    @Test func interruptedTearDownStopsDetachesThenCancelsOwnedWaits() async throws {
        let gate = ScriptedGate()
        var writes = 0
        let system = ScriptedSystem(script: .init(send: [1: .wait(gate, then: .custom { system, action in
            writes += 1
            system.deliver(action)
        })]))
        try await system.send(.startEffect)
        let sending = Task { try await system.send(.increment) }
        #expect(await gate.arrived())

        let end = TrialEnd(reason: .cancelled, interruptedOperation: .send(stepIndex: 1), lastObservedStepCount: nil)
        #expect(await system.tearDown(end) == .isolated)
        #expect(gate.waiterCount == 0)
        #expect(!gate.isOpen)
        await #expect(throws: CancellationError.self) { try await sending.value }
        #expect(!system.completeEffect())

        #expect(writes == 0)
        #expect(system.state == ScriptedState(value: 0, pendingEffects: 1, revision: 1))
        #expect(tearDownTrace(system) == [
            .tearDownStep(.stoppedDelivery),
            .tearDownStep(.detachedDependencies),
            .tearDownStep(.cancelledOwnedWaits(waits: 1, effects: 1)),
            .tearDown(end, cancelledEffects: 1, report: .isolated),
        ])
        #expect(Array(system.events.suffix(2)) == [.sendThrew(stepIndex: 1), .effectDroppedAfterTearDown])
    }

    /// Review critical 1, waiting path: a boundary wait parked between classification and
    /// delivery is released by `tearDown` and returns without delivering.
    @Test func interruptedTearDownReleasesAParkedBoundaryWithoutDelivering() async throws {
        let gate = ScriptedGate()
        let system = ScriptedSystem(script: .init(boundary: [1: [.classifyThenApply(.increment, suspendingAt: gate)]]))
        try await system.send(.startEffect)
        let waiting = Task { await system.awaitBoundary(budget: .default) }
        #expect(await gate.arrived())

        let end = TrialEnd(reason: .timeLimit, interruptedOperation: .awaitBoundary(stepCount: 1), lastObservedStepCount: 0)
        #expect(await system.tearDown(end) == .isolated)
        #expect(await waiting.value == .notQuiescent(NotQuiescentReason(code: .observerCancelled)))
        #expect(gate.waiterCount == 0)
        #expect(system.state == ScriptedState(value: 0, pendingEffects: 1, revision: 1))
        #expect(!system.events.contains(.droppedAfterTearDown(.increment)))
        #expect(tearDownTrace(system).first(where: {
            if case .tearDownStep(.cancelledOwnedWaits) = $0 { true } else { false }
        }) == .tearDownStep(.cancelledOwnedWaits(waits: 1, effects: 1)))
    }

    /// Review critical 1: work the system does not own (a `.custom` body parked at a foreign gate)
    /// is still running, so isolation cannot be confirmed, whatever the script says.
    @Test func tearDownCannotConfirmIsolationWhileCustomWorkRuns() async throws {
        let foreign = ScriptedGate()
        var consulted = 0
        let system = ScriptedSystem(script: .init(
            send: [0: .custom { system, action in
                if await foreign.pass() { system.deliver(action) }
            }],
            isolation: { _ in
                consulted += 1
                return .isolated
            }
        ))
        let sending = Task { try await system.send(.increment) }
        #expect(await foreign.arrived())

        let end = TrialEnd(reason: .cancelled, interruptedOperation: .send(stepIndex: 0), lastObservedStepCount: 0)
        let report = await system.tearDown(end)
        guard case .notConfirmed = report else {
            Issue.record("expected .notConfirmed, got \(report)")
            return
        }
        #expect(consulted == 0)
        #expect(foreign.waiterCount == 1)  // not owned by the system: left alone

        // Clean up through cancellation, still without opening the gate.
        sending.cancel()
        try await sending.value
        #expect(system.state == ScriptedState())
    }

    @Test func tearDownAtABoundaryHasNothingToCancel() async throws {
        let system = ScriptedSystem()
        try await system.send(.increment)
        let end = TrialEnd(reason: .completed, interruptedOperation: nil, lastObservedStepCount: 1)
        #expect(await system.tearDown(end) == .isolated)
        #expect(tearDownTrace(system) == [
            .tearDownStep(.stoppedDelivery),
            .tearDownStep(.detachedDependencies),
            .tearDownStep(.cancelledOwnedWaits(waits: 0, effects: 0)),
            .tearDown(end, cancelledEffects: 0, report: .isolated),
        ])
    }

    @Test func factoryCreatesFreshInstancesWithTheirOwnScripts() throws {
        let factory = ScriptedSystemFactory { index in
            ScriptedSystem.Script(initialState: ScriptedState(value: index * 100))
        }
        let first = try factory.makeSystem()
        let second = try factory.makeSystem()
        #expect(first !== second)
        #expect([first.id, second.id] == [0, 1])
        #expect([first.state.value, second.state.value] == [0, 100])
        #expect(factory.created.count == 2)
        #expect(factory.callCount == 2)
    }

    @Test func factoryCanReuseAnInstanceOrFail() async throws {
        let factory = ScriptedSystemFactory(reusesInstanceFromCall: 2, failingCalls: [1])
        let first = try factory.makeSystem()
        #expect(throws: ScriptedError.makeSystem(callIndex: 1)) { try factory.makeSystem() }
        let reused = try factory.makeSystem()
        #expect(reused === first)
        #expect(factory.created.count == 1)
        #expect(factory.callCount == 3)

        _ = await first.tearDown(TrialEnd(reason: .completed, interruptedOperation: nil, lastObservedStepCount: 0))
        #expect(factory.tearDownCounts == [1])
    }

    // MARK: ScriptedGate

    @Test func gateOpenedBeforehandPassesAtOnce() async {
        let gate = ScriptedGate(isOpen: true)
        #expect(await gate.pass())
        #expect(gate.arrivals == 1)
        #expect(gate.waiterCount == 0)
    }

    @Test func gateReportsCancellationOfAnAlreadyCancelledTask() async {
        let gate = ScriptedGate()
        let task = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            return await gate.pass()
        }
        #expect(await task.value == false)
        #expect(gate.waiterCount == 0)
    }

    @Test func gateCancellationWinsOverAnOpenInTheSameSection() async {
        let gate = ScriptedGate()
        let task = Task { await gate.pass() }
        #expect(await gate.arrived())
        task.cancel()
        gate.open()
        #expect(await task.value == false)
        #expect(gate.waiterCount == 0)
    }

    /// Review medium 3: waiting for an arrival that never comes can be ended by cancellation.
    @Test func waitingForAnArrivalEndsOnCancellation() async {
        let gate = ScriptedGate()
        let registered = Task { await gate.arrived(count: 1) }
        for _ in 0..<3 { await Task.yield() }
        registered.cancel()
        #expect(await registered.value == false)

        let alreadyCancelled = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            return await gate.arrived(count: 1)
        }
        #expect(await alreadyCancelled.value == false)

        // The gate still works afterwards.
        let passing = Task { await gate.pass() }
        #expect(await gate.arrived(count: 1))
        gate.open()
        #expect(await passing.value)
        #expect(gate.arrivals == 1)
    }

    @Test func gateReleasesEveryWaiter() async {
        let gate = ScriptedGate()
        let a = Task { await gate.pass() }
        let b = Task { await gate.pass() }
        await gate.arrived(count: 2)
        #expect(gate.waiterCount == 2)
        gate.open()
        #expect(await a.value)
        #expect(await b.value)
    }
}

extension Collection {
    fileprivate var only: Element? { count == 1 ? first : nil }
}
