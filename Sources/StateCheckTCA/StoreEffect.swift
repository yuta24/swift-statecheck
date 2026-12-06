#if TCA
import ComposableArchitecture

struct StoreEffect<Action: Sendable>: Sendable {
    struct Send: Sendable {
        let deliver: @MainActor @Sendable (Action) -> Void

        @MainActor func callAsFunction(_ action: Action) {
            deliver(action)
        }
    }

    enum UnobservedReason: String, Sendable {
        case unsupportedEffect
        case unattributedEffect
        case longLivedEffect
        case cancellationUnconfirmed
    }

    enum Operation: Sendable {
        case none
        case send(Action)
        case run(@MainActor @Sendable (Send) async -> Void)
        case unobserved(UnobservedReason, @Sendable () -> Effect<Action>)
    }

    let operation: Operation

    private init(_ operation: Operation) {
        self.operation = operation
    }

    static var none: Self { Self(.none) }

    static func send(_ action: Action) -> Self {
        Self(.send(action))
    }

    static func run(operation: @escaping @MainActor @Sendable (Send) async -> Void) -> Self {
        Self(.run(operation))
    }

    static func unobserved(
        _ reason: UnobservedReason,
        makeEffect: @escaping @Sendable () -> Effect<Action>
    ) -> Self {
        Self(.unobserved(reason, makeEffect))
    }

    nonisolated func asEffect() -> Effect<Action> {
        switch operation {
        case .none: return .none
        case .send(let action): return .send(action)
        case .run(let operation):
            return .run { nativeSend in
                await operation(Send { nativeSend($0) })
            }
        case .unobserved(_, let makeEffect): return makeEffect()
        }
    }
}
#endif
