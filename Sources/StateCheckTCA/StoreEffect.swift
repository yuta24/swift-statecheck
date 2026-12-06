#if TCA
import ComposableArchitecture

/// An effect shared between a StateCheck trial and a production TCA reducer.
public struct StoreEffect<Action: Sendable>: Sendable {
    public struct Send: Sendable {
        let deliver: @MainActor @Sendable (Action) -> Void

        @MainActor public func callAsFunction(_ action: Action) {
            deliver(action)
        }
    }

    public enum UnobservedReason: String, Sendable {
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

    public static var none: Self { Self(.none) }

    public static func send(_ action: Action) -> Self {
        Self(.send(action))
    }

    /// Await work directly and send only internal actions during the body.
    public static func run(operation: @escaping @MainActor @Sendable (Send) async -> Void) -> Self {
        Self(.run(operation))
    }

    /// Makes the trial unobservable. The factory runs only when converting to a production effect.
    public static func unobserved(
        _ reason: UnobservedReason,
        makeEffect: @escaping @Sendable () -> Effect<Action>
    ) -> Self {
        Self(.unobserved(reason, makeEffect))
    }

    public nonisolated func asEffect() -> Effect<Action> {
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
