import ComposableArchitecture
import Foundation

/// A search client whose behaviour can be replaced by a controlled implementation in tests.
public struct SearchClient: Sendable {
  public var search: @Sendable (_ query: String) async throws -> [String]

  public init(search: @escaping @Sendable (_ query: String) async throws -> [String]) {
    self.search = search
  }
}

extension SearchClient: DependencyKey {
  public static let liveValue = SearchClient { query in
    ["\(query)-result"]
  }

  public static let testValue = SearchClient { query in
    ["\(query)-result"]
  }
}

extension DependencyValues {
  public var searchClient: SearchClient {
    get { self[SearchClient.self] }
    set { self[SearchClient.self] = newValue }
  }
}

