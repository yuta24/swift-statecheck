import Foundation
import Testing

@MainActor
struct ShrinkQualityTests {
    @Test(arguments: QualityCases.all.map(\.name))
    func doesNotFallBelowBaseline(caseName: String) async throws {
        let baseline = try QualityBaseline.load()
        try #require(baseline.conditions == QualityConditions())
        let qualityCase = try #require(QualityCases.all.first { $0.name == caseName })
        let expected = try #require(baseline.fixtures[caseName])

        let summary = try await measure(qualityCase, conditions: QualityConditions())

        #expect(summary.detected >= expected.detected)
        #expect(summary.shortest >= expected.shortest)
        printMetric("quality.\(caseName)", summary)
    }

    @Test func baselineCoversEveryCase() throws {
        let baseline = try QualityBaseline.load()
        #expect(Set(baseline.fixtures.keys) == Set(QualityCases.all.map(\.name)))
        #expect(baseline.conditions == QualityConditions())
        for qualityCase in QualityCases.all {
            #expect(baseline.fixtures[qualityCase.name]?.minimalSteps == qualityCase.minimalSteps)
        }
    }

    @Test func measurementIsDeterministic() async throws {
        let qualityCase = try #require(QualityCases.all.first { $0.name == "cart.allowsZeroQuantity" })
        let conditions = QualityConditions(seeds: 10)
        let first = try await measure(qualityCase, conditions: conditions)
        let second = try await measure(qualityCase, conditions: conditions)
        #expect(first == second)
    }
}
