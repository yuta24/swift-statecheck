import StateCheckCore

// `SlowSystem` fixture (DESIGN.md §8.1, T7): once slow, the system stays unobservable. Tests can
// share a controlled clock between the explorer and the adapter to drive the observation deadline.

public struct SlowState: Sendable, Hashable, Codable {
    public var value: Int

    public init(value: Int = 0) {
        self.value = value
    }
}

public enum SlowAction: String, Sendable, Hashable, Codable, CaseIterable {
    case increment
}

@MainActor
public final class SlowSystem: TestSystem {
    public private(set) var state: SlowState
    /// Number of `awaitBoundary` calls.
    public private(set) var awaitCount = 0
    /// Number of `snapshot` calls (a correct explorer never reads a state it cannot classify).
    public private(set) var snapshotCount = 0
    /// Every `tearDown` argument, in call order.
    public private(set) var tearDownEnds: [TrialEnd] = []
    /// Reports the 1-based call count and remaining budget supplied to each `awaitBoundary`.
    public var onWait: (@MainActor (Int, ObservationBudget) -> Void)?

    private static let pendingBoundary = BoundaryResult.notQuiescent(
        NotQuiescentReason(code: .init(rawValue: "slow.pending")))
    private let slowAfter: Int
    private let now: @MainActor () -> Duration
    private let sleep: @MainActor (Duration) async throws -> Void
    private var sent = 0
    private var slowBoundary = SlowSystem.pendingBoundary

    /// - Parameter slowAfter: the boundary is reached while fewer than `slowAfter` actions have
    ///   been sent, and never afterwards. With `0` (default) every boundary is slow, including the
    ///   initial one; with `1` the initial boundary is fine and the first `send` makes it slow.
    public convenience init(initialState: SlowState = SlowState(), slowAfter: Int = 0) {
        let clock = ContinuousClock()
        let origin = clock.now
        self.init(
            initialState: initialState,
            slowAfter: slowAfter,
            now: { origin.duration(to: clock.now) },
            sleep: { try await clock.sleep(for: $0) }
        )
    }

    /// `now` reads elapsed monotonic time. `sleep` waits for an interval on that same clock and can
    /// wake early, for example when a test advances its clock in increments.
    public init(
        initialState: SlowState = SlowState(),
        slowAfter: Int = 0,
        now: @escaping @MainActor () -> Duration,
        sleep: @escaping @MainActor (Duration) async throws -> Void
    ) {
        self.state = initialState
        self.slowAfter = slowAfter
        self.now = now
        self.sleep = sleep
    }

    private var isSlow: Bool { sent >= slowAfter }

    public func send(_ action: SlowAction) async throws {
        sent += 1
        slowBoundary = Self.pendingBoundary
        switch action {
        case .increment: state.value += 1
        }
    }

    public func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        awaitCount += 1
        let started = now()
        slowBoundary = Self.pendingBoundary
        onWait?(awaitCount, budget)
        guard isSlow else { return .quiescent }

        while !Task.isCancelled {
            let remaining = budget.wallClock - (now() - started)
            guard remaining > .zero else {
                slowBoundary = .notQuiescent(
                    NotQuiescentReason(code: .observationBudgetExceeded, detail: "slow system"))
                break
            }
            do {
                try await sleep(remaining)
            } catch {
                if !Task.isCancelled {
                    slowBoundary = .notQuiescent(NotQuiescentReason(code: .observerCancelled))
                }
                break
            }
        }
        return currentBoundary()
    }

    public func currentBoundary() -> BoundaryResult {
        isSlow ? slowBoundary : .quiescent
    }

    public func snapshot() throws -> SlowState {
        snapshotCount += 1
        return state
    }

    public func tearDown(_ end: TrialEnd) async -> IsolationReport {
        tearDownEnds.append(end)
        return .isolated
    }
}
