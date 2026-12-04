import StateCheckCore

// Scripted adapter for the boundary and isolation contracts (DESIGN.md §3.1, §8.1, T18, T19).
//
// `ScriptedSystem` is a `TestSystem` (not a `SynchronousTestSystem`) whose every protocol method
// can be steered from a test: `awaitBoundary` can classify, suspend, let the state advance and then
// return the stale classification (DESIGN-review.md, critical 1: `classifiedAt=0 snapshot=1`);
// `send`, `awaitBoundary` and `snapshot` can fail or park on a gate; `tearDown` stops delivery,
// detaches and cancels the waits the system owns in the order of §3.1, records each step, and
// reports `.notConfirmed` while work it does not own (a `.custom` body) may still run, otherwise
// a chosen `IsolationReport`. Every call is appended to `events`, so a test can check what
// an explorer did and whether the state it evaluated belongs to the same instant as the boundary
// it re-checked (`observations`).
//
// Everything runs on the main actor; nothing here reads a wall clock.

// MARK: - State and actions

/// Any `Int` is accepted as an initial value (and as `Script.effectOutput`). A mutation whose
/// result would not fit in `Int` is rejected as a whole, leaves the state unchanged and is recorded
/// (`.rejectedOverflow`, `.effectRejectedOverflow`); a `send` that hits it throws
/// `ScriptedError.arithmeticOverflow`.
public struct ScriptedState: Sendable, Hashable, Codable {
    public var value: Int
    /// Effects started by `.startEffect` that have not completed yet. While this is positive the
    /// system is not quiescent.
    public var pendingEffects: Int
    /// Incremented by every applied mutation. Two snapshots with the same revision describe the
    /// same instant.
    public var revision: Int

    public init(value: Int = 0, pendingEffects: Int = 0, revision: Int = 0) {
        self.value = value
        self.pendingEffects = pendingEffects
        self.revision = revision
    }
}

public enum ScriptedAction: String, Sendable, Hashable, Codable, CaseIterable {
    /// `value += 1`.
    case increment
    /// `value -= 1`.
    case decrement
    /// Starts one effect: `pendingEffects += 1`. When the effect completes it adds
    /// `Script.effectOutput` to `value`.
    case startEffect
}

public enum ScriptedError: Error, Sendable, Hashable {
    case send(stepIndex: Int)
    case snapshot(stepCount: Int)
    case makeSystem(callIndex: Int)
    /// The action of this step would overflow `Int`; nothing was applied.
    case arithmeticOverflow(stepIndex: Int)
}

extension NotQuiescentReason.Code {
    /// Returned by `ScriptedSystem` while an effect is pending. Not timing dependent.
    public static let scriptedPendingEffects = Self(rawValue: "scripted.pendingEffects")
}

// MARK: - Gate

/// A manually opened gate. Operations of a `ScriptedSystem` can park on it; the test waits for
/// the arrival with `arrived(count:)`, then opens the gate or cancels the waiting task.
///
/// Cancellation wins: a task that is cancelled at any time before its `pass()` returns gets
/// `false`, even if the gate was opened in the meantime (for example `cancel()` immediately
/// followed by `open()` in the same main-actor section).
@MainActor
public final class ScriptedGate {
    public private(set) var isOpen: Bool
    /// Number of calls to `pass()` so far, including the ones that passed at once.
    public private(set) var arrivals = 0

    private struct Waiter {
        /// The `ScriptedSystem` that parked here on its own behalf (`nil` for a plain `pass()`).
        var owner: ObjectIdentifier?
        var continuation: CheckedContinuation<Bool, Never>
    }

    private var nextID = 0
    private var waiters: [Int: Waiter] = [:]
    private var arrivalWaiters: [Int: (count: Int, continuation: CheckedContinuation<Void, Never>)] = [:]
    /// Ids handed out but not yet registered, and the subset cancelled before registration.
    private var unregistered: Set<Int> = []
    private var cancelledBeforeRegistration: Set<Int> = []

    public init(isOpen: Bool = false) {
        self.isOpen = isOpen
    }

    /// Number of callers currently parked at the gate.
    public var waiterCount: Int { waiters.count }

    /// Opens the gate for good and releases every parked caller.
    public func open() {
        isOpen = true
        let released = waiters.keys.sorted().compactMap { waiters[$0] }
        waiters.removeAll()
        for waiter in released {
            waiter.continuation.resume(returning: true)
        }
    }

    /// Suspends until `arrivals >= count`. Returns `true` when the arrivals happened, `false` when
    /// the calling task was cancelled first (so a test whose target operation is never reached
    /// can fail instead of hanging).
    @discardableResult
    public func arrived(count: Int = 1) async -> Bool {
        if arrivals >= count { return true }
        if Task.isCancelled { return false }

        let id = makeID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                unregistered.remove(id)
                if cancelledBeforeRegistration.remove(id) != nil || arrivals >= count {
                    continuation.resume()
                } else {
                    arrivalWaiters[id] = (count, continuation)
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancelArrivalWaiter(id) }
        }
        return arrivals >= count
    }

    /// Parks until the gate is opened. Returns `false` if the calling task is cancelled before
    /// this returns (see the type's documentation).
    public func pass() async -> Bool {
        await pass(owner: nil)
    }

    /// `pass()` on behalf of `owner`, whose parked callers `cancelWaiters(ownedBy:)` can release.
    func pass(owner: ObjectIdentifier?) async -> Bool {
        arrivals += 1
        resumeArrivalWaiters()
        if isOpen { return !Task.isCancelled }
        if Task.isCancelled { return false }

        let id = makeID()
        let passed = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                unregistered.remove(id)
                if cancelledBeforeRegistration.remove(id) != nil {
                    continuation.resume(returning: false)
                } else if isOpen {
                    continuation.resume(returning: true)
                } else {
                    waiters[id] = Waiter(owner: owner, continuation: continuation)
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancelWaiter(id) }
        }
        return passed && !Task.isCancelled
    }

    /// Releases, with `false`, every caller that `owner` parked here. Returns how many.
    func cancelWaiters(ownedBy owner: ObjectIdentifier) -> Int {
        let ids = waiters.filter { $0.value.owner == owner }.keys.sorted()
        for id in ids {
            waiters.removeValue(forKey: id)?.continuation.resume(returning: false)
        }
        return ids.count
    }

    private func makeID() -> Int {
        let id = nextID
        nextID += 1
        unregistered.insert(id)
        return id
    }

    private func cancelWaiter(_ id: Int) {
        if let waiter = waiters.removeValue(forKey: id) {
            waiter.continuation.resume(returning: false)
        } else if unregistered.contains(id) {
            cancelledBeforeRegistration.insert(id)
        }
    }

    private func cancelArrivalWaiter(_ id: Int) {
        if let waiter = arrivalWaiters.removeValue(forKey: id) {
            waiter.continuation.resume()
        } else if unregistered.contains(id) {
            cancelledBeforeRegistration.insert(id)
        }
    }

    private func resumeArrivalWaiters() {
        let ready = arrivalWaiters.filter { $0.value.count <= arrivals }.keys.sorted()
        for id in ready {
            arrivalWaiters.removeValue(forKey: id)?.continuation.resume()
        }
    }
}

// MARK: - System

@MainActor
public final class ScriptedSystem: TestSystem {
    public typealias State = ScriptedState
    public typealias Action = ScriptedAction

    /// What one `awaitBoundary` call does.
    public indirect enum BoundaryBehavior {
        /// Returns `currentBoundary()` at once.
        case immediate
        /// Completes every pending effect, yielding before each, then classifies. The default.
        /// If the waiting task is cancelled (or the system torn down) during a yield, returns
        /// `.notQuiescent(observerCancelled)` without completing further effects.
        case settle
        /// Returns a fixed result without looking at the state (the hint may be wrong).
        case report(BoundaryResult)
        /// Classifies the current state, suspends (at `gate` if given, otherwise one
        /// `Task.yield()`), applies `action` as if an effect had delivered it, and returns the
        /// classification made *before* the suspension. Reproduces `classifiedAt=0 snapshot=1`
        /// with `.increment`, and a stale `.quiescent` hint with `.startEffect`. If the waiting
        /// task is cancelled (or the system torn down) before it resumes, returns
        /// `.notQuiescent(observerCancelled)` without applying `action`.
        case classifyThenApply(ScriptedAction, suspendingAt: ScriptedGate? = nil)
        /// Parks at `gate`. If the waiting task is cancelled first, returns `onCancel` (by default
        /// `.notQuiescent(observerCancelled)`, as an adapter whose observer was torn down would);
        /// otherwise continues with `then`.
        case wait(
            ScriptedGate,
            then: BoundaryBehavior = .settle,
            onCancel: BoundaryResult = .notQuiescent(NotQuiescentReason(code: .observerCancelled))
        )
        /// Arbitrary behavior, for example advancing a controlled clock.
        case custom(@MainActor (ScriptedSystem, ObservationBudget) async -> BoundaryResult)
    }

    /// What one `send` call does.
    public indirect enum SendBehavior {
        /// Applies the action. The default.
        case apply
        /// Throws `ScriptedError.send` without applying anything.
        case fail
        /// Applies the action, then throws `ScriptedError.send` (a partially processed input).
        case applyThenFail
        /// Parks at `gate`, then continues with `then`. If the waiting task is cancelled first, or
        /// `tearDown` cancels the wait, throws `CancellationError` without applying anything.
        case wait(ScriptedGate, then: SendBehavior = .apply)
        /// Arbitrary behavior. Use `deliver(_:)` to mutate the state.
        case custom(@MainActor (ScriptedSystem, ScriptedAction) async throws -> Void)
    }

    public struct Script {
        public var initialState: ScriptedState
        /// Keyed by the zero-based step index of the `send` call.
        public var send: [Int: SendBehavior]
        /// Keyed by the number of `send` calls made before the wait (0 for the initial boundary).
        /// Each queue is consumed one entry per `awaitBoundary` call; `defaultBoundary` is used
        /// once it is empty.
        public var boundary: [Int: [BoundaryBehavior]]
        public var defaultBoundary: BoundaryBehavior
        /// `snapshot()` throws `ScriptedError.snapshot` at these step counts.
        public var snapshotFailures: Set<Int>
        /// Decides the report of every `tearDown` call.
        public var isolation: @MainActor (TrialEnd) -> IsolationReport
        /// Added to `value` when an effect completes.
        public var effectOutput: Int
        /// Reason reported while an effect is pending. Its detail is replaced by the count.
        public var pendingReason: NotQuiescentReason.Code

        public init(
            initialState: ScriptedState = ScriptedState(),
            send: [Int: SendBehavior] = [:],
            boundary: [Int: [BoundaryBehavior]] = [:],
            defaultBoundary: BoundaryBehavior = .settle,
            snapshotFailures: Set<Int> = [],
            isolation: @escaping @MainActor (TrialEnd) -> IsolationReport = { _ in .isolated },
            effectOutput: Int = 10,
            pendingReason: NotQuiescentReason.Code = .scriptedPendingEffects
        ) {
            self.initialState = initialState
            self.send = send
            self.boundary = boundary
            self.defaultBoundary = defaultBoundary
            self.snapshotFailures = snapshotFailures
            self.isolation = isolation
            self.effectOutput = effectOutput
            self.pendingReason = pendingReason
        }
    }

    /// Creation index given by `ScriptedSystemFactory` (0 when created directly).
    public let id: Int
    /// Read by every later call, so a test may change it during a trial.
    public var script: Script
    /// When set, both the classification inside `awaitBoundary` and `currentBoundary()` return
    /// this instead of deriving the boundary from `pendingEffects`.
    public var boundaryOverride: BoundaryResult?

    public private(set) var state: ScriptedState
    /// Number of `send` calls started so far (the step index of the next one).
    public private(set) var sentCount = 0
    public private(set) var events: [ScriptedEvent] = []
    /// One entry per `tearDown` call, in order. The contract allows exactly one.
    public private(set) var tearDownEnds: [TrialEnd] = []
    /// Set by the first `tearDown`. From then on no mutation is delivered.
    public private(set) var isTornDown = false

    /// Set by `tearDown` after delivery stops: no scripted behavior (including `.custom`) starts
    /// or continues from then on.
    private var isDetached = false
    /// Gates at which an operation of this system is parked on its own behalf.
    private var parkedGates: [ScriptedGate] = []
    /// `.custom` bodies currently running. The system does not own their waits, so it cannot
    /// confirm isolation while any is running.
    private var runningCustomBehaviors = 0

    public init(id: Int = 0, script: Script = Script()) {
        self.id = id
        self.script = script
        self.state = script.initialState
    }

    // MARK: TestSystem

    public func send(_ action: ScriptedAction) async throws {
        let stepIndex = sentCount
        sentCount += 1
        record(.sendStarted(stepIndex: stepIndex, action: action))
        do {
            try await perform(script.send[stepIndex] ?? .apply, action: action, stepIndex: stepIndex)
            record(.sendFinished(stepIndex: stepIndex))
        } catch {
            record(.sendThrew(stepIndex: stepIndex))
            throw error
        }
    }

    public func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        let stepCount = sentCount
        record(.awaitBoundaryStarted(stepCount: stepCount, budget: budget))
        let behavior: BoundaryBehavior
        if var queue = script.boundary[stepCount], !queue.isEmpty {
            behavior = queue.removeFirst()
            script.boundary[stepCount] = queue
        } else {
            behavior = script.defaultBoundary
        }
        let result = await perform(behavior, budget: budget)
        record(.awaitBoundaryReturned(stepCount: stepCount, result: result))
        return result
    }

    public func currentBoundary() -> BoundaryResult {
        let result = boundary()
        record(.currentBoundary(stepCount: sentCount, revision: state.revision, result: result))
        return result
    }

    public func snapshot() throws -> ScriptedState {
        let stepCount = sentCount
        if script.snapshotFailures.contains(stepCount) {
            record(.snapshotThrew(stepCount: stepCount))
            throw ScriptedError.snapshot(stepCount: stepCount)
        }
        record(.snapshot(stepCount: stepCount, revision: state.revision))
        return state
    }

    /// Follows the order of DESIGN.md §3.1 and records each step (`.tearDownStep`):
    /// 1. stops delivery: later inputs, actions and effect completions are dropped and recorded;
    /// 2. detaches the trial's dependencies: no scripted behavior (including `.custom`) starts or
    ///    continues after this point;
    /// 3. cancels the waits this system owns (operations parked at a gate resume with
    ///    cancellation) and the pending effects, without awaiting or applying them.
    /// Then it returns `.notConfirmed` if a `.custom` body is still running (its waits are not
    /// owned by the system, so it may still act), and otherwise `script.isolation(end)`.
    public func tearDown(_ end: TrialEnd) async -> IsolationReport {
        isTornDown = true
        record(.tearDownStep(.stoppedDelivery))

        isDetached = true
        record(.tearDownStep(.detachedDependencies))

        let owner = ObjectIdentifier(self)
        var seen: Set<ObjectIdentifier> = []
        var cancelledWaits = 0
        for gate in parkedGates where seen.insert(ObjectIdentifier(gate)).inserted {
            cancelledWaits += gate.cancelWaiters(ownedBy: owner)
        }
        let cancelledEffects = state.pendingEffects
        record(.tearDownStep(.cancelledOwnedWaits(waits: cancelledWaits, effects: cancelledEffects)))

        let report: IsolationReport
        if runningCustomBehaviors > 0 {
            report = .notConfirmed(reason: "\(runningCustomBehaviors) custom behavior(s) still running")
        } else {
            report = script.isolation(end)
        }
        tearDownEnds.append(end)
        record(.tearDown(end, cancelledEffects: cancelledEffects, report: report))
        return report
    }

    // MARK: Test controls

    /// Applies `action` as an effect output would, outside any protocol call. Returns `false` when
    /// nothing was applied: dropped after `tearDown`, or rejected because it would overflow.
    @discardableResult
    public func deliver(_ action: ScriptedAction) -> Bool {
        deliverOutcome(action) == .applied
    }

    /// Completes one pending effect, if any. Returns `false` when nothing was applied: no effect
    /// pending, dropped after `tearDown`, or rejected because it would overflow.
    @discardableResult
    public func completeEffect() -> Bool {
        guard state.pendingEffects > 0 else { return false }
        guard !isTornDown else {
            record(.effectDroppedAfterTearDown)
            return false
        }
        guard
            let value = Self.checked(state.value.addingReportingOverflow(script.effectOutput)),
            let revision = Self.checked(state.revision.addingReportingOverflow(1))
        else {
            record(.effectRejectedOverflow)
            return false
        }
        state.pendingEffects -= 1
        state.value = value
        state.revision = revision
        record(.effectCompleted(revision: state.revision))
        return true
    }

    /// One entry per successful `snapshot()`. Each read is paired with the latest classification
    /// made inside `awaitBoundary` and with the latest re-check, both taken at the same step count
    /// since the last wait, `send` or read. A re-check is paired with at most one read (a failed
    /// read also consumes it), so a read that was not preceded by its own re-check has none.
    public var observations: [ScriptedObservation] {
        var hint: ScriptedObservation.Classification?
        var recheck: (stepCount: Int, classification: ScriptedObservation.Classification)?
        var result: [ScriptedObservation] = []
        for event in events {
            switch event {
            case .awaitBoundaryStarted, .sendStarted:
                hint = nil
                recheck = nil
            case let .classified(_, revision, boundary):
                hint = .init(revision: revision, result: boundary)
            case let .currentBoundary(stepCount, revision, boundary):
                recheck = (stepCount, .init(revision: revision, result: boundary))
            case let .snapshot(stepCount, revision):
                let paired = recheck.flatMap { $0.stepCount == stepCount ? $0.classification : nil }
                result.append(.init(stepCount: stepCount, hint: hint, recheck: paired, snapshotRevision: revision))
                recheck = nil
            case .snapshotThrew:
                recheck = nil
            default:
                break
            }
        }
        return result
    }

    // MARK: Private

    private func boundary() -> BoundaryResult {
        if let boundaryOverride { return boundaryOverride }
        guard state.pendingEffects > 0 else { return .quiescent }
        return .notQuiescent(NotQuiescentReason(code: script.pendingReason, detail: "pendingEffects=\(state.pendingEffects)"))
    }

    private func classify() -> BoundaryResult {
        let result = boundary()
        record(.classified(stepCount: sentCount, revision: state.revision, result: result))
        return result
    }

    private static let observerCancelled = BoundaryResult.notQuiescent(NotQuiescentReason(code: .observerCancelled))

    /// `true` when the operation must stop: its task was cancelled or the system detached.
    private var mustStop: Bool { Task.isCancelled || isDetached }

    private func perform(_ behavior: BoundaryBehavior, budget: ObservationBudget) async -> BoundaryResult {
        guard !isDetached else { return Self.observerCancelled }
        switch behavior {
        case .immediate:
            return classify()
        case .settle:
            while state.pendingEffects > 0 && !isTornDown {
                await Task.yield()
                if mustStop { return Self.observerCancelled }
                // On overflow the effect stays pending and the classification reports it.
                guard completeEffect() else { break }
            }
            return classify()
        case let .report(result):
            return result
        case let .classifyThenApply(action, gate):
            let classification = classify()
            if let gate {
                guard await park(at: gate) else { return Self.observerCancelled }
            } else {
                await Task.yield()
                if mustStop { return Self.observerCancelled }
            }
            deliver(action)
            return classification
        case let .wait(gate, then, onCancel):
            guard await park(at: gate) else { return onCancel }
            return await perform(then, budget: budget)
        case let .custom(body):
            runningCustomBehaviors += 1
            defer { runningCustomBehaviors -= 1 }
            return await body(self, budget)
        }
    }

    private func perform(_ behavior: SendBehavior, action: ScriptedAction, stepIndex: Int) async throws {
        guard !isDetached else { throw CancellationError() }
        switch behavior {
        case .apply:
            try apply(action, stepIndex: stepIndex)
        case .fail:
            throw ScriptedError.send(stepIndex: stepIndex)
        case .applyThenFail:
            try apply(action, stepIndex: stepIndex)
            throw ScriptedError.send(stepIndex: stepIndex)
        case let .wait(gate, then):
            guard await park(at: gate) else { throw CancellationError() }
            try await perform(then, action: action, stepIndex: stepIndex)
        case let .custom(body):
            runningCustomBehaviors += 1
            defer { runningCustomBehaviors -= 1 }
            try await body(self, action)
        }
    }

    /// Parks at `gate` as a wait owned by this system, so that `tearDown` can cancel it. Returns
    /// `false` if the task was cancelled or the system detached before it resumed.
    private func park(at gate: ScriptedGate) async -> Bool {
        guard !isDetached else { return false }
        parkedGates.append(gate)
        let passed = await gate.pass(owner: ObjectIdentifier(self))
        if let index = parkedGates.firstIndex(where: { $0 === gate }) {
            parkedGates.remove(at: index)
        }
        return passed && !isDetached
    }

    private func apply(_ action: ScriptedAction, stepIndex: Int) throws {
        if deliverOutcome(action) == .rejectedOverflow {
            throw ScriptedError.arithmeticOverflow(stepIndex: stepIndex)
        }
    }

    private enum DeliveryOutcome {
        case applied, droppedAfterTearDown, rejectedOverflow
    }

    private func deliverOutcome(_ action: ScriptedAction) -> DeliveryOutcome {
        guard !isTornDown else {
            record(.droppedAfterTearDown(action))
            return .droppedAfterTearDown
        }
        guard let next = Self.applying(action, to: state) else {
            record(.rejectedOverflow(action))
            return .rejectedOverflow
        }
        state = next
        record(.applied(action, revision: state.revision))
        return .applied
    }

    /// The state after `action`, or `nil` if any of its fields would overflow.
    private static func applying(_ action: ScriptedAction, to state: ScriptedState) -> ScriptedState? {
        var next = state
        switch action {
        case .increment:
            guard let value = checked(state.value.addingReportingOverflow(1)) else { return nil }
            next.value = value
        case .decrement:
            guard let value = checked(state.value.subtractingReportingOverflow(1)) else { return nil }
            next.value = value
        case .startEffect:
            guard let pending = checked(state.pendingEffects.addingReportingOverflow(1)) else { return nil }
            next.pendingEffects = pending
        }
        guard let revision = checked(state.revision.addingReportingOverflow(1)) else { return nil }
        next.revision = revision
        return next
    }

    private static func checked(_ result: (partialValue: Int, overflow: Bool)) -> Int? {
        result.overflow ? nil : result.partialValue
    }

    private func record(_ event: ScriptedEvent) {
        events.append(event)
    }
}

// MARK: - Log

public enum ScriptedEvent: Sendable, Hashable {
    case sendStarted(stepIndex: Int, action: ScriptedAction)
    case sendFinished(stepIndex: Int)
    case sendThrew(stepIndex: Int)
    case awaitBoundaryStarted(stepCount: Int, budget: ObservationBudget)
    /// The classification made inside `awaitBoundary` (the hint).
    case classified(stepCount: Int, revision: Int, result: BoundaryResult)
    case awaitBoundaryReturned(stepCount: Int, result: BoundaryResult)
    /// The synchronous re-check.
    case currentBoundary(stepCount: Int, revision: Int, result: BoundaryResult)
    case snapshot(stepCount: Int, revision: Int)
    case snapshotThrew(stepCount: Int)
    case applied(ScriptedAction, revision: Int)
    case effectCompleted(revision: Int)
    case droppedAfterTearDown(ScriptedAction)
    case effectDroppedAfterTearDown
    /// The action would overflow `Int`; the state is unchanged.
    case rejectedOverflow(ScriptedAction)
    /// Completing an effect would overflow `Int`; the effect stays pending.
    case effectRejectedOverflow
    /// One step of `tearDown`, in the order it was taken (DESIGN.md §3.1).
    case tearDownStep(ScriptedTearDownStep)
    case tearDown(TrialEnd, cancelledEffects: Int, report: IsolationReport)
}

/// The steps of `ScriptedSystem.tearDown`, in order.
public enum ScriptedTearDownStep: Sendable, Hashable {
    /// (1) Inputs, actions and effect completions are dropped from now on.
    case stoppedDelivery
    /// (2) No scripted behavior starts or continues from now on.
    case detachedDependencies
    /// (3) The parked waits owned by the system were released with cancellation, and the
    /// pending effects were cancelled without being awaited.
    case cancelledOwnedWaits(waits: Int, effects: Int)
}

/// A state read paired with the boundary judgments that preceded it.
public struct ScriptedObservation: Sendable, Hashable {
    public struct Classification: Sendable, Hashable {
        public var revision: Int
        public var result: BoundaryResult

        public init(revision: Int, result: BoundaryResult) {
            self.revision = revision
            self.result = result
        }
    }

    public var stepCount: Int
    /// The latest classification inside `awaitBoundary` since the last wait or `send` started.
    public var hint: Classification?
    /// The re-check paired with this read: the latest `currentBoundary()` at the same step count
    /// since the last wait, `send` or read. `nil` when the read had no re-check of its own.
    public var recheck: Classification?
    public var snapshotRevision: Int

    /// `true` when the state was read at the instant of an observable re-check (the contract of
    /// DESIGN.md §3.1).
    public var isSameInstantAsRecheck: Bool {
        guard let recheck else { return false }
        return recheck.result.isObservable && recheck.revision == snapshotRevision
    }

    /// `true` when the state read differs from the one the hint was computed on, i.e. trusting
    /// the hint alone would pair a judgment with a later state.
    public var stateAdvancedAfterHint: Bool {
        guard let hint else { return false }
        return hint.revision != snapshotRevision
    }
}

// MARK: - Factory

/// Factory for `explore`'s `makeSystem`. Records every system it returns, and can be told to
/// fail or to return an earlier instance again (to test `isolationNotConfirmed`).
@MainActor
public final class ScriptedSystemFactory {
    /// Script for the system created by the given creation index.
    public var script: @MainActor (Int) -> ScriptedSystem.Script
    /// From this call index on, `makeSystem()` returns the most recently created instance again.
    public var reusesInstanceFromCall: Int?
    /// `makeSystem()` throws `ScriptedError.makeSystem` for these call indices.
    public var failingCalls: Set<Int>

    /// Number of `makeSystem()` calls, including failing and reusing ones.
    public private(set) var callCount = 0
    /// Distinct systems created, in order.
    public private(set) var created: [ScriptedSystem] = []

    public init(
        reusesInstanceFromCall: Int? = nil,
        failingCalls: Set<Int> = [],
        script: @escaping @MainActor (Int) -> ScriptedSystem.Script = { _ in ScriptedSystem.Script() }
    ) {
        self.reusesInstanceFromCall = reusesInstanceFromCall
        self.failingCalls = failingCalls
        self.script = script
    }

    public func makeSystem() throws -> ScriptedSystem {
        let call = callCount
        callCount += 1
        if failingCalls.contains(call) {
            throw ScriptedError.makeSystem(callIndex: call)
        }
        if let from = reusesInstanceFromCall, call >= from, let last = created.last {
            return last
        }
        let system = ScriptedSystem(id: created.count, script: script(created.count))
        created.append(system)
        return system
    }

    /// `tearDown` call counts of the created systems, in creation order.
    public var tearDownCounts: [Int] { created.map(\.tearDownEnds.count) }
}
