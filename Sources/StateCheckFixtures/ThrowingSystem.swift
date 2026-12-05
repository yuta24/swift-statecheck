import StateCheckCore

// `ThrowingSystem` fixture (DESIGN.md §8.1): `send` throws for one specific action, which an
// explorer must report as `systemError(phase: send)` and never as "no violation". A synchronous
// system otherwise.

public struct ThrowingState: Sendable, Hashable, Codable {
    public var value: Int

    public init(value: Int = 0) {
        self.value = value
    }
}

public enum ThrowingAction: String, Sendable, Hashable, Codable, CaseIterable {
    case increment
    /// `send` of this action throws `ThrowingError.rejected` after applying half of its work
    /// (`value += 100`), modelling "send processed part of the input".
    case explode
}

public enum ThrowingError: Error, Sendable, Hashable {
    case rejected(stepIndex: Int)
}

@MainActor
public final class ThrowingSystem: SynchronousTestSystem {
    public private(set) var state: ThrowingState
    /// Every action passed to `send`, including the one that threw.
    public private(set) var sentActions: [ThrowingAction] = []
    /// Every `tearDown` argument, in call order.
    public private(set) var tearDownEnds: [TrialEnd] = []

    public init(initialState: ThrowingState = ThrowingState()) {
        self.state = initialState
    }

    public func send(_ action: ThrowingAction) async throws {
        let stepIndex = sentActions.count
        sentActions.append(action)
        switch action {
        case .increment:
            state.value += 1
        case .explode:
            state.value += 100
            throw ThrowingError.rejected(stepIndex: stepIndex)
        }
    }

    public func snapshot() -> ThrowingState { state }

    public func tearDown(_ end: TrialEnd) async -> IsolationReport {
        tearDownEnds.append(end)
        return .isolated
    }
}
