import StateCheckCore

// `SyncSearch` fixture (DESIGN.md §4.6, §4.7): a synchronous model of the "stale search response
// overwrites a newer one" bug. The shrinking problem of the Phase 0 vertical slice came from the
// meaning of recorded choices shifting, not from the async runtime, so the same structure is
// built here with a plain reducer. Nothing asynchronous is verified.
//
// Rules (same display rule as the vertical slice's `Search.swift`):
// - `displayedResult = isLoading ? nil : result`: while waiting for a newer response nothing is
//   shown.
// - `queryChanged(q)`: `query = q`, `isLoading = true`, `result = nil`, `issuedCount += 1`, and
//   `(issuedCount, q)` is appended to `pending` (issue order).
// - Delivering a request removes it from `pending`. The buggy and query-matching variants
//   finish loading when the response query equals the current query. The ordinal-matching
//   variant finishes loading only for the latest issued request. Finishing loading stores the
//   successful result or clears the result on failure. The buggy variant also stores stale successes.
//
// Two specifications that do not share a matching rule (§4.6):
// - A `search.displayed-result-matches-query`: the displayed result's query equals `query`.
//   Minimal violation by the buggy reducer: 4 steps. `fixedByQuery` has the same blind spot as
//   the spec (re-issuing the same query) and is not detected by A.
// - B `search.displayed-result-is-latest`: the displayed result's ordinal equals `issuedCount`.
//   Minimal violation by the buggy reducer and by `fixedByQuery`: 3 steps. `fixedByOrdinal`
//   satisfies both.
//
// Two ways to pick the delivered request (§4.6):
// - indexed: `deliver(position:)` is a position in `pending`; its meaning depends on the state;
// - ordinal: `deliver(ordinal:)` names the request; the generator (PR-5b) makes one kind per
//   ordinal `deliver#1 … deliver#K`, enabled only while that ordinal is pending.

public struct SyncSearchRequest: Sendable, Hashable, Codable {
    public var ordinal: Int
    public var query: String

    public init(ordinal: Int, query: String) {
        self.ordinal = ordinal
        self.query = query
    }
}

public struct SyncSearchState: Sendable, Hashable, Codable {
    public var query: String
    public var isLoading: Bool
    public var result: SyncSearchRequest?
    /// Requests issued and not yet delivered, in issue order.
    public var pending: [SyncSearchRequest]
    public var issuedCount: Int

    public init(
        query: String = "",
        isLoading: Bool = false,
        result: SyncSearchRequest? = nil,
        pending: [SyncSearchRequest] = [],
        issuedCount: Int = 0
    ) {
        self.query = query
        self.isLoading = isLoading
        self.result = result
        self.pending = pending
        self.issuedCount = issuedCount
    }

    /// What the UI would show: nothing while waiting for a newer response.
    public var displayedResult: SyncSearchRequest? { isLoading ? nil : result }
}

public enum SyncSearchOutcome: String, Sendable, Hashable, Codable, CaseIterable {
    case success
    case failure
}

/// Delivery by position in `pending` (meaning depends on the state).
public enum SyncSearchIndexedAction: Sendable, Hashable, Codable {
    case queryChanged(String)
    case deliver(position: Int, outcome: SyncSearchOutcome)
}

/// Delivery by ordinal of the request (meaning is fixed, ordinals are re-assigned when an earlier
/// `queryChanged` is removed).
public enum SyncSearchOrdinalAction: Sendable, Hashable, Codable {
    case queryChanged(String)
    case deliver(ordinal: Int, outcome: SyncSearchOutcome)
}

public enum SyncSearch {
    public enum Variant: String, Sendable, Hashable, CaseIterable {
        /// Success always overwrites `result`.
        case buggy
        /// Overwrites only when the response query equals the current query (same blind spot as
        /// spec A: re-issuing the same query).
        case fixedByQuery
        /// Updates the result and loading state only for the latest issued request.
        case fixedByOrdinal
    }

    /// The fixed query catalog.
    public static let queries = ["a", "ab", "abc"]

    public static let initialState = SyncSearchState()

    // MARK: Reducers

    /// Issues a new request.
    static func queryChanged(_ query: String, in state: inout SyncSearchState) {
        state.query = query
        state.isLoading = true
        state.result = nil
        state.issuedCount += 1
        state.pending.append(SyncSearchRequest(ordinal: state.issuedCount, query: query))
    }

    /// Delivers `request`, which must be an element of `state.pending`.
    static func deliver(
        _ request: SyncSearchRequest, _ outcome: SyncSearchOutcome, in state: inout SyncSearchState, variant: Variant
    ) {
        state.pending.removeAll { $0.ordinal == request.ordinal }
        let finishesLoading = switch variant {
        case .buggy, .fixedByQuery: request.query == state.query
        case .fixedByOrdinal: request.ordinal == state.issuedCount
        }
        if finishesLoading { state.isLoading = false }
        switch outcome {
        case .success:
            if finishesLoading || variant == .buggy { state.result = request }
        case .failure:
            if finishesLoading { state.result = nil }
        }
    }

    /// Reducer for the indexed actions. A position outside `pending` is ignored.
    public static func indexedReducer(_ variant: Variant) -> @MainActor (inout SyncSearchState, SyncSearchIndexedAction) throws -> Void {
        { state, action in
            switch action {
            case let .queryChanged(query):
                queryChanged(query, in: &state)
            case let .deliver(position, outcome):
                guard state.pending.indices.contains(position) else { return }
                deliver(state.pending[position], outcome, in: &state, variant: variant)
            }
        }
    }

    /// Reducer for the ordinal actions. An ordinal that is not pending is ignored.
    public static func ordinalReducer(_ variant: Variant) -> @MainActor (inout SyncSearchState, SyncSearchOrdinalAction) throws -> Void {
        { state, action in
            switch action {
            case let .queryChanged(query):
                queryChanged(query, in: &state)
            case let .deliver(ordinal, outcome):
                guard let request = state.pending.first(where: { $0.ordinal == ordinal }) else { return }
                deliver(request, outcome, in: &state, variant: variant)
            }
        }
    }

    @MainActor
    public static func makeIndexedSystem(_ variant: Variant) -> ReducerSystem<SyncSearchState, SyncSearchIndexedAction> {
        ReducerSystem(initialState: initialState, reduce: indexedReducer(variant))
    }

    @MainActor
    public static func makeOrdinalSystem(_ variant: Variant) -> ReducerSystem<SyncSearchState, SyncSearchOrdinalAction> {
        ReducerSystem(initialState: initialState, reduce: ordinalReducer(variant))
    }

    // MARK: Specifications

    public static let displayedResultMatchesQueryID: SpecificationID = "search.displayed-result-matches-query"
    public static let displayedResultIsLatestID: SpecificationID = "search.displayed-result-is-latest"

    /// Spec A as its own specification (shrink quality is measured with A and B separately so
    /// the primary violation cannot change to the other one).
    public static func specificationA<Action>(_: Action.Type = Action.self) -> Specification<SyncSearchState, Action> {
        Specification {
            Invariant(displayedResultMatchesQueryID) { state in
                guard let shown = state.displayedResult else { return true }
                return shown.query == state.query
            }
        }
    }

    /// Spec B as its own specification.
    public static func specificationB<Action>(_: Action.Type = Action.self) -> Specification<SyncSearchState, Action> {
        Specification {
            Invariant(displayedResultIsLatestID) { state in
                guard let shown = state.displayedResult else { return true }
                return shown.ordinal == state.issuedCount
            }
        }
    }

    // MARK: Concrete traces of §4.6

    /// The 4-step minimal violation of spec A by the buggy reducer.
    public static let minimalTraceA: [SyncSearchOrdinalAction] = [
        .queryChanged("ab"), .queryChanged("a"),
        .deliver(ordinal: 2, outcome: .success), .deliver(ordinal: 1, outcome: .success),
    ]

    /// The same trace for the indexed encoding: after `ab`, `a` the pending positions are
    /// `[#1, #2]`; delivering `#2` leaves `[#1]`.
    public static let minimalIndexedTraceA: [SyncSearchIndexedAction] = [
        .queryChanged("ab"), .queryChanged("a"),
        .deliver(position: 1, outcome: .success), .deliver(position: 0, outcome: .success),
    ]

    /// The 3-step minimal violation of spec B (re-issued query) by the buggy reducer and by
    /// `fixedByQuery`.
    public static let minimalTraceB: [SyncSearchOrdinalAction] = [
        .queryChanged("a"), .queryChanged("a"), .deliver(ordinal: 1, outcome: .success),
    ]
}
