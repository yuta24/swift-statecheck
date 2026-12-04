import ComposableArchitecture
import Foundation

/// A `Store`-based adapter.
///
/// - State is read with `store.state`, which requires `State: ObservableState` (the
///   `@ObservableState` macro). The alternative `store.withState { }` is deprecated in TCA 1.26.
/// - Actions are sent with `store.send(_:)`, which returns a `StoreTask`.
/// - Observation boundary: `EffectTracker.settle` (see `EffectTracker`).
@MainActor
public final class StoreSystem<Feature: Reducer>: SpikeTestSystem
where Feature.State: ObservableState & Sendable, Feature.Action: Sendable {
  public typealias State = Feature.State
  public typealias Action = Feature.Action

  public let tracker: EffectTracker
  public private(set) var lastSettlement: Settlement = .quiescent

  private var store: Store<Feature.State, Feature.Action>
  private let makeReducer: () -> Feature
  private let initialState: Feature.State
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
    self.makeReducer = reducer
    self.initialState = initialState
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
  ) -> Store<Feature.State, Feature.Action> {
    // NOTE: `withDependencies:` is an *optional* closure parameter, which Swift treats as
    // escaping, so `prepareDependencies` must be `@escaping` here.
    Store(initialState: initialState) {
      TrackedReducer(reducer(), tracker: tracker)
    } withDependencies: { dependencies in
      prepareDependencies(&dependencies)
    }
  }

  public func snapshot() async throws -> Feature.State {
    self.store.state
  }

  public func send(_ action: Feature.Action) async throws {
    _ = self.store.send(action)
    self.lastSettlement = await self.tracker.settle(timeout: self.settleTimeout)
    if case .timedOut = self.lastSettlement {
      throw SystemError.observationBoundaryNotReached(self.lastSettlement)
    }
  }

  /// Sends an action and returns the raw `StoreTask` so that a test can cancel it.
  @discardableResult
  public func sendTask(_ action: Feature.Action) -> StoreTask {
    self.store.send(action)
  }

  /// Waits for the next observation boundary (used after an external event such as resuming a
  /// controlled dependency).
  @discardableResult
  public func settle() async -> Settlement {
    self.lastSettlement = await self.tracker.settle(timeout: self.settleTimeout)
    return self.lastSettlement
  }

  /// Alternative observation primitive: `StoreTask.finish()` awaits the effect graph of one send.
  /// Returns `false` when the effect graph did not finish within `timeout`.
  public func sendAwaitingStoreTask(_ action: Feature.Action, timeout: Duration = .seconds(1)) async
    -> Bool
  {
    let task = self.store.send(action)
    let finished = await raceWithTimeout(timeout) {
      await task.finish()
      return true
    }
    self.lastSettlement = await self.tracker.settle(timeout: self.settleTimeout)
    return finished ?? false
  }

  /// Drops the current store (releasing it, which cancels its effects) and creates a fresh one.
  public func reset() async throws {
    self.store = Self.makeStore(
      initialState: self.initialState,
      tracker: self.tracker,
      prepareDependencies: self.prepareDependencies,
      reducer: self.makeReducer
    )
    self.lastSettlement = await self.tracker.settle(timeout: self.settleTimeout)
  }
}
