#if TCA
import ComposableArchitecture
import StateCheckCore

@MainActor
final class SynchronousStoreSystem<State: ObservableState, Action>: SynchronousTestSystem {
    private let store: Store<State, Action>

    init(initialState: State, reduce: @escaping @MainActor (inout State, Action) -> Void) {
        store = Store(initialState: initialState) {
            Reduce<State, Action> { state, action in
                // Store invokes Reduce synchronously on the main actor.
                MainActor.assumeIsolated { reduce(&state, action) }
                return .none
            }
        }
    }

    func send(_ action: Action) {
        store.send(action)
    }

    func snapshot() -> State {
        store.state
    }
}
#endif
