import ComposableArchitecture

package struct SearchFeature: Reducer {
    package enum Variant: Sendable {
        case correct
        case appendsResults
    }

    @ObservableState
    package struct State: Equatable, Sendable {
        package var query = ""
        package var results: [String] = []
        package var appliedQuery: String?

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

    package struct Request: Sendable {
        let query: String
        let client: SearchClient

        package func response() async -> Action? {
            guard let results = try? await client.search(query) else { return nil }
            return .searchResponse(query: query, results: results)
        }
    }

    package enum Command {
        case none
        case search(Request)
    }

    private let variant: Variant
    @Dependency(\.searchClient) private var searchClient

    package init(variant: Variant = .correct) {
        self.variant = variant
    }

    package var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch transition(&state, action) {
            case .none:
                return .none
            case .search(let request):
                return .run { send in
                    if let response = await request.response() { await send(response) }
                }
            }
        }
    }

    package func transition(_ state: inout State, _ action: Action) -> Command {
        switch action {
        case .searchQueryChanged(let query):
            state.query = query
            guard !query.isEmpty else {
                state.results = []
                state.appliedQuery = nil
                return .none
            }
            return .search(Request(query: query, client: searchClient))

        case .searchResponse(let query, let results):
            guard query == state.query else { return .none }
            state.appliedQuery = query
            switch variant {
            case .correct:
                state.results = results
            case .appendsResults:
                state.results.append(contentsOf: results)
            }
            return .none
        }
    }
}
