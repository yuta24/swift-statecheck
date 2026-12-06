#if TCA
import StateCheckCore
import StateCheckTesting
import Testing
import StateCheckTCA

@Suite
@MainActor
struct StoreSmokeTests {
    @Test func effectFreeActionExercisesCore() async throws {
        typealias System = StoreSystem<SmokeFixture.State, SmokeFixture.Action>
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

        let failed = try #require(await expectViolation(
            of: specificationID, specification, actions: actions, configuration: configuration
        ) {
            System(initialState: SmokeFixture.State(), isExternalAction: { _ in true },
                   configureDependencies: { _, scope in scope.declareNoDependencies() }) {
                SmokeFixture.reduce(&$0, $1, allowsNegative: true)
                return .none
            }
        })
        #expect(failed.verdict == .violated(specificationID))
        let counterexample = try #require(failed.counterexample)
        #expect(counterexample.steps.map(\.action) == [.decrement])

        var applied: [SmokeFixture.Action] = []
        var repaired: System?
        var observed: [Int] = []
        let repairedSpecification = Specification<SmokeFixture.State, SmokeFixture.Action> {
            Invariant(specificationID) { state in
                observed.append(state.count)
                return state.count == 0
            }
        }
        let passed = try #require(await expectNoViolations(
            repairedSpecification, actions: actions, configuration: configuration
        ) {
            let system = System(initialState: SmokeFixture.State(), isExternalAction: { _ in true },
                                configureDependencies: { _, scope in scope.declareNoDependencies() }) { state, action in
                applied.append(action)
                SmokeFixture.reduce(&state, action, allowsNegative: false)
                return .none
            }
            repaired = system
            return system
        })
        #expect(passed.verdict == .passed)
        #expect(applied == [.decrement])
        #expect(observed == [0, 0])
        let released = try #require(repaired)
        #expect(throws: StoreSystemError.tornDown) { try released.snapshot() }
    }
}
#endif
