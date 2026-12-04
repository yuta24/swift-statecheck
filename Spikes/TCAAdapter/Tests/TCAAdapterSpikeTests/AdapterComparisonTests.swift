import ComposableArchitecture
import Testing

@testable import TCAAdapterSpike

// MARK: - TestStore-based adapter

@MainActor
@Suite("TestStore-based adapter", .serialized)
struct TestStoreAdapterTests {
  @Test("TestStore adapter reaches the same verdict as the Store adapter (buggy search)")
  func testStoreDetectsStaleResponse() async throws {
    let tracker = EffectTracker()
    let client = ControlledSearchClient(tracker: tracker)
    let system = TestStoreSystem(
      initialState: SearchFeature.State(),
      tracker: tracker,
      withDependencies: { $0.searchClient = client.client }
    ) {
      SearchFeature(mode: .buggyStaleResponse)
    }

    try await system.send(.searchQueryChanged("A"))
    #expect(client.pendingQueries == ["A"])
    try await system.send(.searchQueryChanged("B"))

    client.resume("B", with: ["B-results"])
    await system.settle()
    client.resume("A", with: ["A-results"])
    await system.settle()

    let state = try await system.snapshot()
    #expect(state.query == "B")
    #expect(state.appliedQuery == "A")
    #expect(SearchFeature.consistentResultsInvariant.check(state) == false)
  }

  @Test("TestStore adapter: guarded search stays consistent")
  func testStoreGuardedIsConsistent() async throws {
    let tracker = EffectTracker()
    let client = ControlledSearchClient(tracker: tracker)
    let system = TestStoreSystem(
      initialState: SearchFeature.State(),
      tracker: tracker,
      withDependencies: { $0.searchClient = client.client }
    ) {
      SearchFeature(mode: .guarded)
    }

    try await system.send(.searchQueryChanged("A"))
    try await system.send(.searchQueryChanged("B"))
    client.resume("B", with: ["B-results"])
    await system.settle()
    client.resume("A", with: ["A-results"])
    await system.settle()

    let state = try await system.snapshot()
    #expect(state.appliedQuery == "B")
    #expect(SearchFeature.consistentResultsInvariant.check(state))
  }

  @Test("TestStore adapter: counter fixture")
  func testStoreCounter() async throws {
    let system = TestStoreSystem(initialState: CounterFeature.State(quantity: 1)) {
      CounterFeature(mode: .buggy)
    }
    try await system.send(.decrement)
    let state = try await system.snapshot()
    #expect(CounterFeature.positiveQuantityInvariant.check(state) == false)
  }

  @Test("TestStore adapter: TestStoreTask.cancel() ends tracking as .cancelled")
  func testStoreTaskCancel() async throws {
    let tracker = EffectTracker()
    let system = TestStoreSystem(initialState: LongRunningFeature.State(), tracker: tracker) {
      LongRunningFeature()
    }
    let task = await system.sendTask(.start)
    #expect(tracker.inFlightEffects.count == 1)

    let blocked = await tracker.settle(timeout: .milliseconds(150))
    #expect(blocked.isTimedOut)

    // NOTE: `TestStoreTask.cancel()` is `async` and *awaits* the effect graph
    // (TestStore.swift:2277-2280), unlike `StoreTask.cancel()` which only cancels.
    await task.cancel()
    let after = await tracker.settle(timeout: .seconds(2))
    #expect(after == .quiescent)
    #expect(tracker.endedEffects.last?.end == .cancelled)
  }
}

// MARK: - Issue reporting: suppression instead of collection

@MainActor
@Suite("TestStore issue reporting", .serialized)
struct TestStoreIssueReportingTests {
  @Test("exhaustivity = .off suppresses an unasserted state change")
  func offSuppressesUnassertedChange() async {
    let store = TestStore(initialState: 0) {
      Reduce<Int, Void> { state, _ in
        state += 1
        return .none
      }
    }
    store.exhaustivity = .off
    // No `assert` closure at all. With `.on` this reports "State was not expected to change, but a
    // change occurred"; with `.off(showSkippedAssertions: false)` `reportIssueHelper` drops it
    // (TestStore.swift:2199-2219).
    await store.send(())
    #expect(store.state == 1)
  }

  @Test("exhaustivity = .off does NOT suppress an explicit mismatched assertion")
  func offDoesNotSuppressExplicitAssertion() async {
    // Recorded as a known issue: TCA re-enters `expectationFailure` with exhaustivity forced to
    // `.on` when an *explicit* `assert` closure disagrees with the actual state
    // (TestStore.swift:1119-1124), so `.off` cannot be used as "collect everything, report
    // nothing". This is why the PoC's oracle does not rely on TestStore assertions.
    await withKnownIssue("explicit assert mismatch is always reported", isIntermittent: false) {
      let store = TestStore(initialState: 0) {
        Reduce<Int, Void> { state, _ in
          state += 1
          return .none
        }
      }
      store.exhaustivity = .off
      await store.send(()) { $0 = 999 }
    }
  }

  @Test("exhaustivity = .off suppresses the deinit in-flight-effect report")
  func offSuppressesInFlightReport() async {
    let tracker = EffectTracker()
    let client = ControlledSearchClient(tracker: tracker)
    do {
      let store = TestStore(
        initialState: SearchFeature.State(),
        reducer: { TrackedReducer(SearchFeature(mode: .guarded), tracker: tracker) },
        withDependencies: { $0.searchClient = client.client }
      )
      store.exhaustivity = .off
      // An effect is left in flight when the store is deallocated below. With `.on`, TestStore's
      // `deinit` would report "An effect returned for this action is still running".
      await store.send(.searchQueryChanged("A"))
      #expect(tracker.inFlightEffects.count == 1)
    }
    client.cancelAll()
    _ = await tracker.settle(timeout: .seconds(2))
    #expect(tracker.inFlightEffects.isEmpty)
  }
}

// MARK: - Clock and dependency injection

@MainActor
@Suite("Clock and dependency injection", .serialized)
struct ClockAndDependencyTests {
  @Test("TestClock keeps the effect parked until the clock is advanced")
  func testClockControlsEffect() async throws {
    let clock = TestClock()
    let tracker = EffectTracker()
    let system = StoreSystem(
      initialState: LongRunningFeature.State(),
      tracker: tracker,
      settleTimeout: .milliseconds(200),
      withDependencies: { $0.continuousClock = clock }
    ) {
      LongRunningFeature()
    }

    system.sendTask(.startWithClock)
    // A virtual-clock sleep is NOT registered as a controlled wait, so the tracker cannot tell
    // "parked on virtual time" apart from "still running": it reports a timeout.
    let parked = await tracker.settle(timeout: .milliseconds(150))
    #expect(parked.isTimedOut)

    await clock.advance(by: .seconds(1))
    let after = await tracker.settle(timeout: .seconds(2))
    #expect(after == .quiescent)
    let state = try await system.snapshot()
    #expect(state.finished == 1)
  }

  @Test("withDependencies around Store creation injects the controlled client")
  func withDependenciesAroundStoreCreation() async throws {
    let tracker = EffectTracker()
    let client = ControlledSearchClient(tracker: tracker)
    try await withDependencies {
      $0.searchClient = client.client
    } operation: {
      // No `withDependencies:` argument on the Store initializer: the ambient dependency values
      // are captured when the Store is created.
      let system = StoreSystem(initialState: SearchFeature.State(), tracker: tracker) {
        SearchFeature(mode: .guarded)
      }
      try await system.send(.searchQueryChanged("A"))
      #expect(client.pendingQueries == ["A"])
      client.resume("A", with: ["A-results"])
      await system.settle()
      let state = try await system.snapshot()
      #expect(state.appliedQuery == "A")
    }
    client.cancelAll()
  }

  @Test("Store initializer withDependencies: overrides the ambient dependency")
  func storeInitializerDependencies() async throws {
    let tracker = EffectTracker()
    let ambient = ControlledSearchClient(tracker: tracker)
    let override = ControlledSearchClient(tracker: tracker)
    try await withDependencies {
      $0.searchClient = ambient.client
    } operation: {
      let system = StoreSystem(
        initialState: SearchFeature.State(),
        tracker: tracker,
        withDependencies: { $0.searchClient = override.client }
      ) {
        SearchFeature(mode: .guarded)
      }
      try await system.send(.searchQueryChanged("A"))
      #expect(override.pendingQueries == ["A"])
      #expect(ambient.pendingQueries.isEmpty)
      override.cancelAll()
      await system.settle()
    }
    ambient.cancelAll()
  }
}
