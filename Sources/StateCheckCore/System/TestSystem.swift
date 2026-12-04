// MARK: - System adapter contract (DESIGN.md §3.1)

/// A system under test. The explorer asks the factory for a fresh instance (with fresh
/// dependencies) for every trial and every shrink candidate; instances are never reused.
///
/// Requirements on `State` (documented, not enforced by the type system):
/// - value semantics: the returned snapshot must not share mutable references with the system;
/// - `State` and `Action` need not be `Sendable`: a trial runs entirely on the main actor.
///   `ExplorationResult` is `Sendable` only when both are.
///
/// Boundary protocol (DESIGN.md §3.1, decision D7). For every boundary the explorer
///  1. awaits `awaitBoundary(budget:)` — a *notification* that a boundary may have been reached;
///  2. then, in one synchronous section with no suspension point, calls `currentBoundary()` and,
///     if it is observable, `snapshot()`, and evaluates the specification.
/// The adapter must make `currentBoundary()` and `snapshot()` describe the same instant: no input,
/// effect output or cancellation may be applied by the adapter while the main actor is inside that
/// synchronous section. If the re-check is not observable, the explorer waits again with the
/// remaining budget.
@MainActor
public protocol TestSystem<State, Action> {
    associatedtype State
    associatedtype Action

    /// Applies one external action. Must not wait for effects to complete.
    func send(_ action: Action) async throws

    /// Waits until the adapter believes an observation boundary (CONCEPT §9) has been reached, or
    /// the budget runs out. The result is a hint; the explorer re-checks with `currentBoundary()`.
    /// No default: only `SynchronousTestSystem` gets one.
    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult

    /// Synchronous re-check of the boundary. Called right before `snapshot()` in the same
    /// synchronous section.
    func currentBoundary() -> BoundaryResult

    /// Reads the state at the boundary. Synchronous on purpose (decision D7).
    func snapshot() throws -> State

    /// Called exactly once per created system, after the trial (or shrink candidate) ends for any
    /// reason, including errors and cancellation of the exploring task. For interrupted ends the
    /// adapter must first stop delivering inputs and effect-produced actions and detach the
    /// trial's dependencies, then cancel. It reports whether isolation from the next trial could
    /// be confirmed; if not, the explorer does not start another trial or candidate (decision D8).
    func tearDown(_ end: TrialEnd) async -> IsolationReport
}

/// Marker for systems whose `send` finishes all processing before it returns (e.g. a synchronous
/// reducer). Only these get the trivial boundary and tear-down implementations; an adapter with
/// effects must implement the boundary protocol itself.
@MainActor
public protocol SynchronousTestSystem: TestSystem {}

extension SynchronousTestSystem {
    public func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult { .quiescent }
    public func currentBoundary() -> BoundaryResult { .quiescent }
    public func tearDown(_ end: TrialEnd) async -> IsolationReport { .isolated }
}

// MARK: - Trial end and isolation

/// Why a created system is being torn down, and what was in progress.
public struct TrialEnd: Sendable, Hashable {
    public var reason: Reason
    /// The operation that was in progress when the trial was interrupted; `nil` when the trial
    /// ended at an observed boundary.
    public var interruptedOperation: InterruptedOperation?
    /// Number of steps after which the last observable boundary was seen; `nil` when not even the
    /// initial boundary was observed.
    public var lastObservedStepCount: Int?

    public init(reason: Reason, interruptedOperation: InterruptedOperation?, lastObservedStepCount: Int?) {
        self.reason = reason
        self.interruptedOperation = interruptedOperation
        self.lastObservedStepCount = lastObservedStepCount
    }

    /// `true` when effects may still be running and must be cut off rather than awaited.
    public var isInterrupted: Bool { interruptedOperation != nil }

    public enum Reason: String, Sendable, Hashable, Codable {
        /// All steps ran and every boundary was observed (including dead ends and `maxSteps`).
        case completed
        /// A specification was violated at an observed boundary.
        case violation
        /// A boundary could not be observed.
        case notQuiescent
        /// `send`, `snapshot` or generation threw.
        case systemError
        /// The exploring task was cancelled.
        case cancelled
        /// A wall-clock limit (exploration or shrinking) was reached at a checkpoint.
        case timeLimit
    }
}

public enum InterruptedOperation: Sendable, Hashable {
    case send(stepIndex: Int)
    case awaitBoundary(stepCount: Int)
    case snapshot(stepCount: Int)
}

/// Result of `tearDown`. `.notConfirmed` stops the exploration (no further trial or candidate).
public enum IsolationReport: Sendable, Hashable {
    case isolated
    case notConfirmed(reason: String)
}

// MARK: - Boundaries

/// Budget for waiting at one boundary.
public struct ObservationBudget: Sendable, Hashable {
    /// Wall-clock limit on a monotonic clock. Exceeding it yields
    /// `.notQuiescent(.observationBudgetExceeded)`, which is marked as timing dependent. A
    /// `SynchronousTestSystem` never consumes it.
    public var wallClock: Duration

    public init(wallClock: Duration = .seconds(2)) {
        self.wallClock = wallClock
    }

    public static let `default` = ObservationBudget()
}

/// Outcome of waiting for (or re-checking) an observation boundary.
public enum BoundaryResult: Sendable, Hashable {
    /// No in-flight effect.
    case quiescent
    /// Every in-flight effect is parked at a controlled wait (Phase 3).
    case parkedOnControlledWaits
    /// The boundary could not be established. Never treated as "no violation".
    case notQuiescent(NotQuiescentReason)

    public var isObservable: Bool {
        switch self {
        case .quiescent, .parkedOnControlledWaits: true
        case .notQuiescent: false
        }
    }
}

public struct NotQuiescentReason: Sendable, Hashable, Codable {
    public var code: Code
    /// Free text from the adapter. Treated as potentially sensitive (see `OutputPolicy`).
    public var detail: String?

    public init(code: Code, detail: String? = nil) {
        self.code = code
        self.detail = detail
    }

    /// `true` when the verdict depends on wall-clock time and may differ between runs.
    public var isTimingDependent: Bool { code == .observationBudgetExceeded }

    /// Open set of reason codes (string-backed so that later phases add codes without breaking
    /// exhaustive switches). Phase 1 defines only the codes it can return; Phase 3 codes are
    /// added together with their acceptance tests (DESIGN.md §6.2).
    public struct Code: RawRepresentable, Sendable, Hashable, Codable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let observationBudgetExceeded = Code(rawValue: "observationBudgetExceeded")
        /// The adapter's own observer was cancelled while the exploring task was *not* cancelled.
        /// (Cancellation of the exploring task is reported as `incomplete(cancelled)`.)
        public static let observerCancelled = Code(rawValue: "observerCancelled")
    }
}

// MARK: - Plain Swift reducer adapter

/// Adapter for a synchronous Plain Swift reducer. Always quiescent after `send`.
///
/// The factory passed to `explore` must create a new `ReducerSystem` (and new dependencies, if
/// the reducer captures any) on every call.
@MainActor
public final class ReducerSystem<State, Action>: SynchronousTestSystem {
    public typealias Reduce = @MainActor (inout State, Action) throws -> Void

    public private(set) var state: State
    private let reduce: Reduce

    public init(initialState: State, reduce: @escaping Reduce) {
        self.state = initialState
        self.reduce = reduce
    }

    /// Runs the reducer synchronously. If the reducer throws, the mutations it made before
    /// throwing are kept, which models "send processed part of the input".
    ///
    /// The reducer works on a local copy that is written back when it returns or throws, so the
    /// reducer may read this system (`snapshot()`, `state`) without an exclusive-access violation;
    /// such a read returns the state committed before this `send`.
    public func send(_ action: Action) async throws {
        var next = state
        defer { state = next }
        try reduce(&next, action)
    }

    public func snapshot() -> State { state }
}
