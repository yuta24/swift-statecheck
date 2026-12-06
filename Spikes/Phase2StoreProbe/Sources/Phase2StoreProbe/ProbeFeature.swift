import ComposableArchitecture

public struct ProbeFeature: Reducer {
    @ObservableState
    public struct State: Equatable, Sendable {
        public var count = 0
        /// Number of `startWork` effects whose response has not been reduced yet.
        public var pending = 0
        public var completed = 0
        public init() {}
    }

    public enum Action: Equatable, Sendable, Codable {
        case decrement
        /// Starts one tracked effect that sends `workFinished`.
        case startWork
        /// Internal response sent by the effect. Never generated (DESIGN §11.1, T9).
        case workFinished
    }

    public enum Variant: Sendable {
        case correct
        /// Bug without an effect: `decrement` goes below zero.
        case allowsNegative
        /// Bug in the effect's response: `workFinished` counts two completions.
        case doubleCompletion
    }

    let tracker: EffectTracker
    let variant: Variant
    let workGate: (@MainActor @Sendable () async -> Bool)?

    public init(
        tracker: EffectTracker,
        variant: Variant,
        workGate: (@MainActor @Sendable () async -> Bool)?
    ) {
        self.tracker = tracker
        self.variant = variant
        self.workGate = workGate
    }

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .decrement:
                if state.count > 0 || variant == .allowsNegative { state.count -= 1 }
                return .none
            case .startWork:
                state.pending += 1
                return .tracked(by: tracker) { [tracker, workGate] send in
                    if let workGate, !(await workGate()) { return }
                    guard tracker.canDeliverResponse, !Task.isCancelled else { return }
                    send(.workFinished)
                }
            case .workFinished:
                state.pending -= 1
                state.completed += variant == .doubleCompletion ? 2 : 1
                return .none
            }
        }
    }
}
