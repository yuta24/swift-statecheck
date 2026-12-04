import Foundation
import Testing
@testable import VerticalSlice

private let staleID = "search.displayed-result-matches-query"
private let failureContractID = "search.current-failure-clears-loading"

private func searchID(_ ordinal: Int) -> RequestID {
    RequestID(endpoint: "search", ordinal: ordinal)
}

@Test @MainActor
func findsStaleOverwriteAndShrinksToTwoQueriesAndTwoSuccesses() async throws {
    let configuration = ExplorationConfiguration()
    let explorer = Explorer { SearchSystem(.buggy) }
    let report = await explorer.explore(configuration)

    #expect(report.status == .violation)
    #expect(report.specificationID == staleID)
    #expect(report.runsExecuted <= configuration.runs)
    #expect(report.shrinkRunsExecuted > 0)
    #expect(report.shrinkRunsExecuted <= configuration.shrinkRuns)
    let originalSteps = try #require(report.originalStepCount)
    #expect(originalSteps > 4)
    #expect(report.shrunkStepCount == 4)
    try #require(report.trace.count == 4)

    guard case let .queryChanged(first) = report.trace[0].operation,
          case let .queryChanged(second) = report.trace[1].operation,
          case let .complete(newID, .success(newResponse)) = report.trace[2].operation,
          case let .complete(oldID, .success(oldResponse)) = report.trace[3].operation else {
        Issue.record("Expected two external queries followed by two successful completions")
        return
    }
    #expect(first != second)
    #expect(newID == searchID(2))
    #expect(oldID == searchID(1))
    #expect(newResponse.query == second)
    #expect(oldResponse.query == first)
    #expect(report.observed?.query == second)
    #expect(report.observed?.displayedResult?.query == first)

    let inOrder = Array(report.trace.prefix(2)) + [report.trace[3], report.trace[2]]
    let orderedReplay = await explorer.replay(inOrder)
    expectPassed(orderedReplay)
    #expect(orderedReplay.observed?.displayedResult?.query == second)
}

@Test @MainActor
func fixedSearchPassesTheSameBudgetUsingAllEventKinds() async {
    let configuration = ExplorationConfiguration()
    let report = await Explorer { SearchSystem(.fixed) }.explore(configuration)

    expectPassed(report)
    #expect(report.runsExecuted == configuration.runs)
    #expect(report.shrinkRunsExecuted == 0)
    #expect(report.coverage.eventCounts.values.allSatisfy { $0 > 0 })
    #expect(report.coverage.warnings.isEmpty)
    #expect(report.coverage.specifications[staleID]?.evaluated == configuration.runs * (1 + configuration.maxSteps))
}

@Test @MainActor
func sameSeedRepeatsChoicesVerdictAndShrink() async throws {
    let configuration = ExplorationConfiguration()
    let explorer = Explorer { SearchSystem(.buggy) }
    let baseline = await explorer.explore(configuration)
    for _ in 0..<5 {
        try #require(await explorer.explore(configuration) == baseline)
    }

    let originalTape = try #require(baseline.trialChoices?.last)
    let original = await explorer.runTrial(.choices(originalTape), maxSteps: configuration.maxSteps)
    #expect(original.choices == originalTape)
    #expect(original.verdict == .violation(staleID))
    #expect(original.trace.count == baseline.originalStepCount)

    let shrunkTape = try #require(baseline.shrunkChoices)
    let shrunk = await explorer.runTrial(.choices(shrunkTape), maxSteps: configuration.maxSteps)
    #expect(shrunk.verdict == .violation(staleID))
    #expect(shrunk.trace == baseline.trace)
}

@Test @MainActor
func replaysSavedJSONUsingOnlyTheConcreteTrace() async throws {
    let explorer = Explorer { SearchSystem(.buggy) }
    let discovered = await explorer.explore(ExplorationConfiguration())
    let fullReport = try JSONEncoder().encode(discovered)
    #expect(try JSONDecoder().decode(ExplorationReport.self, from: fullReport) == discovered)
    let trace = try JSONDecoder().decode(TraceDocument.self, from: fullReport)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("trace.json")
    try JSONEncoder().encode(trace).write(to: file)
    let data = try Data(contentsOf: file)
    let document = try JSONDecoder().decode(TraceDocument.self, from: data)
    let replayed = await explorer.replay(document.trace)

    #expect(replayed.status == .violation)
    #expect(replayed.specificationID == discovered.specificationID)
    #expect(replayed.observed == discovered.observed)
    #expect(replayed.trace == discovered.trace)
    #expect(replayed.seed == nil)
    #expect(replayed.trialChoices == nil)
    #expect(replayed.shrunkChoices == nil)

    let fixed = await Explorer { SearchSystem(.fixed) }.replay(document.trace)
    expectPassed(fixed)
    #expect(fixed.observed?.displayedResult?.query == discovered.observed?.query)
}

@Test @MainActor
func shrinkingRejectsADifferentSpecificationViolationAndHonorsItsBudget() async {
    let specification = Specification(invariants: [
        Invariant(id: "reject-a") { $0.query != "a" },
        Invariant(id: "reject-ab") { $0.query != "ab" },
    ])
    let explorer = Explorer(specification: specification) { SearchSystem(.fixed) }
    let original = await explorer.runTrial(.choices([0, 1]), maxSteps: 1)
    #expect(original.verdict == .violation("reject-ab"))
    var attemptedVerdicts: [Verdict] = []
    let result = await shrink(original, budget: 12) { choices in
        let candidate = await explorer.runTrial(.choices(choices), maxSteps: 1)
        attemptedVerdicts.append(candidate.verdict)
        return candidate
    }
    #expect(attemptedVerdicts.contains(.violation("reject-a")))
    #expect(result.trial == original)

    let limited = await shrink(original, budget: 1) { choices in
        await explorer.runTrial(.choices(choices), maxSteps: 1)
    }
    #expect(limited.runs == 1)
    #expect(limited.trial == original)
}

@Test @MainActor
func exhaustedTapeStopsBeforeAPartialOperationAndClampsValues() async {
    let explorer = Explorer { SearchSystem(.fixed) }
    let trial = await explorer.runTrial(.choices([Int.min, Int.max, Int.max]), maxSteps: 10)
    #expect(trial.verdict == .passed)
    #expect(trial.choices == [Int.min, Int.max])
    #expect(trial.trace == [TraceStep(.queryChanged("abc"), virtualTimeMilliseconds: 0)])
}

@Test @MainActor
func expiredObservationBudgetKeepsTheExplorationInconclusive() async throws {
    let explorer = Explorer { SearchSystem(.fixed) }
    let configuration = ExplorationConfiguration(observationBudget: .zero)
    let report = await explorer.explore(configuration)

    #expect(report.status == .notQuiescent)
    #expect(report.runsExecuted == 1)
    #expect(report.shrinkRunsExecuted == 0)
    #expect(report.specificationID == nil)
    let diagnostics = try #require(report.observationFailure)
    #expect(diagnostics.reason == .budgetExceeded)
    #expect(diagnostics.runningEffects == [EffectID(ordinal: 1)])
    #expect(report.coverage.actionCounts["queryChanged"] == 1)
    #expect(report.coverage.specifications[staleID]?.evaluated == 1)
}

@Test @MainActor
func anUnobservableChildWaitReportsItsReason() async throws {
    let explorer = Explorer {
        SearchSystem(.fixed) { runtime, query in
            async let result = runtime.request("search", input: query)
            return try await result
        }
    }
    let report = await explorer.replay([TraceStep(.queryChanged("a"), virtualTimeMilliseconds: 0)])
    let diagnostics = try #require(report.observationFailure)
    #expect(report.status == .notQuiescent)
    #expect(diagnostics.reason == .unsupportedWait(.inheritedEffectContext(EffectID(ordinal: 1))))
}

@Test @MainActor
func coverageDistinguishesSkippedContractsAndUngeneratedActions() async {
    let explorer = Explorer { SearchSystem(.fixed) }
    let report = await explorer.replay([
        TraceStep(.queryChanged("a"), virtualTimeMilliseconds: 0),
        TraceStep(.advanceTime(milliseconds: 1), virtualTimeMilliseconds: 1),
    ])
    let coverage = report.coverage
    #expect(coverage.specifications[failureContractID] == Coverage.Evaluations(evaluated: 2, applied: 0, notApplicable: 2))
    #expect(coverage.warnings == [.init(kind: .specificationNeverApplied, id: failureContractID)])

    let noActions = await explorer.explore(ExplorationConfiguration(runs: 2, maxSteps: 0))
    #expect(noActions.coverage.specifications[staleID]?.evaluated == 2)
    #expect(noActions.coverage.actionCounts["queryChanged"] == 0)
    #expect(noActions.coverage.warnings.contains(.init(kind: .actionNeverGenerated, id: "queryChanged")))
}

@Test @MainActor
func advancingVirtualTimeReleasesARequestAndReplaysItsFailure() async throws {
    let explorer = Explorer {
        SearchSystem(.fixed) { runtime, query in
            try await runtime.sleep(for: .milliseconds(3))
            return try await runtime.request("search", input: query)
        }
    }
    let generated = await explorer.runTrial(.choices([0, 0, 1, 2, 1, 1, 1, 0, 1]), maxSteps: 10)
    #expect(generated.trace == [
        TraceStep(.queryChanged("a"), virtualTimeMilliseconds: 0),
        TraceStep(.advanceTime(milliseconds: 2), virtualTimeMilliseconds: 2),
        TraceStep(.advanceTime(milliseconds: 1), virtualTimeMilliseconds: 3),
        TraceStep(.complete(searchID(1), .failure), virtualTimeMilliseconds: 3),
    ])
    let encoded = try JSONEncoder().encode(TraceDocument(trace: generated.trace))
    let document = try JSONDecoder().decode(TraceDocument.self, from: encoded)
    let replay = await explorer.replay(document.trace)
    expectPassed(replay)
    #expect(replay.coverage.specifications[failureContractID]?.applied == 1)
    #expect(replay.observed?.isLoading == false)

    let clockMismatch = await explorer.replay([TraceStep(.advanceTime(milliseconds: 2), virtualTimeMilliseconds: 1)])
    #expect(clockMismatch.status == .invalidTrace)
    let earlyCompletion = await explorer.replay(Array(document.trace.prefix(2)) + [
        TraceStep(.complete(searchID(1), .failure), virtualTimeMilliseconds: 2),
    ])
    #expect(earlyCompletion.status == .invalidTrace)
    #expect(earlyCompletion.invalidTraceReason?.contains("search#1") == true)
}

@Test @MainActor
func testingHelperReportsOnlyTheFinalOutcome() async {
    let configuration = ExplorationConfiguration()
    var issues: [String] = []
    let buggy = await Explorer { SearchSystem(.buggy) }.explore(configuration)
    expectPassed(buggy) { message, _ in issues.append(message) }
    #expect(issues.count == 1)
    #expect(issues.first?.contains(staleID) == true)

    let fixed = await Explorer { SearchSystem(.fixed) }.explore(configuration)
    expectPassed(fixed) { message, _ in issues.append(message) }
    #expect(issues.count == 1)
}
