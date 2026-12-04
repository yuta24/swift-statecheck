struct SearchResult: Codable, Equatable, Sendable {
    let query: String
    let text: String
}

struct SearchState: Codable, Equatable {
    var query = ""
    var isLoading = false
    var result: SearchResult?

    var displayedResult: SearchResult? {
        isLoading ? nil : result
    }
}

enum SearchVariant: String {
    case buggy
    case fixed
}

private enum SearchAction {
    case queryChanged(String)
    case response(SearchResult)
    case requestFailed(query: String)
}

@MainActor
final class SearchSystem {
    typealias Runtime = SimulationRuntime<String, SearchResult>
    typealias Dependency = @MainActor (Runtime, String) async throws -> SearchResult

    let runtime = Runtime()
    private let store: Store<SearchState, SearchAction, String, SearchResult>
    private var effects: [EffectHandle] = []

    init(
        _ variant: SearchVariant,
        search: @escaping Dependency = { try await $0.request("search", input: $1) }
    ) {
        let runtime = runtime
        store = Store(initialState: SearchState(), runtime: runtime) { state, action in
            switch action {
            case let .queryChanged(query):
                state.query = query
                state.isLoading = true
                state.result = nil
                return .run { send in
                    do {
                        let result = try await search(runtime, query)
                        try Task.checkCancellation()
                        send(.response(result))
                    } catch is CancellationError {
                        return
                    } catch {
                        send(.requestFailed(query: query))
                    }
                }
            case let .response(result):
                if variant == .buggy || result.query == state.query {
                    state.result = result
                }
                if result.query == state.query {
                    state.isLoading = false
                }
                return .none
            case let .requestFailed(query):
                if query == state.query {
                    state.result = nil
                    state.isLoading = false
                }
                return .none
            }
        }
    }

    var state: SearchState { store.state }

    func changeQuery(_ query: String) {
        if let effect = store.send(.queryChanged(query)) {
            effects.append(effect)
        }
    }

    func finish(waitForEffects: Bool) async {
        for effect in effects { runtime.cancel(effect.id) }
        if waitForEffects {
            for effect in effects { await effect.value }
        }
    }
}
