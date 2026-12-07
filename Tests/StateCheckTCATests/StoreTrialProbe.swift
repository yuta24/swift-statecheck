#if TCA
import ComposableArchitecture
import enum StateCheckCore.BoundaryResult
import struct StateCheckCore.Invariant
import enum StateCheckCore.IsolationReport
import struct StateCheckCore.ObservationBudget
import struct StateCheckCore.Specification
import protocol StateCheckCore.TestSystem
import struct StateCheckCore.TrialEnd
@testable import StateCheckTCA
import Testing

@MainActor
final class StoreTrialProbe<State: ObservableState & Equatable, Action: Sendable>: TestSystem {
    struct SendFailure: Equatable {
        let type: String
        let cancelled: Bool
        let state: State?
        let taskCount: Int
    }

    let store: StoreSystem<State, Action>
    private let mapSendError: (any Error) -> any Error
    private(set) var sends: [Action] = []
    private(set) var sendFailures: [SendFailure] = []
    private(set) var boundaryHints: [BoundaryResult] = []
    private(set) var ends: [TrialEnd] = []
    private(set) var isolations: [IsolationReport] = []
    var beforeTearDown: (() -> Void)?

    init(store: StoreSystem<State, Action>, mapSendError: @escaping (any Error) -> any Error = { $0 }) {
        self.store = store
        self.mapSendError = mapSendError
    }

    func send(_ action: Action) async throws {
        sends.append(action)
        do {
            try await store.send(action)
        } catch {
            sendFailures.append(.init(
                type: String(describing: Swift.type(of: error)), cancelled: Task.isCancelled,
                state: try? store.snapshot(), taskCount: store.tasks.count
            ))
            throw mapSendError(error)
        }
    }

    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        let hint = await store.awaitBoundary(budget: budget)
        boundaryHints.append(hint)
        return hint
    }

    func currentBoundary() -> BoundaryResult { store.currentBoundary() }
    func snapshot() throws -> State { try store.snapshot() }

    func tearDown(_ end: TrialEnd) async -> IsolationReport {
        ends.append(end)
        beforeTearDown?()
        let isolation = await store.tearDown(end)
        isolations.append(isolation)
        return isolation
    }
}

private enum StoreTrialResponseKey: DependencyKey {
    static let liveValue: @Sendable (StoreResponseTrial.Request) async throws -> Int = { _ in
        preconditionFailure("Install a trial-local response dependency before using it")
    }
}

private extension DependencyValues {
    var trialResponse: @Sendable (StoreResponseTrial.Request) async throws -> Int {
        get { self[StoreTrialResponseKey.self] }
        set { self[StoreTrialResponseKey.self] = newValue }
    }
}

@MainActor
final class StoreResponseTrial {
    @ObservableState
    struct State: Equatable, Sendable {
        var token: Int?
    }

    enum Action: Equatable, Sendable {
        case start, response(Int)
    }

    enum Request: Equatable, Sendable {
        case respond, checkCopy
    }

    static let budget = ObservationBudget(wallClock: .seconds(15))
    static let cancelledEnd = TrialEnd(
        reason: .cancelled, interruptedOperation: .awaitBoundary(stepCount: 1), lastObservedStepCount: 0
    )
    static let completedEnd = TrialEnd(reason: .completed, interruptedOperation: nil, lastObservedStepCount: 1)

    let token: Int
    private let ready = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let release = AsyncStream<Void>.makeStream()
    private(set) var timerStarted = false
    private(set) var requests: [Int] = []
    private(set) var responses: [Int] = []
    private(set) var observations: [Int?] = []
    private(set) var trialClosedCount = 0
    private(set) var copy: (@Sendable (Request) async throws -> Int)?
    private(set) lazy var probe = makeProbe()

    init(token: Int) { self.token = token }

    var specification: Specification<State, Action> {
        Specification {
            Invariant("trial.response") { state in
                self.observations.append(state.token)
                return state.token == nil || state.token == self.token
            }
        }
    }

    private func makeProbe() -> StoreTrialProbe<State, Action> {
        let clock = EffectTracker.ObservationClock.continuous()
        let observationClock = EffectTracker.ObservationClock(now: clock.now, sleep: { [weak self] deadline in
            // EffectTracker installs the observer before the timer runs on MainActor.
            if let self, !self.timerStarted {
                self.timerStarted = true
                self.signalIfReady()
            }
            try await clock.sleep(deadline)
        })
        let store = StoreSystem<State, Action>(
            initialState: State(), isExternalAction: { $0 == .start }, observationClock: observationClock,
            configureDependencies: { [unowned self] values, scope in
                let operation = scope.wrapAsync { [unowned self] (request: Request, scope) in
                    if request == .respond {
                        self.requests.append(self.token)
                        self.signalIfReady()
                        for await _ in self.release.stream {}
                        try scope.checkOpen()
                    }
                    return self.token
                }
                values.trialResponse = operation
                self.copy = operation
                scope.declareAllDependenciesWrapped()
            },
            reduce: { [unowned self] state, action in
                switch action {
                case .start:
                    @Dependency(\.trialResponse) var dependency
                    let operation = dependency
                    return .run { [self] send in
                        do {
                            let response = try await operation(.respond)
                            send(.response(response))
                        } catch StoreDependencyError.trialClosed {
                            #expect(Task.isCancelled)
                            trialClosedCount += 1
                            return
                        } catch {
                            Issue.record("Unexpected response dependency error: \(error)")
                        }
                    }
                case .response(let token):
                    MainActor.assumeIsolated { responses.append(token) }
                    state.token = token
                    return .none
                }
            }
        )
        return .init(store: store)
    }

    func openGate() { release.continuation.finish() }

    func waitUntilReady(by deadline: ContinuousClock.Instant) async -> Bool {
        let stream = ready.stream
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                var iterator = stream.makeAsyncIterator()
                return await iterator.next() != nil
            }
            group.addTask {
                try? await ContinuousClock().sleep(until: deadline)
                return false
            }
            let signalled = await group.next() ?? false
            group.cancelAll()
            if !signalled, !Task.isCancelled {
                Issue.record("Trial \(token) readiness timed out (timerStarted: \(timerStarted), requests: \(requests))")
            }
            return signalled
        }
    }

    private func signalIfReady() {
        guard timerStarted, !requests.isEmpty else { return }
        ready.continuation.yield(())
        ready.continuation.finish()
    }
}
#endif
