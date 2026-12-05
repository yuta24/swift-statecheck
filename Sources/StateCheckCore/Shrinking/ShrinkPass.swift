/// Selects a subset of the default shrink passes for the current test task.
enum ShrinkPassOverride {
    /// Names in `ShrinkStatistics.acceptedByPass`, in execution order:
    /// `stepBlockDeletion` (P1), `choiceBlockDeletion` (P2), `valueMinimization` (P3),
    /// `deleteAndAdjust` (P6), `adjacentStepSwap` (P4), `pairAdjustment` (P5).
    /// Nil uses P1, P2, P3, and P6. P4 and P5 are available for PR-10's exclusion measurements.
    /// An explicit subset retains the same relative order.
    @TaskLocal static var passNames: [String]?
}

enum ShrinkAttempt {
    case duplicate
    case rejected([UInt64]?)
    case accepted
    case stopped

    var endsPass: Bool {
        switch self {
        case .accepted, .stopped: true
        case .duplicate, .rejected: false
        }
    }

    var accepted: Bool {
        if case .accepted = self { return true }
        return false
    }
}

enum ShrinkPass: String, CaseIterable {
    case stepBlockDeletion
    case choiceBlockDeletion
    case valueMinimization
    case deleteAndAdjust
    case adjacentStepSwap
    case pairAdjustment

    static var selected: [Self] {
        guard let names = ShrinkPassOverride.passNames else {
            return [.stepBlockDeletion, .choiceBlockDeletion, .valueMinimization, .deleteAndAdjust]
        }
        if let unknown = names.first(where: { Self(rawValue: $0) == nil }) {
            preconditionFailure("Unknown shrink pass name: \(unknown)")
        }
        return allCases.filter { names.contains($0.rawValue) }
    }

    private typealias Evaluate = @MainActor ([UInt64]) async -> ShrinkAttempt

    @MainActor
    func tryCandidates(
        of choices: ChoiceSequence, evaluate: @MainActor ([UInt64]) async -> ShrinkAttempt
    ) async -> Bool {
        switch self {
        case .stepBlockDeletion:
            await deleteStepBlocks(choices, evaluate: evaluate)
        case .choiceBlockDeletion:
            await deleteChoiceBlocks(choices.values, evaluate: evaluate)
        case .valueMinimization:
            await minimizeValues(choices.values, evaluate: evaluate)
        case .deleteAndAdjust:
            await deleteAndAdjust(choices, evaluate: evaluate)
        case .adjacentStepSwap:
            await swapAdjacentSteps(choices, evaluate: evaluate)
        case .pairAdjustment:
            await adjustPairs(choices.values, evaluate: evaluate)
        }
    }

    @MainActor
    private func deleteStepBlocks(_ choices: ChoiceSequence, evaluate: Evaluate) async -> Bool {
        let count = choices.stepEnds.count
        var width = count
        while width > 0 {
            for start in (0...(count - width)).reversed() {
                let range = choices.start(ofStep: start)..<choices.stepEnds[start + width - 1]
                var values = choices.values
                values.removeSubrange(range)
                let attempt = await evaluate(values)
                if attempt.endsPass { return attempt.accepted }
            }
            width /= 2
        }
        return false
    }

    @MainActor
    private func deleteChoiceBlocks(_ values: [UInt64], evaluate: Evaluate) async -> Bool {
        for width in [8, 4, 2, 1] where width <= values.count {
            for start in (0...(values.count - width)).reversed() {
                var candidate = values
                candidate.removeSubrange(start..<(start + width))
                let attempt = await evaluate(candidate)
                if attempt.endsPass { return attempt.accepted }
            }
        }
        return false
    }

    @MainActor
    private func minimizeValues(_ values: [UInt64], evaluate: Evaluate) async -> Bool {
        for offset in values.indices where values[offset] > 0 {
            var candidate = values
            for replacement in smallerValues(than: values[offset]) {
                candidate[offset] = replacement
                let attempt = await evaluate(candidate)
                if attempt.endsPass { return attempt.accepted }
            }
        }
        return false
    }

    @MainActor
    private func deleteAndAdjust(_ choices: ChoiceSequence, evaluate: Evaluate) async -> Bool {
        deletions: for step in choices.stepEnds.indices.reversed() {
            let start = choices.start(ofStep: step)
            let end = choices.stepEnds[step]
            var deleted = choices.values
            deleted.removeSubrange(start..<end)
            var remaining = 32
            for next in choices.stepEnds.indices.dropFirst(step + 1).prefix(2) {
                let payload = (choices.start(ofStep: next) + 1)..<choices.stepEnds[next]
                for offset in payload {
                    let index = offset - (end - start)
                    var ceiling: UInt64?
                    var candidate = deleted
                    for replacement in adjustedValues(from: deleted[index]) {
                        if let ceiling, replacement >= ceiling { continue }
                        candidate[index] = replacement
                        switch await evaluate(candidate) {
                        case .duplicate:
                            continue
                        case .accepted:
                            return true
                        case .stopped:
                            return false
                        case .rejected(let normalized):
                            remaining -= 1
                            if let normalized, index < normalized.count, normalized[index] < replacement {
                                // The lenient reader clamped this draw. Smaller re-selections can still help.
                                ceiling = normalized[index]
                            }
                        }
                        if remaining == 0 { continue deletions }
                    }
                }
            }
        }
        return false
    }

    @MainActor
    private func swapAdjacentSteps(_ choices: ChoiceSequence, evaluate: Evaluate) async -> Bool {
        for step in choices.stepEnds.indices.dropLast() {
            let start = choices.start(ofStep: step)
            let middle = choices.stepEnds[step]
            let end = choices.stepEnds[step + 1]
            var candidate = choices.values
            let swapped = Array(choices.values[middle..<end]) + choices.values[start..<middle]
            candidate.replaceSubrange(start..<end, with: swapped)
            guard candidate.lexicographicallyPrecedes(choices.values) else { continue }
            let attempt = await evaluate(candidate)
            if attempt.endsPass { return attempt.accepted }
        }
        return false
    }

    @MainActor
    private func adjustPairs(_ values: [UInt64], evaluate: Evaluate) async -> Bool {
        var remaining = 64
        for i in values.indices.dropLast() {
            let upper = i + min(8, values.count - 1 - i)
            for j in (i + 1)...upper {
                var candidate = values
                for (first, second) in adjustedPairs(values[i], values[j]) {
                    candidate[i] = first
                    candidate[j] = second
                    switch await evaluate(candidate) {
                    case .duplicate:
                        continue
                    case .accepted:
                        return true
                    case .stopped:
                        return false
                    case .rejected:
                        remaining -= 1
                        if remaining == 0 { return false }
                    }
                }
            }
        }
        return false
    }
}

private extension ChoiceSequence {
    func start(ofStep step: Int) -> Int { step == 0 ? 0 : stepEnds[step - 1] }
}

/// Yields ascending probes. A successful midpoint restarts the passes at the new best.
private func smallerValues(than value: UInt64) -> [UInt64] {
    var lower = min(value - 1, 4)
    var probes = Array(0...lower)
    while value - lower > 2 {
        lower += (value - lower) / 2
        probes.append(lower)
    }
    if lower < value - 1 { probes.append(value - 1) }
    return probes
}

private func adjustedValues(from value: UInt64) -> [UInt64] {
    let increase = value < UInt64.max ? value + 1 : nil
    var replacements = increase.map { [$0] } ?? []
    replacements += (0...7).filter { $0 != value && $0 != increase }
    if value > 0, value - 1 > 7 { replacements.append(value - 1) }
    return replacements
}

private func adjustedPairs(_ first: UInt64, _ second: UInt64) -> [(UInt64, UInt64)] {
    var pairs: [(UInt64, UInt64)] = []
    if first != second { pairs.append((second, first)) }
    if first > 0, second > 0 { pairs.append((first - 1, second - 1)) }
    if first > 0, second < UInt64.max { pairs.append((first - 1, second + 1)) }
    return pairs
}
