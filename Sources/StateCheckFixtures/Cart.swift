import StateCheckCore

// `Cart` fixture (DESIGN.md §8.1, §12): a Plain Swift shopping cart with intentional bugs.
// The specification is the same for every variant; only the reducer (and, for
// `invalidInitialState`, the initial state) differs.
//
// | variant               | violated specification                   | minimal trace                      |
// | --------------------- | ---------------------------------------- | ---------------------------------- |
// | `allowsZeroQuantity`  | `cart.positive-quantity` (invariant)     | add(A), decrement(A)       (2)    |
// | `removesFirstItem`    | `cart.remove-deletes-only-target`        | add(A), add(B), remove(B)  (3)    |
// | `invalidInitialState` | `cart.positive-quantity` (initial)       | none                       (0)    |
//
// Generators (`ActionGenerator`) are PR-5b's responsibility.

public struct CartItem: Sendable, Hashable, Codable {
    public var id: String
    public var quantity: Int

    public init(id: String, quantity: Int) {
        self.id = id
        self.quantity = quantity
    }
}

public struct CartState: Sendable, Hashable, Codable {
    /// In insertion order. Ids are unique.
    public var items: [CartItem]

    public init(items: [CartItem] = []) {
        self.items = items
    }
}

public enum CartAction: Sendable, Hashable, Codable {
    /// Adds one unit of `id` (a new item with quantity 1, or quantity + 1 for an existing item).
    case add(id: String)
    /// Removes one unit of `id`. A quantity of 1 removes the item. Unknown ids are ignored.
    case decrement(id: String)
    /// Removes the item `id` entirely. Unknown ids are ignored.
    case remove(id: String)
}

public enum Cart {
    public enum Variant: String, Sendable, Hashable, CaseIterable {
        /// Correct implementation.
        case fixed
        /// `decrement` of a quantity-1 item leaves the item with quantity 0.
        case allowsZeroQuantity
        /// `remove(id)` of an existing item removes the first item instead of the target.
        case removesFirstItem
        /// The initial state already contains an item with quantity 0.
        case invalidInitialState
    }

    /// The fixed catalog of item ids used by the generators and the tests.
    public static let itemIDs = ["A", "B", "C"]

    public static func initialState(_ variant: Variant) -> CartState {
        switch variant {
        case .invalidInitialState: CartState(items: [CartItem(id: "A", quantity: 0)])
        case .fixed, .allowsZeroQuantity, .removesFirstItem: CartState()
        }
    }

    /// The reducer of `variant`. Pure; captures nothing.
    public static func reducer(_ variant: Variant) -> @MainActor (inout CartState, CartAction) throws -> Void {
        { state, action in
            switch action {
            case let .add(id):
                if let index = state.items.firstIndex(where: { $0.id == id }) {
                    state.items[index].quantity += 1
                } else {
                    state.items.append(CartItem(id: id, quantity: 1))
                }
            case let .decrement(id):
                guard let index = state.items.firstIndex(where: { $0.id == id }) else { return }
                if state.items[index].quantity > 1 {
                    state.items[index].quantity -= 1
                } else if variant == .allowsZeroQuantity {
                    state.items[index].quantity = 0
                } else {
                    state.items.remove(at: index)
                }
            case let .remove(id):
                guard let index = state.items.firstIndex(where: { $0.id == id }) else { return }
                state.items.remove(at: variant == .removesFirstItem ? 0 : index)
            }
        }
    }

    /// A fresh system for one trial.
    @MainActor
    public static func makeSystem(_ variant: Variant) -> ReducerSystem<CartState, CartAction> {
        ReducerSystem(initialState: initialState(variant), reduce: reducer(variant))
    }

    public static let positiveQuantityID: SpecificationID = "cart.positive-quantity"
    public static let removeDeletesOnlyTargetID: SpecificationID = "cart.remove-deletes-only-target"

    /// The same specification for every variant.
    public static var specification: Specification<CartState, CartAction> {
        Specification {
            Invariant(positiveQuantityID) { state in state.items.allSatisfy { $0.quantity > 0 } }
            Contract(removeDeletesOnlyTargetID, when: { action -> String? in
                guard case let .remove(id) = action else { return nil }
                return id
            }) { before, id, after in
                after.items == before.items.filter { $0.id != id }
            }
        }
    }
}
