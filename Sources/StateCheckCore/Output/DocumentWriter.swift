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
        fatalError("PR-8")
    }
}
