import StateCheckCore
import StateCheckFixtures
import Testing

// T13 (DESIGN.md §7.3, §8.2): explorations that run at the same time do not interfere with each
// other. Explorations run on the main actor, so this checks interleaving, not multithreading;
// the Thread Sanitizer job in .github/workflows/stability.yml covers the latter.

/// The parts of a result that must not depend on what else is running.
struct ParallelExplorationSummary: Sendable, Equatable {
    var verdict: Verdict
    var runsExecuted: Int
    var choices: ChoiceSequence?
    var actions: [CartAction?]
    var coverage: CoverageReport
}

@MainActor
func summarizeCartExplorationForParallelTests(seed: UInt64) async throws -> ParallelExplorationSummary {
    let result = try await explore(
        Cart.specification,
        actions: Cart.generator,
        configuration: ExplorationConfiguration(seed: seed, runs: 20, maxSteps: 10)
    ) {
        Cart.makeSystem(.allowsZeroQuantity)
    }
    return ParallelExplorationSummary(
        verdict: result.verdict,
        runsExecuted: result.runsExecuted,
        choices: result.counterexample?.choices,
        actions: result.counterexample?.steps.map(\.action) ?? [],
        coverage: result.coverage
    )
}

@MainActor
struct ParallelExplorationTests {
    // nonisolated: `@Test(arguments:)` reads this outside the main actor (Swift 6.4.2).
    nonisolated static let seeds: [UInt64] = Array(0..<16)

    /// Swift Testing runs the 16 cases in parallel. Inside each case, two explorations also run
    /// at the same time. Each must equal the same exploration run alone.
    @Test(arguments: seeds)
    func concurrentExplorationsMatchSequentialOnes(seed: UInt64) async throws {
        let sequential = try await summarizeCartExplorationForParallelTests(seed: seed)
        let sequentialOther = try await summarizeCartExplorationForParallelTests(seed: seed + 1_000)

        async let first = summarizeCartExplorationForParallelTests(seed: seed)
        async let second = summarizeCartExplorationForParallelTests(seed: seed + 1_000)
        let concurrent = try await first
        let concurrentOther = try await second

        #expect(concurrent == sequential)
        #expect(concurrentOther == sequentialOther)
    }

    /// Many explorations started at once from a task group equal the same explorations run one
    /// after another.
    @Test func taskGroupOfExplorationsMatchesSequentialRuns() async throws {
        var sequential: [UInt64: ParallelExplorationSummary] = [:]
        for seed in Self.seeds {
            sequential[seed] = try await summarizeCartExplorationForParallelTests(seed: seed)
        }

        let concurrent = try await withThrowingTaskGroup(
            of: (UInt64, ParallelExplorationSummary).self
        ) { group in
            for seed in Self.seeds {
                group.addTask {
                    (seed, try await summarizeCartExplorationForParallelTests(seed: seed))
                }
            }
            var collected: [UInt64: ParallelExplorationSummary] = [:]
            for try await (seed, summary) in group {
                collected[seed] = summary
            }
            return collected
        }

        #expect(concurrent == sequential)
    }
}
