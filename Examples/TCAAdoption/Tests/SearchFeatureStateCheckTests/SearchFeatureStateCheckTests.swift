import ComposableArchitecture
import SearchFeature
import StateCheckCore
import StateCheckTCA
import StateCheckTesting
import Testing

// snippet:begin tca-search-specification
private let resultsMatchAppliedQuery: SpecificationID = "search.results-match-applied-query"

private let searchSpecification = Specification<SearchFeature.State, SearchFeature.Action> {
    Invariant(resultsMatchAppliedQuery) { state in
        let expectedResults = state.appliedQuery.map { ["\($0)-result"] } ?? []
        return state.results == expectedResults
    }
}

private let searchActions = ActionGenerator<SearchFeature.State, SearchFeature.Action> {
    ActionKind("search-swift", isEnabled: { $0.appliedQuery != "swift" }, action: .searchQueryChanged("swift"))
    ActionKind("search-mac", isEnabled: { $0.appliedQuery != "mac" }, action: .searchQueryChanged("mac"))
    ActionKind("clear", action: .searchQueryChanged(""))
}
// snippet:end tca-search-specification

// snippet:begin tca-trial-factory
@MainActor
private func makeSearchTrial(
    _ variant: SearchFeature.Variant
) -> StoreSystem<SearchFeature.State, SearchFeature.Action> {
    let feature = SearchFeature(variant: variant)
    return StoreSystem(
        initialState: SearchFeature.State(),
        isExternalAction: { $0.isExternal },
        configureDependencies: { dependencies, scope in
            let index = SearchIndex()
            dependencies.searchClient = SearchClient(search: scope.wrapAsync { query, scope in
                let results = await index.results(for: query)
                try scope.checkOpen()
                return results
            })
            scope.declareAllDependenciesWrapped()
        }
    ) { state, action in
        switch feature.transition(&state, action) {
        case .none:
            return .none
        case .search(let request):
            return .run { send in
                if let response = await request.response() { send(response) }
            }
        }
    }
}

@MainActor
struct SearchFeatureStateCheckTests {
    @Test func replacesResultsAfterEachSearch() async {
        await expectNoViolations(
            searchSpecification,
            actions: searchActions,
            configuration: ExplorationConfiguration(observationBudget: ObservationBudget(wallClock: .seconds(10)))
        ) {
            makeSearchTrial(.correct)
        }
    }
}
// snippet:end tca-trial-factory

extension SearchFeatureStateCheckTests {
    @Test func findsAppendedResults() async throws {
        let result = try #require(await expectViolation(
            of: resultsMatchAppliedQuery,
            searchSpecification,
            actions: searchActions
        ) {
            makeSearchTrial(.appendsResults)
        })
        let counterexample = try #require(result.counterexample)
        #expect(counterexample.steps.count == 2)
        #expect(counterexample.steps.map(\.action) == [
            .searchQueryChanged("swift"),
            .searchQueryChanged("mac"),
        ])
    }
}
