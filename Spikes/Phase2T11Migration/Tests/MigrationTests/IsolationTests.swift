import ComposableArchitecture
import StateCheckTCA
import Testing

@MainActor
@Suite
struct IsolationTests {
    @Test func realStoreBridgesNonSendableStateAndClosure() async {
        let captured = Reference()
        let transition: (inout State, Action) -> MigrationEffect<Action> = { state, action in
            MainActor.preconditionIsolated()
            captured.count += 1
            return self.transition(&state, action)
        }
        let product = Store(initialState: State()) {
            Reduce { state, action in transition(&state, action).asEffect() }
        }
        let gate = TrialGate()
        let trial = Store(initialState: State()) {
            trialReducer(transition: transition, isExternal: { $0 != .response }, gate: gate)
        }

        await product.send(.forward).finish()
        await trial.send(.forward).finish()
        #expect(product.state.responses == 1)
        #expect(trial.state.responses == 1)

        let productTask = product.send(.start)
        let trialTask = trial.send(.start)
        #expect(gate.events == ["register 0"])
        await productTask.finish()
        await trialTask.finish()
        #expect(product.state.responses == 2)
        #expect(trial.state.responses == 2)
        #expect(captured.count == 8)
        #expect(gate.events == ["register 0", "start 0", "send 0", "end 0"])

        gate.isOpen = false
        await trial.send(.start).finish()
        #expect(captured.count == 8)
        #expect(trial.state.responses == 2)
        print("isolation: non-Sendable State and transition capture, .send/.run, MainActor preconditions, gate-before-transition")
    }

    @Test func externalFollowUpCanBeSplitIntoInternalResponse() async {
        let legacy = Store(initialState: State()) {
            Reduce<State, Action> { state, action in
                switch action {
                case .start: return .run { send in await send(.forward) }
                case .forward, .response:
                    state.responses += 1
                    return .none
                }
            }
        }
        let gate = TrialGate()
        let migrated = Store(initialState: State()) {
            trialReducer(transition: { (state: inout State, action: Action) -> MigrationEffect<Action> in
                switch action {
                case .start: return .init(.run { send in send(.response) })
                case .forward, .response:
                    state.responses += 1
                    return .init(.none)
                }
            }, isExternal: { $0 != .response }, gate: gate)
        }

        await legacy.send(.start).finish()
        await migrated.send(.start).finish()
        #expect(legacy.state.responses == 1)
        #expect(migrated.state.responses == 1)
        #expect(gate.events == ["register 0", "start 0", "send 0", "end 0"])
    }

    private nonisolated func transition(_ state: inout State, _ action: Action) -> MigrationEffect<Action> {
        switch action {
        case .start:
            return .init(.run { send in
                MainActor.preconditionIsolated()
                send(.response)
            })
        case .forward: return .init(.send(.response))
        case .response:
            state.responses += 1
            return .init(.none)
        }
    }

    final class Reference {
        var count = 0
    }

    @ObservableState
    struct State {
        var reference = Reference()
        var responses = 0
    }

    private enum Action: Sendable {
        case start, forward, response
    }
}
