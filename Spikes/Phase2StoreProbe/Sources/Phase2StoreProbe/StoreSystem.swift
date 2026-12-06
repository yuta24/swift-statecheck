import ComposableArchitecture
import StateCheckCore

public enum StoreSystemError: Error { case tornDown }

extension NotQuiescentReason.Code {
    /// A tracked effect is still running at the synchronous re-check. Not timing dependent, so the
    /// explorer waits again with the remaining budget (DESIGN §6.2).
    public static let probeEffectInFlight = Self(rawValue: "probe.effectInFlight")
}

/// `TestSystem` over a TCA `Store` (DESIGN §11.1). Boundaries are observable when no tracked
/// effect is running. Effects not created with `Effect.tracked` are invisible to this adapter.
@MainActor
public final class StoreSystem: TestSystem {
    public typealias State = ProbeFeature.State
    public typealias Action = ProbeFeature.Action

    public let tracker: EffectTracker
    private var store: StoreOf<ProbeFeature>?
    private var tasks: [StoreTask] = []
    public private(set) var sentActions: [Action] = []
    public private(set) var tearDownReport: IsolationReport?

    public init(
        variant: ProbeFeature.Variant = .correct,
        workGate: (@MainActor @Sendable () async -> Bool)? = nil
    ) {
        let tracker = EffectTracker()
        self.tracker = tracker
        self.store = Store(initialState: ProbeFeature.State()) {
            ProbeFeature(tracker: tracker, variant: variant, workGate: workGate)
        }
    }

    public func send(_ action: Action) async throws {
        guard let store else { throw StoreSystemError.tornDown }
        sentActions.append(action)
        // The reducer runs synchronously here, so a returned tracked effect is already counted.
        tasks.append(store.send(action))
    }

    public func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        if await tracker.waitUntilIdle(timeout: budget.wallClock) { return .quiescent }
        // On caller cancellation, pass a synchronous hint so Core can handle the interruption.
        if Task.isCancelled { return currentBoundary() }
        return .notQuiescent(.init(
            code: .observationBudgetExceeded,
            detail: "\(tracker.inFlightCount) tracked effect(s) still running"
        ))
    }

    public func currentBoundary() -> BoundaryResult {
        tracker.inFlightCount == 0 ? .quiescent : .notQuiescent(.init(code: .probeEffectInFlight))
    }

    public func snapshot() throws -> State {
        guard let store else { throw StoreSystemError.tornDown }
        return store.state
    }

    public func tearDown(_ end: TrialEnd) async -> IsolationReport {
        // Close delivery on the main actor before issuing cancellation or suspending.
        tracker.stopDelivery()
        store = nil
        for task in tasks { task.cancel() }
        tasks.removeAll()
        // Keep the bounded wait alive even when the exploration invoking tearDown was cancelled.
        let idle = await Task { [tracker] in
            await tracker.waitUntilIdle(timeout: .seconds(2))
        }.value
        let report: IsolationReport = idle
            ? .isolated
            : .notConfirmed(reason: "\(tracker.inFlightCount) tracked effect(s) did not end after cancellation")
        tearDownReport = report
        return report
    }
}
