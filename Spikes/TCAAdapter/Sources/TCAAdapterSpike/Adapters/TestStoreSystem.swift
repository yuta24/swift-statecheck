import ComposableArchitecture
import Foundation

/// A `TestStore`-based adapter.
///
/// `TestStore` is created with `exhaustivity = .off` so that its assertions are *suppressed*
/// instead of reported (see `TestStore.reportIssueHelper`), and `EffectTracker` supplies the
/// observation boundary. Note that `TestStore` forces `useMainSerialExecutor = true` for its
/// lifetime (a process-wide global).
@MainActor
public final class TestStoreSystem<Feature: Reducer>: SpikeTestSystem
where Feature.State: Equatable & Sendable, Feature.Action: Sendable {
  public typealias State = Feature.State
  public typealias Action = Feature.Action

  public let tracker: EffectTracker
  public private(set) var lastSettlement: Settlement = .quiescent

  private var store: TestStore<Feature.State, Feature.Action>
  private let initialState: Feature.State
  private let makeReducer: () -> Feature
  private let prepareDependencies: (inout DependencyValues) -> Void
  private let settleTimeout: Duration

  public init(
    initialState: Feature.State,
    tracker: EffectTracker = EffectTracker(),
    settleTimeout: Duration = .seconds(2),
    withDependencies prepareDependencies: @escaping (inout DependencyValues) -> Void = { _ in },
    reducer: @escaping () -> Feature
  ) {
    self.tracker = tracker
    self.initialState = initialState
    self.makeReducer = reducer
    self.prepareDependencies = prepareDependencies
    self.settleTimeout = settleTimeout
    self.store = Self.makeStore(
      initialState: initialState,
      tracker: tracker,
      prepareDependencies: prepareDependencies,
      reducer: reducer
    )
  }

  private static func makeStore(
    initialState: Feature.State,
    tracker: EffectTracker,
    prepareDependencies: @escaping (inout DependencyValues) -> Void,
    reducer: () -> Feature
  ) -> TestStore<Feature.State, Feature.Action> {
    // NOTE: `withDependencies:` is an *optional* closure parameter (implicitly escaping).
    let store = TestStore(
      initialState: initialState,
      reducer: { TrackedReducer(reducer(), tracker: tracker) },
      withDependencies: { dependencies in
        prepareDependencies(&dependencies)
      }
    )
    store.exhaustivity = .off
    return store
  }

  public func snapshot() async throws -> Feature.State {
    self.store.state
  }

  public func send(_ action: Feature.Action) async throws {
    _ = await self.store.send(action)
    let settlement = await self.settle()
    if case .timedOut = settlement {
      throw SystemError.observationBoundaryNotReached(settlement)
    }
  }

  /// Sends an action and returns the raw `TestStoreTask` so that a test can cancel it.
  @discardableResult
  public func sendTask(_ action: Feature.Action) async -> TestStoreTask {
    await self.store.send(action)
  }

  /// Drains the actions that effects delivered and then waits for the tracker boundary.
  ///
  /// `TestStore` does **not** apply an effect's action to its public state when the action is
  /// received: `TestReducer._reduce` stores the post-action state in `receivedActions`
  /// (TestStore.swift:2370-2390) and only `skipReceivedActions` commits it
  /// (TestStore.swift:2097-2098). Without draining, `store.state` in a `TestStore`-based adapter
  /// lags behind the real reducer state forever, and the next `send` discards the queue
  /// (TestStore.swift:927).
  ///
  /// `skipReceivedActions(strict: false)` is used because `strict: true` reports an issue when the
  /// queue is empty; with `exhaustivity == .off(showSkippedAssertions: false)` the remaining
  /// reports are suppressed by `reportIssueHelper`.
  @discardableResult
  public func settle() async -> Settlement {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: self.settleTimeout)
    var iterations = 0
    while true {
      iterations += 1
      let versionBefore = self.tracker.version
      await self.store.skipReceivedActions(strict: false)

      let remaining = clock.now.duration(to: deadline)
      if remaining <= .zero {
        self.lastSettlement = .timedOut(
          inFlight: self.tracker.inFlightEffects.map(\.sourceAction),
          labels: self.tracker.controlledWaits.map(\.label)
        )
        return self.lastSettlement
      }

      let settlement = await self.tracker.settle(timeout: remaining)
      self.lastSettlement = settlement

      if settlement.isTimedOut { return settlement }
      if self.tracker.version == versionBefore { return settlement }
      if iterations >= 64 {
        // Do not claim a boundary we did not reach: report the budget as exhausted instead.
        self.lastSettlement = .timedOut(
          inFlight: self.tracker.inFlightEffects.map(\.sourceAction),
          labels: self.tracker.controlledWaits.map(\.label)
        )
        return self.lastSettlement
      }
    }
  }

  /// `TestStore.finish()` is the only public "wait for all in-flight effects" API. It reports an
  /// issue on timeout, which is why the raw call is *not* used inside `send`.
  public func finish(timeout: Duration? = nil) async {
    await self.store.finish(timeout: timeout)
  }

  public func reset() async throws {
    self.store = Self.makeStore(
      initialState: self.initialState,
      tracker: self.tracker,
      prepareDependencies: self.prepareDependencies,
      reducer: self.makeReducer
    )
    self.lastSettlement = await self.tracker.settle(timeout: self.settleTimeout)
  }}
