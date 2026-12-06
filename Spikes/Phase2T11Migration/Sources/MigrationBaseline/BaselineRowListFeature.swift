import ComposableArchitecture

/// 形 (b) の従来の書き方。`IdentifiedArray` の子を `forEach` で合成し、各要素の有限の
/// `.run` が内部応答を返す。移行側の `RowListFeature` と同じ遷移を持つ。
@Reducer
public struct BaselineRowListFeature {
  @ObservableState
  public struct State: Equatable, Sendable {
    public var rows: IdentifiedArrayOf<Row.State> = []
    public var events: [String] = []

    public init() {}
  }

  @CasePathable
  public enum Action: Equatable, Sendable {
    case rows(IdentifiedAction<Row.State.ID, Row.Action>)
    case add(id: Row.State.ID)
    case checkpoint
  }

  @Reducer
  public struct Row {
    @ObservableState
    public struct State: Equatable, Identifiable, Sendable {
      public let id: Int
      public var steps = 0

      public init(id: Int) {
        self.id = id
      }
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
      case .add(let id):
        state.rows.append(Row.State(id: id))
      case .rows(.element(id: let id, action: .start)):
        state.events.append("parent row \(id) start, steps=\(steps(state.rows[id: id]))")
      case .rows(.element(id: let id, action: .response)):
        state.events.append("parent row \(id) response, steps=\(steps(state.rows[id: id]))")
      case .checkpoint:
        state.events.append("parent checkpoint")
      }
      return .none
    }
    .forEach(\.rows, action: \.rows) {
      Row()
    }
  }

  private func steps(_ row: Row.State?) -> String {
    row.map { "\($0.steps)" } ?? "nil"
  }
}
