import Foundation
import StateCheckFixtures
import Testing
@testable import StateCheckCore

/// Fixed conditions of DESIGN.md §4.5.
struct QualityConditions: Codable, Equatable, Sendable {
    var seeds: Int = 200          // master seeds 0..<seeds
    var runs: Int = 100
    var maxSteps: Int = 30
    var maxCandidates: Int = 1_000
}

/// One master seed's outcome.
struct SeedOutcome: Equatable, Sendable {
    var detected: Bool            // verdict == .violated(target)
    var shrunkSteps: Int?         // counterexample.steps.count when detected
    var shrunkValueCount: Int?    // counterexample.choices.values.count when detected
    var candidatesTried: Int
    var budgetExhausted: Bool     // shrink.stoppedBy == .candidateBudget
    var acceptedByPass: [String: Int]
}

/// Aggregated figures for one fixture (the unit of the baseline file).
struct QualitySummary: Codable, Equatable, Sendable {
    var minimalSteps: Int
    var detected: Int
    var shortest: Int
    var stepHistogram: [String: Int]        // "4": 180, "5": 12, ...
    var budgetExhaustedSeeds: Int
    var totalCandidates: Int
    var acceptedByPass: [String: Int]
}

struct QualityCase: Sendable {
    let name: String               // baseline key, e.g. "cart.allowsZeroQuantity"
    let minimalSteps: Int
    /// Overrides the shortest test for cases measured on choice values (part C).
    let isShortest: @Sendable (SeedOutcome) -> Bool
    let run: @MainActor @Sendable (_ seed: UInt64, _ conditions: QualityConditions) async throws -> SeedOutcome
}

@MainActor
private func runSeed<System: TestSystem>(
    _ specification: Specification<System.State, System.Action>,
    actions: ActionGenerator<System.State, System.Action>,
    target: SpecificationID,
    seed: UInt64,
    conditions: QualityConditions,
    makeSystem: @MainActor () async throws -> System
) async throws -> SeedOutcome {
    let result = try await explore(
        specification, actions: actions,
        configuration: ExplorationConfiguration(
            seed: seed, runs: conditions.runs, maxSteps: conditions.maxSteps,
            shrinking: ShrinkConfiguration(maxCandidates: conditions.maxCandidates)
        ),
        makeSystem: makeSystem
    )
    return outcome(of: result, target: target)
}

func outcome<State, Action>(of result: ExplorationResult<State, Action>, target: SpecificationID) -> SeedOutcome {
    guard result.verdict == .violated(target), let example = result.counterexample else {
        return SeedOutcome(
            detected: false, shrunkSteps: nil, shrunkValueCount: nil, candidatesTried: 0,
            budgetExhausted: false, acceptedByPass: [:]
        )
    }
    return SeedOutcome(
        detected: true, shrunkSteps: example.steps.count, shrunkValueCount: example.choices.values.count,
        candidatesTried: example.shrink.candidatesTried,
        budgetExhausted: example.shrink.stoppedBy == .candidateBudget,
        acceptedByPass: example.shrink.acceptedByPass
    )
}

private func stepCountIsMinimal(_ minimalSteps: Int) -> @Sendable (SeedOutcome) -> Bool {
    { $0.detected && $0.shrunkSteps == minimalSteps }
}

enum QualityCases {
    /// The six cases of §4.1, in this order.
    static let all: [QualityCase] = [
        QualityCase(name: "cart.allowsZeroQuantity", minimalSteps: 2, isShortest: stepCountIsMinimal(2)) { seed, conditions in
            try await runSeed(
                Cart.specification, actions: Cart.generator, target: Cart.positiveQuantityID,
                seed: seed, conditions: conditions
            ) { Cart.makeSystem(.allowsZeroQuantity) }
        },
        QualityCase(name: "cart.removesFirstItem", minimalSteps: 3, isShortest: stepCountIsMinimal(3)) { seed, conditions in
            try await runSeed(
                Cart.specification, actions: Cart.generator, target: Cart.removeDeletesOnlyTargetID,
                seed: seed, conditions: conditions
            ) { Cart.makeSystem(.removesFirstItem) }
        },
        QualityCase(name: "syncSearch.indexed.A", minimalSteps: 4, isShortest: stepCountIsMinimal(4)) { seed, conditions in
            try await runSeed(
                SyncSearch.specificationA(SyncSearchIndexedAction.self), actions: SyncSearch.indexedGenerator,
                target: SyncSearch.displayedResultMatchesQueryID, seed: seed, conditions: conditions
            ) { SyncSearch.makeIndexedSystem(.buggy) }
        },
        QualityCase(name: "syncSearch.ordinal.A", minimalSteps: 4, isShortest: stepCountIsMinimal(4)) { seed, conditions in
            try await runSeed(
                SyncSearch.specificationA(SyncSearchOrdinalAction.self),
                actions: try SyncSearch.ordinalGenerator(maxSteps: conditions.maxSteps),
                target: SyncSearch.displayedResultMatchesQueryID, seed: seed, conditions: conditions
            ) { SyncSearch.makeOrdinalSystem(.buggy) }
        },
        QualityCase(name: "syncSearch.indexed.B", minimalSteps: 3, isShortest: stepCountIsMinimal(3)) { seed, conditions in
            try await runSeed(
                SyncSearch.specificationB(SyncSearchIndexedAction.self), actions: SyncSearch.indexedGenerator,
                target: SyncSearch.displayedResultIsLatestID, seed: seed, conditions: conditions
            ) { SyncSearch.makeIndexedSystem(.buggy) }
        },
        QualityCase(name: "syncSearch.ordinal.B", minimalSteps: 3, isShortest: stepCountIsMinimal(3)) { seed, conditions in
            try await runSeed(
                SyncSearch.specificationB(SyncSearchOrdinalAction.self),
                actions: try SyncSearch.ordinalGenerator(maxSteps: conditions.maxSteps),
                target: SyncSearch.displayedResultIsLatestID, seed: seed, conditions: conditions
            ) { SyncSearch.makeOrdinalSystem(.buggy) }
        },
    ]
}

@MainActor
func measure(_ qualityCase: QualityCase, conditions: QualityConditions) async throws -> QualitySummary {
    var summary = QualitySummary(
        minimalSteps: qualityCase.minimalSteps, detected: 0, shortest: 0, stepHistogram: [:],
        budgetExhaustedSeeds: 0, totalCandidates: 0, acceptedByPass: [:]
    )
    for seed in 0..<UInt64(conditions.seeds) {
        let outcome = try await qualityCase.run(seed, conditions)
        guard outcome.detected else { continue }
        summary.detected += 1
        if qualityCase.isShortest(outcome) { summary.shortest += 1 }
        if let steps = outcome.shrunkSteps {
            summary.stepHistogram[String(steps), default: 0] += 1
            if steps < qualityCase.minimalSteps {
                Issue.record("The minimal step count assumed for \(qualityCase.name) no longer holds: seed \(seed) shrank to \(steps) steps.")
            }
        }
        if outcome.budgetExhausted { summary.budgetExhaustedSeeds += 1 }
        summary.totalCandidates += outcome.candidatesTried
        for (pass, count) in outcome.acceptedByPass { summary.acceptedByPass[pass, default: 0] += count }
    }
    return summary
}

struct QualityBaseline: Codable, Equatable {
    var conditions: QualityConditions
    var fixtures: [String: QualitySummary]

    /// Reads ShrinkQualityBaseline.json next to this file.
    static func load() throws -> QualityBaseline {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("ShrinkQualityBaseline.json")
        return try JSONDecoder().decode(QualityBaseline.self, from: Data(contentsOf: url))
    }
}

/// Prints one line: "STATECHECK-METRIC " + one-line JSON with sorted keys.
func printMetric<T: Encodable>(_ label: String, _ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(value), let json = String(data: data, encoding: .utf8) else {
        print("STATECHECK-METRIC {\"label\":\"\(label)\",\"error\":\"encoding failed\"}")
        return
    }
    print("STATECHECK-METRIC \(label) \(json)")
}

func nanoseconds(_ duration: Duration) -> Int {
    Int(duration.components.seconds) * 1_000_000_000 + Int(duration.components.attoseconds / 1_000_000_000)
}
