import StateCheckCore

public enum StoreProbe {
    public static let countNonNegativeID: SpecificationID = "probe.count-non-negative"
    public static let noPendingAtBoundaryID: SpecificationID = "probe.no-pending-at-boundary"
    public static let startWorkCompletesOnceID: SpecificationID = "probe.start-work-completes-once"

    @MainActor
    public static let specification = Specification<ProbeFeature.State, ProbeFeature.Action> {
        Invariant(countNonNegativeID) { $0.count >= 0 }
        // Holds only if the boundary waits for the effect: a quiescent boundary has no response left.
        Invariant(noPendingAtBoundaryID) { $0.pending == 0 }
        Contract(startWorkCompletesOnceID, when: { action -> Bool? in action == .startWork ? true : nil }) {
            before, _, after in after.completed == before.completed + 1
        }
    }

    @MainActor
    public static let effectFreeActions = ActionGenerator<ProbeFeature.State, ProbeFeature.Action> {
        ActionKind("decrement", action: .decrement)
    }

    /// The only effectful external action. The internal response has no ActionKind.
    @MainActor
    public static let workActions = ActionGenerator<ProbeFeature.State, ProbeFeature.Action> {
        ActionKind("startWork", action: .startWork)
    }
}
