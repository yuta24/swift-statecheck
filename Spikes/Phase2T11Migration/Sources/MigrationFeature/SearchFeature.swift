import ComposableArchitecture

package struct SearchFeature {
    package enum Mode: Sendable, Equatable {
        case buggyStaleResponse, guarded, cancelInFlight
    }

    @ObservableState
    package struct State: Equatable, Sendable {
        package var query: String = ""
        package var results: [String] = []
        package var appliedQuery: String?
        package var status: String = "idle"

        package init() {}
    }

    package enum Action: Equatable, Sendable {
        case searchQueryChanged(String)
        case searchResponse(query: String, results: [String])

        package var isExternal: Bool {
            if case .searchQueryChanged = self { return true }
            return false
        }
    }

    package enum CancelID: Hashable, Sendable { case search }

    package struct Request: Sendable {
        let query: String
        let client: SearchClient

        package func response() async -> Action {
            .searchResponse(query: query, results: (try? await client.search(query)) ?? [])
        }

        @MainActor package func run(send: (Action) -> Void) async {
            MainActor.preconditionIsolated()
            let response = await response()
            MainActor.preconditionIsolated()
            send(response)
        }
    }

    package enum Command {
        case none, search(Request), cancellable(Request)
    }

    let mode: Mode
    @Dependency(\.searchClient) var searchClient

    package init(mode: Mode) { self.mode = mode }

    package func transition(_ state: inout State, _ action: Action) -> Command {
        switch action {
        case .searchQueryChanged(let query):
            state.query = query
            guard !query.isEmpty else {
                state.results = []
                state.appliedQuery = nil
                state.status = "idle"
                return .none
            }
            state.status = "searching"
            let request = Request(query: query, client: searchClient)
            return mode == .cancelInFlight ? .cancellable(request) : .search(request)

        case .searchResponse(let query, let results):
            guard mode == .buggyStaleResponse || query == state.query else { return .none }
            state.results = results
            state.appliedQuery = query
            state.status = "idle"
            return .none
        }
    }
}
