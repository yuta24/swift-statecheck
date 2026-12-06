import ComposableArchitecture

/// T11 の未検証の形 (a)。Optional の子を持つ親を `ifLet` で合成する最小の fixture。
///
/// 親の遷移は親ローカルの分だけを持ち、子の遷移は `Child.transition` が持つ。TCA の
/// `ifLet` は子を先に reduce し、そのあと親ローカルの reduce を呼ぶ（この順序が
/// 記録に現れる）。
package enum IfLetFeature {
    package enum Child {
        @ObservableState
        package struct State: Equatable, Sendable {
            package var steps = 0

            package init() {}
        }

        package enum Action: Equatable, Sendable {
            case start, response

            package var isExternal: Bool { self == .start }
        }

        package enum Command { case none, respond }

        package static func transition(_ state: inout State, _ action: Action) -> Command {
            state.steps += 1
            switch action {
            case .start: return .respond
            case .response: return .none
            }
        }
    }

    @ObservableState
    package struct State: Equatable, Sendable {
        package var child: Child.State?
        package var events: [String] = []

        package init() {}
    }

    @CasePathable
    package enum Action: Equatable, Sendable {
        case toggle
        case child(Child.Action)

        package var isExternal: Bool {
            switch self {
            case .toggle: return true
            case .child(let action): return action.isExternal
            }
        }
    }

    /// 親ローカルの遷移だけ。子の状態は子の reduce の後に読む。
    package static func transition(_ state: inout State, _ action: Action) {
        switch action {
        case .toggle:
            if state.child == nil {
                state.child = Child.State()
                state.events.append("parent present")
            } else {
                state.child = nil
                state.events.append("parent dismiss")
            }
        case .child(.start):
            state.events.append("parent start, child steps=\(steps(state.child))")
        case .child(.response):
            state.events.append("parent response, child steps=\(steps(state.child))")
        }
    }

    package static func steps(_ child: Child.State?) -> String {
        child.map { "\($0.steps)" } ?? "nil"
    }
}
