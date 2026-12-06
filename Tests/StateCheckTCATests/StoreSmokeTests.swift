#if TCA
import StateCheckCore
import StateCheckTesting
import Testing
@testable import StateCheckTCA

@Suite
@MainActor
struct StoreSmokeTests {
    @Test func effectFreeActionExercisesCore() async throws {
        let specificationID: SpecificationID = "smoke.count-non-negative"
        let specification = Specification<SmokeFixture.State, SmokeFixture.Action> {
            Invariant(specificationID) { $0.count >= 0 }
        }
        let actions = ActionGenerator<SmokeFixture.State, SmokeFixture.Action> {
            ActionKind("decrement", action: .decrement)
        }
        let configuration = ExplorationConfiguration(
            seed: 0, runs: 1, maxSteps: 1, shrinking: .init(isEnabled: false)
        )

        let direct = SynchronousStoreSystem(initialState: SmokeFixture.State()) {
            SmokeFixture.reduce(&$0, $1, allowsNegative: true)
        }
        direct.send(.decrement)
        #expect(direct.snapshot().count == -1)

        let failed = try #require(await expectViolation(
            of: specificationID, specification, actions: actions, configuration: configuration
        ) {
            SynchronousStoreSystem(initialState: SmokeFixture.State()) {
                SmokeFixture.reduce(&$0, $1, allowsNegative: true)
            }
        })
        #expect(failed.verdict == .violated(specificationID))
        let counterexample = try #require(failed.counterexample)
        #expect(counterexample.steps.map(\.action) == [.decrement])

        var applied: [SmokeFixture.Action] = []
        var repaired: SynchronousStoreSystem<SmokeFixture.State, SmokeFixture.Action>?
        let passed = try #require(await expectNoViolations(
            specification, actions: actions, configuration: configuration
        ) {
            let system = SynchronousStoreSystem(initialState: SmokeFixture.State()) { state, action in
                applied.append(action)
                SmokeFixture.reduce(&state, action, allowsNegative: false)
            }
            repaired = system
            return system
        })
        #expect(passed.verdict == .passed)
        #expect(applied == [.decrement])
        #expect(repaired?.snapshot().count == 0)
    }
}
#endif
