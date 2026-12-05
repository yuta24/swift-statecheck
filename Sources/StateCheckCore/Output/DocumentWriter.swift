@MainActor
enum DocumentWriter {
    static func result<State, Action>(
        _ result: ExplorationResult<State, Action>,
        codec: TraceCodec<Action>,
        stateCodec: StateCodec<State>?
    ) throws(TraceEncodingFailure) -> ResultDocument {
        fatalError("PR-8")
    }

    static func trace<Action>(
        _ trace: Trace<Action>,
        codec: TraceCodec<Action>
    ) throws(TraceEncodingFailure) -> TraceDocument {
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
