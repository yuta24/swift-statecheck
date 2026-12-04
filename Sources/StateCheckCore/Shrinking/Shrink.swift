/// If a shrink time limit is set, measure it from entry using the supplied clock.
/// Pass the earliest deadline to C4 before each candidate and to the candidate for C1–C3.
/// At C4, cancellation takes precedence over reaching the deadline.
@MainActor
func shrink<State, Action>(
    original: TrialOutcome<State, Action>,
    runCandidate: @MainActor (ChoiceSequence, TrialClock.Instant?) async -> TrialOutcome<State, Action>,
    configuration: ShrinkConfiguration,
    clock: TrialClock,
    explorationDeadline: TrialClock.Instant?,
    checkpoint: @MainActor (TrialClock.Instant?) -> ShrinkInterruption?
) async -> ShrinkOutcome<State, Action> {
    // PR-7 replaces this stub. Until then, perform no candidate trials.
    ShrinkOutcome(
        best: original,
        statistics: ShrinkStatistics(
            candidatesTried: 0,
            candidatesAccepted: 0,
            rejections: [:],
            timingDependentRejections: 0,
            stoppedBy: configuration.isEnabled ? .fixpoint : .disabled,
            acceptedByPass: [:]
        ),
        coverage: nil
    )
}
