import StateCheckCore

// A Plain Swift shopping cart used by README.md. The code between `snippet:begin` and
// `snippet:end` must match the README exactly (checked by Tests/AcceptanceTests/ExampleTests.swift).

// snippet:begin cart-model
public struct CartItem: Sendable, Hashable, Codable {
    public var id: String
    public var quantity: Int

    public init(id: String, quantity: Int) {
        self.id = id
        self.quantity = quantity
    }
}

public struct CartState: Sendable, Hashable, Codable {
    public var items: [CartItem] = []

    public init(items: [CartItem] = []) {
        self.items = items
    }
}

public enum CartAction: Sendable, Hashable, Codable {
    case add(id: String)
    case decrement(id: String)
    case remove(id: String)
}

/// `allowsZeroQuantity` has an intentional bug: decrementing the last unit leaves the item
/// in the cart with quantity 0.
public enum CartVariant: Sendable {
    case correct
    case allowsZeroQuantity
}

/// Returns a new system for every call, as `explore` requires.
@MainActor
public func makeCartSystem(_ variant: CartVariant = .correct) -> ReducerSystem<CartState, CartAction> {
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
            state.items.removeAll { $0.id == id }
        }
    }
}
// snippet:end cart-model

// snippet:begin cart-specification
public let cartSpecification = Specification<CartState, CartAction> {
    Invariant("cart.positive-quantity") { state in
        state.items.allSatisfy { $0.quantity > 0 }
    }
    Contract("cart.remove-deletes-only-target", when: { action -> String? in
        guard case let .remove(id) = action else { return nil }
        return id
    }) { before, id, after in
        after.items == before.items.filter { $0.id != id }
    }
}
// snippet:end cart-specification

// snippet:begin cart-actions
/// A fixed catalog of item IDs.
public let cartItemIDs = ["A", "B", "C"]

public let cartActions = ActionGenerator<CartState, CartAction> {
    ActionKind("add") { _ in
        Gen.element(of: cartItemIDs).map { CartAction.add(id: $0) }
    }
    ActionKind("decrement", isEnabled: { !$0.items.isEmpty }) { state in
        Gen.element(of: state.items.map(\.id)).map { CartAction.decrement(id: $0) }
    }
    ActionKind("remove", isEnabled: { !$0.items.isEmpty }) { state in
        Gen.element(of: state.items.map(\.id)).map { CartAction.remove(id: $0) }
    }
}
// snippet:end cart-actions
