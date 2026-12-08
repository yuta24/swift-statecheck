@MainActor
enum DocumentWriter {
    static func result<State, Action>(
        _ result: ExplorationResult<State, Action>,
        codec: TraceCodec<Action>,
        stateCodec: StateCodec<State>?
    ) throws(TraceEncodingFailure) -> ResultDocument {
        let configuration = result.configuration
        let policy = configuration.output.resolved(codecRedactsPayloads: codec.redactsPayloads)
        func freeText(_ value: String?) -> String? { policy.includeFreeText == true ? value : nil }

        let status = result.verdict.status
        let counterexample = status == .violation ? result.counterexample : nil
        let inconclusive = (status == .notQuiescent || status == .systemError) ? result.inconclusive : nil
        let primary = counterexample.map {
            ResultDocument.PrimaryViolation(id: $0.specificationID, kind: $0.kind, message: freeText($0.violations.first?.message))
        }
        let violations = counterexample?.violations.map {
            Violation(specificationID: $0.specificationID, kind: $0.kind, message: freeText($0.message))
        } ?? []

        var notQuiescent: NotQuiescentReason?
        var incomplete: IncompleteReason?
        var systemError: SystemErrorInfo?
        var invalidTrace: InvalidTraceReason?
        switch result.verdict {
        case .notQuiescent(var reason):
            reason.detail = freeText(reason.detail)
            notQuiescent = reason
        case .incomplete(let reason):
            incomplete = reason
        case .systemError(var error):
            if !policy.includeErrorDescriptions { error.errorDescription = nil }
            systemError = error
        case .invalidTrace(var reason):
            reason.detail = freeText(reason.detail)
            invalidTrace = reason
        case .passed, .violated:
            break
        }

        let exploration = ResultDocument.Exploration(
            seed: configuration.seed, runsConfigured: configuration.runs, runsExecuted: result.runsExecuted,
            failingRunIndex: counterexample?.runIndex ?? inconclusive?.runIndex,
            runSeed: counterexample?.runSeed ?? inconclusive?.runSeed, maxSteps: configuration.maxSteps,
            observationBudgetMilliseconds: milliseconds(configuration.observationBudget.wallClock)
        )
        let traceDocument: TraceDocument?
        if let counterexampleTrace = result.counterexampleTrace {
            traceDocument = try trace(counterexampleTrace, codec: codec)
        } else {
            traceDocument = nil
        }
        var observed: ResultDocument.ObservedStates?
        if policy.includeObservedStates == true, let stateCodec {
            if let observation = counterexample?.observation {
                let before: TraceValue?
                if let state = observation.before {
                    before = try encodeState(state, codec: stateCodec)
                } else {
                    before = nil
                }
                observed = .init(before: before, after: try encodeState(observation.after, codec: stateCodec))
            } else if let state = inconclusive?.lastObservedState {
                observed = .init(before: nil, after: try encodeState(state, codec: stateCodec))
            }
        }
        let timings = policy.includeTimings ? result.timings.map {
            ResultDocument.Timings(
                explorationMilliseconds: milliseconds($0.exploration), shrinkingMilliseconds: milliseconds($0.shrinking)
            )
        } : nil
        return ResultDocument(
            format: ResultDocument.format, schemaVersion: ResultDocument.currentVersion, producer: .current,
            status: status, timingDependent: result.isTimingDependent, specification: primary, violations: violations,
            notQuiescent: notQuiescent, incomplete: incomplete, systemError: systemError, invalidTrace: invalidTrace,
            exploration: exploration, originalStepCount: counterexample?.originalStepCount,
            shrunkStepCount: counterexample?.steps.count, shrink: counterexample?.shrink, trace: traceDocument,
            choices: policy.includeChoices == true ? (counterexample?.choices ?? inconclusive?.choices) : nil,
            originalChoices: policy.includeChoices == true ? counterexample?.originalChoices : nil,
            observed: observed, omitted: configuration.output.omittedItems(codecRedactsPayloads: codec.redactsPayloads),
            coverage: result.coverage, timings: timings
        )
    }

    private static func encodeState<State>(_ state: State, codec: StateCodec<State>) throws(TraceEncodingFailure)
        -> TraceValue
    {
        let encoded: TraceValue
        do {
            encoded = try codec.encodeState(state)
        } catch {
            throw TraceEncodingFailure(code: .codecThrew, stepIndex: nil)
        }
        guard encoded.isFinite else { throw TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: nil) }
        return encoded
    }

    private static func milliseconds(_ duration: Duration) -> Int64 {
        // Duration can hold more seconds than the wire's Int64 milliseconds can represent.
        if duration >= .milliseconds(Int64.max) { return .max }
        if duration <= .milliseconds(Int64.min) { return .min }
        let (seconds, attoseconds) = duration.components
        return seconds * 1_000 + attoseconds / 1_000_000_000_000_000
    }

    static func trace<Action>(
        _ trace: Trace<Action>,
        codec: TraceCodec<Action>
    ) throws(TraceEncodingFailure) -> TraceDocument {
        if let index = trace.steps.firstIndex(where: { $0.event != nil || $0.kind.isSimulationEvent }) {
            throw TraceEncodingFailure(code: .unsupportedStepKind, stepIndex: index)
        }
        var steps: [TraceDocument.Step] = []
        steps.reserveCapacity(trace.steps.count)
        for (index, step) in trace.steps.enumerated() {
            guard let action = step.action else {
                steps.append(TraceDocument.Step(
                    kind: step.kind, name: nil, actionKind: step.kindName, payload: nil, isRedacted: false
                ))
                continue
            }
            let encoded: EncodedAction
            do {
                encoded = try codec.encodeAction(action)
            } catch let failure as TraceEncodingFailure {
                throw TraceEncodingFailure(code: failure.code, stepIndex: index)
            } catch {
                throw TraceEncodingFailure(code: .codecThrew, stepIndex: index)
            }
            if let payload = encoded.payload, !payload.isFinite {
                throw TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: index)
            }
            steps.append(TraceDocument.Step(
                kind: .action,
                name: encoded.name,
                actionKind: step.kindName,
                payload: encoded.isRedacted ? nil : encoded.payload,
                isRedacted: encoded.isRedacted
            ))
        }
        return TraceDocument(expectation: trace.expectation, steps: steps)
    }
}
