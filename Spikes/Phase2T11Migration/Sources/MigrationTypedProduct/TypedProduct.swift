import ComposableArchitecture
import MigrationFeature
import StateCheckTCA

package func typedSearch(_ feature: SearchFeature) -> Reduce<SearchFeature.State, SearchFeature.Action> {
    Reduce { s, a in typedTransition(feature, &s, a).asEffect() }
}

package func typedTransition(
    _ feature: SearchFeature,
    _ state: inout SearchFeature.State,
    _ action: SearchFeature.Action,
    buildCancellable: @escaping @Sendable (SearchFeature.Request) -> Effect<SearchFeature.Action> = typedCancellableSearch
) -> MigrationEffect<SearchFeature.Action> {
    switch feature.transition(&state, action) {
    case .none: return .init(.none)
    case .search(let request):
        return .init(.run { send in await request.run { send($0) } })
    case .cancellable(let request):
        return .init(.unobserved(.unsupportedEffect) { buildCancellable(request) })
    }
}

package func typedCancellableSearch(_ request: SearchFeature.Request) -> Effect<SearchFeature.Action> {
    Effect.run { send in await send(request.response()) }
        .cancellable(id: SearchFeature.CancelID.search, cancelInFlight: true)
}

private func childEffect(_ command: ParentFeature.Child.Command) -> MigrationEffect<ParentFeature.Child.Action> {
    switch command {
    case .none: return .init(.none)
    case .respond:
        return .init(.run { send in
            MainActor.preconditionIsolated()
            send(.response)
        })
    }
}

package struct ScopedProduct: Reducer {
    package init() {}

    @ReducerBuilder<ParentFeature.State, ParentFeature.Action>
    package var body: some Reducer<ParentFeature.State, ParentFeature.Action> {
        Scope(state: \.child, action: \.child) {
            Reduce { state, action in
                childEffect(ParentFeature.Child.transition(&state, action)).asEffect()
            }
        }
        Reduce { state, action in
            ParentFeature.transition(&state, action)
            return .none
        }
    }
}

package func scopedTrialTransition(
    _ state: inout ParentFeature.State,
    _ action: ParentFeature.Action
) -> MigrationEffect<ParentFeature.Action> {
    let command: ParentFeature.Child.Command
    if case .child(let childAction) = action {
        command = ParentFeature.Child.transition(&state.child, childAction)
    } else {
        command = .none
    }
    ParentFeature.transition(&state, action)
    switch command {
    case .none: return .init(.none)
    case .respond:
        return .init(.run { send in
            await childEffect(command).runChild { send(.child($0)) }
        })
    }
}

extension MigrationEffect where Action == ParentFeature.Child.Action {
    @MainActor fileprivate func runChild(_ send: @escaping @MainActor @Sendable (Action) -> Void) async {
        // The only asynchronous child command in this fixture is `.respond`.
        if case .run(let run) = storage {
            await run(.init(deliver: send))
        }
    }
}
