struct ShrinkResult {
    let trial: Trial
    let runs: Int
}

@MainActor
func shrink(_ original: Trial, budget: Int, run: ([Int]) async -> Trial) async -> ShrinkResult {
    guard case .violation = original.verdict else { return ShrinkResult(trial: original, runs: 0) }
    var best = original
    var runs = 0

    func tryCandidate(_ choices: [Int]) async -> Bool {
        guard runs < budget else { return false }
        runs += 1
        let candidate = await run(choices)
        guard candidate.verdict == original.verdict, isSmaller(candidate, than: best) else { return false }
        best = candidate
        return true
    }

    while runs < budget {
        if await deleteInterval() { continue }
        if await reduceValue() { continue }
        break
    }
    return ShrinkResult(trial: best, runs: runs)

    func deleteInterval() async -> Bool {
        for range in best.choiceRanges {
            if runs == budget { return false }
            var choices = best.choices
            choices.removeSubrange(range)
            if await tryCandidate(choices) { return true }
        }
        let count = best.choices.count
        var width = count
        while width > 0, runs < budget {
            for start in 0...(count - width) {
                if runs == budget { return false }
                var choices = best.choices
                choices.removeSubrange(start..<(start + width))
                if await tryCandidate(choices) { return true }
            }
            width /= 2
        }
        return false
    }

    func reduceValue() async -> Bool {
        for (index, value) in best.choices.enumerated() where value > 0 {
            for smaller in 0..<value {
                if runs == budget { return false }
                var choices = best.choices
                choices[index] = smaller
                if await tryCandidate(choices) { return true }
            }
        }
        return false
    }
}

private func isSmaller(_ candidate: Trial, than current: Trial) -> Bool {
    if candidate.trace.count != current.trace.count {
        return candidate.trace.count < current.trace.count
    }
    if candidate.choices.count != current.choices.count {
        return candidate.choices.count < current.choices.count
    }
    return candidate.choices.lexicographicallyPrecedes(current.choices)
}
