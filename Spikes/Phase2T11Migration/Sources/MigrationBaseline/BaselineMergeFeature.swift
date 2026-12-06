import ComposableArchitecture
import MigrationFeature

/// 形 (c) の従来の書き方。1 つの Action から 2 本の有限の `.run` を作り `.merge` で
/// 同時に走らせる。検索は `searchClient` 依存を経由する。
@Reducer
public struct BaselineMergeFeature {
  @ObservableState
  public struct State: Equatable, Sendable {
    public var applied: [String] = []
    public var status = "idle"

    public init() {}
  }

  public enum Action: Equatable, Sendable {
    case start
    case response(String)
  }

  @Dependency(\.searchClient) var searchClient

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .start:
        state.status = "running"
        let client = searchClient
        func run(_ query: String) -> Effect<Action> {
          .run { send in
            let results = (try? await client.search(query)) ?? []
            await send(.response("\(query):\(results.joined(separator: ","))"))
          }
        }
        return .merge(run("A"), run("B"))

      case let .response(value):
        state.applied.append(value)
        state.status = "idle"
        return .none
      }
    }
  }
}
