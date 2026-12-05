import Testing
@testable import StateCheckCore

struct GenerationTests {
    private final class State {
        let payloads: [Int]
        let allowsMiddle: Bool

        init(payloads: [Int], allowsMiddle: Bool) {
            self.payloads = payloads
            self.allowsMiddle = allowsMiddle
        }
    }

    private func weightedActions(firstWeight: Int) -> ActionGenerator<State, Int> {
        ActionGenerator {
            ActionKind("first", weight: firstWeight, action: -1)
            ActionKind("middle", weight: 1_000_000, isEnabled: { $0.allowsMiddle }, action: -2)
            ActionKind("payload", isEnabled: { !$0.payloads.isEmpty }) { state in
                Gen.element(of: state.payloads)
            }
        }
    }

    @Test func builderKeepsDeclarationOrder() {
        let include = true
        let omit = false
        let actions = ActionGenerator<Bool, Int> {
            ActionKind("before", action: 0)
            if include { ActionKind("optional", action: 1) }
            if omit { ActionKind("omitted", action: 2) }
            for index in 3...4 {
                ActionKind("loop-\(index)", action: index)
            }
            ActionKind("after", action: 5)
        }

        #expect(actions.version == "1")
        #expect(actions.kinds.map(\.name) == ["before", "optional", "loop-3", "loop-4", "after"])
    }

    @Test func fingerprintUsesUTF8ByteLengthsAndDeclarationOrder() {
        let actions = ActionGenerator<Bool, Int>(version: "v;β:") {
            ActionKind("é;:", action: 0)
            ActionKind("e\u{301}", action: 1)
            ActionKind("🧪", action: 2)
            ActionKind("", action: 3)
        }
        #expect(Array(actions.fingerprint.utf8) == Array("gen/1;5:v;β:;4:é;:;3:e\u{301};4:🧪;0:".utf8))

        let reordered = ActionGenerator<Bool, Int>(version: "v;β:") {
            for kind in actions.kinds.reversed() { kind }
        }
        let bumped = ActionGenerator<Bool, Int>(version: "2") {
            for kind in actions.kinds { kind }
        }
        #expect(reordered.fingerprint != actions.fingerprint)
        #expect(bumped.fingerprint != actions.fingerprint)
    }

    @Test func emptyKindsAndDuplicateNamesAreConfigurationErrors() {
        let empty = ActionGenerator<Bool, Int> {}
        let duplicate = ActionGenerator<Bool, Int> {
            ActionKind("same", isEnabled: { $0 }, action: 0)
            ActionKind("same", isEnabled: { !$0 }, action: 1)
        }
        #expect(throws: ConfigurationError.noActionKinds) { try empty.validate() }
        #expect(throws: ConfigurationError.duplicateActionKindName("same")) { try duplicate.validate() }
    }

    @Test(arguments: [Int.min, -1, 0, 1_000_001, Int.max])
    func outOfRangeWeightIsAConfigurationError(weight: Int) {
        let actions = ActionGenerator<Bool, Int> { ActionKind("invalid", weight: weight, action: 0) }
        #expect(throws: ConfigurationError.invalidWeight(kind: "invalid", weight: weight)) {
            try actions.validate()
        }
    }

    @Test @MainActor func kindCountLimitAndMaximumWeights() throws {
        let actions = ActionGenerator<Bool, Int> {
            for index in 0..<10_000 {
                ActionKind("kind-\(index)", weight: 1_000_000, action: index)
            }
        }
        let tooMany = ActionGenerator<Bool, Int> {
            for kind in actions.kinds { kind }
            ActionKind("overflow", action: 0)
        }
        try actions.validate()
        #expect(throws: ConfigurationError.invalidBudget("actionKinds.count")) { try tooMany.validate() }

        var source = ChoiceSource(seed: 0, generatorFingerprint: actions.fingerprint)
        let enabled = actions.enabledKindIndices(in: false)
        let selected = try #require(actions.generate(in: false, enabledKindIndices: enabled, using: &source))
        #expect(selected.kindIndex == 8_833)
        #expect(selected.action == 8_833)
        try source.finishStep()
        #expect(source.recordedSequence.values == [8_833])
    }

    @Test @MainActor func seedWeightsSelectEnabledKindsAtTheirFixedIndices() throws {
        let actions = weightedActions(firstWeight: 3)
        try actions.validate()

        let state = State(payloads: [10, 20, 30], allowsMiddle: false)
        let enabled = actions.enabledKindIndices(in: state)
        #expect(enabled == [0, 2])
        // With W = 4, the first mapped tickets for seeds 0 and 9 are 3 and 2.
        for (seed, kind, action, values): (UInt64, Int, Int, [UInt64]) in [
            (0, 2, 20, [2, 1]),
            (9, 0, -1, [0]),
        ] {
            var source = ChoiceSource(seed: seed, generatorFingerprint: actions.fingerprint)
            let selected = try #require(actions.generate(in: state, enabledKindIndices: enabled, using: &source))
            #expect(selected.kindIndex == kind)
            #expect(selected.action == action)
            try source.finishStep()
            #expect(source.recordedSequence.values == values)
            #expect(source.recordedSequence.stepEnds == [values.count])
        }

        let changedState = State(payloads: [], allowsMiddle: true)
        let changedEnabled = actions.enabledKindIndices(in: changedState)
        #expect(changedEnabled == [0, 1])
        var source = ChoiceSource(seed: 0, generatorFingerprint: actions.fingerprint)
        let selected = try #require(
            actions.generate(in: changedState, enabledKindIndices: changedEnabled, using: &source)
        )
        #expect(selected.kindIndex == 1)
        #expect(selected.action == -2)
        try source.finishStep()
        #expect(source.recordedSequence.values == [1])
    }

    @Test @MainActor func changingWeightsChangesSeedSelectionButLeavesReplayUnchanged() throws {
        let original = weightedActions(firstWeight: 3)
        let reweighted = weightedActions(firstWeight: 100)
        try original.validate()
        try reweighted.validate()
        #expect(original.fingerprint == reweighted.fingerprint)

        let state = State(payloads: [10, 20, 30], allowsMiddle: false)
        let enabled = original.enabledKindIndices(in: state)
        var seeded = ChoiceSource(seed: 0, generatorFingerprint: original.fingerprint)
        let originalStep = try #require(original.generate(in: state, enabledKindIndices: enabled, using: &seeded))
        try seeded.finishStep()
        let recorded = seeded.recordedSequence
        #expect(recorded.values == [2, 1])

        var reweightedSeeded = ChoiceSource(seed: 0, generatorFingerprint: reweighted.fingerprint)
        let changedStep = try #require(
            reweighted.generate(in: state, enabledKindIndices: enabled, using: &reweightedSeeded)
        )
        #expect(changedStep.kindIndex == 0)

        let strict = ChoiceSource(strict: recorded, generatorFingerprint: reweighted.fingerprint)
        for var replay in [strict, ChoiceSource(lenient: recorded)] {
            let step = try #require(reweighted.generate(in: state, enabledKindIndices: enabled, using: &replay))
            #expect(step.kindIndex == originalStep.kindIndex)
            #expect(step.action == originalStep.action)
            try replay.finishStep()
            #expect(replay.recordedSequence == recorded)
            #expect(!replay.hasRemainingInput)
        }
    }

    @Test @MainActor func allKindsDisabledIsASeededDeadEndWithoutAChoice() throws {
        let actions = ActionGenerator<Bool, Bool> {
            ActionKind("active", isEnabled: { $0 }) { _ in .bool }
        }
        try actions.validate()
        let enabled = actions.enabledKindIndices(in: false)
        #expect(enabled.isEmpty)
        var source = ChoiceSource(seed: 0, generatorFingerprint: actions.fingerprint)
        let deadEnd = try actions.generate(in: false, enabledKindIndices: enabled, using: &source)
        #expect(deadEnd == nil)
        #expect(source.recordedSequence.values.isEmpty)

        let enabledAfterDeadEnd = actions.enabledKindIndices(in: true)
        let selected = try #require(actions.generate(in: true, enabledKindIndices: enabledAfterDeadEnd, using: &source))
        // The singleton kind consumes the first random output; the second gives a false payload.
        #expect(!selected.action)
        try source.finishStep()
        #expect(source.recordedSequence.values == [0, 0])
    }

    @Test @MainActor func replayRejectsDisabledKindEvenAtADeadEnd() throws {
        let actions = ActionGenerator<Bool, Int> {
            ActionKind("only", isEnabled: { $0 }) { _ in
                Issue.record("A disabled kind's payload generator ran.")
                return .always(0)
            }
        }
        try actions.validate()
        let input = ChoiceSequence(
            values: [0], stepEnds: [1], metadata: .init(generatorFingerprint: actions.fingerprint)
        )
        let enabled = actions.enabledKindIndices(in: false)
        let rejected = GenerationStop.rejected(reason: "Kind index 0 is disabled.")

        var strict = ChoiceSource(strict: input, generatorFingerprint: actions.fingerprint)
        var lenient = ChoiceSource(lenient: input)
        #expect(throws: rejected) { try actions.generate(in: false, enabledKindIndices: enabled, using: &strict) }
        #expect(throws: rejected) { try actions.generate(in: false, enabledKindIndices: enabled, using: &lenient) }
        #expect(strict.invalidTraceReason?.code == .choiceRejected)
        #expect(strict.invalidTraceReason?.stepIndex == 0)
        #expect(strict.recordedSequence.values.isEmpty)
        #expect(lenient.recordedSequence.values.isEmpty)
    }

    @Test @MainActor func payloadFailuresStayGeneratorFailures() throws {
        let examples: [(Gen<Int>, GeneratorFailure.Code)] = [
            (.element(of: []), .emptyDomain),
            (.oneOf([]), .emptyDomain),
            (Gen.array(of: .always(1), count: -1...1).map(\.count), .invalidCount),
        ]
        for (generator, code) in examples {
            let actions = ActionGenerator<Bool, Int> { ActionKind("broken") { _ in generator } }
            try actions.validate()
            let enabled = actions.enabledKindIndices(in: true)
            var source = ChoiceSource(seed: 0, generatorFingerprint: actions.fingerprint)
            #expect(throws: GenerationStop.generatorFailure(.init(code: code))) {
                try actions.generate(in: true, enabledKindIndices: enabled, using: &source)
            }
            #expect(source.recordedSequence.values.isEmpty)
        }
    }

    @Test @MainActor func payloadRejectionIsAGeneratorFailureOnlyDuringSeededGeneration() throws {
        let reason = "payload unavailable"
        let actions = ActionGenerator<Bool, Int> {
            ActionKind("reject") { _ in
                Gen { (_: inout ChoiceSource) throws(GenerationStop) -> Int in throw .rejected(reason: reason) }
            }
        }
        try actions.validate()
        let enabled = actions.enabledKindIndices(in: true)
        var seed = ChoiceSource(seed: 0, generatorFingerprint: actions.fingerprint)
        let failure = GenerationStop.generatorFailure(.init(code: .rejectedDuringGeneration, detail: reason))
        #expect(throws: failure) { try actions.generate(in: true, enabledKindIndices: enabled, using: &seed) }
        #expect(seed.recordedSequence.values.isEmpty)

        let input = ChoiceSequence(
            values: [0], stepEnds: [1], metadata: .init(generatorFingerprint: actions.fingerprint)
        )
        let rejected = GenerationStop.rejected(reason: reason)
        var strict = ChoiceSource(strict: input, generatorFingerprint: actions.fingerprint)
        var lenient = ChoiceSource(lenient: input)
        #expect(throws: rejected) { try actions.generate(in: true, enabledKindIndices: enabled, using: &strict) }
        #expect(throws: rejected) { try actions.generate(in: true, enabledKindIndices: enabled, using: &lenient) }
        #expect(strict.strictReplayReason(for: rejected)?.code == .choiceRejected)
        #expect(strict.strictReplayReason(for: rejected)?.detail == reason)
    }
}
