@MainActor
func runTrial<System: TestSystem>(
    plan: TrialPlan<System.State, System.Action>,
    specification: Specification<System.State, System.Action>,
    makeSystem: @MainActor () async throws -> System
) async -> TrialOutcome<System.State, System.Action> {
    fatalError("PR-6")
}
