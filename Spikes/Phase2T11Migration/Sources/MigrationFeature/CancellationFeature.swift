import ComposableArchitecture

/// T11 の未検証の形 (d)。走行中の Effect を Action からの明示的な `.cancel(id:)` で
/// 取り消す最小の fixture。TCA の `.cancel(id:)` は Effect の生成時点で取消を実行するので、
/// 製品側は raw Effect をクロージャの中で作る。
package struct CancellationFeature {
    @ObservableState
    package struct State: Equatable, Sendable {
        package var status = "idle"
        package var applied: [String] = []

        package init() {}
    }

    package enum Action: Equatable, Sendable {
        case start
        case cancel
        case response(String)

        package var isExternal: Bool {
            switch self {
            case .start, .cancel: return true
            case .response: return false
            }
        }
    }

    package enum CancelID: Hashable, Sendable { case work }

    package struct Work: Sendable {
        let query: String
        let client: SearchClient

        package func response() async -> Action {
            let results = (try? await client.search(query)) ?? []
            return .response("\(query):\(results.joined(separator: ","))")
        }
    }

    package enum Command {
        case none
        case work(Work)
        case cancel(CancelID)
    }

    @Dependency(\.searchClient) var searchClient

    package init() {}

    package func transition(_ state: inout State, _ action: Action) -> Command {
        switch action {
        case .start:
            state.status = "searching"
            return .work(Work(query: "A", client: searchClient))
        case .cancel:
            state.status = "cancelled"
            return .cancel(.work)
        case .response(let value):
            state.applied.append(value)
            state.status = "idle"
            return .none
        }
    }
}
