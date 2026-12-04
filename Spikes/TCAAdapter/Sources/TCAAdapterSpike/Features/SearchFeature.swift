import ComposableArchitecture

/// A search feature whose responses arrive asynchronously.
///
/// `.searchResponse` is an *internal* action: it is produced by an effect, never by the user.
@Reducer
public struct SearchFeature {
  public enum Mode: Sendable, Equatable {
    /// Applies every response, whatever the current query is (stale response bug).
    case buggyStaleResponse
    /// Applies a response only if it belongs to the current query.
    case guarded
    /// Cancels the in-flight search when the query changes (`.cancellable(id:cancelInFlight:)`).
    case cancelInFlight
  }

  @ObservableState
  public struct State: Equatable, Sendable {
    public var query: String = ""
    public var results: [String] = []
    /// The query whose results are currently displayed. `nil` means "no results applied yet".
    public var appliedQuery: String?
    public var status: String = "idle"

    public init() {}
  }

  public enum Action: Equatable, Sendable {
    /// User intent.
    case searchQueryChanged(String)
    /// Internal response produced by the search effect.
    case searchResponse(query: String, results: [String])
  }

  public enum CancelID: Hashable, Sendable { case search }

  let mode: Mode

  public init(mode: Mode = .guarded) {
    self.mode = mode
  }

  @Dependency(\.searchClient) var searchClient

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case let .searchQueryChanged(query):
        state.query = query
        guard !query.isEmpty else {
          state.results = []
          state.appliedQuery = nil
          state.status = "idle"
          return .none
        }
        state.status = "searching"
        let effect = Effect<Action>.run { [searchClient] send in
          let results = (try? await searchClient.search(query)) ?? []
          await send(.searchResponse(query: query, results: results))
        }
        switch self.mode {
        case .cancelInFlight:
          return effect.cancellable(id: CancelID.search, cancelInFlight: true)
        case .buggyStaleResponse, .guarded:
          return effect
        }

      case let .searchResponse(query, results):
        switch self.mode {
        case .buggyStaleResponse:
          state.results = results
          state.appliedQuery = query
          state.status = "idle"
        case .guarded, .cancelInFlight:
          guard query == state.query else { return .none }
          state.results = results
          state.appliedQuery = query
          state.status = "idle"
        }
        return .none
      }
    }
  }
}

extension SearchFeature {
  /// The displayed results must belong to the current query.
  public static let consistentResultsInvariant = Invariant<State>("results-match-query") { state in
    guard let appliedQuery = state.appliedQuery else { return true }
    return appliedQuery == state.query
  }

  /// Actions that an explorer is allowed to send. `.searchResponse` is internal.
  public static let externalActions: [Action] = [
    .searchQueryChanged("A"),
    .searchQueryChanged("B"),
    .searchQueryChanged(""),
  ]
}

extension SearchFeature.Action {
  /// A typed predicate instead of an ad-hoc allowlist. Generators should be built on this so that
  /// internal (effect-produced) actions cannot be generated (CONCEPT.md §7).
  public static func isExternal(_ action: Self) -> Bool {
    if case .searchResponse = action { return false }
    return true
  }
}
