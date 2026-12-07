#if TCA
import ComposableArchitecture
// Keep Core's Observation type out of the ObservableState macro's Observation module lookup.
import struct StateCheckCore.ActionGenerator
import struct StateCheckCore.ActionKind
import enum StateCheckCore.BoundaryResult
import struct StateCheckCore.Gen
import struct StateCheckCore.Invariant
import enum StateCheckCore.IsolationReport
import struct StateCheckCore.ObservationBudget
import class StateCheckCore.ReducerSystem
import struct StateCheckCore.Specification
import struct StateCheckCore.SpecificationID
import protocol StateCheckCore.TestSystem
import struct StateCheckCore.TraceCodec
import struct StateCheckCore.TrialEnd
import StateCheckTCA
import Testing

enum StoreInputFixture {
    @ObservableState
    struct State: Equatable {
        var noted = false
        var requested: Int?
        var received: Int?
    }

    enum Action: Equatable, Codable, Sendable {
        case note
        case submit(Int)
        case receipt(Int)

        var isExternal: Bool {
            switch self {
            case .note, .submit: true
            case .receipt: false
            }
        }

        var name: String {
            switch self {
            case .note: "note"
            case .submit: "submit"
            case .receipt: "receipt"
            }
        }
    }

    private enum PlainInputError: Error { case nonExternalAction }

    enum Response {
        case matching, offByOne
    }

    static let specificationID: SpecificationID = "receipt.matches-request"
    static let codec = TraceCodec<Action>.codable(name: { $0.name })
    static let actions = ActionGenerator<State, Action> {
        ActionKind("note", isEnabled: { $0.requested == nil && !$0.noted }, action: .note)
        ActionKind("submit", isEnabled: { $0.requested == nil }) { state in
            Gen.element(of: state.noted ? [1, 2] : [1]).map { .submit($0) }
        }
    }

    /// Returns the dependency request, if this action needs a reply.
    static func reduce(_ state: inout State, _ action: Action) -> Int? {
        switch action {
        case .note:
            state.noted = true
        case .submit(let value):
            state.requested = value
            return value
        case .receipt(let value):
            state.received = value
        }
        return nil
    }

    @MainActor
    final class Trial {
        let response: Response
        var inputs: [Action] = []
        var arrivals: [Action] = []
        var requests: [Int] = []
        var observations: [State] = []
        var isolation: IsolationReport?

        init(response: Response) { self.response = response }

        func apply(_ action: Action, to state: inout State) -> Int? {
            arrivals.append(action)
            return StoreInputFixture.reduce(&state, action)
        }

        func respond(to request: Int) -> Int {
            requests.append(request)
            switch response {
            case .matching: return request
            case .offByOne: return request + 1
            }
        }
    }

    /// Use this fixture only for sequential trials. The shared specification records
    /// observations on `trials.last`, so overlapping trials would mix their observations.
    @MainActor
    final class Run {
        private(set) var trials: [Trial] = []

        var specification: Specification<State, Action> {
            Specification {
                Invariant(specificationID) { state in
                    self.trials.last?.observations.append(state)
                    return state.requested == nil || state.received == state.requested
                }
            }
        }

        private func startTrial(response: Response) -> Trial {
            let trial = Trial(response: response)
            trials.append(trial)
            return trial
        }

        func makeStore(response: Response) -> RecordedStore {
            let trial = startTrial(response: response)
            let store = StoreSystem<State, Action>(
                initialState: State(),
                isExternalAction: { $0.isExternal },
                configureDependencies: { values, scope in
                    values.storeInputResponse = scope.wrap { trial.respond(to: $0) }
                    scope.declareAllDependenciesWrapped()
                }
            ) { state, action in
                guard let request = MainActor.assumeIsolated({ trial.apply(action, to: &state) }) else {
                    return .none
                }
                @Dependency(\.storeInputResponse) var response
                let respond = response
                return .run { send in
                    do {
                        send(.receipt(try respond(request)))
                    } catch {
                        Issue.record(error)
                    }
                }
            }
            return RecordedStore(store: store, trial: trial)
        }

        func makePlain(response: Response) -> ReducerSystem<State, Action> {
            let trial = startTrial(response: response)
            return ReducerSystem(initialState: State()) { state, action in
                trial.inputs.append(action)
                guard action.isExternal else { throw PlainInputError.nonExternalAction }
                if let request = trial.apply(action, to: &state) {
                    _ = trial.apply(.receipt(trial.respond(to: request)), to: &state)
                }
            }
        }
    }

    @MainActor
    final class RecordedStore: TestSystem {
        private let store: StoreSystem<State, Action>
        private let trial: Trial

        init(store: StoreSystem<State, Action>, trial: Trial) {
            self.store = store
            self.trial = trial
        }

        func send(_ action: Action) async throws {
            trial.inputs.append(action)
            try await store.send(action)
        }

        func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
            await store.awaitBoundary(budget: budget)
        }

        func currentBoundary() -> BoundaryResult { store.currentBoundary() }
        func snapshot() throws -> State { try store.snapshot() }

        func tearDown(_ end: TrialEnd) async -> IsolationReport {
            let report = await store.tearDown(end)
            trial.isolation = report
            return report
        }
    }
}

private enum StoreInputResponseKey: DependencyKey {
    static let liveValue: @MainActor @Sendable (Int) throws -> Int = { _ in
        preconditionFailure("Install a trial-local response dependency")
    }
}

private extension DependencyValues {
    var storeInputResponse: @MainActor @Sendable (Int) throws -> Int {
        get { self[StoreInputResponseKey.self] }
        set { self[StoreInputResponseKey.self] = newValue }
    }
}
#endif
