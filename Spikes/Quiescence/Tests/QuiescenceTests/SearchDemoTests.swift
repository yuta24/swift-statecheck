import Testing
@testable import Quiescence

@MainActor
private func makeReplacementSearch(
    runtime: SimulationRuntime<String, SearchResult>
) -> Store<SearchState, SearchAction, String, SearchResult> {
    makeSearchStore(runtime: runtime, variant: .cancelPrevious) { query in
        try await runtime.request("search", input: query)
    }
}

@Test
@MainActor
@available(macOS 15.0, *)
func replacingSearchKeepsCancelledEffectRunningUntilItExits() async throws {
    let runtime = SimulationRuntime<String, SearchResult>()
    let store = makeReplacementSearch(runtime: runtime)
    let a = try #require(store.send(.queryChanged("a")))
    defer { runtime.cancel(a.id) }
    try #require(await runtime.waitForQuiescence(budget: .seconds(2)) == .quiescent)

    let b = try #require(store.send(.queryChanged("ab")))
    defer { runtime.cancel(b.id) }
    let immediate = await runtime.waitForQuiescence(budget: .zero)
    guard case let .notQuiescent(diagnostics) = immediate else {
        Issue.record("The replacement boundary arrived before its effects ran")
        return
    }
    // B is reserved before launch. A must also count before its cancellation handler runs.
    #expect(diagnostics.runningEffects == [EffectID(ordinal: 1), EffectID(ordinal: 2)])
    #expect(diagnostics.pendingRequests.isEmpty)

    try #require(await runtime.waitForQuiescence(budget: .seconds(2)) == .quiescent)
    #expect(store.state.cancelledQueries == ["a"])
    #expect(runtime.pendingRequests.map(\.input) == ["ab"])
    await a.value
}

@Test(arguments: SearchCompletionOrder.allCases)
@MainActor
@available(macOS 15.0, *)
func cancellationBasedSearchHandlesBothResponseOrders(order: SearchCompletionOrder) async throws {
    let runtime = SimulationRuntime<String, SearchResult>()
    let store = makeReplacementSearch(runtime: runtime)
    let responseA = SearchResult(query: "a", text: "Results for a")
    let responseB = SearchResult(query: "ab", text: "Results for ab")
    let a = try #require(store.send(.queryChanged("a")))
    defer { runtime.cancel(a.id) }
    try #require(await runtime.waitForQuiescence(budget: .seconds(2)) == .quiescent)
    let requestA = try #require(runtime.pendingRequests.first?.id)

    if order == .aThenB {
        try #require(runtime.complete(requestA, .success(responseA)))
        try #require(await runtime.waitForQuiescence(budget: .seconds(2)) == .quiescent)
        #expect(store.state.displayedResult == responseA)
    }

    let b = try #require(store.send(.queryChanged("ab")))
    defer { runtime.cancel(b.id) }
    try #require(await runtime.waitForQuiescence(budget: .seconds(2)) == .quiescent)
    #expect(store.state.displayedResult == nil)
    #expect(store.state.cancelledQueries == (order == .bThenA ? ["a"] : []))
    #expect(runtime.pendingRequests.map(\.input) == ["ab"])
    let requestB = try #require(runtime.pendingRequests.first?.id)
    try #require(runtime.complete(requestB, .success(responseB)))
    try #require(await runtime.waitForQuiescence(budget: .seconds(2)) == .quiescent)
    #expect(store.state.displayedResult == responseB)

    if order == .bThenA {
        #expect(!runtime.complete(requestA, .success(responseA)))
        #expect(await runtime.waitForQuiescence(budget: .zero) == .quiescent)
        #expect(store.state.displayedResult == responseB)
    }
    await a.value
    await b.value
}

@Test
@MainActor
@available(macOS 15.0, *)
func replacementSuppressesAnAlreadyResumedResponse() async throws {
    let runtime = SimulationRuntime<String, SearchResult>()
    let store = makeReplacementSearch(runtime: runtime)
    let a = try #require(store.send(.queryChanged("a")))
    defer { runtime.cancel(a.id) }
    try #require(await runtime.waitForQuiescence(budget: .seconds(2)) == .quiescent)
    let requestA = try #require(runtime.pendingRequests.first?.id)

    try #require(runtime.complete(requestA, .success(SearchResult(query: "a", text: "Results for a"))))
    let b = try #require(store.send(.queryChanged("ab")))
    defer { runtime.cancel(b.id) }
    try #require(await runtime.waitForQuiescence(budget: .seconds(2)) == .quiescent)
    #expect(store.state.result == nil)
    #expect(store.state.cancelledQueries == ["a"])
    await a.value
}

@Test(arguments: SearchCompletionOrder.allCases, [false, true])
@MainActor
@available(macOS 15.0, *)
func searchFindsOnlyTheStaleOverwrite(order: SearchCompletionOrder, acceptStale: Bool) async throws {
    let run = try await runSearch(acceptStale: acceptStale, order: order)
    let requests = run.trace.flatMap { observation -> [RequestID] in
        if case let .complete(id, _) = observation.step { return [id] }
        return []
    }
    let first = RequestID(endpoint: "search", ordinal: 1)
    let second = RequestID(endpoint: "search", ordinal: 2)
    let expectedViolation = acceptStale && order == .bThenA

    #expect(run.trace.map { $0.pending.map(\.input) } == [[], ["a"], ["a", "ab"],
        order == .aThenB ? ["ab"] : ["a"], []])
    #expect(requests == (order == .aThenB ? [first, second] : [second, first]))
    #expect(run.trace.map(\.violatesLatestQuery) == [false, false, false, false, expectedViolation])
    #expect(run.hasViolation == expectedViolation)
    let firstCompletion = try #require(run.trace.dropLast().last)
    #expect(firstCompletion.state.displayedResult?.query == (order == .aThenB ? nil : "ab"))
    #expect(run.trace.last?.state.displayedResult?.query == (expectedViolation ? "a" : "ab"))
}

@Test(arguments: SearchCompletionOrder.allCases, [false, true])
@MainActor
@available(macOS 15.0, *)
func sameChoicesReplayIdenticallyOneThousandTimes(order: SearchCompletionOrder, acceptStale: Bool) async throws {
    let baseline = try await runSearch(acceptStale: acceptStale, order: order)
    for iteration in 1...1_000 {
        let replay = try await runSearch(acceptStale: acceptStale, order: order)
        try #require(replay.trace == baseline.trace, "Replay \(iteration) changed the trace")
        try #require(replay.hasViolation == baseline.hasViolation, "Replay \(iteration) changed the verdict")
    }
}
