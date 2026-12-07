#if TCA
import ComposableArchitecture
import Dispatch
import StateCheckCore

public enum StoreSystemError: Error, Sendable {
    /// The trial's input and effect delivery gate is closed.
    case deliveryClosed
    /// The trial has released its Store.
    case tornDown
}

public struct NonExternalActionError: Error, Sendable, CustomStringConvertible {
    public var description: String { "外部 Action として宣言されていない Action が入力に含まれる" }
}

/// A fresh TCA Store for one StateCheck trial. State must have value semantics.
@MainActor
public final class StoreSystem<State: ObservableState, Action: Sendable>: TestSystem {
    let tracker: EffectTracker
    private let dependencyScope: StoreDependencyScope
    private var store: Store<State, Action>?
    private let isExternalAction: @MainActor (Action) -> Bool
    private(set) var tasks: [StoreTask] = []
    private var teardown: Task<IsolationReport, Never>?

    /// Configure fresh dependencies and explicitly declare their isolation for this trial.
    /// The action predicate must classify actions without side effects.
    public convenience init(
        initialState: State,
        isExternalAction: @escaping @MainActor (Action) -> Bool,
        configureDependencies: @escaping @MainActor (inout DependencyValues, StoreDependencyScope) -> Void,
        reduce: @escaping (inout State, Action) -> StoreEffect<Action>
    ) {
        self.init(initialState: initialState, isExternalAction: isExternalAction, observationClock: .continuous(),
                  configureDependencies: configureDependencies, reduce: reduce)
    }

    init(
        initialState: State,
        isExternalAction: @escaping @MainActor (Action) -> Bool,
        observationClock: EffectTracker.ObservationClock,
        configureDependencies: @escaping @MainActor (inout DependencyValues, StoreDependencyScope) -> Void = { _, _ in },
        reduce: @escaping (inout State, Action) -> StoreEffect<Action>
    ) {
        let tracker = EffectTracker(clock: observationClock)
        let delivery = StoreDelivery(tracker: tracker, isExternalAction: isExternalAction)
        let dependencyScope = StoreDependencyScope()
        self.tracker = tracker
        self.dependencyScope = dependencyScope
        self.isExternalAction = isExternalAction
        store = Store(initialState: initialState) {
            Reduce { state, action in
                guard MainActor.assumeIsolated({ delivery.acceptArrival(action) }) else { return .none }
                let effect = reduce(&state, action)
                return MainActor.assumeIsolated { delivery.adapt(effect) }
            }
        } withDependencies: {
            configureDependencies(&$0, dependencyScope)
        }
    }

    public func send(_ action: Action) async throws {
        try Task.checkCancellation()
        guard tracker.isOpen, let store else { throw StoreSystemError.deliveryClosed }
        guard isExternalAction(action) else { throw NonExternalActionError() }
        tasks.append(store.send(action))
        try Task.checkCancellation()
    }

    public func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        await tracker.awaitBoundary(budget: budget)
    }

    public func currentBoundary() -> BoundaryResult { tracker.currentBoundary() }

    public func snapshot() throws -> State {
        guard let store else { throw StoreSystemError.tornDown }
        return store.state
    }

    public func tearDown(_ end: TrialEnd) async -> IsolationReport {
        if let teardown { return await teardown.value }

        let deadline = tracker.isolationDeadline()
        tracker.stopDelivery(reason: "trialTearDown")
        let dependencyFailure = dependencyScope.close()
        let exit = tracker.prepareForCancellation(deadline: deadline)
        for task in tasks { task.cancel() }
        tasks.removeAll()
        store = nil

        // The exploring task can already be cancelled. Keep the isolation wait independent.
        let teardown = Task { @MainActor [tracker] in
            let unfinished = await tracker.waitForBodyExit(exit)
            var failures: [String] = []
            if !unfinished.isEmpty { failures.append("effectBodiesUnfinished: \(unfinished)") }
            if tracker.effectSenderOutlivedBody { failures.append("effectSenderOutlivedBody") }
            if let dependencyFailure { failures.append(dependencyFailure) }
            return failures.isEmpty ? IsolationReport.isolated : .notConfirmed(reason: failures.joined(separator: "; "))
        }
        self.teardown = teardown
        return await teardown.value
    }
}

@MainActor
private final class StoreDelivery<Action: Sendable> {
    private let tracker: EffectTracker
    private let isExternalAction: @MainActor (Action) -> Bool

    init(tracker: EffectTracker, isExternalAction: @escaping @MainActor (Action) -> Bool) {
        self.tracker = tracker
        self.isExternalAction = isExternalAction
    }

    func acceptArrival(_ action: Action) -> Bool {
        guard tracker.isOpen else { return false }
        if !isExternalAction(action) { tracker.recordReducerArrival() }
        return true
    }

    func adapt(_ effect: StoreEffect<Action>) -> Effect<Action> {
        guard tracker.isOpen else { return .none }
        switch effect.operation {
        case .none:
            return .none
        case .send(let action):
            guard isOnStoreMainQueue() else {
                tracker.stopDelivery(reason: "synchronousEffectOffMainQueue")
                return .none
            }
            guard tracker.permitDelivery(isExternal: { isExternalAction(action) }) else { return .none }
            return .send(action)
        case .run(let operation):
            let id = tracker.register()
            return .run { send in
                await self.run(id, operation: operation, send: send)
            }
        case .unobserved(let reason, _):
            tracker.stopDelivery(reason: reason.rawValue)
            return .none
        }
    }

    private func run(
        _ id: Int,
        operation: @MainActor @Sendable (StoreEffect<Action>.Send) async -> Void,
        send: ComposableArchitecture.Send<Action>
    ) async {
        tracker.start(id)
        defer { tracker.end(id) }
        await operation(.init { action in
            guard self.tracker.permitDelivery(from: id, isExternal: { self.isExternalAction(action) }) else { return }
            send(action)
        })
    }
}

@MainActor private let mainQueueKey: DispatchSpecificKey<Bool> = {
    let key = DispatchSpecificKey<Bool>()
    DispatchQueue.main.setSpecific(key: key, value: true)
    return key
}()

@MainActor
func isOnStoreMainQueue() -> Bool {
    // Match CombineSchedulers.UIScheduler's condition for inline publisher delivery.
    DispatchQueue.getSpecific(key: mainQueueKey) == true
}
#endif
