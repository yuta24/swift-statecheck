struct SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }
}

struct ChoiceTape {
    private var generator: SplitMix64?
    private var values: [Int]
    private(set) var position = 0

    init(seed: UInt64) {
        generator = SplitMix64(state: seed)
        values = []
    }

    init(replaying values: [Int]) {
        self.values = values
    }

    func prefix(through end: Int) -> [Int] { Array(values.prefix(end)) }

    private mutating func choose(count: Int) -> Int? {
        if let random = generator?.next() {
            values.append(Int(random % UInt64(count)))
        }
        guard position < values.count else { return nil }
        let value = values[position]
        position += 1
        return min(max(value, 0), count - 1)
    }

    mutating func nextOperation(pending: [PendingRequest<String>]) -> Operation? {
        enum Kind {
            case queryChanged, complete, advanceTime
        }
        let kinds: [Kind] = pending.isEmpty
            ? [.queryChanged, .advanceTime]
            : [.queryChanged, .complete, .advanceTime]
        guard let kind = choose(count: kinds.count) else { return nil }
        switch kinds[kind] {
        case .queryChanged:
            let queries = ["a", "ab", "abc"]
            return choose(count: queries.count).map { .queryChanged(queries[$0]) }
        case .complete:
            guard let requestIndex = choose(count: pending.count),
                  let outcome = choose(count: 2) else { return nil }
            let request = pending[requestIndex]
            let completion: Completion = outcome == 0
                ? .success(SearchResult(query: request.input, text: "Results for \(request.input)"))
                : .failure
            return .complete(request.id, completion)
        case .advanceTime:
            return choose(count: 4).map { .advanceTime(milliseconds: $0) }
        }
    }
}
