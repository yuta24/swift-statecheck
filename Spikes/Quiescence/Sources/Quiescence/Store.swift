enum Effect<Action> {
    typealias Send = @MainActor (Action) -> Void
    typealias Operation = @MainActor (Send) async -> Void

    case none
    case run(Operation)
    case replace(Operation)
}

@MainActor
final class Store<State, Action, Input: Sendable, Output: Sendable> {
    typealias Reducer = @MainActor (inout State, Action) -> Effect<Action>

    private(set) var state: State
    private let reducer: Reducer
    private let runtime: SimulationRuntime<Input, Output>
    private var replacementID: EffectID?

    init(initialState: State, runtime: SimulationRuntime<Input, Output>, reducer: @escaping Reducer) {
        state = initialState
        self.runtime = runtime
        self.reducer = reducer
    }

    @discardableResult
    func send(_ action: Action) -> EffectHandle? {
        switch reducer(&state, action) {
        case .none:
            return nil
        case let .run(operation):
            return start(operation)
        case let .replace(operation):
            if let replacementID { runtime.cancel(replacementID) }
            let task = start(operation)
            replacementID = task.id
            return task
        }
    }

    private func start(_ operation: @escaping Effect<Action>.Operation) -> EffectHandle {
        runtime.start {
            await operation { action in
                self.send(action)
            }
        }
    }
}
