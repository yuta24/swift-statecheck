import ComposableArchitecture
import Foundation

/// Stable identifier for one "in-flight" effect observed by ``EffectTracker``.
public struct EffectID: Hashable, Sendable, CustomStringConvertible {
  public let rawValue: UInt64
  public var description: String { "effect#\(self.rawValue)" }
}

public enum EffectEnd: String, Sendable, Equatable {
  /// The wrapped effect returned normally.
  case completed
  /// The wrapped effect returned while its task was cancelled.
  case cancelled
}

public struct EffectRecord: Sendable, Equatable {
  public let id: EffectID
  public let sourceAction: String
  public init(id: EffectID, sourceAction: String) {
    self.id = id
    self.sourceAction = sourceAction
  }
}

public struct EndedEffect: Sendable, Equatable {
  public let id: EffectID
  public let sourceAction: String
  public let end: EffectEnd
}

/// A wait that a *controlled dependency* has parked, i.e. a point where the system is
/// deterministic and can be resumed from the outside.
public struct ControlledWait: Sendable, Equatable {
  public let id: UInt64
  public let label: String
}

/// The result of waiting for an observation boundary (CONCEPT.md §9 quiescence).
public enum Settlement: Sendable, Equatable {
  /// No tracked effect is in flight and no controlled dependency is parked.
  case quiescent
  /// At least one tracked effect is in flight and at least one controlled dependency is parked.
  /// (Approximation: without per-effect task locals we cannot attribute a parked wait to a
  /// specific effect, so "some effect is parked" is the strongest claim available.)
  case blockedOnControlled(inFlight: [String], labels: [String])
  /// The observation budget was exhausted before reaching a boundary.
  case timedOut(inFlight: [String], labels: [String])
}

extension Settlement {
  public var isTimedOut: Bool {
    if case .timedOut = self { return true }
    return false
  }

  public var isBlockedOnControlled: Bool {
    if case .blockedOnControlled = self { return true }
    return false
  }
}

public struct TrackerSnapshot: Sendable, Equatable {
  public var inFlight: [EffectRecord]
  public var ended: [EndedEffect]
  public var controlledWaits: [ControlledWait]
  /// Controlled waits that have been resumed but not yet consumed by the parked effect.
  public var pendingResumes: [UInt64]
  /// Every action that reached the wrapped reducer, in order. This includes actions sent by
  /// effects; the *origin* (store vs effect) is not part of TCA's public API.
  public var observedActions: [String]
}

/// Tracks the lifecycle of effects produced by a `Reducer` using only public TCA API.
///
/// Start is observed synchronously when the reducer returns the effect (so there is no race
/// between `Store.send` returning and the effect being registered). End is observed by appending a
/// marker `.run` effect through `Effect.concatenate(with:)`.
public final class EffectTracker: Sendable {
  struct InFlight: Sendable, Equatable {
    let id: EffectID
    let sourceAction: String
  }

  struct State: Sendable {
    var nextEffectID: UInt64 = 0
    var nextWaitID: UInt64 = 0
    var inFlight: [InFlight] = []
    var ended: [EndedEffect] = []
    var controlledWaits: [ControlledWait] = []
    var pendingResumes: Set<UInt64> = []
    var observedActions: [String] = []
    var version: UInt64 = 0
    var waiters: [UInt64: OneShotWaiter] = [:]
  }

  private let state = LockedBox(State())

  public init() {}

  // MARK: - Mutation

  private func mutate<R>(_ body: (inout State) -> R) -> R {
    var waiters: [OneShotWaiter] = []
    let result = self.state.withLock { state -> R in
      let result = body(&state)
      state.version &+= 1
      waiters = Array(state.waiters.values)
      state.waiters.removeAll()
      return result
    }
    for waiter in waiters { waiter.resume() }
    return result
  }

  // MARK: - Effect lifecycle

  /// Records an action that reached the wrapped reducer.
  public func recordAction(_ description: String) {
    self.mutate { state in
      state.observedActions.append(description)
    }
  }

  /// Registers an effect as in-flight. Called synchronously from the reducer wrapper.
  public func begin(sourceAction: String) -> EffectID {
    self.mutate { state in
      state.nextEffectID &+= 1
      let id = EffectID(rawValue: state.nextEffectID)
      state.inFlight.append(.init(id: id, sourceAction: sourceAction))
      return id
    }
  }

  public func end(_ id: EffectID, cancelled: Bool) {
    self.mutate { state in
      guard let index = state.inFlight.firstIndex(where: { $0.id == id }) else { return }
      let record = state.inFlight.remove(at: index)
      state.ended.append(
        .init(id: id, sourceAction: record.sourceAction, end: cancelled ? .cancelled : .completed)
      )
    }
  }

  // MARK: - Controlled dependency lifecycle

  public func beginControlledWait(_ label: String) -> UInt64 {
    self.mutate { state in
      state.nextWaitID &+= 1
      state.controlledWaits.append(.init(id: state.nextWaitID, label: label))
      return state.nextWaitID
    }
  }

  public func endControlledWait(_ id: UInt64) {
    self.mutate { state in
      state.controlledWaits.removeAll { $0.id == id }
    }
  }

  /// Marks a controlled wait as *resumed by the outside world* but not yet consumed by the effect
  /// that is parked on it.
  ///
  /// This closes the race that a plain wait-count heuristic cannot close: right after
  /// `resume()` the effect task has not run yet, so the wait count still balances the in-flight
  /// count and `settle` would wrongly report a boundary. The dependency calls `beginResume` at
  /// resume time and `endResume` once its `await` returns.
  public func beginResume(_ id: UInt64) {
    self.mutate { state in
      state.pendingResumes.insert(id)
    }
  }

  public func endResume(_ id: UInt64) {
    self.mutate { state in
      state.pendingResumes.remove(id)
    }
  }

  // MARK: - Observation

  public func snapshot() -> TrackerSnapshot {
    self.state.withLock { state in
      TrackerSnapshot(
        inFlight: state.inFlight.map { .init(id: $0.id, sourceAction: $0.sourceAction) },
        ended: state.ended,
        controlledWaits: state.controlledWaits,
        pendingResumes: state.pendingResumes.sorted(),
        observedActions: state.observedActions
      )
    }
  }

  public var inFlightEffects: [EffectRecord] { self.snapshot().inFlight }
  public var endedEffects: [EndedEffect] { self.snapshot().ended }
  public var controlledWaits: [ControlledWait] { self.snapshot().controlledWaits }
  public var pendingResumes: [UInt64] { self.snapshot().pendingResumes }
  public var observedActions: [String] { self.snapshot().observedActions }
  /// Monotonic mutation counter. Every tracker mutation bumps it, which lets an adapter detect
  /// "nothing changed while I drained and settled" without sleeping.
  public var version: UInt64 { self.state.withLock { $0.version } }
  public var isQuiescent: Bool {
    self.state.withLock {
      $0.inFlight.isEmpty && $0.controlledWaits.isEmpty && $0.pendingResumes.isEmpty
    }
  }

  /// Waits until the tracked system reaches an observation boundary, or until `timeout`.
  ///
  /// Boundary rules (see the report for the rationale and the limits):
  ///
  /// - `quiescent`: no tracked effect is in flight, no controlled wait is registered and no resume
  ///   is pending. Confirmed by a version-stable re-check after one `Task.yield()`.
  /// - `blockedOnControlled`: every in-flight effect is accounted for by a parked controlled wait
  ///   (`waits >= inFlight`). The per-effect *attribution* is unavailable (see report), so this is
  ///   a counting invariant, not a proof that effect X is parked at wait Y.
  /// - `timedOut`: the budget was exhausted. This is **not** "no violation".
  ///
  /// A pending resume always defers the boundary: between `resume()` and the parked `await`
  /// returning, the counts still balance but the effect has not processed the result yet.
  ///
  /// The `Task.yield()` re-check is a heuristic (it gives an unstructured child task one chance to
  /// register), never a synchronisation guarantee; the sleep is only a time budget.
  public func settle(timeout: Duration = .seconds(2)) async -> Settlement {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while true {
      let view = self.state.withLock { state in
        View(
          inFlight: state.inFlight.map(\.sourceAction),
          labels: state.controlledWaits.map(\.label),
          pendingResumes: state.pendingResumes.count,
          version: state.version
        )
      }

      if view.pendingResumes == 0 {
        if view.inFlight.isEmpty && view.labels.isEmpty {
          // Stability re-check (heuristic, documented above).
          await Task.yield()
          let stable = self.state.withLock { state in
            state.version == view.version
              && state.inFlight.isEmpty
              && state.pendingResumes.isEmpty
          }
          if stable { return .quiescent }
          continue
        }

        if view.labels.count >= view.inFlight.count {
          return .blockedOnControlled(inFlight: view.inFlight, labels: view.labels)
        }
      }

      let now = clock.now
      guard now < deadline else {
        return .timedOut(inFlight: view.inFlight, labels: view.labels)
      }
      _ = await self.waitForChange(after: view.version, timeout: now.duration(to: deadline))
    }
  }

  private struct View {
    let inFlight: [String]
    let labels: [String]
    let pendingResumes: Int
    let version: UInt64
  }

  /// Waits for the next mutation. Returns `true` if the state changed, `false` on timeout.
  public func waitForChange(after version: UInt64, timeout: Duration) async -> Bool {
    let waiter = OneShotWaiter()
    let waiterID = self.state.withLock { state -> UInt64? in
      if state.version != version { return nil }
      state.nextWaitID &+= 1
      state.waiters[state.nextWaitID] = waiter
      return state.nextWaitID
    }
    guard let waiterID else { return true }

    let timeoutTask = Task { [weak self] in
      try? await Task.sleep(for: timeout)
      guard !Task.isCancelled else { return }
      self?.resumeWaiter(waiterID)
    }
    defer { timeoutTask.cancel() }

    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      waiter.install(continuation)
    }
    _ = self.state.withLock { $0.waiters.removeValue(forKey: waiterID) }
    return self.state.withLock { $0.version != version }
  }

  private func resumeWaiter(_ id: UInt64) {
    let waiter = self.state.withLock { $0.waiters.removeValue(forKey: id) }
    waiter?.resume()
  }
}

extension EffectTracker {
  /// Wraps `effect` so that its start and end are recorded.
  ///
  /// The end marker is appended with `Effect.concatenate(with:)`, which runs the suffix after the
  /// prefix "completes or is cancelled" (see `Effect.swift`). Cancellation is reported through
  /// `Task.isCancelled` inside the marker.
  public func track<Action>(_ effect: Effect<Action>, sourceAction: String) -> Effect<Action> {
    let id = self.begin(sourceAction: sourceAction)
    let marker = Effect<Action>.run { _ in
      self.end(id, cancelled: Task.isCancelled)
    }
    return effect.concatenate(with: marker)
  }
}

/// A reducer wrapper that observes every effect the base reducer returns.
///
/// It implements the public protocol requirement `_reduce(into:action:)` (the entry point the
/// `Store` uses) and delegates to the base reducer. It does *not* use `@_spi` or internal API.
public struct TrackedReducer<Base: Reducer>: Reducer {
  public typealias State = Base.State
  public typealias Action = Base.Action
  public typealias Body = Never

  let base: Base
  let tracker: EffectTracker
  let describe: @Sendable (Base.Action) -> String

  public init(
    _ base: Base,
    tracker: EffectTracker,
    describe: @escaping @Sendable (Base.Action) -> String = { String(describing: $0) }
  ) {
    self.base = base
    self.tracker = tracker
    self.describe = describe
  }

  public func _reduce(into state: inout Base.State, action: Base.Action) -> Effect<Base.Action> {
    let description = self.describe(action)
    self.tracker.recordAction(description)
    let effect = self.base._reduce(into: &state, action: action)
    return self.tracker.track(effect, sourceAction: description)
  }
}
