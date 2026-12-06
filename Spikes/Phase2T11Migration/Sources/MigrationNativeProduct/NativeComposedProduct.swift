import ComposableArchitecture
import MigrationFeature

// MARK: - 形 (a) ifLet

/// 製品側は TCA の `ifLet` をそのまま使い、内側の子 reducer を共有遷移から組み立てる。
package struct NativeIfLetProduct: Reducer {
    package init() {}

    @ReducerBuilder<IfLetFeature.State, IfLetFeature.Action>
    package var body: some Reducer<IfLetFeature.State, IfLetFeature.Action> {
        Reduce { state, action in
            IfLetFeature.transition(&state, action)
            return .none
        }
        .ifLet(\.child, action: \.child) {
            Reduce<IfLetFeature.Child.State, IfLetFeature.Child.Action> { state, action in
                switch IfLetFeature.Child.transition(&state, action) {
                case .none: return .none
                case .respond: return .run { send in await send(.response) }
                }
            }
        }
    }
}

// MARK: - 形 (b) forEach

package struct NativeRowListProduct: Reducer {
    package init() {}

    @ReducerBuilder<RowListFeature.State, RowListFeature.Action>
    package var body: some Reducer<RowListFeature.State, RowListFeature.Action> {
        Reduce { state, action in
            RowListFeature.transition(&state, action)
            return .none
        }
        .forEach(\.rows, action: \.rows) {
            Reduce<RowListFeature.Row.State, RowListFeature.Row.Action> { state, action in
                switch RowListFeature.Row.transition(&state, action) {
                case .none: return .none
                case .respond: return .run { send in await send(.response) }
                }
            }
        }
    }
}

// MARK: - 形 (c) merge

package func nativeMerge(_ feature: MergeFeature) -> Reduce<MergeFeature.State, MergeFeature.Action> {
    Reduce { state, action in
        switch feature.transition(&state, action) {
        case .none: return .none
        case .pair(let first, let second):
            return .merge(nativeMergeRun(first), nativeMergeRun(second))
        }
    }
}

private func nativeMergeRun(_ request: MergeFeature.Request) -> Effect<MergeFeature.Action> {
    .run { send in await send(request.response()) }
}

// MARK: - 形 (d) 明示的な cancel(id:)

package func nativeCancellation(
    _ feature: CancellationFeature
) -> Reduce<CancellationFeature.State, CancellationFeature.Action> {
    Reduce { state, action in
        switch feature.transition(&state, action) {
        case .none:
            return .none
        case .work(let work):
            return nativeCancellationRun(work).cancellable(id: CancellationFeature.CancelID.work)
        case .cancel(let id):
            // TCA の `.cancel(id:)` は Effect の生成時点で取消を実行する。
            return Effect<CancellationFeature.Action>.cancel(id: id)
        }
    }
}

private func nativeCancellationRun(_ work: CancellationFeature.Work) -> Effect<CancellationFeature.Action> {
    .run { send in await send(work.response()) }
}
