import StateCheckCore

// `CoverageGaps` fixture (DESIGN.md §8.1, T10): a system that produces the coverage warnings.
// State, actions, reducer and specification live here; the generator (PR-5b) lists the kinds:
//
// | kind        | action     | enabled when | role                                                      |
// | ----------- | ---------- | ------------ | --------------------------------------------------------- |
// | `tick`      | `.tick`    | always       | normal kind: `gaps.tick-increments` applies and holds      |
// | `neverOn`   | `.neverOn` | never        | `actionKindNeverEnabled`; `gaps.never-applied` never applies |
// | `rare`      | `.rare`    | always       | enabled but (with a tiny weight) never selected: `actionKindNeverGenerated` |
//
// Specifications: `gaps.counter-non-negative` (invariant, always applicable and satisfied),
// `gaps.tick-increments` (contract, applies to `.tick` only) and `gaps.never-applied` (contract,
// applies to `.neverOn` only, hence `specificationNeverApplied`).

public struct CoverageGapsState: Sendable, Hashable, Codable {
    public var counter: Int

    public init(counter: Int = 0) {
        self.counter = counter
    }
}

public enum CoverageGapsAction: String, Sendable, Hashable, Codable, CaseIterable {
    case tick
    case neverOn
    case rare
}

public enum CoverageGaps {
    public static let initialState = CoverageGapsState()

    public static let reducer: @MainActor (inout CoverageGapsState, CoverageGapsAction) throws -> Void = { state, action in
        switch action {
        case .tick: state.counter += 1
        case .neverOn, .rare: break
        }
    }

    @MainActor
    public static func makeSystem() -> ReducerSystem<CoverageGapsState, CoverageGapsAction> {
        ReducerSystem(initialState: initialState, reduce: reducer)
    }

    public static let counterNonNegativeID: SpecificationID = "gaps.counter-non-negative"
    public static let tickIncrementsID: SpecificationID = "gaps.tick-increments"
    public static let neverAppliedID: SpecificationID = "gaps.never-applied"

    public static var specification: Specification<CoverageGapsState, CoverageGapsAction> {
        Specification {
            Invariant(counterNonNegativeID) { $0.counter >= 0 }
            Contract(tickIncrementsID, when: { $0 == .tick ? () : nil }) { before, _, after in
                after.counter == before.counter + 1
            }
            Contract(neverAppliedID, when: { $0 == .neverOn ? () : nil }) { before, _, after in
                after == before
            }
        }
    }
}
