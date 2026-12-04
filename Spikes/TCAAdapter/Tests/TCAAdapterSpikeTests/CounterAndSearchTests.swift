import ComposableArchitecture
import Testing

@testable import TCAAdapterSpike

// MARK: - Counter: detection-power fixture for the `positive-quantity` invariant

@MainActor
@Suite("Counter invariant (Store-based adapter)")
struct CounterInvariantTests {
  @Test("buggy counter violates the invariant")
  func buggyCounterViolatesInvariant() async throws {
    let system = StoreSystem(initialState: CounterFeature.State(quantity: 1)) {
      CounterFeature(mode: .buggy)
    }
    try await system.send(.decrement)
    let state = try await system.snapshot()
    #expect(state.quantity == 0)
    #expect(CounterFeature.positiveQuantityInvariant.check(state) == false)
  }

  @Test("buggy counter: .add(-1) also violates the invariant")
  func buggyCounterAddViolatesInvariant() async throws {
    let system = StoreSystem(initialState: CounterFeature.State(quantity: 1)) {
      CounterFeature(mode: .buggy)
    }
    try await system.send(.add(-1))
    let state = try await system.snapshot()
    #expect(CounterFeature.positiveQuantityInvariant.check(state) == false)
  }

  @Test("correct counter holds the invariant for every observation")
  func correctCounterHoldsInvariant() async throws {
    let system = StoreSystem(initialState: CounterFeature.State(quantity: 1)) {
      CounterFeature(mode: .correct)
    }
    let actions: [CounterFeature.Action] = [
      .decrement, .decrement, .add(-5), .increment, .add(3), .decrement,
    ]
    var observations: [Int] = []
    for action in actions {
      try await system.send(action)
      let state = try await system.snapshot()
      observations.append(state.quantity)
      #expect(CounterFeature.positiveQuantityInvariant.check(state), "action: \(action)")
    }
    #expect(observations == [1, 1, 1, 2, 5, 4])
  }

  @Test("a pure action returns to quiescence without in-flight effects")
  func pureActionIsQuiescent() async throws {
    let tracker = EffectTracker()
    let system = StoreSystem(initialState: CounterFeature.State(), tracker: tracker) {
      CounterFeature(mode: .correct)
    }
    try await system.send(.increment)
    #expect(system.lastSettlement == .quiescent)
    #expect(tracker.inFlightEffects.isEmpty)
    // `.increment` returns `.none`; the end marker still runs, which is the documented cost of
    // tracking `.none` effects through `Effect.concatenate`.
    #expect(tracker.endedEffects.count == 1)
  }
}

// MARK: - Search: stale response (completion order B then A)

@MainActor
struct SearchHarness {
  let tracker: EffectTracker
  let client: ControlledSearchClient
  let system: StoreSystem<SearchFeature>

  init(mode: SearchFeature.Mode, isCancellationAware: Bool = true) {
    let tracker = EffectTracker()
    let client = ControlledSearchClient(
      tracker: tracker,
      isCancellationAware: isCancellationAware
    )
    self.tracker = tracker
    self.client = client
    self.system = StoreSystem(
      initialState: SearchFeature.State(),
      tracker: tracker,
      settleTimeout: .seconds(2),
      withDependencies: { $0.searchClient = client.client }
    ) {
      SearchFeature(mode: mode)
    }
  }
}

@MainActor
@Suite("Search stale response")
struct SearchStaleResponseTests {
  @Test("buggy feature applies the stale response (B then A)")
  func buggyAppliesStaleResponse() async throws {
    let harness = SearchHarness(mode: .buggyStaleResponse)

    try await harness.system.send(.searchQueryChanged("A"))
    #expect(harness.system.lastSettlement.isBlockedOnControlled)
    #expect(harness.client.pendingQueries == ["A"])

    try await harness.system.send(.searchQueryChanged("B"))
    #expect(harness.client.pendingQueries == ["A", "B"])

    // Out-of-order completion: the older request finishes last.
    harness.client.resume("B", with: ["B-results"])
    await harness.system.settle()
    harness.client.resume("A", with: ["A-results"])
    await harness.system.settle()

    let state = try await harness.system.snapshot()
    #expect(state.query == "B")
    #expect(state.appliedQuery == "A")
    #expect(state.results == ["A-results"])
    #expect(SearchFeature.consistentResultsInvariant.check(state) == false)
  }

  @Test("guarded feature ignores the stale response")
  func guardedIgnoresStaleResponse() async throws {
    let harness = SearchHarness(mode: .guarded)

    try await harness.system.send(.searchQueryChanged("A"))
    try await harness.system.send(.searchQueryChanged("B"))

    harness.client.resume("B", with: ["B-results"])
    await harness.system.settle()
    harness.client.resume("A", with: ["A-results"])
    await harness.system.settle()

    let state = try await harness.system.snapshot()
    #expect(state.query == "B")
    #expect(state.appliedQuery == "B")
    #expect(state.results == ["B-results"])
    #expect(SearchFeature.consistentResultsInvariant.check(state))
  }

  @Test("cancelInFlight feature cancels the older search and stays consistent")
  func cancelInFlightStaysConsistent() async throws {
    let harness = SearchHarness(mode: .cancelInFlight)

    try await harness.system.send(.searchQueryChanged("A"))
    #expect(harness.client.pendingQueries == ["A"])

    try await harness.system.send(.searchQueryChanged("B"))
    // The A request must have been cancelled by `.cancellable(cancelInFlight: true)`.
    #expect(harness.client.pendingQueries == ["B"])
    #expect(harness.client.cancelledQueries.contains("A"))

    harness.client.resume("B", with: ["B-results"])
    await harness.system.settle()

    let state = try await harness.system.snapshot()
    #expect(state.query == "B")
    #expect(state.appliedQuery == "B")
    #expect(SearchFeature.consistentResultsInvariant.check(state))
    #expect(harness.tracker.inFlightEffects.isEmpty)
  }

  @Test("internal response actions are excluded from the explorable action set")
  func internalActionIsNotExplorable() {
    let explorable = SearchFeature.externalActions
    #expect(explorable.allSatisfy { action in
      if case .searchResponse = action { return false }
      return true
    })
    #expect(SearchFeature.Action.isExternal(.searchQueryChanged("x")))
    #expect(SearchFeature.Action.isExternal(.searchResponse(query: "x", results: [])) == false)
  }

  @Test("actions produced by effects are observable through the reducer wrapper")
  func observesEffectProducedActions() async throws {
    let harness = SearchHarness(mode: .guarded)
    try await harness.system.send(.searchQueryChanged("A"))
    harness.client.resume("A", with: ["A-results"])
    await harness.system.settle()

    // `.searchResponse` was never sent by the test, yet it is visible: every action passes through
    // `Reducer._reduce`, so a reducer wrapper is a public-API action hook. The origin (store vs
    // effect) is *not* exposed, which is why the external/internal split must be declared.
    #expect(harness.tracker.observedActions.contains { $0.contains("searchResponse") })
    #expect(harness.tracker.observedActions.first?.contains("searchQueryChanged") == true)
  }
}
