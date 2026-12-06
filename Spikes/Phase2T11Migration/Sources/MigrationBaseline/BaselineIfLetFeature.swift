import ComposableArchitecture

/// 形 (a) の従来の書き方。Optional の子を `ifLet` で合成し、子の有限の `.run` が
/// 内部応答を返す。移行側の `IfLetFeature` と同じ遷移を持つ。
@Reducer
public struct BaselineIfLetFeature {
  @ObservableState
  public struct State: Equatable, Sendable {
    public var child: Child.State?
    public var events: [String] = []

    public init() {}
  }

  @CasePathable
  public enum Action: Equatable, Sendable {
    case toggle
    case child(Child.Action)
  }

  @Reducer
  public struct Child {
    @ObservableState
    public struct State: Equatable, Sendable {
      public var steps = 0

      public init() {}
    }

    public enum Action: Equatable, Sendable {
      case start, response
    }

    public var body: some ReducerOf<Self> {
      Reduce { state, action in
        state.steps += 1
        switch action {
        case .start: return .run { send in await send(.response) }
        case .response: return .none
        }
      }
    }
  }

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .toggle:
        if state.child == nil {
          state.child = Child.State()
          state.events.append("parent present")
        } else {
          state.child = nil
          state.events.append("parent dismiss")
        }
      case .child(.start):
        state.events.append("parent start, child steps=\(steps(state.child))")
      case .child(.response):
        state.events.append("parent response, child steps=\(steps(state.child))")
      }
      return .none
    }
    .ifLet(\.child, action: \.child) {
      Child()
    }
  }

  private func steps(_ child: Child.State?) -> String {
    child.map { "\($0.steps)" } ?? "nil"
  }
}
