import ComposableArchitecture

package enum ParentFeature {
    @ObservableState
    package struct State {
        package var child = Child.State()
        package var events: [String] = []

        package init() {}
    }

    @CasePathable
    package enum Action: Sendable {
        case child(Child.Action)
        case checkpoint
    }

    package static func transition(_ state: inout State, _ action: Action) {
        MainActor.preconditionIsolated()
        switch action {
        case .child(.start):
            state.events.append("parent start, child steps=\(state.child.steps)")
        case .child(.response):
            state.events.append("parent response, child steps=\(state.child.steps)")
        case .checkpoint:
            state.events.append("parent checkpoint")
        }
    }

    package enum Child {
        @ObservableState
        package struct State {
            package var steps = 0
        }

        @CasePathable
        package enum Action: Sendable { case start, response }
        package enum Command { case none, respond }

        package static func transition(_ state: inout State, _ action: Action) -> Command {
            state.steps += 1
            switch action {
            case .start: return .respond
            case .response: return .none
            }
        }
    }
}
