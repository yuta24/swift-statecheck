/// Identifies a wait by effect and its ordinal within that effect. Both start at one.
public struct SimulationEventID: Sendable, Hashable, Comparable {
    public let effectID: UInt64
    public let ordinal: UInt64

    public init?(effectID: UInt64, ordinal: UInt64) {
        guard effectID > 0, ordinal > 0 else { return nil }
        self.effectID = effectID
        self.ordinal = ordinal
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.effectID, lhs.ordinal) < (rhs.effectID, rhs.ordinal)
    }
}

/// A nonnegative virtual time in nanosecond ticks.
public struct SimulationInstant: Sendable, Hashable, Comparable {
    public let tick: Int64
    public static let zero = Self(tick: 0)!

    public init?(tick: Int64) {
        guard tick >= 0 else { return nil }
        self.tick = tick
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.tick < rhs.tick
    }
}

public struct InputMatch: Sendable, Hashable {
    public let algorithm: String
    public let profile: String
    public let token: [UInt8]

    public init(algorithm: String, profile: String, token: [UInt8]) {
        self.algorithm = algorithm
        self.profile = profile
        self.token = token
    }
}

public struct SimulationOutcome: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable { case success, failure }
    public let kind: Kind
    public let id: String
    public let catalogVersion: UInt64

    public init?(kind: Kind, id: String, catalogVersion: UInt64) {
        guard catalogVersion > 0 else { return nil }
        self.kind = kind
        self.id = id
        self.catalogVersion = catalogVersion
    }
}

public enum SimulationEvent: Sendable, Hashable {
    case dependencyCompletion(
        requestID: SimulationEventID, endpoint: String, inputMatch: InputMatch,
        outcome: SimulationOutcome, at: SimulationInstant
    )
    case advanceTime(from: SimulationInstant, to: SimulationInstant)
    case timerWake(timerID: SimulationEventID, deadline: SimulationInstant, at: SimulationInstant)

    var stepKind: TraceStepKind {
        switch self {
        case .dependencyCompletion: .dependencyCompletion
        case .advanceTime: .advanceTime
        case .timerWake: .timerWake
        }
    }
}

public struct SimulationBoundary: Sendable, Hashable {
    public struct Request: Sendable, Hashable {
        public let id: SimulationEventID
        public let endpoint: String
        public let inputMatch: InputMatch
        public let outcomes: [SimulationOutcome]

        public init(id: SimulationEventID, endpoint: String, inputMatch: InputMatch, outcomes: [SimulationOutcome]) {
            self.id = id
            self.endpoint = endpoint
            self.inputMatch = inputMatch
            self.outcomes = outcomes
        }
    }

    public struct Timer: Sendable, Hashable {
        public let id: SimulationEventID
        public let deadline: SimulationInstant

        public init(id: SimulationEventID, deadline: SimulationInstant) {
            self.id = id
            self.deadline = deadline
        }
    }

    public struct LatestRequest: Sendable, Hashable {
        public let id: SimulationEventID
        public let succeeded: Bool

        public init(id: SimulationEventID, succeeded: Bool) {
            self.id = id
            self.succeeded = succeeded
        }
    }

    public let now: SimulationInstant
    public let requests: [Request]
    public let timers: [Timer]
    public let latestIssuedID: SimulationEventID?
    public let latestByEndpoint: [String: LatestRequest]

    public init(
        now: SimulationInstant, requests: [Request], timers: [Timer],
        latestIssuedID: SimulationEventID?, latestByEndpoint: [String: LatestRequest]
    ) {
        self.now = now
        self.requests = requests
        self.timers = timers
        self.latestIssuedID = latestIssuedID
        self.latestByEndpoint = latestByEndpoint
    }
}

public struct SimulationTransition: Sendable, Hashable {
    public let before: SimulationBoundary
    public let after: SimulationBoundary
    public let event: SimulationEvent?
}

public enum SimulationTerminalDiagnostic: Sendable {
    case notQuiescent(NotQuiescentReason)
    case systemError(any Error)
}

/// While `currentBoundary()` is unobservable, `awaitBoundary(budget:)` suspends until a new
/// notification or until the budget expires. It can report an already recorded terminal failure
/// immediately and still honors task cancellation.
@MainActor
public protocol SimulationEventSystem<State, Action>: TestSystem {
    /// Reads metadata for the same boundary as `snapshot()`, without changing the system.
    /// Sort requests and timers by ID and each request's outcomes by the UTF-8 bytes of their
    /// IDs. IDs must be unique in their respective sets, with distinct outcome IDs per endpoint
    /// under Swift string equality. Latest IDs reflect actual issuance order.
    func simulationBoundary() -> SimulationBoundary

    /// Commits an event synchronously after Core checks it against the observed boundary.
    func applySimulationEvent(_ event: SimulationEvent) throws

    /// A fixed failure at the current unobservable boundary, if one has been established.
    var terminalSimulationDiagnostic: SimulationTerminalDiagnostic? { get }
}
