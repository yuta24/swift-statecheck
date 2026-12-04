enum ContractResult {
    case notApplicable
    case satisfied
    case violated
}

struct Invariant {
    let id: String
    let evaluate: (SearchState) -> Bool
}

struct Transition {
    let before: SearchState
    let operation: Operation
    let after: SearchState
    let completedRequest: PendingRequest<String>?
}

struct TransitionContract {
    let id: String
    let evaluate: (Transition) -> ContractResult
}

struct Specification {
    let invariants: [Invariant]
    let contracts: [TransitionContract]

    init(invariants: [Invariant], contracts: [TransitionContract] = []) {
        let ids = invariants.map(\.id) + contracts.map(\.id)
        precondition(Set(ids).count == ids.count, "Specification IDs must be unique")
        self.invariants = invariants
        self.contracts = contracts
    }

    var ids: [String] { invariants.map(\.id) + contracts.map(\.id) }

    static var search: Self {
        Self(
            invariants: [
                Invariant(id: "search.displayed-result-matches-query") { state in
                    guard let displayed = state.displayedResult else { return true }
                    return displayed.query == state.query
                },
            ],
            contracts: [
                TransitionContract(id: "search.query-change-starts-search") { transition in
                    guard case let .queryChanged(query) = transition.operation else { return .notApplicable }
                    return transition.after.query == query && transition.after.isLoading
                        && transition.after.displayedResult == nil ? .satisfied : .violated
                },
                TransitionContract(id: "search.current-failure-clears-loading") { transition in
                    guard case .complete(_, .failure) = transition.operation,
                          transition.completedRequest?.input == transition.before.query else {
                        return .notApplicable
                    }
                    return !transition.after.isLoading && transition.after.result == nil ? .satisfied : .violated
                },
            ]
        )
    }
}

struct Coverage: Codable, Equatable {
    struct Evaluations: Codable, Equatable {
        var evaluated = 0
        var applied = 0
        var notApplicable = 0

        mutating func record(_ outcome: ContractResult) {
            evaluated += 1
            switch outcome {
            case .notApplicable: notApplicable += 1
            case .satisfied, .violated: applied += 1
            }
        }
    }

    struct Warning: Codable, Equatable {
        enum Kind: String, Codable {
            case specificationNeverApplied
            case actionNeverGenerated
        }

        let kind: Kind
        let id: String
    }

    private(set) var specifications: [String: Evaluations]
    private(set) var actionCounts = ["queryChanged": 0]
    private(set) var eventCounts = ["requestSucceeded": 0, "requestFailed": 0, "advanceTime": 0]

    private(set) var warnings: [Warning] = []

    func finalized() -> Self {
        var result = self
        let uncoveredSpecifications = specifications.keys.sorted().compactMap { id in
            specifications[id]?.applied == 0 ? Warning(kind: .specificationNeverApplied, id: id) : nil
        }
        let ungeneratedActions = actionCounts.keys.sorted().compactMap { name in
            actionCounts[name] == 0 ? Warning(kind: .actionNeverGenerated, id: name) : nil
        }
        result.warnings = uncoveredSpecifications + ungeneratedActions
        return result
    }

    init(specification: Specification) {
        specifications = Dictionary(uniqueKeysWithValues: specification.ids.map { ($0, Evaluations()) })
    }

    mutating func record(_ operation: Operation) {
        switch operation {
        case .queryChanged: actionCounts["queryChanged", default: 0] += 1
        case .complete(_, .success): eventCounts["requestSucceeded", default: 0] += 1
        case .complete(_, .failure): eventCounts["requestFailed", default: 0] += 1
        case .advanceTime: eventCounts["advanceTime", default: 0] += 1
        }
    }

    mutating func evaluate(
        _ specification: Specification,
        state: SearchState,
        transition: Transition?
    ) -> String? {
        var firstViolation: String?
        for invariant in specification.invariants {
            let outcome: ContractResult = invariant.evaluate(state) ? .satisfied : .violated
            specifications[invariant.id, default: Evaluations()].record(outcome)
            if outcome == .violated, firstViolation == nil { firstViolation = invariant.id }
        }
        if let transition {
            for contract in specification.contracts {
                let outcome = contract.evaluate(transition)
                specifications[contract.id, default: Evaluations()].record(outcome)
                if outcome == .violated, firstViolation == nil { firstViolation = contract.id }
            }
        }
        return firstViolation
    }

    mutating func merge(_ other: Self) {
        for (id, counts) in other.specifications {
            specifications[id, default: Evaluations()].evaluated += counts.evaluated
            specifications[id, default: Evaluations()].applied += counts.applied
            specifications[id, default: Evaluations()].notApplicable += counts.notApplicable
        }
        actionCounts.merge(other.actionCounts, uniquingKeysWith: +)
        eventCounts.merge(other.eventCounts, uniquingKeysWith: +)
    }
}
