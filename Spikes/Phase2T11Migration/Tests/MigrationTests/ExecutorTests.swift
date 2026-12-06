import ComposableArchitecture
import Darwin
import StateCheckTCA
import Testing

@MainActor
@Suite
struct ExecutorTests {
    @ObservableState
    struct State {
        var responses = 0
    }

    private enum Action: Sendable {
        case start, response
    }

    @Test func nativeAndTypedRunPreserveDeliveryOrder() async {
        let nativeEvents = LockIsolated<[String]>([])
        let native = Store(initialState: State()) {
            Reduce<State, Action> { state, action in
                MainActor.preconditionIsolated()
                switch action {
                case .start:
                    mark("reduce", in: nativeEvents)
                    return .run { send in
                        mark("before await", in: nativeEvents)
                        await Task.yield()
                        mark("after await", in: nativeEvents)
                        await send(.response)
                    }
                case .response:
                    mark("response", in: nativeEvents)
                    state.responses += 1
                    return .none
                }
            }
        }

        let typedEvents = LockIsolated<[String]>([])
        let typed = Store(initialState: State()) {
            Reduce<State, Action> { state, action in
                MainActor.preconditionIsolated()
                let effect: MigrationEffect<Action>
                switch action {
                case .start:
                    mark("reduce", in: typedEvents)
                    effect = .init(.run { send in
                        MainActor.preconditionIsolated()
                        mark("before await", in: typedEvents)
                        await Task.yield()
                        MainActor.preconditionIsolated()
                        mark("after await", in: typedEvents)
                        send(.response)
                    })
                case .response:
                    mark("response", in: typedEvents)
                    state.responses += 1
                    effect = .init(.none)
                }
                return effect.asEffect()
            }
        }

        await native.send(.start).finish()
        await typed.send(.start).finish()

        #expect(native.state.responses == 1)
        #expect(typed.state.responses == 1)
        let expected = ["reduce", "before await", "after await", "response"]
        #expect(nativeEvents.value.map { String($0.prefix(while: { $0 != ":" })) } == expected)
        #expect(typedEvents.value.map { String($0.prefix(while: { $0 != ":" })) } == expected)
        print("T11 synchronous sections (main thread = 1): native \(nativeEvents.value), typed \(typedEvents.value)")
    }
}

private func mark(_ label: String, in events: LockIsolated<[String]>) {
    events.withValue { $0.append("\(label):\(pthread_main_np())") }
}
