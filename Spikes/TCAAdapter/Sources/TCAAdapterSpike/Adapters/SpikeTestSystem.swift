import ComposableArchitecture
import Foundation

/// Mirrors CONCEPT.md §5 `TestSystem` so that the TCA adapter can be compared against the
/// architecture-independent contract.
///
/// `State` is required to be `Sendable` here; whether that is compatible with TCA state is one of
/// the questions this PoC answers (see report).
@MainActor
public protocol SpikeTestSystem<State, Action> {
  associatedtype State: Sendable
  associatedtype Action: Sendable

  func snapshot() async throws -> State
  func send(_ action: Action) async throws
  func reset() async throws

  /// The observation hook. Not part of CONCEPT §5, but required for §9 quiescence.
  var tracker: EffectTracker { get }
  /// The boundary reached by the most recent `send`.
  var lastSettlement: Settlement { get }
}

public enum SystemError: Error, Equatable {
  case observationBoundaryNotReached(Settlement)
}

/// Races `operation` against a time budget.
///
/// Unstructured tasks plus a one-shot race box are used instead of a `TaskGroup` because a task
/// group awaits *all* children when its scope exits; a child that is stuck on a
/// non-cancellation-aware continuation would deadlock the timeout itself. Abandoning the racing
/// tasks is the intended behaviour of a timeout. The sleep is a budget, not a synchronisation
/// guarantee.
@MainActor
func raceWithTimeout<T: Sendable>(
  _ duration: Duration,
  operation: @escaping @MainActor () async -> T
) async -> T? {
  let race = RaceBox<T>()
  Task {
    race.resolve(await operation())
  }
  Task {
    try? await Task.sleep(for: duration)
    race.resolve(nil)
  }
  return await race.wait()
}

final class RaceBox<T: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var result: T??
  private var continuation: CheckedContinuation<T?, Never>?

  func resolve(_ value: T?) {
    self.lock.lock()
    guard self.result == nil else {
      self.lock.unlock()
      return
    }
    self.result = .some(value)
    let continuation = self.continuation
    self.continuation = nil
    self.lock.unlock()
    continuation?.resume(returning: value)
  }

  func wait() async -> T? {
    await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
      self.lock.lock()
      if let result = self.result {
        self.lock.unlock()
        continuation.resume(returning: result)
        return
      }
      self.continuation = continuation
      self.lock.unlock()
    }
  }
}
