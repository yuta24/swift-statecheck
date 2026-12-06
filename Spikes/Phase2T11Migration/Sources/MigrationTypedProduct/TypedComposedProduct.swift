import ComposableArchitecture
import MigrationFeature
import StateCheckTCA

/// 子の型付き Effect を親の Action 空間へ移す。`.none`/`.send` はそのまま、`.run` は
/// 本体を包み直し、`.unobserved` は遅延生成の Effect を写す。既存の試作の
/// `runChild`（TypedProduct.swift）と同じ目的の、形に依存しない版。
package func lift<Local: Sendable, Global: Sendable>(
    _ effect: MigrationEffect<Local>,
    embed: @escaping @Sendable (Local) -> Global
) -> MigrationEffect<Global> {
    switch effect.storage {
    case .none:
        return .init(.none)
    case .send(let action):
        return .init(.send(embed(action)))
    case .run(let operation):
        return .init(.run { send in
            await operation(.init(deliver: { send(embed($0)) }))
        })
    case .unobserved(_, let makeEffect):
        // `UnobservedReason` は `MigrationEffect<Action>` の入れ子型なので、別の Action の型へは
        // そのまま渡せない。橋が定義している理由は `.unsupportedEffect` だけなので、それを付ける。
        return .init(.unobserved(.unsupportedEffect) { makeEffect().map(embed) })
    }
}

// MARK: - 形 (a) ifLet

package func ifLetChildEffect(
    _ command: IfLetFeature.Child.Command
) -> MigrationEffect<IfLetFeature.Child.Action> {
    switch command {
    case .none:
        return .init(.none)
    case .respond:
        return .init(.run { send in
            MainActor.preconditionIsolated()
            send(.response)
        })
    }
}

/// 製品側は TCA の `ifLet` をそのまま使い、内側の子 reducer を共有遷移から組み立てる。
package struct TypedIfLetProduct: Reducer {
    package init() {}

    @ReducerBuilder<IfLetFeature.State, IfLetFeature.Action>
    package var body: some Reducer<IfLetFeature.State, IfLetFeature.Action> {
        Reduce { state, action in
            IfLetFeature.transition(&state, action)
            return .none
        }
        .ifLet(\.child, action: \.child) {
            Reduce<IfLetFeature.Child.State, IfLetFeature.Child.Action> { state, action in
                ifLetChildEffect(IfLetFeature.Child.transition(&state, action)).asEffect()
            }
        }
    }
}

/// 試行側は `ifLet` を使わず、ルートの遷移で子の分岐を経由する。
package func ifLetTrialTransition(
    _ state: inout IfLetFeature.State,
    _ action: IfLetFeature.Action
) -> MigrationEffect<IfLetFeature.Action> {
    var childEffect: MigrationEffect<IfLetFeature.Child.Action> = .init(.none)
    if case .child(let childAction) = action, var childState = state.child {
        let command = IfLetFeature.Child.transition(&childState, childAction)
        state.child = childState
        childEffect = ifLetChildEffect(command)
    }
    IfLetFeature.transition(&state, action)
    return lift(childEffect) { IfLetFeature.Action.child($0) }
}

// MARK: - 形 (b) forEach

package func rowEffect(
    _ command: RowListFeature.Row.Command
) -> MigrationEffect<RowListFeature.Row.Action> {
    switch command {
    case .none:
        return .init(.none)
    case .respond:
        return .init(.run { send in
            MainActor.preconditionIsolated()
            send(.response)
        })
    }
}

package struct TypedRowListProduct: Reducer {
    package init() {}

    @ReducerBuilder<RowListFeature.State, RowListFeature.Action>
    package var body: some Reducer<RowListFeature.State, RowListFeature.Action> {
        Reduce { state, action in
            RowListFeature.transition(&state, action)
            return .none
        }
        .forEach(\.rows, action: \.rows) {
            Reduce<RowListFeature.Row.State, RowListFeature.Row.Action> { state, action in
                rowEffect(RowListFeature.Row.transition(&state, action)).asEffect()
            }
        }
    }
}

/// 試行側は `forEach` を使わず、ルートの遷移で要素の分岐を ID ごとに経由する。
package func rowListTrialTransition(
    _ state: inout RowListFeature.State,
    _ action: RowListFeature.Action
) -> MigrationEffect<RowListFeature.Action> {
    var elementEffect: MigrationEffect<RowListFeature.Row.Action> = .init(.none)
    var elementID: RowListFeature.Row.State.ID?
    if case .rows(.element(id: let id, action: let rowAction)) = action,
        var rowState = state.rows[id: id]
    {
        let command = RowListFeature.Row.transition(&rowState, rowAction)
        state.rows[id: id] = rowState
        elementEffect = rowEffect(command)
        elementID = id
    }
    RowListFeature.transition(&state, action)
    guard let elementID else { return .init(.none) }
    return lift(elementEffect) { RowListFeature.Action.rows(.element(id: elementID, action: $0)) }
}

// MARK: - 形 (c) merge

package func mergeRun(_ request: MergeFeature.Request) -> Effect<MergeFeature.Action> {
    .run { send in await send(request.response()) }
}

package func typedMergeTransition(
    _ feature: MergeFeature,
    _ state: inout MergeFeature.State,
    _ action: MergeFeature.Action
) -> MigrationEffect<MergeFeature.Action> {
    switch feature.transition(&state, action) {
    case .none:
        return .init(.none)
    case .pair(let first, let second):
        // 2 本の本体を 1 つの `.run` では表せない。製品は意味を保つため `.unobserved` に逃がす。
        return .init(.unobserved(.unsupportedEffect) {
            .merge(mergeRun(first), mergeRun(second))
        })
    }
}

package func typedMerge(_ feature: MergeFeature) -> Reduce<MergeFeature.State, MergeFeature.Action> {
    Reduce { state, action in typedMergeTransition(feature, &state, action).asEffect() }
}

// MARK: - 形 (d) 明示的な cancel(id:)

package func workRun(_ work: CancellationFeature.Work) -> Effect<CancellationFeature.Action> {
    .run { send in await send(work.response()) }
}

package func typedCancellationTransition(
    _ feature: CancellationFeature,
    _ state: inout CancellationFeature.State,
    _ action: CancellationFeature.Action
) -> MigrationEffect<CancellationFeature.Action> {
    switch feature.transition(&state, action) {
    case .none:
        return .init(.none)
    case .work(let work):
        // 走行中の ID 登録は `.cancellable(id:)` が持ち、試行の登録とは対応しない。
        return .init(.unobserved(.unsupportedEffect) {
            workRun(work).cancellable(id: CancellationFeature.CancelID.work)
        })
    case .cancel(let id):
        // TCA の `.cancel(id:)` は生成時点で取消を実行する。クロージャの中で作る。
        return .init(.unobserved(.unsupportedEffect) {
            Effect<CancellationFeature.Action>.cancel(id: id)
        })
    }
}

package func typedCancellation(
    _ feature: CancellationFeature
) -> Reduce<CancellationFeature.State, CancellationFeature.Action> {
    Reduce { state, action in typedCancellationTransition(feature, &state, action).asEffect() }
}
