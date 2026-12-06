#if TCA
import ComposableArchitecture
@testable import StateCheckTCA

enum StoreEffectFixture {
    @ObservableState
    struct State: Equatable {
        var actions: [Action] = []
    }

    enum Action: String, Codable, Sendable {
        case start, response, finished, synchronize, checkpoint, unexpected

        var isExternal: Bool {
            switch self {
            case .response, .finished: false
            default: true
            }
        }
    }

    typealias Transition = (inout State, Action) -> StoreEffect<Action>

    static func transition(
        _ effect: @escaping (Action) -> StoreEffect<Action>
    ) -> Transition {
        { state, action in
            MainActor.preconditionIsolated()
            state.actions.append(action)
            return effect(action)
        }
    }

    @MainActor
    static func product(_ transition: @escaping Transition) -> Store<State, Action> {
        Store(initialState: State()) {
            Reduce { state, action in transition(&state, action).asEffect() }
        }
    }

    @MainActor
    final class Gate {
        private let arrival = AsyncStream<Void>.makeStream()
        private let release = AsyncStream<Void>.makeStream()

        func wait() async {
            arrival.continuation.finish()
            for await _ in release.stream {}
        }

        func waitForArrival() async {
            for await _ in arrival.stream {}
        }

        func open() { release.continuation.finish() }
    }

    static func chain(_ action: Action, first: Gate, second: Gate) -> StoreEffect<Action> {
        switch action {
        case .start:
            .run { send in
                MainActor.preconditionIsolated()
                await first.wait()
                send(.response)
            }
        case .response:
            .run { send in
                MainActor.preconditionIsolated()
                await second.wait()
                send(.finished)
            }
        default:
            .none
        }
    }
}

private enum IsolationDependencyKey: DependencyKey {
    static let liveValue: @Sendable () async throws -> Int = {
        preconditionFailure("Install a trial-local dependency before using it")
    }
}

extension DependencyValues {
    var isolationDependency: @Sendable () async throws -> Int {
        get { self[IsolationDependencyKey.self] }
        set { self[IsolationDependencyKey.self] = newValue }
    }
}
#endif
