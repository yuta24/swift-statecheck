import Foundation
import StateCheckFixtures
import Testing
@testable import StateCheckCore

private struct PerUnitTiming: Codable {
    var steps: Int?
    var candidates: Int?
    var nanoseconds: Int
    var nanosecondsPerStep: Int?
    var nanosecondsPerCandidate: Int?
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["STATECHECK_MEASURE"] == "1"))
@MainActor
struct ShrinkQualityMeasurements {
    private static let passSets: [(label: String, names: [String]?)] = [
        ("default", nil),
        ("withoutP5", ShrinkPass.allCases.filter { $0 != .pairAdjustment }.map(\.rawValue)),
    ]

    @Test func passExclusion() async throws {
        for (label, names) in Self.passSets {
            for qualityCase in QualityCases.all {
                let summary = try await ShrinkPassOverride.$passNames.withValue(names) {
                    try await measure(qualityCase, conditions: QualityConditions())
                }
                printMetric("exclusion.\(label).\(qualityCase.name)", summary)
            }
        }
    }

    @Test func budgetSensitivity() async throws {
        for budget in [200, 1_000, 5_000] {
            for qualityCase in QualityCases.all {
                let summary = try await measure(qualityCase, conditions: QualityConditions(maxCandidates: budget))
                printMetric("budget.\(budget).\(qualityCase.name)", summary)
            }
        }
    }

    @Test func stepTiming() async throws {
        let result = try await explore(
            Cart.specification, actions: Cart.generator,
            configuration: ExplorationConfiguration(runs: 1_000, maxSteps: 30, output: OutputPolicy(includeTimings: true))
        ) { Cart.makeSystem(.fixed) }
        let steps = result.coverage.exploration.steps
        let elapsed = nanoseconds(try #require(result.timings).exploration)
        printMetric(
            "timing.perStep",
            PerUnitTiming(steps: steps, nanoseconds: elapsed, nanosecondsPerStep: steps > 0 ? elapsed / steps : nil)
        )
    }

    @Test func candidateTiming() async throws {
        var candidates = 0
        var elapsed = 0
        for seed in 0..<UInt64(20) {
            let result = try await explore(
                SyncSearch.specificationA(SyncSearchIndexedAction.self), actions: SyncSearch.indexedGenerator,
                configuration: ExplorationConfiguration(seed: seed, output: OutputPolicy(includeTimings: true))
            ) { SyncSearch.makeIndexedSystem(.buggy) }
            guard let example = result.counterexample else { continue }
            candidates += example.shrink.candidatesTried
            elapsed += nanoseconds(try #require(result.timings).shrinking)
        }
        printMetric(
            "timing.perCandidate",
            PerUnitTiming(
                candidates: candidates, nanoseconds: elapsed,
                nanosecondsPerCandidate: candidates > 0 ? elapsed / candidates : nil
            )
        )
    }

    @Test func regressionRunTime() async throws {
        let clock = ContinuousClock()
        let start = clock.now
        for qualityCase in QualityCases.all {
            _ = try await measure(qualityCase, conditions: QualityConditions())
        }
        let duration = clock.now - start
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        printMetric("timing.qualitySuite", ["seconds": seconds])
    }
}
