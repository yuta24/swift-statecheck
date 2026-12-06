import ComposableArchitecture

/// T11 の未検証の形 (c)。1 つの Action から 2 本の有限の `.run` を作り、`.merge` で
/// 同時に走らせる最小の fixture。応答の到着順は決まらないので、比較側で並べ替える。
package struct MergeFeature {
    @ObservableState
    package struct State: Equatable, Sendable {
        package var applied: [String] = []
        package var status = "idle"

        package init() {}
    }

    package enum Action: Equatable, Sendable {
        case start
        case response(String)

        package var isExternal: Bool {
            switch self {
            case .start: return true
            case .response: return false
            }
        }
    }

    package struct Request: Sendable {
        let query: String
        let client: SearchClient

        package func response() async -> Action {
            let results = (try? await client.search(query)) ?? []
            return .response("\(query):\(results.joined(separator: ","))")
        }
    }

    package enum Command {
        case none
        case pair(Request, Request)
    }

    @Dependency(\.searchClient) var searchClient

    package init() {}

    package func transition(_ state: inout State, _ action: Action) -> Command {
        switch action {
        case .start:
            state.status = "running"
            return .pair(
                Request(query: "A", client: searchClient),
                Request(query: "B", client: searchClient)
            )
        case .response(let value):
            state.applied.append(value)
            state.status = "idle"
            return .none
        }
    }
}
