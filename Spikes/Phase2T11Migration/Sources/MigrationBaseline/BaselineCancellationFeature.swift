import ComposableArchitecture
import MigrationFeature

/// 形 (d) の従来の書き方。走行中の `.cancellable(id:)` の Effect を、Action からの
/// 明示的な `.cancel(id:)` で取り消す。
@Reducer
public struct BaselineCancellationFeature {
  @ObservableState
  public struct State: Equatable, Sendable {
    public var status = "idle"
    public var applied: [String] = []

    public init() {}
  }

  public enum Action: Equatable, Sendable {
    case start
    case cancel
    case response(String)
  }

  public enum CancelID: Hashable, Sendable { case work }

  @Dependency(\.searchClient) var searchClient

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .start:
        state.status = "searching"
        let client = searchClient
        return
          Effect<Action>.run { send in
            let results = (try? await client.search("A")) ?? []
            await send(.response("A:\(results.joined(separator: ","))"))
          }
          .cancellable(id: CancelID.work)

      case .cancel:
        state.status = "cancelled"
        return .cancel(id: CancelID.work)

      case let .response(value):
        state.applied.append(value)
        state.status = "idle"
        return .none
      }
    }
  }
}
