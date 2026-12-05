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
    let shrinkDeadline = configuration.timeLimit.map { clock.now() + $0 }
    let deadline = [explorationDeadline, shrinkDeadline].compactMap { $0 }.min()
    var best = original
    var candidatesTried = 0
    var acceptedByPass: [String: Int] = [:]
    var rejections: [String: Int] = [:]
    var timingDependentRejections = 0
    var isTimingDependent = false
    var coverage: Coverage?
    var stoppedBy: ShrinkStatistics.StopReason?

    func finish(_ reason: ShrinkStatistics.StopReason) -> ShrinkOutcome<State, Action> {
        ShrinkOutcome(
            best: best,
            statistics: ShrinkStatistics(
                candidatesTried: candidatesTried, candidatesAccepted: acceptedByPass.values.reduce(0, +),
                rejections: rejections, timingDependentRejections: timingDependentRejections,
                stoppedBy: reason, acceptedByPass: acceptedByPass
            ),
            coverage: coverage, isTimingDependent: isTimingDependent
        )
    }

    guard configuration.isEnabled else { return finish(.disabled) }
    guard configuration.maxCandidates > 0 else { return finish(.candidateBudget) }
    guard let originalChoices = original.choices, let primary = original.violations.first else {
        preconditionFailure("Shrinking requires a generated violation with recorded choices.")
    }
    var seen: Set<[UInt64]> = [originalChoices.values]

    func run(_ choices: ChoiceSequence) async -> TrialOutcome<State, Action>? {
        // C4, before starting the candidate or charging its budget.
        switch checkpoint(deadline) {
        case .cancelled:
            stoppedBy = .cancelled
            return nil
        case .timeLimit:
            stoppedBy = .timeLimit
            return nil
        case nil:
            break
        }

        candidatesTried += 1
        let candidate = await runCandidate(choices, deadline)
        if coverage == nil {
            coverage = candidate.coverage
        } else {
            coverage?.merge(candidate.coverage)
        }
        // The runner preserves a deadline stop in TrialEnd when teardown overrides it.
        let hitDeadline = candidate.stop == .timeLimit || candidate.end?.reason == .timeLimit
        isTimingDependent = isTimingDependent || hitDeadline
        if case .notQuiescent(let reason) = candidate.verdict, reason.isTimingDependent {
            timingDependentRejections += 1
        }

        if case .notConfirmed = candidate.isolation {
            stoppedBy = .isolationNotConfirmed
        } else if candidate.stop == .cancelled {
            stoppedBy = .cancelled
        } else if hitDeadline {
            stoppedBy = .timeLimit
        } else {
            return candidate
        }
        return nil
    }

    guard let reproduction = await run(originalChoices) else {
        return finish(stoppedBy ?? .fixpoint)
    }
    if case .violated = reproduction.verdict, let reproduced = reproduction.violations.first,
       (reproduced.specificationID != primary.specificationID || reproduced.kind != primary.kind) {
        rejections["originalChanged"] = 1
        return finish(.fixpoint)
    }
    guard case .violated = reproduction.verdict, reproduction.violations.first != nil,
          reproduction.choices?.values == originalChoices.values,
          reproduction.choices?.stepEnds == originalChoices.stepEnds else {
        rejections["originalNotReproduced"] = 1
        return finish(.fixpoint)
    }

    let passes = ShrinkPass.selected
    var bestChoices = originalChoices

    func evaluate(_ values: [UInt64], pass: ShrinkPass) async -> ShrinkAttempt {
        guard seen.insert(values).inserted else {
            rejections["duplicate", default: 0] += 1
            return .duplicate
        }
        // The lenient reader rebuilds the step boundaries as it executes.
        let input = ChoiceSequence(values: values, stepEnds: [], metadata: bestChoices.metadata)
        guard let candidate = await run(input) else { return .stopped }

        switch decision(for: candidate, primary: primary, comparedTo: bestChoices) {
        case .reject(let reason):
            rejections[reason, default: 0] += 1
            if candidatesTried == configuration.maxCandidates {
                stoppedBy = .candidateBudget
                return .stopped
            }
            return .rejected(candidate.choices?.values)
        case .accept(let normalized):
            best = candidate
            bestChoices = normalized
            seen.insert(normalized.values)
            acceptedByPass[pass.rawValue, default: 0] += 1
            return .accepted
        }
    }

    while candidatesTried < configuration.maxCandidates {
        var improved = false
        for pass in passes {
            improved = await pass.tryCandidates(of: bestChoices) { await evaluate($0, pass: pass) }
            if let stoppedBy { return finish(stoppedBy) }
            if improved { break }
        }
        if !improved { return finish(.fixpoint) }
    }
    return finish(.candidateBudget)
}

private enum ShrinkDecision {
    case accept(ChoiceSequence)
    case reject(String)
}

private func decision<State, Action>(
    for candidate: TrialOutcome<State, Action>, primary: Violation, comparedTo best: ChoiceSequence
) -> ShrinkDecision {
    switch candidate.verdict {
    case .violated:
        guard let violation = candidate.violations.first, violation.specificationID == primary.specificationID else {
            return .reject("differentSpecification")
        }
        guard violation.kind == primary.kind else { return .reject("differentKind") }
        guard let choices = candidate.choices, isSmaller(choices, than: best) else { return .reject("notSmaller") }
        return .accept(choices)
    case .passed:
        if case .choicesExhausted = candidate.stop { return .reject("exhausted") }
        return .reject("passed")
    case .invalidTrace:
        // The lenient runner reports rejected generation as an invalid trace.
        return .reject("generationRejected")
    case .notQuiescent:
        return .reject("notQuiescent")
    case .systemError:
        return .reject("systemError")
    case .incomplete:
        assertionFailure("Incomplete shrink candidates must stop shrinking before evaluation.")
        return .reject("incomplete")
    }
}

private func isSmaller(_ lhs: ChoiceSequence, than rhs: ChoiceSequence) -> Bool {
    if lhs.stepEnds.count != rhs.stepEnds.count { return lhs.stepEnds.count < rhs.stepEnds.count }
    if lhs.values.count != rhs.values.count { return lhs.values.count < rhs.values.count }
    return lhs.values.lexicographicallyPrecedes(rhs.values)
}
