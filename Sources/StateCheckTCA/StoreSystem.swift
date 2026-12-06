#if TCA
import ComposableArchitecture
import Dispatch
import StateCheckCore

enum StoreSystemError: Error, Sendable {
    // 1c should distinguish rejected sends after gate closure from observation after Store release.
    case tornDown
}

struct NonExternalActionError: Error, Sendable, CustomStringConvertible {
    var description: String { "外部 Action として宣言されていない Action が入力に含まれる" }
}

@MainActor
final class StoreSystem<State: ObservableState, Action: Sendable> {
    let tracker: EffectTracker
    private let store: Store<State, Action>
    private let isExternalAction: @MainActor (Action) -> Bool
    private(set) var tasks: [StoreTask] = []

    init(
        initialState: State,
        isExternalAction: @escaping @MainActor (Action) -> Bool,
        observationClock: EffectTracker.ObservationClock = .continuous(),
        reduce: @escaping (inout State, Action) -> StoreEffect<Action>
    ) {
        let tracker = EffectTracker(clock: observationClock)
        let delivery = StoreDelivery(tracker: tracker, isExternalAction: isExternalAction)
        self.tracker = tracker
        self.isExternalAction = isExternalAction
        store = Store(initialState: initialState) {
            Reduce { state, action in
                guard MainActor.assumeIsolated({ delivery.acceptArrival(action) }) else { return .none }
                let effect = reduce(&state, action)
                return MainActor.assumeIsolated { delivery.adapt(effect) }
            }
        }
    }

    func send(_ action: Action) async throws {
        try Task.checkCancellation()
        guard tracker.isOpen else { throw StoreSystemError.tornDown }
        guard isExternalAction(action) else { throw NonExternalActionError() }
        tasks.append(store.send(action))
        try Task.checkCancellation()
    }

    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        await tracker.awaitBoundary(budget: budget)
    }

    func currentBoundary() -> BoundaryResult { tracker.currentBoundary() }
    func snapshot() -> State { store.state }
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
