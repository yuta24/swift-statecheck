/// Source of choices during generation. Records while generating from a seed; reads while
/// replaying a `ChoiceSequence`.
public struct ChoiceSource: Sendable {
    private var generator: SplitMix64?
    private let inputValues: [UInt64]
    /// Present for strict replay, including a valid replay of zero steps.
    private let inputStepEnds: [Int]?
    private let metadata: ChoiceMetadata
    private var recordedValues: [UInt64] = []
    private var stepEnds: [Int] = []
    private var failure: (stop: GenerationStop, reason: InvalidTraceReason?)?

    /// Check this before creating a system for strict replay.
    /// Boundary and draw failures identify a zero-based step. Metadata and fingerprint
    /// failures apply to the whole sequence.
    var invalidTraceReason: InvalidTraceReason? { failure?.reason }

    init(seed: UInt64, generatorFingerprint: String) {
        generator = SplitMix64(seed: seed)
        inputValues = []
        inputStepEnds = nil
        metadata = ChoiceMetadata(generatorFingerprint: generatorFingerprint)
    }

    init(lenient sequence: ChoiceSequence) {
        inputValues = sequence.values
        inputStepEnds = nil
        metadata = sequence.metadata
    }

    init(strict sequence: ChoiceSequence, generatorFingerprint: String) {
        inputValues = sequence.values
        inputStepEnds = sequence.stepEnds
        metadata = sequence.metadata
        if let reason = Self.validate(sequence, generatorFingerprint: generatorFingerprint) {
            failure = (.rejected(reason: reason.code.rawValue), reason)
        }
    }

    /// Check between steps. A seed can always supply more choices.
    var hasRemainingInput: Bool {
        generator != nil || recordedValues.count < inputValues.count
    }

    /// The committed prefix, including only steps ready to be sent.
    var recordedSequence: ChoiceSequence {
        ChoiceSequence(
            values: Array(recordedValues.prefix(stepEnds.last ?? 0)),
            stepEnds: stepEnds,
            metadata: metadata
        )
    }

    /// Draws an integer in `0...maxValue` (inclusive, so the full `UInt64` width is expressible).
    /// Seeded generation maps a SplitMix64 output `x` to `x.multipliedFullWidth(by: maxValue + 1).high`
    /// (or `x` itself when `maxValue == .max`). Replay clamps (shrinking) or rejects (public
    /// replay) values above `maxValue`. Shrinks toward 0.
    public mutating func draw(upTo maxValue: UInt64) throws(GenerationStop) -> UInt64 {
        let value: UInt64
        if let generated = generator?.next(upTo: maxValue) {
            value = generated
        } else {
            let input = try readValue()
            if input > maxValue, inputStepEnds != nil {
                throw fail(.choiceOutOfRange, detail: "Choice \(input) exceeds \(maxValue).")
            }
            value = min(input, maxValue)
        }
        recordedValues.append(value)
        return value
    }

    /// The seeded selector returns an enabled, fixed index, or nil at a dead end.
    /// Replay reads the fixed index and rejects out-of-range or disabled indices.
    mutating func drawKind(
        count: Int,
        isEnabled: (Int) -> Bool,
        select: (inout SplitMix64) -> Int?
    ) throws(GenerationStop) -> Int? {
        if var generator {
            let index = select(&generator)
            self.generator = generator
            if let index {
                precondition(
                    index >= 0 && index < count && isEnabled(index),
                    "The seeded selector returned an out-of-range or disabled kind index: \(index)."
                )
                recordedValues.append(UInt64(index))
            }
            return index
        }

        let value = try readValue()
        guard let index = Int(exactly: value), index < count else {
            throw fail(.choiceOutOfRange, detail: "Kind index \(value) is outside the \(count) declared kinds.")
        }
        guard isEnabled(index) else {
            throw fail(.choiceRejected, detail: "Kind index \(index) is disabled.")
        }
        recordedValues.append(value)
        return index
    }

    /// Call after `drawKind` returns an index and payload generation succeeds.
    /// Commit once immediately before sending the action, after cancellation checks.
    mutating func finishStep() throws(GenerationStop) {
        if let failure { throw failure.stop }
        let end = recordedValues.count
        if let inputStepEnds,
           stepEnds.count >= inputStepEnds.count || end != inputStepEnds[stepEnds.count] {
            throw fail(.choiceBoundaryMismatch, detail: "The step ended at the wrong choice offset.")
        }
        precondition(end > (stepEnds.last ?? 0), "Every step must record a kind choice.")
        stepEnds.append(end)
    }

    /// Translate a stop from a choice operation or from a user-defined generator in strict replay.
    func strictReplayReason(for stop: GenerationStop) -> InvalidTraceReason? {
        guard inputStepEnds != nil else { return nil }
        if let invalidTraceReason { return invalidTraceReason }
        switch stop {
        case .exhausted:
            return InvalidTraceReason(code: .choicesExhausted, stepIndex: stepEnds.count)
        case .rejected(let detail):
            return InvalidTraceReason(code: .choiceRejected, stepIndex: stepEnds.count, detail: detail)
        case .generatorFailure:
            return nil
        }
    }

    private mutating func readValue() throws(GenerationStop) -> UInt64 {
        if let failure { throw failure.stop }
        let offset = recordedValues.count
        guard offset < inputValues.count else {
            throw fail(.choicesExhausted)
        }
        if let inputStepEnds, offset >= inputStepEnds[stepEnds.count] {
            throw fail(.choiceBoundaryMismatch, detail: "The draw crosses the declared step boundary.")
        }
        return inputValues[offset]
    }

    private mutating func fail(_ code: InvalidTraceReason.Code, detail: String? = nil) -> GenerationStop {
        let stop: GenerationStop = code == .choicesExhausted
            ? .exhausted : .rejected(reason: detail ?? code.rawValue)
        let reason = inputStepEnds.map { _ in
            InvalidTraceReason(code: code, stepIndex: stepEnds.count, detail: detail)
        }
        failure = (stop, reason)
        return stop
    }

    private static func validate(
        _ sequence: ChoiceSequence, generatorFingerprint: String
    ) -> InvalidTraceReason? {
        var metadata = sequence.metadata
        metadata.generatorFingerprint = generatorFingerprint
        guard metadata == ChoiceMetadata(generatorFingerprint: generatorFingerprint) else {
            return InvalidTraceReason(code: .choiceMetadataMismatch)
        }
        guard sequence.metadata.generatorFingerprint == generatorFingerprint else {
            return InvalidTraceReason(code: .generatorMismatch)
        }

        var previousEnd = 0
        for (index, end) in sequence.stepEnds.enumerated() {
            guard end > previousEnd, end <= sequence.values.count else {
                return InvalidTraceReason(code: .choiceBoundaryMismatch, stepIndex: index)
            }
            previousEnd = end
        }
        guard previousEnd == sequence.values.count else {
            return InvalidTraceReason(code: .choiceBoundaryMismatch, stepIndex: max(0, sequence.stepEnds.count - 1))
        }
        return nil
    }
}
