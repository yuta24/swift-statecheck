@_spi(SimulationProbe) import StateCheckCore

@MainActor
final class ProbeSystem: SimulationEventSystem {
    enum Action: Equatable, Sendable {
        case start(input: Int)
    }

    struct State: Equatable, Sendable {
        var pendingInput: Int?
        var completedInput: Int?
    }

    enum ProbeError: Error {
        case wrongEvent
    }

    private var state = State()
    private(set) var appliedEvents: [SimulationProbeEvent] = []
    private(set) var boundaryNotifications: [BoundaryResult] = []
    private(set) var tearDownCount = 0

    func send(_ action: Action) async throws {
        switch action {
        case .start(let input):
            state.pendingInput = input
        }
    }

    func availableSimulationEvents() -> [SimulationProbeEvent] {
        guard let input = state.pendingInput else { return [] }
        return [.complete(requestID: 1, input: input)]
    }

    func applySimulationEvent(_ event: SimulationProbeEvent) async throws {
        guard availableSimulationEvents() == [event] else { throw ProbeError.wrongEvent }
        switch event {
        case .complete(_, let input):
            state.pendingInput = nil
            state.completedInput = input
        }
        appliedEvents.append(event)
    }

    func currentBoundary() -> BoundaryResult {
        state.pendingInput == nil ? .quiescent : .parkedOnControlledWaits
    }

    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        let boundary = currentBoundary()
        boundaryNotifications.append(boundary)
        return boundary
    }

    func snapshot() -> State {
        state
    }

    func tearDown(_ end: TrialEnd) async -> IsolationReport {
        state.pendingInput = nil
        tearDownCount += 1
        return .isolated
    }
}
