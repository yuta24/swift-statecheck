#if TCA
import os
import StateCheckCore

@MainActor
final class EffectTracker {
    struct ObservationClock {
        let now: @MainActor () -> Duration
        // Wait for the absolute deadline on the same monotonic clock as `now`.
        // Suspend until released by the deadline or cancellation. An injected error is a test event.
        let sleep: @MainActor (Duration) async throws -> Void

        static func continuous() -> Self {
            let clock = ContinuousClock()
            let origin = clock.now
            return Self(
                now: { origin.duration(to: clock.now) },
                sleep: { try await clock.sleep(until: origin.advanced(by: $0)) }
            )
        }
    }

    private struct Observer {
        let deadline: Duration
        let cancelled: OSAllocatedUnfairLock<Bool>
        let continuation: CheckedContinuation<BoundaryResult, Never>
        let timer: Task<Void, Never>
    }

    private enum Body { case registered, running }

    private struct BodyExitWait {
        let deadline: Duration
        let continuation: AsyncStream<[Int]>.Continuation
    }

    private let clock: ObservationClock
    private var bodies: [Int: Body] = [:]
    private var observers: [Int: Observer] = [:]
    private var nextObserverID = 0
    private var diagnostic: String?
    private var budgetFailure: NotQuiescentReason?
    private var bodyExitWait: BodyExitWait?

    private(set) var registeredCount = 0
    private(set) var startedCount = 0
    private(set) var endedCount = 0
    private(set) var permittedDeliveries = 0
    private(set) var reducerArrivals = 0
    private(set) var cancellationRequestedIDs: [Int]?
    private(set) var effectSenderOutlivedBody = false

    var isOpen: Bool { diagnostic == nil }
    var pendingIDs: [Int] { bodies.keys.sorted() }

    init(clock: ObservationClock) {
        self.clock = clock
    }

    func register() -> Int {
        // Resolve any elapsed deadline against the IDs pending before this registration.
        resolveObservers()
        registeredCount += 1
        bodies[registeredCount] = .registered
        return registeredCount
    }

    func start(_ id: Int) {
        precondition(bodies[id] == .registered)
        bodies[id] = .running
        startedCount += 1
    }

    func end(_ id: Int) {
        // A late exit cannot erase the evidence present at an observer's deadline.
        resolveObservers()
        resolveBodyExit()
        let body = bodies.removeValue(forKey: id)
        precondition(body == .running)
        endedCount += 1
        resolveObservers()
        resolveBodyExit()
    }

    func stopDelivery(reason: String) {
        resolveObservers()
        if diagnostic == nil { diagnostic = reason }
    }

    func permitDelivery(from id: Int? = nil, isExternal: () -> Bool) -> Bool {
        if let id, bodies[id] != .running {
            effectSenderOutlivedBody = true
            stopDelivery(reason: "invalidEffectSender")
            return false
        }
        guard isOpen, !Task.isCancelled else { return false }
        guard !isExternal() else {
            stopDelivery(reason: "externalActionFromEffect")
            return false
        }
        permittedDeliveries += 1
        return true
    }

    func recordReducerArrival() {
        reducerArrivals += 1
    }

    func currentBoundary() -> BoundaryResult {
        if let budgetFailure { return .notQuiescent(budgetFailure) }
        if isOpen, bodies.isEmpty { return .quiescent }
        // Promote this adapter-local hint to a named code with Phase 3 acceptance tests.
        return .notQuiescent(.init(code: .init(rawValue: "tcaBoundaryPending"), detail: boundaryDetail))
    }

    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        let current = currentBoundary()
        if current.isObservable || budgetFailure != nil || cancellationRequestedIDs != nil || Task.isCancelled {
            return current
        }
        if budget.wallClock <= .zero {
            budgetFailure = .init(code: .observationBudgetExceeded, detail: boundaryDetail)
            resolveObservers()
            return currentBoundary()
        }

        let deadline = clock.now() + budget.wallClock
        let id = nextObserverID
        nextObserverID += 1
        let cancelled = OSAllocatedUnfairLock(initialState: false)

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let timer = Task { @MainActor in
                    do {
                        try await clock.sleep(deadline)
                        resolveObservers()
                    } catch is CancellationError {
                        guard !Task.isCancelled else { return }
                        let boundary = cancelled.withLock({ $0 })
                            ? currentBoundary()
                            : .notQuiescent(.init(code: .observerCancelled))
                        finishObserver(id, with: boundary)
                    } catch {
                        guard !Task.isCancelled else { return }
                        let boundary = cancelled.withLock({ $0 })
                            ? currentBoundary()
                            : .notQuiescent(.init(
                                code: .init(rawValue: "tcaObservationClockFailed"),
                                detail: String(reflecting: type(of: error))
                            ))
                        finishObserver(id, with: boundary)
                    }
                }
                observers[id] = Observer(
                    deadline: deadline, cancelled: cancelled, continuation: continuation, timer: timer
                )
                resolveObservers()
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
            Task { @MainActor in
                finishObserver(id, with: currentBoundary())
            }
        }
    }

    func isolationDeadline() -> Duration { clock.now() + .seconds(2) }

    func prepareForCancellation(deadline: Duration) -> AsyncStream<[Int]> {
        cancellationRequestedIDs = pendingIDs
        // Buffer the outcome if a body exits before the teardown task starts waiting.
        let exit = AsyncStream<[Int]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        bodyExitWait = BodyExitWait(deadline: deadline, continuation: exit.continuation)
        for id in Array(observers.keys) { finishObserver(id, with: currentBoundary()) }
        resolveBodyExit()
        return exit.stream
    }

    func waitForBodyExit(_ exit: AsyncStream<[Int]>) async -> [Int] {
        let timer = bodyExitWait.map { wait in
            Task { @MainActor in
                // If the clock fails, return the unfinished IDs conservatively.
                _ = try? await clock.sleep(wait.deadline)
                guard !Task.isCancelled else { return }
                finishBodyExit()
            }
        }
        defer { timer?.cancel() }
        var results = exit.makeAsyncIterator()
        return await results.next() ?? pendingIDs
    }

    private func resolveBodyExit() {
        guard let wait = bodyExitWait, bodies.isEmpty || clock.now() >= wait.deadline else { return }
        finishBodyExit()
    }

    private func finishBodyExit() {
        guard let wait = bodyExitWait else { return }
        bodyExitWait = nil
        wait.continuation.yield(pendingIDs)
        wait.continuation.finish()
    }

    private var boundaryDetail: String {
        let ids = pendingIDs.map(String.init).joined(separator: ", ")
        let reason = diagnostic ?? "effectBodiesPending"
        return "\(reason), unfinishedEffectIDs=[\(ids)]"
    }

    private func resolveObservers() {
        guard !observers.isEmpty else { return }
        let now = clock.now()
        let current = currentBoundary()
        for id in Array(observers.keys) {
            if observers[id]?.cancelled.withLock({ $0 }) == true {
                finishObserver(id, with: current)
            }
        }
        if budgetFailure == nil, !current.isObservable, observers.values.contains(where: {
            $0.deadline <= now && !$0.cancelled.withLock { $0 }
        }) {
            budgetFailure = .init(code: .observationBudgetExceeded, detail: boundaryDetail)
        }
        if current.isObservable || budgetFailure != nil {
            let boundary = currentBoundary()
            for id in Array(observers.keys) {
                finishObserver(id, with: boundary)
            }
        }
    }

    private func finishObserver(_ id: Int, with boundary: BoundaryResult) {
        guard let observer = observers.removeValue(forKey: id) else { return }
        observer.timer.cancel()
        observer.continuation.resume(returning: boundary)
    }
}
#endif
