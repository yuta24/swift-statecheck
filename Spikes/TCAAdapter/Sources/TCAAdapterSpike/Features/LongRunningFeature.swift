import ComposableArchitecture

/// A feature used to probe cancellation semantics of effects.
@Reducer
public struct LongRunningFeature {
  @ObservableState
  public struct State: Equatable, Sendable {
    public var started = 0
    public var finished = 0
    public init() {}
  }

  public enum Action: Equatable, Sendable {
    case start
    case startCancellable
    case startWithClock
    case cancelInFlight
    case finished
  }

  public enum CancelID: Hashable, Sendable { case timer }

  public init() {}

  @Dependency(\.continuousClock) var clock

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .start:
        state.started += 1
        return .run { send in
          // Cancellation-aware wait: `Task.sleep` throws on cancellation.
          try await Task.sleep(for: .seconds(60))
          await send(.finished)
        }

      case .startCancellable:
        state.started += 1
        return .run { send in
          try await Task.sleep(for: .seconds(60))
          await send(.finished)
        }
        .cancellable(id: CancelID.timer, cancelInFlight: true)

      case .startWithClock:
        state.started += 1
        return .run { [clock] send in
          try await clock.sleep(for: .seconds(1))
          await send(.finished)
        }

      case .cancelInFlight:
        return .cancel(id: CancelID.timer)

      case .finished:
        state.finished += 1
        return .none
      }
    }
  }
}
