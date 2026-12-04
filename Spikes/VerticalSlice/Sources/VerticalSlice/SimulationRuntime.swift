struct EffectID: Codable, Hashable, Sendable {
    let ordinal: Int
}

struct EffectHandle: Sendable {
    let id: EffectID
    let task: Task<Void, Never>

    var value: Void { get async { await task.value } }
}

struct RequestID: Codable, Hashable, Sendable {
    let endpoint: String
    let ordinal: Int
}

struct PendingRequest<Input: Sendable>: Sendable {
    let id: RequestID
    let input: Input
}

extension PendingRequest: Equatable where Input: Equatable {}

struct PendingSleep: Codable, Equatable, Sendable {
    let id: Int
    let deadline: Duration
}

enum DependencyFailure: Error, Equatable {
    case injected
}

enum WaitOwnershipIssue: Codable, Error, Equatable, Sendable {
    case missingEffectContext
    case inheritedEffectContext(EffectID)
    case taskIdentityUnavailable(EffectID)
}

@MainActor
private final class EffectContext {
    let runtime: ObjectIdentifier
    let id: EffectID
    var isCurrentTask: (@MainActor () -> Bool)?

    init(runtime: ObjectIdentifier, id: EffectID) {
        self.runtime = runtime
        self.id = id
    }
}

private enum EffectTask {
    @TaskLocal static var context: EffectContext?
}

struct QuiescenceDiagnostics: Codable, Equatable, Sendable {
    enum Reason: Codable, Equatable, Sendable {
        case budgetExceeded
        case observerCancelled
        case unsupportedWait(WaitOwnershipIssue)
    }

    let reason: Reason
    let runningEffects: [EffectID]
    let pendingRequests: [RequestID]
    let pendingSleeps: [PendingSleep]
}

enum QuiescenceResult: Equatable, Sendable {
    case quiescent
    case notQuiescent(QuiescenceDiagnostics)
}

@MainActor
final class SimulationRuntime<Input: Sendable, Output: Sendable> {
    private enum WaitID: Hashable, Sendable {
        case request(RequestID)
        case sleep(Int)
    }

    private enum Segment: Equatable {
        case running
        case parked(WaitID)
    }

    private enum Wait {
        case request(PendingRequest<Input>, CheckedContinuation<Output, any Error>)
        case sleep(PendingSleep, CheckedContinuation<Void, any Error>)
    }

    private struct PendingWait {
        let owner: EffectID
        let wait: Wait
    }

    private struct Observer {
        let continuation: CheckedContinuation<QuiescenceResult, Never>
        let deadline: ContinuousClock.Instant
        let timer: Task<Void, Never>
    }

    private var nextEffect = 0
    private var nextRequest = 0
    private var nextSleep = 0
    private var nextObserver = 0
    private var segments: [EffectID: Segment] = [:]
    private var tasks: [EffectID: Task<Void, Never>] = [:]
    private var waits: [WaitID: PendingWait] = [:]
    private var observers: [Int: Observer] = [:]
    private var ownershipIssue: WaitOwnershipIssue?
    private(set) var now: Duration = .zero

    func start(_ operation: @escaping @MainActor () async -> Void) -> EffectHandle {
        nextEffect += 1
        let id = EffectID(ordinal: nextEffect)
        segments[id] = .running
        let task = Task {
            defer {
                tasks.removeValue(forKey: id)
                let finished = segments.removeValue(forKey: id)
                precondition(finished == .running)
                notifyObservers()
            }
            let context = EffectContext(runtime: ObjectIdentifier(self), id: id)
            await EffectTask.$context.withValue(context) {
                if #available(macOS 15.0, *) {
                    await withUnsafeCurrentTask { owner in
                        // Both handles are compared inside their respective scopes on this actor.
                        context.isCurrentTask = { withUnsafeCurrentTask { $0 == owner } }
                        defer { context.isCurrentTask = nil }
                        await operation()
                    }
                } else {
                    await operation()
                }
            }
        }
        tasks[id] = task
        return EffectHandle(id: id, task: task)
    }

    func cancel(_ effect: EffectID) {
        guard let task = tasks[effect] else { return }
        if case let .parked(wait) = segments[effect] {
            cancelWait(wait)
        }
        task.cancel()
    }

    func request(_ endpoint: String, input: Input) async throws -> Output {
        let owner = try waitOwner()
        nextRequest += 1
        let id = RequestID(endpoint: endpoint, ordinal: nextRequest)
        return try await suspend(at: .request(id), for: owner) { continuation in
            .request(PendingRequest(id: id, input: input), continuation)
        }
    }

    var pendingRequests: [PendingRequest<Input>] {
        waits.values.compactMap { entry in
            guard case let .request(request, _) = entry.wait else { return nil }
            return request
        }.sorted { $0.id.ordinal < $1.id.ordinal }
    }

    @discardableResult
    func complete(_ id: RequestID, _ result: Result<Output, DependencyFailure>) -> Bool {
        guard case let .request(_, continuation)? = takeWait(.request(id)) else { return false }
        continuation.resume(with: result)
        return true
    }

    @discardableResult
    func fail(_ id: RequestID) -> Bool {
        complete(id, .failure(.injected))
    }

    func sleep(for duration: Duration) async throws {
        try Task.checkCancellation()
        guard duration > .zero else { return }
        let owner = try waitOwner()
        nextSleep += 1
        let sleep = PendingSleep(id: nextSleep, deadline: now + duration)
        try await suspend(at: .sleep(sleep.id), for: owner) { continuation in
            .sleep(sleep, continuation)
        }
    }

    var pendingSleeps: [PendingSleep] {
        waits.values.compactMap { entry in
            guard case let .sleep(sleep, _) = entry.wait else { return nil }
            return sleep
        }.sorted { ($0.deadline, $0.id) < ($1.deadline, $1.id) }
    }

    func advance(by duration: Duration) {
        precondition(duration >= .zero)
        now += duration
        for sleep in pendingSleeps.prefix(while: { $0.deadline <= now }) {
            if case let .sleep(_, continuation)? = takeWait(.sleep(sleep.id)) {
                continuation.resume()
            }
        }
    }

    private func waitOwner() throws -> EffectID {
        guard let context = EffectTask.context, context.runtime == ObjectIdentifier(self) else {
            throw rejectWait(.missingEffectContext)
        }
        guard #available(macOS 15.0, *) else {
            throw rejectWait(.taskIdentityUnavailable(context.id))
        }
        guard context.isCurrentTask?() == true else {
            throw rejectWait(.inheritedEffectContext(context.id))
        }
        return context.id
    }

    private func rejectWait(_ issue: WaitOwnershipIssue) -> WaitOwnershipIssue {
        if ownershipIssue == nil {
            ownershipIssue = issue
            notifyObservers()
        }
        return issue
    }

    private func suspend<Value: Sendable>(
        at id: WaitID,
        for owner: EffectID,
        makeWait: (CheckedContinuation<Value, any Error>) -> Wait
    ) async throws -> Value {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waits[id] = PendingWait(owner: owner, wait: makeWait(continuation))
                precondition(segments[owner] == .running, "Only the effect's own running task can park it")
                segments[owner] = .parked(id)
                notifyObservers()
            }
        } onCancel: {
            Task { @MainActor in
                self.cancelWait(id)
            }
        }
    }

    private func cancelWait(_ id: WaitID) {
        switch takeWait(id) {
        case let .request(_, continuation): continuation.resume(throwing: CancellationError())
        case let .sleep(_, continuation): continuation.resume(throwing: CancellationError())
        case nil: break
        }
    }

    private func takeWait(_ id: WaitID) -> Wait? {
        guard let entry = waits.removeValue(forKey: id) else { return nil }
        precondition(segments[entry.owner] == .parked(id))
        // Account for the runnable segment before handing control back to Swift.
        segments[entry.owner] = .running
        return entry.wait
    }

    func waitForQuiescence(budget: Duration) async -> QuiescenceResult {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: budget)
        nextObserver += 1
        let id = nextObserver
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: diagnostics(.observerCancelled))
                } else if let ownershipIssue {
                    continuation.resume(returning: diagnostics(.unsupportedWait(ownershipIssue)))
                } else if isQuiescent {
                    continuation.resume(returning: .quiescent)
                } else if clock.now >= deadline {
                    continuation.resume(returning: diagnostics(.budgetExceeded))
                } else {
                    let timer = Task {
                        do {
                            try await clock.sleep(until: deadline)
                        } catch {
                            return
                        }
                        resolveObserver(id, with: diagnostics(.budgetExceeded))
                    }
                    observers[id] = Observer(continuation: continuation, deadline: deadline, timer: timer)
                }
            }
        } onCancel: {
            Task { @MainActor in
                self.resolveObserver(id, with: self.diagnostics(.observerCancelled))
            }
        }
    }

    private var isQuiescent: Bool {
        !segments.keys.contains(where: isRunning)
    }

    private func isRunning(_ id: EffectID) -> Bool {
        // A raw Task.cancel() can set the flag before its handler reaches this actor.
        segments[id] == .running || tasks[id]?.isCancelled == true
    }

    private func notifyObservers() {
        guard !observers.isEmpty else { return }
        if let ownershipIssue {
            let result = diagnostics(.unsupportedWait(ownershipIssue))
            for id in observers.keys {
                resolveObserver(id, with: result)
            }
            return
        }
        guard isQuiescent else { return }
        let observedAt = ContinuousClock().now
        for (id, observer) in observers {
            let result: QuiescenceResult = observedAt < observer.deadline
                ? .quiescent
                : diagnostics(.budgetExceeded)
            resolveObserver(id, with: result)
        }
    }

    private func resolveObserver(_ id: Int, with result: QuiescenceResult) {
        guard let observer = observers.removeValue(forKey: id) else { return }
        observer.timer.cancel()
        observer.continuation.resume(returning: result)
    }

    private func diagnostics(_ reason: QuiescenceDiagnostics.Reason) -> QuiescenceResult {
        .notQuiescent(QuiescenceDiagnostics(
            reason: reason,
            runningEffects: segments.keys.filter(isRunning).sorted { $0.ordinal < $1.ordinal },
            pendingRequests: pendingRequests.map(\.id),
            pendingSleeps: pendingSleeps
        ))
    }
}
