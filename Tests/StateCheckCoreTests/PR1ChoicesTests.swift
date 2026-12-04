import Foundation
import Testing
@testable import StateCheckCore

struct ChoicesTests {
    private let fingerprint = "gen/1;1:1;4:test"

    @Test func splitMix64MatchesVerticalSlice() {
        let vectors: [(UInt64, [UInt64])] = [
            (0, [0xe220a8397b1dcdaf, 0x6e789e6aa1b965f4, 0x06c45d188009454f, 0xf88bb8a8724c81ec]),
            (9, [0xaeaf52febe706064, 0xc02d8a5e87afea62, 0x43ec2be544b589b6, 0xc8e98cd697316060]),
            (.max, [0xe4d971771b652c20, 0xe99ff867dbf682c9, 0x382ff84cb27281e9, 0x6d1db36ccba982d2]),
        ]
        for (seed, expected) in vectors {
            var random = SplitMix64(seed: seed)
            let actual = expected.map { _ in random.next() }
            #expect(actual == expected, "seed: \(seed)")
        }
    }

    @Test func seedMapsInclusiveBoundsAndRecordsDraws() throws {
        var source = ChoiceSource(seed: 0, generatorFingerprint: fingerprint)
        let first = try source.draw(upTo: 0)
        let second = try source.draw(upTo: 9)
        let third = try source.draw(upTo: UInt64.max - 1)
        let fourth = try source.draw(upTo: .max)
        let values: [UInt64] = [0, 4, 0x06c45d188009454e, 0xf88bb8a8724c81ec]
        #expect([first, second, third, fourth] == values)
        try source.finishStep()
        #expect(source.recordedSequence == sequence(values, ends: [4]))
        #expect(source.recordedSequence.metadata.prng == "splitmix64/1")
        #expect(source.recordedSequence.metadata.drawMapping == "multiplyHigh/1")
    }

    @Test func multiplyHighMapsEndpointsAndInteriorBoundary() {
        #expect(SplitMix64.multiplyHigh(0, upTo: 9) == 0)
        #expect(SplitMix64.multiplyHigh(.max, upTo: 0) == 0)
        #expect(SplitMix64.multiplyHigh(.max, upTo: 9) == 9)
        #expect(SplitMix64.multiplyHigh(.max, upTo: UInt64.max - 1) == UInt64.max - 1)
        #expect(SplitMix64.multiplyHigh(0, upTo: .max) == 0)
        #expect(SplitMix64.multiplyHigh(.max, upTo: .max) == .max)
        let midpoint: UInt64 = 1 << 63
        #expect(SplitMix64.multiplyHigh(midpoint - 1, upTo: 9) == 4)
        #expect(SplitMix64.multiplyHigh(midpoint, upTo: 9) == 5)
    }

    @Test func seedRecordsFixedKindIndexAndReplayUsesItDirectly() throws {
        var seeded = ChoiceSource(seed: 0, generatorFingerprint: fingerprint)
        var checkedKinds: [Int] = []
        #expect(try seeded.drawKind(count: 3, isEnabled: { kind in
            checkedKinds.append(kind)
            return kind != 1
        }) { random in
            random.next(upTo: 8) < 3 ? 0 : 2
        } == 2)
        #expect(checkedKinds == [2])
        #expect(try seeded.draw(upTo: 9) == 4)
        try seeded.finishStep()
        let recorded = seeded.recordedSequence
        #expect(recorded == sequence([2, 4], ends: [2]))

        var replay = ChoiceSource(strict: recorded, generatorFingerprint: fingerprint)
        #expect(replay.invalidTraceReason == nil)
        #expect(try replay.drawKind(count: 3, isEnabled: { $0 != 1 }) { _ in
            Issue.record("Strict replay called the seeded selector.")
            return 0
        } == 2)
        #expect(try replay.draw(upTo: 9) == 4)
        try replay.finishStep()
        #expect(!replay.hasRemainingInput)
        #expect(replay.recordedSequence == recorded)
    }

    @Test(arguments: 0..<200)
    @MainActor func seededSequenceRoundTrips(seed: Int) throws {
        struct Step: Equatable {
            let kind: Int
            let payload: [Int]
        }

        let stepCount = 3 + seed % 3
        let element = Gen.int(in: 1...4).flatMap { bound in
            Gen.oneOf([.always(bound), .int(in: -bound...bound)])
        }
        let generators = [
            Gen.array(of: element, count: 1...4),
            Gen.array(of: element, count: 0...2),
            Gen.array(of: element, count: 2...3),
        ]

        func run(_ source: inout ChoiceSource) throws -> [Step] {
            var steps: [Step] = []
            for stepIndex in 0..<stepCount {
                let enabledKinds = stepIndex.isMultiple(of: 2) ? [0, 2] : [0, 1]
                let selected = try source.drawKind(count: generators.count, isEnabled: enabledKinds.contains) { random in
                    enabledKinds[Int(random.next(upTo: UInt64(enabledKinds.count - 1)))]
                }
                let kind = try #require(selected)
                let payload = try generators[kind].run(&source)
                try source.finishStep()
                steps.append(Step(kind: kind, payload: payload))
            }
            return steps
        }

        var seeded = ChoiceSource(seed: UInt64(seed), generatorFingerprint: fingerprint)
        let expected = try run(&seeded)
        let recorded = seeded.recordedSequence
        #expect(recorded.stepEnds.count == stepCount)

        let strict = ChoiceSource(strict: recorded, generatorFingerprint: fingerprint)
        #expect(strict.invalidTraceReason == nil)
        for var replay in [strict, ChoiceSource(lenient: recorded)] {
            #expect(try run(&replay) == expected)
            #expect(replay.recordedSequence == recorded)
            #expect(!replay.hasRemainingInput)
        }
    }

    @Test func strictPreflightChecksMetadataFingerprintAndEveryBoundary() {
        let valid = sequence([0, 1], ends: [1, 2])
        for change: (inout ChoiceMetadata) -> Void in [
            { $0.format = "unknown" }, { $0.version += 1 }, { $0.prng = "unknown" },
            { $0.drawMapping = "unknown" },
        ] {
            var input = valid
            change(&input.metadata)
            input.metadata.generatorFingerprint = "other"
            input.stepEnds = [0]
            let failure = ChoiceSource(strict: input, generatorFingerprint: fingerprint).invalidTraceReason
            #expect(failure?.code == .choiceMetadataMismatch)
            #expect(failure?.stepIndex == nil)
        }
        var mismatched = valid
        mismatched.metadata.generatorFingerprint = "other"
        mismatched.stepEnds = [0]
        let failure = ChoiceSource(strict: mismatched, generatorFingerprint: fingerprint).invalidTraceReason
        #expect(failure?.code == .generatorMismatch)
        #expect(failure?.stepIndex == nil)

        let invalidEnds = [([], 0), ([-1, 2], 0), ([0, 2], 0), ([1, 1, 2], 1), ([2, 1], 1), ([1, 3], 1), ([1], 0)]
        for (ends, stepIndex) in invalidEnds {
            let input = sequence([0, 1], ends: ends)
            let failure = ChoiceSource(strict: input, generatorFingerprint: fingerprint).invalidTraceReason
            #expect(failure?.code == .choiceBoundaryMismatch, "stepEnds: \(ends)")
            #expect(failure?.stepIndex == stepIndex)
        }
        let empty = ChoiceSource(strict: sequence([], ends: []), generatorFingerprint: fingerprint)
        #expect(empty.invalidTraceReason == nil)
        #expect(!empty.hasRemainingInput)
    }

    @Test func strictRangeFailureReportsCurrentStepAndRetainsCompletedPrefix() throws {
        var source = ChoiceSource(strict: sequence([0, 9], ends: [1, 2]), generatorFingerprint: fingerprint)
        #expect(try source.draw(upTo: 0) == 0)
        try source.finishStep()
        #expect(throws: GenerationStop.self) { try source.draw(upTo: 8) }
        #expect(source.invalidTraceReason?.code == .choiceOutOfRange)
        #expect(source.invalidTraceReason?.stepIndex == 1)
        #expect(source.recordedSequence == sequence([0], ends: [1]))
    }

    @Test func strictReadsRespectStepEndsAndDistinguishExhaustion() throws {
        var earlyEnd = ChoiceSource(strict: sequence([0, 0], ends: [2]), generatorFingerprint: fingerprint)
        _ = try earlyEnd.draw(upTo: 0)
        #expect(throws: GenerationStop.self) { try earlyEnd.finishStep() }
        #expect(earlyEnd.invalidTraceReason?.code == .choiceBoundaryMismatch)
        #expect(earlyEnd.invalidTraceReason?.stepIndex == 0)

        var crossing = ChoiceSource(strict: sequence([0, 0], ends: [1, 2]), generatorFingerprint: fingerprint)
        _ = try crossing.draw(upTo: 0)
        #expect(throws: GenerationStop.self) { try crossing.draw(upTo: 0) }
        #expect(crossing.invalidTraceReason?.code == .choiceBoundaryMismatch)
        #expect(crossing.invalidTraceReason?.stepIndex == 0)

        var exhausted = ChoiceSource(strict: sequence([0], ends: [1]), generatorFingerprint: fingerprint)
        _ = try exhausted.draw(upTo: 0)
        #expect(throws: GenerationStop.exhausted) { try exhausted.draw(upTo: 0) }
        #expect(exhausted.invalidTraceReason?.code == .choicesExhausted)
        #expect(exhausted.invalidTraceReason?.stepIndex == 0)
        #expect(throws: GenerationStop.exhausted) { try exhausted.finishStep() }
        #expect(exhausted.recordedSequence == sequence([], ends: []))
    }

    @Test func strictAndLenientReplayRejectUnavailableKinds() {
        let cases: [(UInt64, InvalidTraceReason.Code)] = [(1, .choiceRejected), (2, .choiceOutOfRange), (.max, .choiceOutOfRange)]
        for (value, code) in cases {
            let input = sequence([value], ends: [1])
            var strict = ChoiceSource(strict: input, generatorFingerprint: fingerprint)
            var lenient = ChoiceSource(lenient: input)
            #expect(throws: GenerationStop.self) {
                try strict.drawKind(count: 2, isEnabled: { $0 == 0 }, select: { _ in nil })
            }
            #expect(throws: GenerationStop.self) {
                try lenient.drawKind(count: 2, isEnabled: { $0 == 0 }, select: { _ in nil })
            }
            #expect(strict.invalidTraceReason?.code == code)
            #expect(strict.invalidTraceReason?.stepIndex == 0)
            #expect(lenient.recordedSequence == sequence([], ends: []))
        }
    }

    @Test func strictReplayTranslatesUserGeneratorStopsAtTheCurrentStep() throws {
        let input = sequence([0, 0], ends: [1, 2])
        var source = ChoiceSource(strict: input, generatorFingerprint: fingerprint)
        _ = try source.draw(upTo: 0)
        try source.finishStep()

        let rejected = GenerationStop.rejected(reason: "payload unavailable")
        let reason = source.strictReplayReason(for: rejected)
        #expect(reason?.code == .choiceRejected)
        #expect(reason?.stepIndex == 1)
        #expect(reason?.detail == "payload unavailable")
        #expect(source.strictReplayReason(for: .exhausted)?.code == .choicesExhausted)
        #expect(source.strictReplayReason(for: .generatorFailure(GeneratorFailure(code: .emptyDomain))) == nil)
        #expect(ChoiceSource(lenient: input).strictReplayReason(for: rejected) == nil)
    }

    @Test func lenientReplayNormalizesAndDiscardsThePartialStep() throws {
        var source = ChoiceSource(lenient: sequence([0, 99, 0], ends: [9, 2]))
        #expect(try source.drawKind(count: 1, isEnabled: { _ in true }, select: { _ in nil }) == 0)
        #expect(try source.draw(upTo: 7) == 7)
        try source.finishStep()
        #expect(try source.drawKind(count: 1, isEnabled: { _ in true }, select: { _ in nil }) == 0)
        #expect(throws: GenerationStop.exhausted) { try source.draw(upTo: 7) }
        #expect(throws: GenerationStop.exhausted) { try source.finishStep() }
        let normalized = source.recordedSequence
        #expect(normalized == sequence([0, 7], ends: [2]))

        let strict = ChoiceSource(strict: normalized, generatorFingerprint: fingerprint)
        #expect(strict.invalidTraceReason == nil)
        for var replay in [ChoiceSource(lenient: normalized), strict] {
            #expect(try replay.drawKind(count: 1, isEnabled: { _ in true }, select: { _ in nil }) == 0)
            #expect(try replay.draw(upTo: 7) == 7)
            try replay.finishStep()
            #expect(replay.recordedSequence == normalized)
            #expect(!replay.hasRemainingInput)
        }
    }

    @Test @MainActor func generatorsComposeInChoiceOrder() throws {
        let mapped = Gen<Bool>.bool.map { $0 ? 10 : 0 }
        let combined = mapped.flatMap { value in
            Gen<Int>.oneOf([.always(value), .int(in: value...(value + 4))])
        }
        let generator = Gen.array(of: combined, count: 1...3)
        var source = ChoiceSource(lenient: sequence([1, 1, 1, 3, 0, 0], ends: []))
        #expect(try generator.run(&source) == [13, 0])
        try source.finishStep()
        #expect(source.recordedSequence == sequence([1, 1, 1, 3, 0, 0], ends: [6]))
    }

    @Test @MainActor func elementAcceptsMainActorOwnedNonSendableValues() throws {
        final class Item { var name = "selected" }
        let selected = Item()
        let generator = Gen.element(of: [Item(), selected])
        var source = ChoiceSource(lenient: sequence([1], ends: []))
        #expect(try generator.run(&source) === selected)
    }

    @Test @MainActor func invalidDomainsFailWithoutReadingChoices() throws {
        var source = ChoiceSource(lenient: sequence([1], ends: []))
        let emptyDomain = GenerationStop.generatorFailure(GeneratorFailure(code: .emptyDomain))
        let invalidCount = GenerationStop.generatorFailure(GeneratorFailure(code: .invalidCount))
        #expect(throws: emptyDomain) { try Gen<Int>.element(of: []).run(&source) }
        #expect(throws: emptyDomain) { try Gen<Int>.oneOf([]).run(&source) }
        #expect(throws: invalidCount) {
            try Gen.array(of: Gen<Int>.always(0), count: -1...2).run(&source)
        }
        #expect(try source.draw(upTo: 1) == 1)
    }

    @Test @MainActor func arrayCountWidthLimitIsInclusive() throws {
        var source = ChoiceSource(lenient: sequence([10_000], ends: []))
        let element = Gen.always(7)
        let invalidCount = GenerationStop.generatorFailure(GeneratorFailure(code: .invalidCount))
        for count in [7...10_008, 0...Int.max] {
            #expect(throws: invalidCount) {
                try Gen.array(of: element, count: count).run(&source)
            }
        }
        let array = try Gen.array(of: element, count: 7...10_007).run(&source)
        #expect(array.count == 10_007)
    }

    @Test @MainActor func integerRanksZigzagAndHandleFullWidth() throws {
        let examples: [(ClosedRange<Int>, [Int])] = [
            (-2...4, [0, 1, -1, 2, -2, 3, 4]),
            (-4...2, [0, 1, -1, 2, -2, -3, -4]),
            (2...4, [2, 3, 4]),
            (-4 ... -2, [-2, -3, -4]),
            (Int.max...Int.max, [.max]),
            (Int.min...Int.min, [.min]),
        ]
        for (range, expected) in examples {
            let ranks = expected.indices.map(UInt64.init)
            var source = ChoiceSource(strict: sequence(ranks, ends: [ranks.count]), generatorFingerprint: fingerprint)
            let generator = Gen.int(in: range)
            let values = try ranks.map { _ in try generator.run(&source) }
            #expect(values == expected, "range: \(range)")
            try source.finishStep()
        }

        let maximumRank = UInt64(UInt.max)
        let ranks: [UInt64] = [0, 1, 2, maximumRank - 2, maximumRank - 1, maximumRank]
        let input = sequence(ranks, ends: [ranks.count])
        var source = ChoiceSource(strict: input, generatorFingerprint: fingerprint)
        let generator = Gen.int(in: Int.min...Int.max)
        let values = try ranks.map { _ in try generator.run(&source) }
        #expect(values == [0, 1, -1, Int.max, Int.min + 1, Int.min])
        try source.finishStep()
        #expect(source.recordedSequence == input)

        var negative = ChoiceSource(lenient: sequence([UInt64(Int.max)], ends: []))
        #expect(try Gen.int(in: Int.min ... -1).run(&negative) == Int.min)
    }

    @Test func choiceSequenceUsesDecimalStrings() throws {
        let values: [UInt64] = [0, 9_007_199_254_740_993, UInt64(Int64.max), .max]
        let input = sequence(values, ends: [1, 4])
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let data = try encoder.encode(input)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["values"] as? [String] == ["0", "9007199254740993", "9223372036854775807", "18446744073709551615"])
        #expect(object["stepEnds"] as? [Int] == [1, 4])
        #expect(try decoder.decode(ChoiceSequence.self, from: data) == input)

        var padded = object
        padded["values"] = ["007", "00"]
        padded["stepEnds"] = [1, 2]
        let paddedData = try JSONSerialization.data(withJSONObject: padded)
        let normalized = try decoder.decode(ChoiceSequence.self, from: paddedData)
        #expect(normalized == sequence([7, 0], ends: [1, 2]))
        let normalizedData = try encoder.encode(normalized)
        let normalizedObject = try #require(JSONSerialization.jsonObject(with: normalizedData) as? [String: Any])
        #expect(normalizedObject["values"] as? [String] == ["7", "0"])

        let malformed: [Any] = [1, "", "-1", "+1", "1e2", "١", " 1", "18446744073709551616"]
        for value in malformed {
            var invalid = object
            invalid["values"] = ["0", value]
            let invalidData = try JSONSerialization.data(withJSONObject: invalid)
            #expect(throws: DecodingError.self, "value: \(value)") {
                try decoder.decode(ChoiceSequence.self, from: invalidData)
            }
        }
    }

    private func sequence(_ values: [UInt64], ends: [Int]) -> ChoiceSequence {
        ChoiceSequence(
            values: values, stepEnds: ends,
            metadata: ChoiceMetadata(generatorFingerprint: fingerprint)
        )
    }
}
