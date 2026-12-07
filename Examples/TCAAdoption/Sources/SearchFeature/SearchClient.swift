import ComposableArchitecture

package struct SearchClient: Sendable {
    package let search: @Sendable (String) async throws -> [String]

    package init(search: @escaping @Sendable (String) async throws -> [String]) {
        self.search = search
    }
}

/// The sample index stands in for an asynchronous service.
package actor SearchIndex {
    package init() {}

    package func results(for query: String) -> [String] {
        ["\(query)-result"]
    }
}

extension SearchClient: DependencyKey {
    package static let liveValue = SearchClient { query in
        await SearchIndex().results(for: query)
    }
}

package extension DependencyValues {
    var searchClient: SearchClient {
        get { self[SearchClient.self] }
        set { self[SearchClient.self] = newValue }
    }
}
