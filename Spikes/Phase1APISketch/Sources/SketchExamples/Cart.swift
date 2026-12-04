import StateCheckCore

// Plain Swift cart used to check that the API reads well (DESIGN.md §3, §8).

public struct CartItem: Sendable, Hashable, Codable {
    public var id: String
    public var quantity: Int
}

public struct CartState: Sendable, Hashable, Codable {
    public var items: [CartItem] = []
    public init() {}
}

public enum CartAction: Sendable, Hashable, Codable {
    case add(id: String)
    case decrement(id: String)
    case remove(id: String)
}

public enum CartVariant: Sendable {
    case correct
    case allowsZeroQuantity
    case removesFirstItem
}

@MainActor
public func makeCartSystem(_ variant: CartVariant) -> ReducerSystem<CartState, CartAction> {
    ReducerSystem(initialState: CartState()) { state, action in
        switch action {
        case let .add(id):
            if let index = state.items.firstIndex(where: { $0.id == id }) {
                state.items[index].quantity += 1
            } else {
                state.items.append(CartItem(id: id, quantity: 1))
            }
        case let .decrement(id):
            guard let index = state.items.firstIndex(where: { $0.id == id }) else { return }
            if state.items[index].quantity > 1 || variant == .allowsZeroQuantity {
                state.items[index].quantity -= 1
            } else {
                state.items.remove(at: index)
            }
        case let .remove(id):
            if variant == .removesFirstItem, !state.items.isEmpty {
                state.items.removeFirst()
            } else {
                state.items.removeAll { $0.id == id }
            }
        }
    }
}

public let cartSpecification = Specification<CartState, CartAction> {
    Invariant("cart.positive-quantity") { state in
        state.items.allSatisfy { $0.quantity > 0 }
    }
    Invariant("cart.unique-ids") { state in
        Set(state.items.map(\.id)).count == state.items.count
    }
    Contract("cart.remove-deletes-only-target", when: { action -> String? in
        guard case let .remove(id) = action else { return nil }
        return id
    }) { before, id, after in
        after.items == before.items.filter { $0.id != id }
    }
}

private let itemIDs = ["A", "B", "C"]

public let cartActions = ActionGenerator<CartState, CartAction> {
    ActionKind("add") { _ in
        Gen.element(of: itemIDs).map { CartAction.add(id: $0) }
    }
    // State-dependent generation: only existing items are decremented or removed.
    ActionKind("decrement", isEnabled: { !$0.items.isEmpty }) { state in
        Gen.element(of: state.items.map(\.id)).map { CartAction.decrement(id: $0) }
    }
    ActionKind("remove", isEnabled: { !$0.items.isEmpty }) { state in
        Gen.element(of: state.items.map(\.id)).map { CartAction.remove(id: $0) }
    }
}

@MainActor
public func exploreCart(_ variant: CartVariant) async throws -> ExplorationResult<CartState, CartAction> {
    try await explore(
        cartSpecification,
        actions: cartActions,
        configuration: .init(seed: 42, runs: 100, maxSteps: 30)
    ) {
        makeCartSystem(variant)
    }
}
