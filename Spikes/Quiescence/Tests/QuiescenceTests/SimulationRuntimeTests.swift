import Testing
@testable import Quiescence

private typealias Runtime = SimulationRuntime<String, Int>
private let budget: Duration = .seconds(2)

private enum RequestOutcome: Equatable {
    case success(Int)
    case cancelled
    case injectedFailure
    case unexpectedError
}

@MainActor
private func requestOutcome(_ runtime: Runtime) async -> RequestOutcome {
    do {
        return .success(try await runtime.request("value", input: "input"))
    } catch is CancellationError {
        return .cancelled
    } catch DependencyFailure.injected {
        return .injectedFailure
    } catch {
        return .unexpectedError
    }
}

@MainActor
private func expectRunning(_ result: QuiescenceResult, effects: [Int], requests: [RequestID] = []) {
    #expect(result == .notQuiescent(QuiescenceDiagnostics(
        reason: .budgetExceeded,
        runningEffects: effects.map { EffectID(ordinal: $0) },
        pendingRequests: requests,
        pendingSleeps: []
    )))
}

@Test
@MainActor
@available(macOS 15.0, *)
func resumptionAndReducerSpawnAreAccountedForBeforeTheNextBoundary() async throws {
    enum Action {
        case start
        case spawnChild
        case finished(Int)
    }

    let runtime = Runtime()
    let store = Store(initialState: 0, runtime: runtime) { (state: inout Int, action: Action) in
        switch action {
        case .start:
            return .run { send in
                if (try? await runtime.request("first", input: "one")) != nil {
                    send(.spawnChild)
                }
            }
        case .spawnChild:
            return .run { send in
                if let value = try? await runtime.request("child", input: "two") {
                    send(.finished(value))
                }
            }
        case let .finished(value):
            state = value
            return .none
        }
    }

    let first = try #require(store.send(.start))
    defer { runtime.cancel(first.id) }
    expectRunning(await runtime.waitForQuiescence(budget: .zero), effects: [1])
    #expect(await runtime.waitForQuiescence(budget: budget) == .quiescent)
    let firstID = try #require(runtime.pendingRequests.first?.id)
    #expect(firstID.endpoint == "first")
    #expect(runtime.complete(firstID, .success(1)))
    expectRunning(await runtime.waitForQuiescence(budget: .zero), effects: [1])

    #expect(await runtime.waitForQuiescence(budget: budget) == .quiescent)
    let childID = try #require(runtime.pendingRequests.first?.id)
    #expect(childID.endpoint == "child")
    #expect(runtime.complete(childID, .success(2)))
    #expect(await runtime.waitForQuiescence(budget: budget) == .quiescent)
    #expect(runtime.pendingRequests.isEmpty)
    #expect(store.state == 2)
    await first.value
}

@Test
@MainActor
@available(macOS 15.0, *)
func sequentialDependencyCallsUseTheSameEffectWithoutPassingAnID() async throws {
    let runtime = Runtime()
    var values: [Int] = []
    let task = runtime.start {
        do {
            values.append(try await runtime.request("first", input: "one"))
            values.append(try await runtime.request("second", input: "two"))
        } catch {
            Issue.record("Unexpected sequential request error: \(error)")
        }
    }
    defer { runtime.cancel(task.id) }

    for (endpoint, value) in [("first", 1), ("second", 2)] {
        try #require(await runtime.waitForQuiescence(budget: budget) == .quiescent)
        let request = try #require(runtime.pendingRequests.first?.id)
        try #require(request.endpoint == endpoint)
        try #require(runtime.complete(request, .success(value)))
        expectRunning(await runtime.waitForQuiescence(budget: .zero), effects: [task.id.ordinal])
    }
    try #require(await runtime.waitForQuiescence(budget: budget) == .quiescent)
    #expect(values == [1, 2])
    await task.value
}

@Test
@MainActor
@available(macOS 15.0, *)
func virtualSleepWakesOnlyAtItsDeadlineAndSupportsCancellation() async throws {
    let runtime = Runtime()
    var wakes: [Duration] = []
    var cancelled = false
    let task = runtime.start {
        do {
            try await runtime.sleep(for: .seconds(3))
            wakes.append(runtime.now)
            try await runtime.sleep(for: .seconds(5))
            wakes.append(runtime.now)
        } catch is CancellationError {
            cancelled = true
        } catch {
            Issue.record("Unexpected sleep error: \(error)")
        }
    }
    defer { runtime.cancel(task.id) }

    #expect(await runtime.waitForQuiescence(budget: budget) == .quiescent)
    #expect(runtime.pendingSleeps == [PendingSleep(id: 1, deadline: .seconds(3))])
    runtime.advance(by: .seconds(2))
    #expect(await runtime.waitForQuiescence(budget: .zero) == .quiescent)
    #expect(wakes.isEmpty)
    runtime.advance(by: .seconds(1))
    expectRunning(await runtime.waitForQuiescence(budget: .zero), effects: [1])
    #expect(await runtime.waitForQuiescence(budget: budget) == .quiescent)
    #expect(wakes == [.seconds(3)])
    #expect(runtime.pendingSleeps == [PendingSleep(id: 2, deadline: .seconds(8))])

    runtime.cancel(task.id)
    await task.value
    #expect(cancelled)
    #expect(runtime.pendingSleeps.isEmpty)
    runtime.advance(by: .seconds(10))
    #expect(wakes == [.seconds(3)])
    #expect(await runtime.waitForQuiescence(budget: .zero) == .quiescent)
}

@Test
@MainActor
func uncontrolledRealSleepExceedsTheObservationBudget() async {
    let runtime = Runtime()
    let (entered, announceEntry) = AsyncStream<Void>.makeStream()
    let task = runtime.start {
        announceEntry.yield(())
        try? await Task.sleep(for: .seconds(60))
    }
    var entries = entered.makeAsyncIterator()
    _ = await entries.next()

    expectRunning(await runtime.waitForQuiescence(budget: .milliseconds(25)), effects: [1])
    runtime.cancel(task.id)
    await task.value
    #expect(await runtime.waitForQuiescence(budget: .zero) == .quiescent)
}

@Test
@MainActor
@available(macOS 15.0, *)
func dependencySupportsFailureAndBothCancellationOrderings() async throws {
    let runtime = Runtime()
    var outcome: RequestOutcome?

    let preCancelled = runtime.start { outcome = await requestOutcome(runtime) }
    runtime.cancel(preCancelled.id)
    await preCancelled.value
    #expect(outcome == .cancelled)
    #expect(runtime.pendingRequests.isEmpty)

    let cancelled = runtime.start { outcome = await requestOutcome(runtime) }
    defer { runtime.cancel(cancelled.id) }
    #expect(await runtime.waitForQuiescence(budget: budget) == .quiescent)
    let cancelledID = try #require(runtime.pendingRequests.first?.id)
    runtime.cancel(cancelled.id)
    await cancelled.value
    #expect(outcome == .cancelled)
    #expect(!runtime.complete(cancelledID, .success(7)))

    let completed = runtime.start { outcome = await requestOutcome(runtime) }
    defer { runtime.cancel(completed.id) }
    #expect(await runtime.waitForQuiescence(budget: budget) == .quiescent)
    let completedID = try #require(runtime.pendingRequests.first?.id)
    #expect(runtime.complete(completedID, .success(7)))
    runtime.cancel(completed.id)
    await completed.value
    #expect(outcome == .success(7))
    #expect(!runtime.fail(completedID))

    let failed = runtime.start { outcome = await requestOutcome(runtime) }
    defer { runtime.cancel(failed.id) }
    #expect(await runtime.waitForQuiescence(budget: budget) == .quiescent)
    let failedID = try #require(runtime.pendingRequests.first?.id)
    #expect(runtime.fail(failedID))
    await failed.value
    #expect(outcome == .injectedFailure)
    #expect(runtime.pendingRequests.isEmpty)
    #expect(await runtime.waitForQuiescence(budget: .zero) == .quiescent)
}

@Test
@MainActor
@available(macOS 15.0, *)
func racingCancellationAndCompletionResumeExactlyOnce() async throws {
    let runtime = Runtime()
    for _ in 1...500 {
        var outcomes: [RequestOutcome] = []
        let task = runtime.start { outcomes.append(await requestOutcome(runtime)) }
        defer { runtime.cancel(task.id) }
        try #require(await runtime.waitForQuiescence(budget: budget) == .quiescent)
        let id = try #require(runtime.pendingRequests.first?.id)

        let cancellation = Task.detached { task.task.cancel() }
        let completion = Task { runtime.complete(id, .success(5)) }
        let completed = await completion.value
        await cancellation.value

        try #require(await runtime.waitForQuiescence(budget: budget) == .quiescent)
        try #require(outcomes == [completed ? .success(5) : .cancelled])
        #expect(runtime.pendingRequests.isEmpty)
        #expect(!runtime.complete(id, .success(5)))
        await task.value
    }
}

@Test
@MainActor
@available(macOS 15.0, *)
func rawCancellationIsVisibleBeforeTheHandlerRuns() async throws {
    let runtime = Runtime()
    var outcome: RequestOutcome?
    let task = runtime.start { outcome = await requestOutcome(runtime) }
    defer { runtime.cancel(task.id) }
    try #require(await runtime.waitForQuiescence(budget: budget) == .quiescent)
    let request = try #require(runtime.pendingRequests.first?.id)

    task.task.cancel()
    expectRunning(await runtime.waitForQuiescence(budget: .zero), effects: [1], requests: [request])
    try #require(await runtime.waitForQuiescence(budget: budget) == .quiescent)
    #expect(outcome == .cancelled)
    #expect(runtime.pendingRequests.isEmpty)
    await task.value
}

enum StructuredChildKind: CaseIterable, Sendable {
    case asyncLet
    case taskGroup
}

@Test(arguments: StructuredChildKind.allCases)
@MainActor
@available(macOS 15.0, *)
func structuredChildrenCannotParkTheirParent(kind: StructuredChildKind) async throws {
    let runtime = Runtime()
    var rejected: [WaitOwnershipIssue?] = []

    @MainActor @Sendable
    func child(_ endpoint: String) async -> WaitOwnershipIssue? {
        do {
            _ = try await runtime.request(endpoint, input: endpoint)
            return nil
        } catch let issue as WaitOwnershipIssue {
            return issue
        } catch {
            Issue.record("Unexpected child error: \(error)")
            return nil
        }
    }

    let parent = runtime.start {
        switch kind {
        case .asyncLet:
            async let a = child("a")
            async let b = child("b")
            let (first, second) = await (a, b)
            rejected = [first, second]
        case .taskGroup:
            rejected = await withTaskGroup(of: WaitOwnershipIssue?.self) { group in
                group.addTask { await child("a") }
                group.addTask { await child("b") }
                var issues: [WaitOwnershipIssue?] = []
                for await issue in group { issues.append(issue) }
                return issues
            }
        }
    }
    defer { runtime.cancel(parent.id) }

    let expected = WaitOwnershipIssue.inheritedEffectContext(parent.id)
    let result = await runtime.waitForQuiescence(budget: budget)
    guard case let .notQuiescent(diagnostics) = result else {
        Issue.record("A native child parked its parent")
        return
    }
    try #require(diagnostics.reason == .unsupportedWait(expected))
    #expect(diagnostics.pendingRequests.isEmpty)
    await parent.value
    #expect(rejected == [expected, expected])
    #expect(await runtime.waitForQuiescence(budget: .zero) == .notQuiescent(QuiescenceDiagnostics(
        reason: .unsupportedWait(expected), runningEffects: [], pendingRequests: [], pendingSleeps: []
    )))
}
