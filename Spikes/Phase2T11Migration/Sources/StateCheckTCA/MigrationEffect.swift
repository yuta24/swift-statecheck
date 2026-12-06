#if TCA
import ComposableArchitecture

package struct MigrationEffect<Action: Sendable>: Sendable {
    package struct Send: Sendable {
        let deliver: @MainActor @Sendable (Action) -> Void
        package init(deliver: @escaping @MainActor @Sendable (Action) -> Void) { self.deliver = deliver }

        @MainActor package func callAsFunction(_ action: Action) { deliver(action) }
    }

    package enum UnobservedReason: Equatable, Sendable {
        case unsupportedEffect
    }

    package enum Storage: Sendable {
        case none
        case send(Action)
        case run(@MainActor @Sendable (Send) async -> Void)
        case unobserved(UnobservedReason, @Sendable () -> Effect<Action>)
    }

    package let storage: Storage

    package init(_ storage: Storage) { self.storage = storage }

    package nonisolated func asEffect() -> Effect<Action> {
        switch storage {
        case .none: return .none
        case .send(let action): return .send(action)
        case .run(let operation):
            return .run { nativeSend in
                await operation(Send(deliver: { nativeSend($0) }))
            }
        case .unobserved(_, let makeEffect): return makeEffect()
        }
    }
}

@MainActor
package final class TrialGate {
    package var isOpen = true
    package private(set) var diagnostic: MigrationEffect<Int>.UnobservedReason?
    package private(set) var events: [String] = []
    package private(set) var pending: Set<Int> = []
    private var nextID = 0

    package init() {}

    package func adapt<Action>(
        _ effect: MigrationEffect<Action>,
        isExternal: @escaping @Sendable (Action) -> Bool
    ) -> Effect<Action> {
        switch effect.storage {
        case .none: return .none
        case .send(let action): return isOpen && !isExternal(action) ? .send(action) : .none
        case .unobserved:
            diagnostic = .unsupportedEffect
            events.append("unobserved")
            return .none
        case .run(let operation):
            let id = nextID
            nextID += 1
            pending.insert(id)
            events.append("register \(id)")
            return .run { nativeSend in
                await self.run(id, operation: operation, nativeSend: nativeSend, isExternal: isExternal)
            }
        }
    }

    private func run<Action>(
        _ id: Int,
        operation: @MainActor @Sendable (MigrationEffect<Action>.Send) async -> Void,
        nativeSend: ComposableArchitecture.Send<Action>,
        isExternal: @escaping @Sendable (Action) -> Bool
    ) async {
        events.append("start \(id)")
        defer {
            pending.remove(id)
            events.append("end \(id)")
        }
        await operation(.init(deliver: { action in
            guard self.isOpen, !isExternal(action) else { return }
            self.events.append("send \(id)")
            nativeSend(action)
        }))
    }
}

package func trialReducer<State, Action>(
    transition: @escaping (inout State, Action) -> MigrationEffect<Action>,
    isExternal: @escaping @Sendable (Action) -> Bool,
    gate: TrialGate
) -> Reduce<State, Action> {
    Reduce { state, action in
        guard MainActor.assumeIsolated({ gate.isOpen }) else { return .none }
        let effect = transition(&state, action)
        return MainActor.assumeIsolated { gate.adapt(effect, isExternal: isExternal) }
    }
}

@MainActor
package final class DependencyScope {
    package enum Closed: Error { case trialClosed }
    private var isOpen = true

    package init() {}

    package func close() { isOpen = false }

    package func wrapAsync<Input: Sendable, Output: Sendable>(
        _ operation: @escaping @MainActor @Sendable (Input) async throws -> Output
    ) -> @Sendable (Input) async throws -> Output {
        { input in try await self.call(operation, input: input) }
    }

    private func call<Input: Sendable, Output: Sendable>(
        _ operation: @MainActor @Sendable (Input) async throws -> Output,
        input: Input
    ) async throws -> Output {
        guard isOpen else { throw Closed.trialClosed }
        MainActor.preconditionIsolated()
        let output = try await operation(input)
        guard isOpen else { throw Closed.trialClosed }
        return output
    }
}
#endif
