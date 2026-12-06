import ComposableArchitecture
import MigrationFeature

package func nativeSearch(_ feature: SearchFeature) -> Reduce<SearchFeature.State, SearchFeature.Action> {
    Reduce { state, action in
        switch feature.transition(&state, action) {
        case .none: return .none
        case .search(let request): return nativeRun(request)
        case .cancellable(let request): return nativeCancellableSearch(request)
        }
    }
}

package func nativeCancellableSearch(_ request: SearchFeature.Request) -> Effect<SearchFeature.Action> {
    nativeRun(request).cancellable(id: SearchFeature.CancelID.search, cancelInFlight: true)
}

private func nativeRun(_ request: SearchFeature.Request) -> Effect<SearchFeature.Action> {
    .run { send in await send(request.response()) }
}
