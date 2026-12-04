struct SearchResult: Equatable, Sendable {
    let query: String
    let text: String
}

struct SearchState: Equatable {
    var query = ""
    var isLoading = false
    var result: SearchResult?
    var cancelledQueries: [String] = []

    var displayedResult: SearchResult? {
        isLoading ? nil : result
    }
}

enum SearchAction {
    case queryChanged(String)
    case response(SearchResult)
    case requestFailed(query: String)
    case requestCancelled(query: String)
}

enum SearchVariant {
    case acceptStale
    case matchQuery
    case cancelPrevious
}

typealias SearchDependency = @MainActor (String) async throws -> SearchResult

enum SearchCompletionOrder: CaseIterable, Sendable {
    case aThenB
    case bThenA

    var choices: [Int] {
        switch self {
        case .aThenB: [0, 0]
        case .bThenA: [1, 0]
        }
    }
}

struct SearchObservation: Equatable {
    enum Step: Equatable {
        case initial
        case queryChanged(String)
        case complete(RequestID, SearchResult)
    }

    let step: Step
    let state: SearchState
    let pending: [PendingRequest<String>]

    var violatesLatestQuery: Bool {
        guard let displayed = state.displayedResult else { return false }
        return displayed.query != state.query
    }
}

struct SearchRun: Equatable {
    let trace: [SearchObservation]

    var hasViolation: Bool { trace.contains(where: \.violatesLatestQuery) }
}

enum SearchRunError: Error {
    case notQuiescent(QuiescenceDiagnostics)
    case unavailableChoice(Int)
}

@MainActor
func makeSearchStore(
    runtime: SimulationRuntime<String, SearchResult>,
    variant: SearchVariant,
    search: @escaping SearchDependency
) -> Store<SearchState, SearchAction, String, SearchResult> {
    Store(initialState: SearchState(), runtime: runtime) { state, action in
        switch action {
        case let .queryChanged(query):
            state.query = query
            state.isLoading = true
            state.result = nil
            let operation: Effect<SearchAction>.Operation = { send in
                do {
                    let result = try await search(query)
                    try Task.checkCancellation()
                    send(.response(result))
                } catch is CancellationError {
                    send(.requestCancelled(query: query))
                } catch {
                    send(.requestFailed(query: query))
                }
            }
            return variant == .cancelPrevious ? .replace(operation) : .run(operation)
        case let .response(result):
            if variant != .matchQuery || result.query == state.query {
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
        case let .requestCancelled(query):
            state.cancelledQueries.append(query)
            return .none
        }
    }
}

@MainActor
func runSearch(acceptStale: Bool, order: SearchCompletionOrder) async throws -> SearchRun {
    let runtime = SimulationRuntime<String, SearchResult>()
    let store = makeSearchStore(runtime: runtime, variant: acceptStale ? .acceptStale : .matchQuery) { query in
        try await runtime.request("search", input: query)
    }

    func observe(_ step: SearchObservation.Step) async throws -> SearchObservation {
        if case let .notQuiescent(diagnostics) = await runtime.waitForQuiescence(budget: .seconds(2)) {
            throw SearchRunError.notQuiescent(diagnostics)
        }
        return SearchObservation(step: step, state: store.state, pending: runtime.pendingRequests)
    }

    var trace: [SearchObservation] = []
    var tasks: [EffectHandle] = []
    do {
        trace.append(try await observe(.initial))
        for query in ["a", "ab"] {
            if let task = store.send(.queryChanged(query)) {
                tasks.append(task)
            }
            trace.append(try await observe(.queryChanged(query)))
        }
        for choice in order.choices {
            let pending = runtime.pendingRequests
            guard pending.indices.contains(choice) else { throw SearchRunError.unavailableChoice(choice) }
            let request = pending[choice]
            let response = SearchResult(query: request.input, text: "Results for \(request.input)")
            guard runtime.complete(request.id, .success(response)) else {
                throw SearchRunError.unavailableChoice(choice)
            }
            trace.append(try await observe(.complete(request.id, response)))
        }
        return SearchRun(trace: trace)
    } catch {
        for task in tasks { runtime.cancel(task.id) }
        for task in tasks { await task.value }
        throw error
    }
}
