/// Runs one replay trial and turns its outcome into a `ReplayResult`.
@MainActor
func runReplay<System: TestSystem>(
    input: TrialPlan<System.State, System.Action>.Input,
    inputStepCount: Int,
    expectation: TraceExpectation?,
    specification: Specification<System.State, System.Action>,
    observationBudget: ObservationBudget,
    makeSystem: @MainActor () async throws -> System
) async -> ReplayResult<System.State, System.Action> {
    let plan = TrialPlan(
        input: input, maxSteps: inputStepCount, observationBudget: observationBudget, clock: .continuous(), deadline: nil
    )
    let outcome = await runTrial(plan: plan, specification: specification, makeSystem: makeSystem)
    let observedStepCount = outcome.end?.lastObservedStepCount ?? 0
    let stopReason: ReplayResult<System.State, System.Action>.StopReason
    var isTimingDependent = false
    switch outcome.verdict {
    case .passed:
        stopReason = .completed
    case .violated:
        stopReason = .violation
    case .notQuiescent(let reason):
        stopReason = .notQuiescent
        isTimingDependent = reason.isTimingDependent
    case .systemError:
        stopReason = .systemError
    case .invalidTrace:
        stopReason = .invalidTrace
    case .incomplete(let reason):
        // A nil `lastObservedStepCount` means not even the initial boundary was observed, so a
        // zero-step trace cannot count as having run every step.
        let ranEveryStep = outcome.sentStepCount == inputStepCount
            && outcome.end?.lastObservedStepCount == inputStepCount
        stopReason = reason.code == .isolationNotConfirmed && ranEveryStep ? .completed : .cancelled
    }
    let match: ExpectationMatch?
    if let expectation, stopReason != .invalidTrace {
        match = matchExpectation(
            expectation, verdict: outcome.verdict, sentStepCount: outcome.sentStepCount, inputStepCount: inputStepCount
        )
    } else {
        match = nil
    }
    return ReplayResult(
        verdict: outcome.verdict, inputStepCount: inputStepCount, sentStepCount: outcome.sentStepCount,
        observedStepCount: observedStepCount, stopReason: stopReason, expectation: match,
        steps: outcome.steps, lastObservedState: outcome.lastObservedState, coverage: outcome.coverage,
        isTimingDependent: isTimingDependent, isolation: outcome.isolation
    )
}

/// A replay that stopped before creating a system.
func invalidReplayResult<State, Action>(
    _ reason: InvalidTraceReason,
    inputStepCount: Int,
    specificationIDs: [SpecificationID],
    actionKindNames: [String] = []
) -> ReplayResult<State, Action> {
    ReplayResult(
        verdict: .invalidTrace(reason), inputStepCount: inputStepCount, sentStepCount: 0, observedStepCount: 0,
        stopReason: .invalidTrace, expectation: nil, steps: [], lastObservedState: nil,
        coverage: Coverage(specificationIDs: specificationIDs, actionKindNames: actionKindNames),
        isTimingDependent: false, isolation: nil
    )
}

/// Compares the replay with its expectation in the order defined by DESIGN.md §5.4.
func matchExpectation(
    _ expectation: TraceExpectation,
    verdict: Verdict,
    sentStepCount: Int,
    inputStepCount: Int
) -> ExpectationMatch {
    guard verdict.status == expectation.status else { return .notReproduced(.differentStatus) }
    if case .violated(let id) = verdict, id != expectation.specificationID {
        return .notReproduced(.differentSpecification)
    }
    if let code = expectation.reasonCode {
        switch verdict {
        case .notQuiescent(let reason) where code != reason.code.rawValue:
            return .notReproduced(.differentReasonCode)
        case .systemError(let error) where code != error.phase.rawValue:
            return .notReproduced(.differentReasonCode)
        default:
            break
        }
    }
    guard sentStepCount == inputStepCount else { return .notReproduced(.stoppedBeforeEnd) }
    guard sentStepCount == expectation.stepCount else { return .notReproduced(.differentStepCount) }
    return .reproduced
}

/// Throws for problems in the setup, before any decoding.
func validateReplayConfiguration<State, Action>(
    specification: Specification<State, Action>,
    actions: ActionGenerator<State, Action>?,
    observationBudget: ObservationBudget
) throws(ConfigurationError) {
    if let duplicate = specification.firstDuplicateID { throw .duplicateSpecificationID(duplicate) }
    try actions?.validate()
    guard observationBudget.wallClock >= .zero else { throw .invalidBudget("observationBudget.wallClock") }
}

/// Stages 1–3 of DESIGN.md §5.4 for `replay(json:)`.
func decodeTraceDocument(fromJSON json: [UInt8]) throws(TraceDecodingFailure) -> TraceDocument {
    do {
        let header = try StateCheckJSON.decode(ReplayDocumentHeader.self, from: json)
        if header.format == ResultDocument.format {
            return try StateCheckJSON.decode(ResultTraceMember.self, from: json).trace
        }
        return try StateCheckJSON.decode(TraceDocument.self, from: json)
    } catch let failure as TraceDecodingFailure {
        throw failure
    } catch {
        throw TraceDecodingFailure(reason: .init(code: .malformedDocument))
    }
}

private struct ResultTraceMember: Decodable {
    let trace: TraceDocument
}

private struct ReplayDocumentHeader: Decodable {
    let format: String

    private enum CodingKeys: String, CodingKey {
        case format, schemaVersion, trace
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try Self.validate(container, allowsResult: true)
        if format == ResultDocument.format {
            let trace = try container.nestedContainer(keyedBy: CodingKeys.self, forKey: .trace)
            _ = try Self.validate(trace, allowsResult: false)
        }
    }

    private static func validate(
        _ container: KeyedDecodingContainer<CodingKeys>, allowsResult: Bool
    ) throws -> String {
        let format = try container.decode(String.self, forKey: .format)
        let currentVersion: Int
        switch format {
        case TraceDocument.format:
            currentVersion = TraceDocument.currentVersion
        case ResultDocument.format where allowsResult:
            currentVersion = ResultDocument.currentVersion
        default:
            throw TraceDecodingFailure(reason: .init(code: .unsupportedSchemaVersion))
        }
        // Preserve exact integer validation for the requested version field.
        guard case .int(let version) = try container.decode(TraceValue.self, forKey: .schemaVersion) else {
            throw TraceDecodingFailure(reason: .init(code: .malformedDocument))
        }
        guard version == Int64(currentVersion) else {
            throw TraceDecodingFailure(reason: .init(code: .unsupportedSchemaVersion))
        }
        return format
    }
}
