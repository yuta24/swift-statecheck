import ComposableArchitecture

/// A counter feature with a quantity invariant: `quantity >= 1`.
///
/// Two modes are provided so that the same specification can be run against a correct
/// implementation and against an intentionally buggy one (detection-power fixture).
@Reducer
public struct CounterFeature {
  public enum Mode: Sendable, Equatable {
    /// Clamps every mutation so that `quantity >= 1` always holds.
    case correct
    /// Decrements without clamping, so `.decrement` at `quantity == 1` reaches 0.
    case buggy
  }

  @ObservableState
  public struct State: Equatable, Sendable {
    public var quantity: Int
    public init(quantity: Int = 1) {
      self.quantity = quantity
    }
  }

  public enum Action: Equatable, Sendable {
    case increment
    case decrement
    case add(Int)
  }

  let mode: Mode

  public init(mode: Mode = .correct) {
    self.mode = mode
  }

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .increment:
        state.quantity += 1
      case .decrement:
        switch self.mode {
        case .correct: state.quantity = max(1, state.quantity - 1)
        case .buggy: state.quantity -= 1
        }
      case let .add(delta):
        switch self.mode {
        case .correct: state.quantity = max(1, state.quantity + delta)
        case .buggy: state.quantity += delta
        }
      }
      return .none
    }
  }
}

extension CounterFeature {
  /// The executable specification for the counter: the quantity is always positive.
  public static let positiveQuantityInvariant = Invariant<State>("positive-quantity") { state in
    state.quantity >= 1
  }
}

/// A tiny, dependency-free invariant type. The real StateCheck core will own this; the PoC only
/// needs enough to express "check after every observation boundary".
public struct Invariant<State>: Sendable {
  public let id: String
  public let check: @Sendable (State) -> Bool

  public init(_ id: String, _ check: @escaping @Sendable (State) -> Bool) {
    self.id = id
    self.check = check
  }
}
