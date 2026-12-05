import Foundation
import StateCheckCore
import StateCheckFixtures
import Testing

@testable import StateCheckCore

// PR-5a: fixture states, reducers and specifications (DESIGN.md §8.1, §4.6). No explorer is used:
// actions are sent directly and the specification is evaluated the way an explorer would
// (initial boundary: invariants only; later boundaries: invariants and contracts).

@MainActor
@Suite("FixtureTests")
struct FixtureTests {
    // MARK: Helpers

    struct Violation: Equatable {
        var id: SpecificationID
        /// Number of actions sent when the violation was seen (0 = initial boundary).
        var stepCount: Int
    }

    /// Sends `actions` one by one to `system` and returns the first primary violation.
    func firstViolation<System: TestSystem>(
        _ specification: Specification<System.State, System.Action>,
        system: System,
        actions: [System.Action]
    ) async throws -> Violation? {
        var state = try system.snapshot()
        if let violation = SpecificationResult.primaryViolation(in: specification.evaluateInvariants(state)) {
            return Violation(id: violation.id, stepCount: 0)
        }
        for (index, action) in actions.enumerated() {
            try await system.send(action)
            let after = try system.snapshot()
            let transition = Transition(before: state, after: after, action: action, stepIndex: index)
            if let violation = SpecificationResult.primaryViolation(in: specification.evaluateBoundary(transition)) {
                return Violation(id: violation.id, stepCount: index + 1)
            }
            state = after
        }
        return nil
    }

    // MARK: Cart

    @Test func cartAllowsZeroQuantityViolatesPositiveQuantityInTwoSteps() async throws {
        let trace: [CartAction] = [.add(id: "A"), .decrement(id: "A")]
        let violation = try await firstViolation(
            Cart.specification, system: Cart.makeSystem(.allowsZeroQuantity), actions: trace)
        #expect(violation == Violation(id: Cart.positiveQuantityID, stepCount: 2))
        // One step shorter does not violate.
        let shorter = try await firstViolation(
            Cart.specification, system: Cart.makeSystem(.allowsZeroQuantity), actions: Array(trace.prefix(1)))
        #expect(shorter == nil)
        let fixed = try await firstViolation(Cart.specification, system: Cart.makeSystem(.fixed), actions: trace)
        #expect(fixed == nil)
    }

    @Test func cartRemovesFirstItemViolatesRemoveContractInThreeSteps() async throws {
        let trace: [CartAction] = [.add(id: "A"), .add(id: "B"), .remove(id: "B")]
        let violation = try await firstViolation(
            Cart.specification, system: Cart.makeSystem(.removesFirstItem), actions: trace)
        #expect(violation == Violation(id: Cart.removeDeletesOnlyTargetID, stepCount: 3))
        let shorter = try await firstViolation(
            Cart.specification, system: Cart.makeSystem(.removesFirstItem), actions: Array(trace.prefix(2)))
        #expect(shorter == nil)
        let fixed = try await firstViolation(Cart.specification, system: Cart.makeSystem(.fixed), actions: trace)
        #expect(fixed == nil)
    }

    @Test func cartInvalidInitialStateViolatesAtZeroSteps() async throws {
        let violation = try await firstViolation(
            Cart.specification, system: Cart.makeSystem(.invalidInitialState), actions: [])
        #expect(violation == Violation(id: Cart.positiveQuantityID, stepCount: 0))
        let fixed = try await firstViolation(Cart.specification, system: Cart.makeSystem(.fixed), actions: [])
        #expect(fixed == nil)
    }

    /// Minimal step counts: no shorter sequence over the catalog violates the matching variant,
    /// and the fixed variant never violates up to the same depth.
    @Test func cartMinimalStepCountsByExhaustion() async throws {
        let actions: [CartAction] = Cart.itemIDs.flatMap { [.add(id: $0), .decrement(id: $0), .remove(id: $0)] }
        func shortestViolation(_ variant: Cart.Variant, maxDepth: Int) async throws -> Int? {
            var frontier: [[CartAction]] = [[]]
            for depth in 0...maxDepth {
                for sequence in frontier {
                    let violation = try await firstViolation(
                        Cart.specification, system: Cart.makeSystem(variant), actions: sequence)
                    if violation != nil { return depth }
                }
                guard depth < maxDepth else { break }
                frontier = frontier.flatMap { sequence in actions.map { sequence + [$0] } }
            }
            return nil
        }
        #expect(try await shortestViolation(.allowsZeroQuantity, maxDepth: 3) == 2)
        #expect(try await shortestViolation(.removesFirstItem, maxDepth: 3) == 3)
        #expect(try await shortestViolation(.invalidInitialState, maxDepth: 1) == 0)
        #expect(try await shortestViolation(.fixed, maxDepth: 3) == nil)
    }

    // MARK: SyncSearch

    /// Every action enabled in `state` (position / ordinal of each pending request, both outcomes).
    func indexedActions(in state: SyncSearchState) -> [SyncSearchIndexedAction] {
        SyncSearch.queries.map { .queryChanged($0) }
            + state.pending.indices.flatMap { position in
                SyncSearchOutcome.allCases.map { .deliver(position: position, outcome: $0) }
            }
    }

    func ordinalActions(in state: SyncSearchState) -> [SyncSearchOrdinalAction] {
        SyncSearch.queries.map { .queryChanged($0) }
            + state.pending.flatMap { request in
                SyncSearchOutcome.allCases.map { .deliver(ordinal: request.ordinal, outcome: $0) }
            }
    }

    /// Number of action sequences of length `1...depth` (every prefix is visited) after which the
    /// invariants of `specification` fail, and the shortest such length.
    struct Exhaustion {
        var sequences = 0
        var violations = 0
        var shortest: Int?
    }

    func exhaust<Action>(
        _ specification: Specification<SyncSearchState, Action>,
        reducer: @MainActor (inout SyncSearchState, Action) throws -> Void,
        actions: (SyncSearchState) -> [Action],
        depth: Int
    ) throws -> Exhaustion {
        var result = Exhaustion()
        func visit(_ state: SyncSearchState, _ length: Int) throws {
            if length > 0 {
                result.sequences += 1
                if SpecificationResult.primaryViolation(in: specification.evaluateInvariants(state)) != nil {
                    result.violations += 1
                    result.shortest = min(result.shortest ?? length, length)
                }
            }
            guard length < depth else { return }
            for action in actions(state) {
                var next = state
                try reducer(&next, action)
                try visit(next, length + 1)
            }
        }
        try visit(SyncSearch.initialState, 0)
        return result
    }

    @Test func syncSearchSpecAHasNoViolationInThreeStepsOrFewer() throws {
        let indexed = try exhaust(
            SyncSearch.specificationA(SyncSearchIndexedAction.self),
            reducer: SyncSearch.indexedReducer(.buggy), actions: indexedActions, depth: 3)
        #expect(indexed.violations == 0)
        // Expected count: every queryChanged adds one pending request; a state with p pending
        // requests has 3 + 2p enabled actions. Length 1: 3. Length 2: 3 * 5 = 15. Length 3: per
        // length-1 state, 3 states with p = 2 (7 actions each) and 2 with p = 0 (3 each) = 27, so
        // 3 * 27 = 81. Total 3 + 15 + 81 = 99.
        #expect(indexed.sequences == 99)

        let ordinal = try exhaust(
            SyncSearch.specificationA(SyncSearchOrdinalAction.self),
            reducer: SyncSearch.ordinalReducer(.buggy), actions: ordinalActions, depth: 3)
        #expect(ordinal.violations == 0)
        #expect(ordinal.sequences == 99)  // same count as the indexed encoding
    }

    /// The exhaustion is able to find violations: at depth 4 the buggy reducer violates spec A,
    /// and 4 is the shortest.
    @Test func syncSearchSpecAFirstViolationsAppearAtFourSteps() throws {
        let indexed = try exhaust(
            SyncSearch.specificationA(SyncSearchIndexedAction.self),
            reducer: SyncSearch.indexedReducer(.buggy), actions: indexedActions, depth: 4)
        #expect(indexed.violations > 0)
        #expect(indexed.shortest == 4)
        let ordinal = try exhaust(
            SyncSearch.specificationA(SyncSearchOrdinalAction.self),
            reducer: SyncSearch.ordinalReducer(.buggy), actions: ordinalActions, depth: 4)
        #expect(ordinal.violations > 0)
        #expect(ordinal.shortest == 4)
    }

    @Test func syncSearchConcreteFourStepTraceViolatesSpecA() async throws {
        let specification = SyncSearch.specificationA(SyncSearchOrdinalAction.self)
        let ordinal = try await firstViolation(
            specification, system: SyncSearch.makeOrdinalSystem(.buggy), actions: SyncSearch.minimalTraceA)
        #expect(ordinal == Violation(id: SyncSearch.displayedResultMatchesQueryID, stepCount: 4))

        let indexed = try await firstViolation(
            SyncSearch.specificationA(SyncSearchIndexedAction.self),
            system: SyncSearch.makeIndexedSystem(.buggy), actions: SyncSearch.minimalIndexedTraceA)
        #expect(indexed == Violation(id: SyncSearch.displayedResultMatchesQueryID, stepCount: 4))

        // The state after the violating step is the one described in §4.6.
        let system = SyncSearch.makeOrdinalSystem(.buggy)
        for action in SyncSearch.minimalTraceA { try await system.send(action) }
        let state = system.snapshot()
        #expect(state.query == "a")
        #expect(!state.isLoading)
        #expect(state.displayedResult == SyncSearchRequest(ordinal: 1, query: "ab"))
    }

    /// The Phase 0 "stale response in 3 steps" (`a`, `ab`, `#1`) stays hidden while loading.
    @Test func syncSearchStaleResponseIsHiddenWhileLoading() async throws {
        let trace: [SyncSearchOrdinalAction] = [
            .queryChanged("a"), .queryChanged("ab"), .deliver(ordinal: 1, outcome: .success),
        ]
        let system = SyncSearch.makeOrdinalSystem(.buggy)
        for action in trace { try await system.send(action) }
        let state = system.snapshot()
        #expect(state.isLoading)
        #expect(state.result == SyncSearchRequest(ordinal: 1, query: "a"))
        #expect(state.displayedResult == nil)
        let violation = try await firstViolation(
            SyncSearch.specificationA(SyncSearchOrdinalAction.self),
            system: SyncSearch.makeOrdinalSystem(.buggy), actions: trace)
        #expect(violation == nil)
    }

    @Test func syncSearchConcreteThreeStepTraceViolatesSpecB() async throws {
        let specification = SyncSearch.specificationB(SyncSearchOrdinalAction.self)
        for variant in [SyncSearch.Variant.buggy, .fixedByQuery] {
            let violation = try await firstViolation(
                specification, system: SyncSearch.makeOrdinalSystem(variant), actions: SyncSearch.minimalTraceB)
            #expect(
                violation == Violation(id: SyncSearch.displayedResultIsLatestID, stepCount: 3),
                "variant \(variant)")
        }
        let fixed = try await firstViolation(
            specification, system: SyncSearch.makeOrdinalSystem(.fixedByOrdinal), actions: SyncSearch.minimalTraceB)
        #expect(fixed == nil)
        // The same trace is invisible to spec A (it shares the query-matching blind spot).
        let blind = try await firstViolation(
            SyncSearch.specificationA(SyncSearchOrdinalAction.self),
            system: SyncSearch.makeOrdinalSystem(.buggy), actions: SyncSearch.minimalTraceB)
        #expect(blind == nil)
    }

    @Test func syncSearchIndexedConcreteThreeStepTraceViolatesSpecB() async throws {
        let trace: [SyncSearchIndexedAction] = [
            .queryChanged("a"), .queryChanged("a"), .deliver(position: 0, outcome: .success),
        ]
        let specification = SyncSearch.specificationB(SyncSearchIndexedAction.self)
        for variant in [SyncSearch.Variant.buggy, .fixedByQuery] {
            let violation = try await firstViolation(
                specification, system: SyncSearch.makeIndexedSystem(variant), actions: trace)
            #expect(violation == Violation(id: SyncSearch.displayedResultIsLatestID, stepCount: 3),
                    "variant \(variant)")
        }
        let fixed = try await firstViolation(
            specification, system: SyncSearch.makeIndexedSystem(.fixedByOrdinal), actions: trace)
        #expect(fixed == nil)
    }

    @Test(arguments: SyncSearchOutcome.allCases)
    func syncSearchOrdinalFixKeepsWaitingAfterAnOlderResponse(outcome: SyncSearchOutcome) async throws {
        let ordinal = SyncSearch.makeOrdinalSystem(.fixedByOrdinal)
        let indexed = SyncSearch.makeIndexedSystem(.fixedByOrdinal)
        for _ in 0..<2 {
            try await ordinal.send(.queryChanged("a"))
            try await indexed.send(.queryChanged("a"))
        }
        try await ordinal.send(.deliver(ordinal: 1, outcome: outcome))
        try await indexed.send(.deliver(position: 0, outcome: outcome))

        let latest = SyncSearchRequest(ordinal: 2, query: "a")
        let waiting = ordinal.snapshot()
        #expect(waiting.isLoading)
        #expect(waiting.result == nil)
        #expect(waiting.displayedResult == nil)
        #expect(waiting.pending == [latest])
        #expect(indexed.snapshot() == waiting)

        try await ordinal.send(.deliver(ordinal: 2, outcome: outcome))
        try await indexed.send(.deliver(position: 0, outcome: outcome))
        let settled = ordinal.snapshot()
        #expect(!settled.isLoading)
        #expect(settled.displayedResult == (outcome == .success ? latest : nil))
        #expect(settled.pending.isEmpty)
        #expect(indexed.snapshot() == settled)
    }

    @Test func syncSearchOrdinalFixKeepsTheLatestResultAfterAnOlderFailure() async throws {
        let ordinal = SyncSearch.makeOrdinalSystem(.fixedByOrdinal)
        let indexed = SyncSearch.makeIndexedSystem(.fixedByOrdinal)
        for _ in 0..<2 {
            try await ordinal.send(.queryChanged("a"))
            try await indexed.send(.queryChanged("a"))
        }
        try await ordinal.send(.deliver(ordinal: 2, outcome: .success))
        try await indexed.send(.deliver(position: 1, outcome: .success))

        var expected = ordinal.snapshot()
        #expect(expected.displayedResult == SyncSearchRequest(ordinal: 2, query: "a"))
        #expect(expected.pending == [SyncSearchRequest(ordinal: 1, query: "a")])
        #expect(indexed.snapshot() == expected)

        try await ordinal.send(.deliver(ordinal: 1, outcome: .failure))
        try await indexed.send(.deliver(position: 0, outcome: .failure))
        expected.pending = []
        #expect(ordinal.snapshot() == expected)
        #expect(indexed.snapshot() == expected)
    }

    @Test func syncSearchSpecBFirstViolationsAppearAtThreeSteps() throws {
        let buggy = try exhaust(
            SyncSearch.specificationB(SyncSearchOrdinalAction.self),
            reducer: SyncSearch.ordinalReducer(.buggy), actions: ordinalActions, depth: 3)
        #expect(buggy.shortest == 3)
        let byQuery = try exhaust(
            SyncSearch.specificationB(SyncSearchOrdinalAction.self),
            reducer: SyncSearch.ordinalReducer(.fixedByQuery), actions: ordinalActions, depth: 3)
        #expect(byQuery.shortest == 3)
        let indexed = try exhaust(
            SyncSearch.specificationB(SyncSearchIndexedAction.self),
            reducer: SyncSearch.indexedReducer(.buggy), actions: indexedActions, depth: 3)
        #expect(indexed.shortest == 3)
    }

    @Test func syncSearchFixedVariantsSatisfyTheirSpecifications() throws {
        let byQueryA = try exhaust(
            SyncSearch.specificationA(SyncSearchOrdinalAction.self),
            reducer: SyncSearch.ordinalReducer(.fixedByQuery), actions: ordinalActions, depth: 5)
        #expect(byQueryA.violations == 0)
        let byOrdinalA = try exhaust(
            SyncSearch.specificationA(SyncSearchOrdinalAction.self),
            reducer: SyncSearch.ordinalReducer(.fixedByOrdinal), actions: ordinalActions, depth: 5)
        #expect(byOrdinalA.violations == 0)
        let byOrdinalB = try exhaust(
            SyncSearch.specificationB(SyncSearchOrdinalAction.self),
            reducer: SyncSearch.ordinalReducer(.fixedByOrdinal), actions: ordinalActions, depth: 5)
        #expect(byOrdinalB.violations == 0)
        let indexedByOrdinalB = try exhaust(
            SyncSearch.specificationB(SyncSearchIndexedAction.self),
            reducer: SyncSearch.indexedReducer(.fixedByOrdinal), actions: indexedActions, depth: 4)
        #expect(indexedByOrdinalB.violations == 0)
    }

    @Test func syncSearchRulesOfTheReducer() async throws {
        let system = SyncSearch.makeOrdinalSystem(.buggy)
        try await system.send(.queryChanged("ab"))
        var state = system.snapshot()
        #expect(state.query == "ab")
        #expect(state.isLoading)
        #expect(state.result == nil)
        #expect(state.issuedCount == 1)
        #expect(state.pending == [SyncSearchRequest(ordinal: 1, query: "ab")])

        // A failure for the current query clears the result and stops loading.
        try await system.send(.deliver(ordinal: 1, outcome: .failure))
        state = system.snapshot()
        #expect(state.pending.isEmpty)
        #expect(!state.isLoading)
        #expect(state.result == nil)

        // Delivering something that is not pending is ignored.
        try await system.send(.deliver(ordinal: 9, outcome: .success))
        #expect(system.snapshot() == state)
        let indexed = SyncSearch.makeIndexedSystem(.buggy)
        try await indexed.send(.deliver(position: 0, outcome: .success))
        #expect(indexed.snapshot() == SyncSearch.initialState)
    }

    // MARK: SlowSystem, ThrowingSystem

    @Test func slowSystemWaitsUntilTheControlledClockReachesTheDeadline() async throws {
        var time = Duration.seconds(10)
        var sleepDurations: [Duration] = []
        let system = SlowSystem(slowAfter: 1, now: { time }, sleep: { remaining in
            sleepDurations.append(remaining)
            time += min(remaining, .seconds(1))
        })
        var waitCounts: [Int] = []
        var budgets: [ObservationBudget] = []
        system.onWait = { count, budget in
            waitCounts.append(count)
            budgets.append(budget)
        }
        let initialBudget = ObservationBudget(wallClock: .seconds(5))
        #expect(await system.awaitBoundary(budget: initialBudget) == .quiescent)
        #expect(sleepDurations.isEmpty)
        #expect(try system.snapshot().value == 0)

        try await system.send(.increment)
        let beforeDeadline = system.currentBoundary()
        guard case let .notQuiescent(pending) = beforeDeadline else {
            Issue.record("expected an unobservable boundary before waiting")
            return
        }
        #expect(!pending.isTimingDependent)

        let remainingBudget = ObservationBudget(wallClock: .seconds(3))
        let hint = await system.awaitBoundary(budget: remainingBudget)
        #expect(hint == system.currentBoundary())
        guard case let .notQuiescent(reason) = hint else {
            Issue.record("expected notQuiescent, got \(hint)")
            return
        }
        #expect(reason.code == .observationBudgetExceeded)
        #expect(reason.isTimingDependent)
        #expect(time == .seconds(13))
        #expect(sleepDurations == [.seconds(3), .seconds(2), .seconds(1)])
        #expect(system.awaitCount == 2)
        #expect(waitCounts == [1, 2])
        #expect(budgets == [initialBudget, remainingBudget])
        #expect(system.snapshotCount == 1)
        let end = TrialEnd(reason: .notQuiescent, interruptedOperation: .awaitBoundary(stepCount: 1),
                           lastObservedStepCount: 0)
        #expect(await system.tearDown(end) == .isolated)
        #expect(system.tearDownEnds == [end])
    }

    @Test func slowSystemDoesNotSleepWithNoBudget() async {
        let system = SlowSystem(now: { .zero }, sleep: { _ in Issue.record("unexpected sleep") })
        let hint = await system.awaitBoundary(budget: ObservationBudget(wallClock: .zero))
        guard case let .notQuiescent(reason) = hint else {
            Issue.record("expected notQuiescent, got \(hint)")
            return
        }
        #expect(reason.code == .observationBudgetExceeded)
        #expect(hint == system.currentBoundary())
        #expect(system.snapshotCount == 0)
    }

    @Test func slowSystemReportsObserverCancellationBeforeTheDeadline() async {
        let system = SlowSystem(now: { .zero }, sleep: { _ in throw CancellationError() })
        let hint = await system.awaitBoundary(budget: .default)
        #expect(hint == .notQuiescent(NotQuiescentReason(code: .observerCancelled)))
        #expect(hint == system.currentBoundary())
    }

    @Test func throwingSystemThrowsOnTheSpecificAction() async throws {
        let system = ThrowingSystem()
        try await system.send(.increment)
        await #expect(throws: ThrowingError.rejected(stepIndex: 1)) {
            try await system.send(.explode)
        }
        // The part processed before the throw is kept; the action is recorded.
        #expect(system.snapshot().value == 101)
        #expect(system.sentActions == [.increment, .explode])
        #expect(system.currentBoundary() == .quiescent)
        let end = TrialEnd(reason: .systemError, interruptedOperation: .send(stepIndex: 1), lastObservedStepCount: 1)
        #expect(await system.tearDown(end) == .isolated)
        #expect(system.tearDownEnds == [end])
    }

    // MARK: CoverageGaps, Secrets

    @Test func coverageGapsSpecificationAppliesOnlyToTick() async throws {
        let specification = CoverageGaps.specification
        #expect(specification.ids == [
            CoverageGaps.counterNonNegativeID, CoverageGaps.tickIncrementsID, CoverageGaps.neverAppliedID,
        ])
        let system = CoverageGaps.makeSystem()
        let before = system.snapshot()
        try await system.send(.tick)
        let transition = Transition(before: before, after: system.snapshot(), action: CoverageGapsAction.tick, stepIndex: 0)
        #expect(specification.evaluateBoundary(transition).map(\.evaluation) == [.satisfied, .satisfied, .notApplicable])
        // `neverOn` and `rare` are the kinds the generator never enables or never selects; they do nothing.
        try await system.send(.neverOn)
        try await system.send(.rare)
        #expect(system.snapshot().counter == 1)
    }

    @Test func secretsT20TraceCarriesPayloadsAndTriggersAViolation() async throws {
        let system = Secrets.makeSystem()
        let specification = Secrets.specification
        let encoded = try JSONEncoder().encode(Secrets.t20Trace)
        let serialized = String(decoding: encoded, as: UTF8.self)
        #expect(serialized.contains(Secrets.secretPassword))
        #expect(serialized.contains(Secrets.secretNote))
        let actions = try JSONDecoder().decode([SecretsAction].self, from: encoded)
        #expect(actions == Secrets.t20Trace)

        let before = system.snapshot()
        #expect(specification.evaluateInvariants(before).allSatisfy { $0.evaluation == .satisfied })
        for action in actions {
            try await system.send(action)
        }
        let state = system.snapshot()
        #expect(state.password == Secrets.secretPassword)
        #expect(state.notes == [Secrets.secretNote, Secrets.secretPassword])
        let results = specification.evaluateInvariants(state)
        guard case let .violated(message?) = results.first?.evaluation else {
            Issue.record("expected a violation with a message")
            return
        }
        #expect(message.contains(Secrets.secretPassword))
        #expect(results.first?.id == Secrets.passwordNotInNotesID)

        let fixed = Secrets.makeFixedSystem()
        #expect(try await firstViolation(specification, system: fixed, actions: actions) == nil)
        #expect(fixed.snapshot().password == Secrets.secretPassword)
        #expect(fixed.snapshot().notes == [Secrets.secretNote])
    }

    @Test func secretsRegistersTheInitialPasswordLeakedByAFreshReveal() async throws {
        let system = Secrets.makeSystem()
        let initialPassword = system.snapshot().password
        #expect(Set(Secrets.secretMarkers) == [initialPassword, Secrets.secretPassword, Secrets.secretNote])
        let specification = Secrets.specification
        let violation = try await firstViolation(specification, system: system, actions: [.reveal])
        #expect(violation == Violation(id: Secrets.passwordNotInNotesID, stepCount: 1))
        #expect(system.snapshot().notes == [initialPassword])
        let fixed = try await firstViolation(specification, system: Secrets.makeFixedSystem(), actions: [.reveal])
        #expect(fixed == nil)
    }
}
