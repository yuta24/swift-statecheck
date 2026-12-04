import Foundation
import Testing
@testable import StateCheckCore

@MainActor
@Suite("SpecificationTests: PR-2")
struct SpecificationTests {
    typealias Spec = Specification<Int, String>

    // MARK: Evaluation forms

    @Test func booleanInvariantMapsToSatisfiedAndViolated() {
        let invariant = Invariant<Int>("a") { $0 >= 0 }
        #expect(invariant.evaluateState(1) == .satisfied)
        #expect(invariant.evaluateState(-1) == .violated())
    }

    @Test func actionContractWithoutActionIsNotApplicable() {
        let contract = Contract<Int, String>("c") { before, _, after in
            before < after ? .satisfied : .violated(message: "no increase")
        }
        let none = Transition<Int, String>(before: 0, after: 1, action: nil, stepIndex: 0)
        let some = Transition<Int, String>(before: 1, after: 0, action: "x", stepIndex: 1)
        #expect(contract.evaluateTransition(none) == .notApplicable)
        #expect(contract.evaluateTransition(some) == .violated(message: "no increase"))
    }

    @Test func patternContractDistinguishesNotApplicableFromSatisfied() {
        let contract = Contract<Int, String>("p", when: { Int($0) }) { before, n, after in after == before + n }
        func t(_ before: Int, _ after: Int, _ action: String?) -> Transition<Int, String> {
            Transition(before: before, after: after, action: action, stepIndex: 0)
        }
        #expect(contract.evaluateTransition(t(1, 3, "2")) == .satisfied)
        #expect(contract.evaluateTransition(t(1, 4, "2")) == .violated())
        #expect(contract.evaluateTransition(t(1, 1, "other")) == .notApplicable)
        #expect(contract.evaluateTransition(t(1, 1, nil)) == .notApplicable)
    }

    // MARK: Order and IDs

    @Test func reportOrderIsInvariantsThenContractsEachInDeclarationOrder() {
        let spec = Spec {
            Contract<Int, String>("c1") { _, _, _ in .satisfied }
            Invariant<Int>("i1") { _ in true }
            Contract<Int, String>("c2") { _, _, _ in .satisfied }
            Invariant<Int>("i2") { _ in true }
        }
        #expect(spec.ids == ["i1", "i2", "c1", "c2"])
        #expect(spec.items.map(\.kind) == [.invariant, .invariant, .contract, .contract])
    }

    @Test func duplicateIDsAreDetectedAcrossKinds() {
        let ok = Spec {
            Invariant<Int>("a") { _ in true }
            Contract<Int, String>("b") { _, _, _ in .satisfied }
        }
        #expect(ok.firstDuplicateID == nil)
        let dup = Spec {
            Invariant<Int>("a") { _ in true }
            Contract<Int, String>("a") { _, _, _ in .satisfied }
        }
        #expect(dup.firstDuplicateID == "a")
    }

    @Test func builderSupportsOptionalAndLoops() {
        let flag = true
        let spec = Spec {
            if flag { Invariant<Int>("opt") { _ in true } }
            for n in 0..<2 { Invariant<Int>(SpecificationID("loop\(n)")) { _ in true } }
        }
        #expect(spec.ids == ["opt", "loop0", "loop1"])
    }

    @Test func allSpecificationsAreEvaluatedAfterAViolationAndPrimaryIsFirstInReportOrder() {
        let spec = Spec {
            Contract<Int, String>("c") { _, _, _ in .violated() }
            Invariant<Int>("i1") { _ in true }
            Invariant<Int>("i2") { _ in false }
            Invariant<Int>("i3") { _ in false }
        }
        let results = spec.evaluateBoundary(Transition(before: 0, after: 1, action: "a", stepIndex: 0))
        #expect(results.map(\.id) == ["i1", "i2", "i3", "c"])
        #expect(results.map(\.isViolation) == [false, true, true, true])
        #expect(SpecificationResult.primaryViolation(in: results)?.id == "i2")
    }

    @Test func initialBoundaryEvaluatesInvariantsOnly() {
        let spec = Spec {
            Invariant<Int>("i") { $0 == 0 }
            Contract<Int, String>("c") { _, _, _ in .violated() }
        }
        let results = spec.evaluateInvariants(0)
        #expect(results.map(\.id) == ["i"])
        #expect(results.allSatisfy { $0.evaluation == .satisfied })
    }

    // MARK: Coverage aggregation

    @Test func appliedIsSatisfiedPlusViolatedAndEvaluatedIsAppliedPlusNotApplicable() {
        var coverage = Coverage(specificationIDs: ["s"], actionKindNames: [])
        for evaluation in [Evaluation.satisfied, .violated(), .notApplicable] {
            coverage.recordEvaluations([SpecificationResult(id: "s", kind: .invariant, evaluation: evaluation)])
        }
        let counts = coverage.specifications["s"]
        #expect(counts?.applied == 2)
        #expect(counts?.evaluated == 3)
        #expect(counts?.satisfied == 1)
        #expect(counts?.violated == 1)
        #expect(counts?.notApplicable == 1)
        #expect(counts?.evaluated == (counts?.applied ?? -1) + (counts?.notApplicable ?? -1))
    }

    @Test func selectionBoundariesFollowTheDefinition() {
        var coverage = Coverage(specificationIDs: [], actionKindNames: ["a", "b"])
        coverage.recordSelectionBoundary(enabledKinds: ["a", "b"])
        coverage.recordSelectionBoundary(enabledKinds: ["a"])
        coverage.recordSelectionBoundary(enabledKinds: [])  // dead end counts
        #expect(coverage.selectionBoundaries == 3)
        #expect(coverage.deadEnds == 1)
        #expect(coverage.actionKinds["a"]?.enabled == 2)
        #expect(coverage.actionKinds["b"]?.enabled == 1)

        // The last boundary of a trial counts only if selection was attempted there.
        #expect(TrialStop.deadEnd.countsAsSelectionBoundary)
        #expect(!TrialStop.maxSteps.countsAsSelectionBoundary)
        #expect(!TrialStop.violation.countsAsSelectionBoundary)
        #expect(!TrialStop.completed.countsAsSelectionBoundary)
        #expect(!TrialStop.systemError.countsAsSelectionBoundary)
    }

    @Test func mergeAddsEveryCounter() {
        var a = Coverage(specificationIDs: ["s"], actionKindNames: ["k"])
        a.recordTrial(); a.recordStep()
        a.recordSelectionBoundary(enabledKinds: ["k"]); a.recordGenerated(kind: "k")
        a.recordEvaluations([SpecificationResult(id: "s", kind: .invariant, evaluation: .satisfied)])
        var b = a
        b.recordSelectionBoundary(enabledKinds: [])
        a.merge(b)
        #expect(a.trials == 2)
        #expect(a.steps == 2)
        #expect(a.selectionBoundaries == 3)
        #expect(a.deadEnds == 1)
        #expect(a.actionKinds["k"] == ActionKindCounts(enabled: 2, generated: 2))
        #expect(a.specifications["s"]?.satisfied == 2)
    }

    // MARK: Warnings

    @Test func warningsCoverNeverAppliedNeverEnabledNeverGeneratedInDeclarationOrder() {
        var exploration = Coverage(specificationIDs: ["i", "c", "d"], actionKindNames: ["x", "y", "z"])
        exploration.recordEvaluations([
            SpecificationResult(id: "i", kind: .invariant, evaluation: .satisfied),
            SpecificationResult(id: "c", kind: .contract, evaluation: .notApplicable),
        ])
        exploration.recordSelectionBoundary(enabledKinds: ["x", "y"])
        exploration.recordGenerated(kind: "x")
        let report = CoverageReport(
            exploration: exploration, shrinking: nil,
            specificationIDs: ["i", "c", "d"], actionKindNames: ["x", "y", "z"])
        #expect(report.warnings == [
            CoverageWarning(code: .specificationNeverApplied, subject: "c"),
            CoverageWarning(code: .specificationNeverApplied, subject: "d"),
            CoverageWarning(code: .actionKindNeverGenerated, subject: "y"),
            CoverageWarning(code: .actionKindNeverEnabled, subject: "z"),
        ])
    }

    @Test func warningsIgnoreShrinkingCoverage() {
        var exploration = Coverage(specificationIDs: ["s"], actionKindNames: ["k"])
        exploration.recordEvaluations([SpecificationResult(id: "s", kind: .invariant, evaluation: .satisfied)])
        exploration.recordSelectionBoundary(enabledKinds: ["k"])
        exploration.recordGenerated(kind: "k")
        let shrinking = Coverage(specificationIDs: ["s"], actionKindNames: ["k"])  // all zero
        let report = CoverageReport(
            exploration: exploration, shrinking: shrinking, specificationIDs: ["s"], actionKindNames: ["k"])
        #expect(report.warnings.isEmpty)
        #expect(report.shrinking == shrinking)
    }

    @Test func coverageRoundTripsThroughCodable() throws {
        var coverage = Coverage(specificationIDs: ["s"], actionKindNames: ["k"])
        coverage.recordSelectionBoundary(enabledKinds: ["k"])
        let data = try JSONEncoder().encode(coverage)
        #expect(try JSONDecoder().decode(Coverage.self, from: data) == coverage)
    }

    @Test func duplicateIDsAndKindNamesDoNotTrap() {
        let coverage = Coverage(specificationIDs: ["s", "s"], actionKindNames: ["k", "k"])
        #expect(coverage.specifications.count == 1)
        #expect(coverage.actionKinds.count == 1)
    }
}
