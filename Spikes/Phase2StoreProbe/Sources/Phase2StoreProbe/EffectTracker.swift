import ComposableArchitecture
import Foundation

/// Counts effects created with `Effect.tracked(by:_:)`. Starts are registered synchronously while
/// the reducer runs inside `Store.send`; ends arrive from the effects' own tasks.
public final class EffectTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var nextEffectID = 0
    private var running: Set<Int> = []
    private var acceptsResponses = true
    private var started = 0
    private var ended = 0
    private var nextWaiterID = 0
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]

    public init() {}

    public var inFlightCount: Int { lock.withLock { running.count } }
    public var startedCount: Int { lock.withLock { started } }
    public var endedCount: Int { lock.withLock { ended } }

    @MainActor
    var canDeliverResponse: Bool { lock.withLock { acceptsResponses } }

    @MainActor
    func stopDelivery() { lock.withLock { acceptsResponses = false } }

    func begin() -> Int {
        lock.withLock {
            nextEffectID += 1
            running.insert(nextEffectID)
            started += 1
            return nextEffectID
        }
    }

    func end(_ id: Int) {
        let resumed: [CheckedContinuation<Void, Never>] = lock.withLock {
            guard running.remove(id) != nil else { return [] }
            ended += 1
            guard running.isEmpty else { return [] }
            defer { waiters.removeAll() }
            return Array(waiters.values)
        }
        for continuation in resumed { continuation.resume() }
    }

    /// Returns when no tracked effect is running, or when the calling task is cancelled.
    func waitUntilIdle() async {
        let waiterID = lock.withLock { () -> Int in
            nextWaiterID += 1
            return nextWaiterID
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow = lock.withLock { () -> Bool in
                    if running.isEmpty || Task.isCancelled { return true }
                    waiters[waiterID] = continuation
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        } onCancel: {
            let continuation = lock.withLock { waiters.removeValue(forKey: waiterID) }
            continuation?.resume()
        }
    }

    /// `true` when no tracked effect is running within `timeout` (wall clock).
    func waitUntilIdle(timeout: Duration) async -> Bool {
        if inFlightCount == 0 { return true }
        guard timeout > .zero else { return false }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await self.waitUntilIdle()
                return self.inFlightCount == 0
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }
}

extension Effect {
    /// A cooperative `.run` whose start and end the adapter can see. The start is registered when
    /// the reducer builds the effect (inside `Store.send`); the end after the operation
    /// returns, including when the cooperative operation sees cancellation.
    public static func tracked(
        by tracker: EffectTracker,
        _ operation: @escaping @MainActor @Sendable (_ send: Send<Action>) async -> Void
    ) -> Self {
        let id = tracker.begin()
        return .run { send in
            defer { tracker.end(id) }
            await operation(send)
        }
    }
}
