import StateCheckCore

@MainActor
final class ProbeSystem: SimulationEventSystem {
    enum Action: Equatable, Sendable {
        case start(input: Int)
        case internalResponse(input: Int)
    }

    struct State: Equatable, Sendable {
        var pendingInput: Int?
        var completedInput: Int?
        var wokenTimers: [SimulationEventID] = []
    }

    enum ProbeError: Error {
        case externalResponse
        case unexpectedCompletion
    }

    enum Operation: Equatable {
        case send(Action)
        case reserve(SimulationEvent)
        case internalResponse(Int)
        case notifyBoundary
        case recheckBoundary
        case snapshot
        case readSimulationBoundary
        case tearDown
    }

    static let requestID = SimulationEventID(effectID: 1, ordinal: 1)!
    static let timerID = SimulationEventID(effectID: 2, ordinal: 1)!
    static let deadline = SimulationInstant(tick: 5)!
    static let endpoint = "probe.search"
    static let outcome = SimulationOutcome(kind: .success, id: "ok", catalogVersion: 1)!

    static func inputMatch(_ input: UInt8) -> InputMatch {
        InputMatch(algorithm: "probe", profile: "byte", token: [input])
    }

    private var state = State()
    private var now: SimulationInstant = .zero
    private var timers: [SimulationBoundary.Timer]
    private var latestByEndpoint: [String: SimulationBoundary.LatestRequest] = [:]
    private(set) var operations: [Operation] = []
    private(set) var sentActions: [Action] = []
    private(set) var appliedEvents: [SimulationEvent] = []
    private(set) var boundaryNotifications: [BoundaryResult] = []
    private(set) var snapshotCount = 0
    private(set) var simulationBoundaryReads = 0
    private(set) var tearDownEnds: [TrialEnd] = []

    var fixedDiagnostic: SimulationTerminalDiagnostic?
    var boundaryHint: (@MainActor (ObservationBudget) async -> BoundaryResult)?
    var onApply: (@MainActor () throws -> Void)?

    init(timers: [SimulationBoundary.Timer] = []) {
        self.timers = timers
    }

    func send(_ action: Action) async throws {
        operations.append(.send(action))
        sentActions.append(action)
        switch action {
        case .start(let input):
            state.pendingInput = input
            latestByEndpoint[Self.endpoint] = .init(id: Self.requestID, succeeded: false)
        case .internalResponse:
            throw ProbeError.externalResponse
        }
    }

    func simulationBoundary() -> SimulationBoundary {
        // Test instrumentation only. The state and boundary are unchanged.
        operations.append(.readSimulationBoundary)
        simulationBoundaryReads += 1
        let requests = state.pendingInput.map { input in
            [SimulationBoundary.Request(
                id: Self.requestID, endpoint: Self.endpoint, inputMatch: Self.inputMatch(UInt8(truncatingIfNeeded: input)),
                outcomes: [Self.outcome]
            )]
        } ?? []
        return SimulationBoundary(
            now: now, requests: requests, timers: timers,
            latestIssuedID: latestByEndpoint[Self.endpoint]?.id, latestByEndpoint: latestByEndpoint
        )
    }

    func applySimulationEvent(_ event: SimulationEvent) throws {
        operations.append(.reserve(event))
        try onApply?()
        switch event {
        case .dependencyCompletion:
            guard let input = state.pendingInput else { throw ProbeError.unexpectedCompletion }
            state.pendingInput = nil
            latestByEndpoint[Self.endpoint] = .init(id: Self.requestID, succeeded: true)
            receiveInternalResponse(input)
        case .advanceTime(_, let to):
            now = to
        case .timerWake(let id, _, _):
            timers.removeAll { $0.id == id }
            state.wokenTimers.append(id)
        }
        appliedEvents.append(event)
    }

    private func receiveInternalResponse(_ input: Int) {
        operations.append(.internalResponse(input))
        state.completedInput = input
    }

    var terminalSimulationDiagnostic: SimulationTerminalDiagnostic? { fixedDiagnostic }

    private var boundary: BoundaryResult {
        if fixedDiagnostic != nil {
            return .notQuiescent(.init(code: .init(rawValue: "probe.unobservable")))
        }
        return state.pendingInput == nil && timers.isEmpty ? .quiescent : .parkedOnControlledWaits
    }

    func currentBoundary() -> BoundaryResult {
        operations.append(.recheckBoundary)
        return boundary
    }

    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        operations.append(.notifyBoundary)
        let hint: BoundaryResult
        if let boundaryHint {
            hint = await boundaryHint(budget)
        } else {
            hint = boundary
        }
        boundaryNotifications.append(hint)
        return hint
    }

    func snapshot() -> State {
        operations.append(.snapshot)
        snapshotCount += 1
        return state
    }

    func tearDown(_ end: TrialEnd) async -> IsolationReport {
        operations.append(.tearDown)
        tearDownEnds.append(end)
        return .isolated
    }
}
