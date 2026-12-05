import StateCheckCore

extension Cart {
    public static let generator = ActionGenerator<CartState, CartAction> {
        ActionKind("add") { _ in
            Gen.element(of: itemIDs).map { CartAction.add(id: $0) }
        }
        ActionKind("decrement", isEnabled: { !$0.items.isEmpty }) { state in
            Gen.element(of: state.items.map(\.id)).map { CartAction.decrement(id: $0) }
        }
        ActionKind("remove", isEnabled: { !$0.items.isEmpty }) { state in
            Gen.element(of: state.items.map(\.id)).map { CartAction.remove(id: $0) }
        }
    }
}

extension SyncSearch {
    /// Choice 0 represents success and choice 1 represents failure in both encodings.
    private static let deliveryOutcome = Gen<Bool>.bool.map { $0 ? SyncSearchOutcome.failure : .success }

    /// `queryChanged` is kind 0, and `deliver` is kind 1. Delivery draws the pending position
    /// before the outcome, including a position draw when there is only one pending request.
    public static let indexedGenerator = ActionGenerator<SyncSearchState, SyncSearchIndexedAction> {
        ActionKind("queryChanged") { _ in
            Gen.element(of: queries).map { SyncSearchIndexedAction.queryChanged($0) }
        }
        ActionKind("deliver", isEnabled: { !$0.pending.isEmpty }) { state in
            Gen.int(in: 0...(state.pending.count - 1)).flatMap { position in
                deliveryOutcome.map { SyncSearchIndexedAction.deliver(position: position, outcome: $0) }
            }
        }
    }

    /// Use the trial's `maxSteps` as K. Each step can issue at most one request, starting
    /// from ordinal 1, so `deliver#1` through `deliver#K` cover every possible ordinal.
    /// Core caps the generator at 10,000 kinds, including `queryChanged`, so K is in `0...9_999`.
    /// Use the same K on replay to preserve the generator fingerprint.
    public static func ordinalGenerator(
        maxSteps: Int
    ) throws(ConfigurationError) -> ActionGenerator<SyncSearchState, SyncSearchOrdinalAction> {
        guard maxSteps >= 0 else { throw .invalidMaxSteps(maxSteps) }
        guard maxSteps <= 9_999 else { throw .invalidBudget("actionKinds.count") }

        return ActionGenerator {
            ActionKind("queryChanged") { _ in
                Gen.element(of: queries).map { SyncSearchOrdinalAction.queryChanged($0) }
            }
            for index in 0..<maxSteps {
                let ordinal = index + 1
                ActionKind("deliver#\(ordinal)", isEnabled: { state in
                    state.pending.contains { $0.ordinal == ordinal }
                }) { _ in
                    deliveryOutcome.map { SyncSearchOrdinalAction.deliver(ordinal: ordinal, outcome: $0) }
                }
            }
        }
    }
}

extension ThrowingSystem {
    public nonisolated static let generator = ActionGenerator<ThrowingState, ThrowingAction> {
        ActionKind("increment", action: .increment)
        ActionKind("explode", action: .explode)
    }
}

extension CoverageGaps {
    public static let generator = ActionGenerator<CoverageGapsState, CoverageGapsAction> {
        ActionKind("tick", weight: 1_000_000, action: .tick)
        ActionKind("neverOn", isEnabled: { _ in false }, action: .neverOn)
        ActionKind("rare", action: .rare)
    }
}

extension Secrets {
    public static let generator = ActionGenerator<SecretsState, SecretsAction> {
        ActionKind("setPassword", action: .setPassword(secretPassword))
        ActionKind("note", action: .note(secretNote))
        ActionKind("reveal", action: .reveal)
    }
}

extension SlowSystem {
    public nonisolated static let generator = ActionGenerator<SlowState, SlowAction> {
        ActionKind("increment", action: .increment)
    }
}
