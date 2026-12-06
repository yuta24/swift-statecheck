import ComposableArchitecture

/// T11 の未検証の形 (b)。`IdentifiedArray` の子を `forEach` で合成する最小の fixture。
package enum RowListFeature {
    package enum Row {
        @ObservableState
        package struct State: Equatable, Identifiable, Sendable {
            package let id: Int
            package var steps = 0

            package init(id: Int) {
                self.id = id
            }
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
        package var rows: IdentifiedArrayOf<Row.State> = []
        package var events: [String] = []

        package init() {}
    }

    @CasePathable
    package enum Action: Equatable, Sendable {
        case rows(IdentifiedAction<Row.State.ID, Row.Action>)
        case add(id: Row.State.ID)
        case checkpoint

        package var isExternal: Bool {
            switch self {
            case .rows(.element(id: _, action: let action)): return action.isExternal
            case .add, .checkpoint: return true
            }
        }
    }

    /// 親ローカルの遷移だけ。要素の状態は要素の reduce の後に読む。
    package static func transition(_ state: inout State, _ action: Action) {
        switch action {
        case .add(let id):
            state.rows.append(Row.State(id: id))
        case .rows(.element(id: let id, action: .start)):
            state.events.append("parent row \(id) start, steps=\(steps(state.rows[id: id]))")
        case .rows(.element(id: let id, action: .response)):
            state.events.append("parent row \(id) response, steps=\(steps(state.rows[id: id]))")
        case .checkpoint:
            state.events.append("parent checkpoint")
        }
    }

    package static func steps(_ row: Row.State?) -> String {
        row.map { "\($0.steps)" } ?? "nil"
    }
}
