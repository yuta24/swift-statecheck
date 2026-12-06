// Shared trial and shrinking contracts (DESIGN.md §9.1).

/// A monotonic clock with an arbitrary origin. Use the same clock for observation
/// budgets and all deadlines within an exploration, including its shrink candidates.
struct TrialClock {
    typealias Instant = Duration

    let now: @MainActor () -> Instant

    @MainActor
    static func continuous() -> Self {
        let clock = ContinuousClock()
        let origin = clock.now
        return Self { origin.duration(to: clock.now) }
    }
}

struct TrialPlan<State, Action> {
    enum ChoiceReading {
        case seed(UInt64)
        case lenient(ChoiceSequence)
        case strict(ChoiceSequence)
    }

    enum Input {
        case generated(actions: ActionGenerator<State, Action>, choices: ChoiceReading)
        case trace(Trace<Action>)
        case simulationExplore(actions: [Action])
        case simulationReplay(Trace<Action>)
    }

    let input: Input
    let maxSteps: Int
    let observationBudget: ObservationBudget
    let clock: TrialClock
    /// The applicable deadline for C1–C3, including the shrink limit for a candidate.
    let deadline: TrialClock.Instant?
}

/// Internal termination detail for coverage and shrinking (DESIGN.md §3.5 and §4.3).
enum TrialStop: Sendable, Equatable {
    /// Replay consumed its entire input.
    case completed
    /// The final boundary does not count as a selection boundary.
    case maxSteps
    /// Selection was attempted and no kind was enabled. The boundary counts toward coverage.
    case deadEnd
    /// Reading ran out while selecting or generating this zero-based step.
    case choicesExhausted(stepIndex: Int)
    /// The recorded choice or generated input was rejected before sending this step.
    case generationRejected(stepIndex: Int, reason: String)
    case violation
    case notQuiescent
    case systemError
    case invalidTrace
    case cancelled
    case timeLimit
    case isolationNotConfirmed
}

struct TrialOutcome<State, Action> {
    let verdict: Verdict
    let stop: TrialStop
    /// The end reported to the adapter, or nil if no system was created.
    let end: TrialEnd?
    let steps: [TraceStep<Action>]
    /// Includes a step whose send threw.
    let sentStepCount: Int
    /// Normalized choices from generated inputs. Concrete traces have no choices.
    let choices: ChoiceSequence?
    let lastObservedState: State?
    let violationObservation: Observation<State>?
    let violations: [Violation]
    let coverage: Coverage
    /// Nil if no system was created.
    let isolation: IsolationReport?
}

/// A cooperative stop detected at C4 before starting a shrink candidate.
enum ShrinkInterruption: Sendable, Equatable {
    case cancelled
    case timeLimit
}

struct ShrinkOutcome<State, Action> {
    let best: TrialOutcome<State, Action>
    let statistics: ShrinkStatistics
    let coverage: Coverage?
    /// A candidate hit a deadline, even if unconfirmed isolation took precedence.
    let isTimingDependent: Bool
}
