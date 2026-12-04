import ComposableArchitecture
import Testing

@testable import TCAAdapterSpike

// MARK: - Effect tracking: what the public-API wrapper can and cannot observe

@MainActor
@Suite("Effect tracking")
struct EffectTrackingTests {
  @Test("start is registered synchronously when the reducer returns the effect")
  func startIsSynchronous() async throws {
    let tracker = EffectTracker()
    let system = StoreSystem(initialState: LongRunningFeature.State(), tracker: tracker) {
      LongRunningFeature()
    }
    system.sendTask(.start)
    // No `await` between `send` and this read: the start marker must already be visible.
    #expect(tracker.inFlightEffects.count == 1)
    #expect(tracker.inFlightEffects.first?.sourceAction.contains("start") == true)
  }

  @Test("cancelling StoreTask ends tracking as .cancelled (cancellation-aware effect)")
  func cancelStoreTaskEndsTracking() async throws {
    let tracker = EffectTracker()
    let system = StoreSystem(initialState: LongRunningFeature.State(), tracker: tracker) {
      LongRunningFeature()
    }
    let task = system.sendTask(.start)

    // A sleeping effect is not parked at a controlled point, so the boundary is not reachable
    // without cancelling it: this must be reported as a timeout, not as "no violation".
    let before = await tracker.settle(timeout: .milliseconds(150))
    #expect(before.isTimedOut)
    #expect(tracker.inFlightEffects.count == 1)

    task.cancel()
    let after = await tracker.settle(timeout: .seconds(2))
    #expect(after == .quiescent)
    #expect(tracker.inFlightEffects.isEmpty)
    #expect(tracker.endedEffects.count == 1)
    #expect(tracker.endedEffects.first?.end == .cancelled)
  }

  @Test("cancelling an effect parked on a non-cancellation-aware continuation leaks the marker")
  func cancelOfParkedContinuationLeaksMarker() async throws {
    let tracker = EffectTracker()
    let client = ControlledSearchClient(tracker: tracker, isCancellationAware: false)
    let system = StoreSystem(
      initialState: SearchFeature.State(),
      tracker: tracker,
      settleTimeout: .milliseconds(200),
      withDependencies: { $0.searchClient = client.client }
    ) {
      SearchFeature(mode: .guarded)
    }
    let task = system.sendTask(.searchQueryChanged("A"))
    let blocked = await tracker.settle(timeout: .seconds(1))
    #expect(blocked.isBlockedOnControlled)

    task.cancel()
    // The dependency ignores cancellation, so the `concatenate` end marker can never run and the
    // effect stays "in flight" from the tracker's point of view. This is the documented limit.
    let after = await tracker.settle(timeout: .milliseconds(200))
    #expect(after.isBlockedOnControlled)
    #expect(tracker.inFlightEffects.count == 1)

    // Clean up so the test cannot hang.
    client.cancelAll()
    let cleaned = await tracker.settle(timeout: .seconds(2))
    #expect(cleaned == .quiescent)
  }

  @Test("releasing the store cancels its effects")
  func releasingStoreCancelsEffects() async throws {
    let tracker = EffectTracker()
    var system: StoreSystem<LongRunningFeature>? = StoreSystem(
      initialState: LongRunningFeature.State(),
      tracker: tracker
    ) {
      LongRunningFeature()
    }
    system?.sendTask(.start)
    let before = await tracker.settle(timeout: .milliseconds(150))
    #expect(before.isTimedOut)

    system = nil  // releases Store -> core -> effectCancellables -> AnyCancellable.cancel()
    let after = await tracker.settle(timeout: .seconds(2))
    #expect(after == .quiescent)
    #expect(tracker.endedEffects.count == 1)
  }

  @Test("Effect.cancel(id:) ends tracking, but end kind is not 'cancelled'")
  func effectCancelIDEndsTracking() async throws {
    let tracker = EffectTracker()
    let system = StoreSystem(initialState: LongRunningFeature.State(), tracker: tracker) {
      LongRunningFeature()
    }
    system.sendTask(.startCancellable)
    // `.cancellable` wraps the operation in `withTaskCancellation`, which awaits an inner Task.
    let before = await tracker.settle(timeout: .milliseconds(150))
    #expect(before.isTimedOut)
    #expect(tracker.inFlightEffects.count == 1)

    try await system.send(.cancelInFlight)
    let after = await tracker.settle(timeout: .seconds(2))
    #expect(after == .quiescent)
    #expect(tracker.endedEffects.count == 2)
    // Recorded, not asserted: `.cancel(id:)` cancels the *inner* task, so the effect task itself is
    // not cancelled and `Task.isCancelled` inside the end marker is false.
    #expect(tracker.endedEffects.last?.end == .completed)
  }

  @Test("StoreTask.finish() is a second observation primitive with its own limit")
  func storeTaskFinishAsBoundary() async throws {
    // Fast effect: `finish()` completes.
    let fast = StoreSystem(initialState: CounterFeature.State()) { CounterFeature(mode: .correct) }
    let finished = await fast.sendAwaitingStoreTask(.increment, timeout: .seconds(1))
    #expect(finished)

    // Parked effect: `finish()` never returns, so the budget is exhausted.
    let tracker = EffectTracker()
    let client = ControlledSearchClient(tracker: tracker)
    let parked = StoreSystem(
      initialState: SearchFeature.State(),
      tracker: tracker,
      withDependencies: { $0.searchClient = client.client }
    ) {
      SearchFeature(mode: .guarded)
    }
    let didFinish = await parked.sendAwaitingStoreTask(
      .searchQueryChanged("A"),
      timeout: .milliseconds(200)
    )
    #expect(didFinish == false)
    client.cancelAll()
    _ = await tracker.settle(timeout: .seconds(2))
  }

  @Test("effects of a body-based (composed) reducer are tracked at the root")
  func composedReducerEffectsAreTracked() async throws {
    // `TrackedReducer._reduce` delegates to `Base._reduce`. For a reducer defined by its `body`
    // (like `ComposedBelow`), that is the `extension Reducer where Body: Reducer` implementation,
    // so wrapping works even though the wrapper itself has `Body == Never`.
    let tracker = EffectTracker()
    let client = ControlledSearchClient(tracker: tracker)
    let system = StoreSystem(
      initialState: SearchFeature.State(),
      tracker: tracker,
      withDependencies: { $0.searchClient = client.client }
    ) {
      ComposedBelow()
    }
    try await system.send(.searchQueryChanged("A"))
    #expect(system.lastSettlement.isBlockedOnControlled)
    #expect(tracker.inFlightEffects.count == 1)
    #expect(tracker.observedActions.first?.contains("searchQueryChanged") == true)

    client.resume("A", with: ["A-results"])
    let boundary = await system.settle()
    #expect(boundary == .quiescent)
    let state = try await system.snapshot()
    #expect(state.appliedQuery == "A")
  }

  @Test("settle() reports a timeout instead of claiming quiescence")
  func timeoutIsNotQuiescence() async throws {
    let tracker = EffectTracker()
    let system = StoreSystem(
      initialState: LongRunningFeature.State(),
      tracker: tracker,
      settleTimeout: .milliseconds(150)
    ) {
      LongRunningFeature()
    }
    system.sendTask(.startCancellable)
    do {
      // `.startCancellable` replaces the in-flight timer (cancelInFlight) and parks again, so the
      // boundary is never reached within the budget.
      try await system.send(.startCancellable)
      Issue.record("expected observationBoundaryNotReached")
    } catch let error as SystemError {
      guard case .observationBoundaryNotReached(let settlement) = error else {
        Issue.record("unexpected error: \(error)")
        return
      }
      #expect(settlement.isTimedOut)
    }
    try await system.send(.cancelInFlight)
    #expect(await tracker.settle(timeout: .seconds(2)) == .quiescent)
  }
}

/// A reducer defined only by its `body` (no `_reduce` override), used to check that `TrackedReducer`
/// composes over body-based reducers.
struct ComposedBelow: Reducer {
  typealias State = SearchFeature.State
  typealias Action = SearchFeature.Action

  var body: some ReducerOf<Self> {
    SearchFeature(mode: .guarded)
  }
}
