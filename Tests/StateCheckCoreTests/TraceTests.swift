import Foundation
import StateCheckFixtures
import Testing
@testable import StateCheckCore

@MainActor
struct TraceTests {
    private let cartCodec = TraceCodec<CartAction>.codable
    private let throwingCodec = TraceCodec<ThrowingAction>.codable(name: { $0.rawValue })

    private let addA = #"{"kind":"action","name":"add","payload":{"id":"A"}}"#
    private let addB = #"{"kind":"action","name":"add","payload":{"id":"B"}}"#
    private let addC = #"{"kind":"action","name":"add","payload":{"id":"C"}}"#
    private let decA = #"{"kind":"action","name":"decrement","payload":{"id":"A"}}"#

    private let throwingSpecification = Specification<ThrowingState, ThrowingAction> {
        Invariant("throwing.non-negative") { $0.value >= 0 }
    }

    private func bytes(_ string: String) -> [UInt8] { Array(string.utf8) }

    private func cartTraceJSON(steps: String, expectation: String? = nil) -> [UInt8] {
        let expectationField = expectation.map { "\"expectation\":\($0)," } ?? ""
        return bytes(#"{\#(expectationField)"format":"statecheck.trace","schemaVersion":1,"steps":[\#(steps)]}"#)
    }

    private func cartChoices(
        _ values: [UInt64], _ stepEnds: [Int], fingerprint: String = Cart.generator.fingerprint
    ) -> ChoiceSequence {
        ChoiceSequence(values: values, stepEnds: stepEnds, metadata: ChoiceMetadata(generatorFingerprint: fingerprint))
    }

    private func exploreCart(_ variant: Cart.Variant) async throws -> ExplorationResult<CartState, CartAction> {
        try await explore(Cart.specification, actions: Cart.generator, configuration: .init(seed: 0)) {
            Cart.makeSystem(variant)
        }
    }

    private func replayCart(_ json: [UInt8], on variant: Cart.Variant = .fixed) async throws
        -> ReplayResult<CartState, CartAction>
    {
        try await replay(json: json, codec: cartCodec, specification: Cart.specification) {
            Cart.makeSystem(variant)
        }
    }

    private func replayCart(_ choices: ChoiceSequence, on variant: Cart.Variant = .fixed) async throws
        -> ReplayResult<CartState, CartAction>
    {
        try await replay(choices: choices, specification: Cart.specification, actions: Cart.generator) {
            Cart.makeSystem(variant)
        }
    }

    private func expectRemovalViolation(
        _ replayed: ReplayResult<CartState, CartAction>,
        stepCount: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(replayed.verdict == .violated(Cart.removeDeletesOnlyTargetID), sourceLocation: sourceLocation)
        #expect(replayed.expectation == .reproduced, sourceLocation: sourceLocation)
        #expect(replayed.sentStepCount == replayed.inputStepCount, sourceLocation: sourceLocation)
        #expect(replayed.inputStepCount == stepCount, sourceLocation: sourceLocation)
        #expect(replayed.stopReason == .violation, sourceLocation: sourceLocation)
        #expect(replayed.steps.allSatisfy { $0.kindName == nil }, sourceLocation: sourceLocation)
    }

    private func replayInvalidCart(
        _ json: [UInt8], sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> ReplayResult<CartState, CartAction> {
        let result = try await replay(json: json, codec: cartCodec, specification: Cart.specification) {
            Issue.record("An invalid document must stop before creating a system.", sourceLocation: sourceLocation)
            return Cart.makeSystem(.fixed)
        }
        #expect(result.sentStepCount == 0, sourceLocation: sourceLocation)
        #expect(result.observedStepCount == 0, sourceLocation: sourceLocation)
        #expect(result.stopReason == .invalidTrace, sourceLocation: sourceLocation)
        #expect(result.expectation == nil, sourceLocation: sourceLocation)
        #expect(result.steps.isEmpty, sourceLocation: sourceLocation)
        #expect(result.coverage.trials == 0, sourceLocation: sourceLocation)
        return result
    }

    // 1 / T5
    @Test func savedTraceReplaysWithoutSeed() async throws {
        let explored = try await exploreCart(.removesFirstItem)
        #expect(explored.verdict == .violated(Cart.removeDeletesOnlyTargetID))
        let trace = try #require(try explored.document(codec: cartCodec).trace)
        let replayed = try await replayCart(trace.jsonBytes(), on: .removesFirstItem)
        expectRemovalViolation(replayed, stepCount: trace.steps.count)
    }

    // 2 / T5
    @Test func savedResultDocumentReplays() async throws {
        let explored = try await exploreCart(.removesFirstItem)
        #expect(explored.verdict == .violated(Cart.removeDeletesOnlyTargetID))
        let document = try explored.document(codec: cartCodec)
        let trace = try #require(document.trace)
        let replayed = try await replayCart(document.jsonBytes(), on: .removesFirstItem)
        expectRemovalViolation(replayed, stepCount: trace.steps.count)

        // Replay only needs the trace member of a result, even when other required fields are missing.
        let traceJSON = String(decoding: try trace.jsonBytes(), as: UTF8.self)
        let minimal = bytes(#"{"format":"statecheck.result","schemaVersion":1,"trace":\#(traceJSON),"status":false,"extra":1e10000}"#)
        expectRemovalViolation(try await replayCart(minimal, on: .removesFirstItem), stepCount: trace.steps.count)
    }

    @Test func savedResultWithLargeObservedNumbersReplays() async throws {
        let explored = try await exploreCart(.removesFirstItem)
        let largeNumbers: TraceValue = .array([.double(1e300), .double(Double.greatestFiniteMagnitude)])
        let stateCodec = StateCodec<CartState> { _ in largeNumbers }
        let document = try DocumentWriter.result(explored, codec: cartCodec, stateCodec: stateCodec)
        let trace = try #require(document.trace)
        #expect(document.observed?.after == largeNumbers)

        let replayed = try await replayCart(document.jsonBytes(), on: .removesFirstItem)
        expectRemovalViolation(replayed, stepCount: trace.steps.count)
    }

    // 3 / T5
    @Test func fixedVersionDoesNotReproduce() async throws {
        let explored = try await exploreCart(.removesFirstItem)
        let trace = try #require(try explored.document(codec: cartCodec).trace)
        let replayed = try await replayCart(trace.jsonBytes())
        #expect(replayed.verdict == .passed)
        #expect(replayed.stopReason == .completed)
        #expect(replayed.expectation == .notReproduced(.differentStatus))

        let concrete = try Trace(document: trace, codec: cartCodec)
        let direct = try await replay(concrete, specification: Cart.specification) {
            Cart.makeSystem(.fixed)
        }
        #expect(direct.verdict == replayed.verdict)
        #expect(direct.expectation == replayed.expectation)
        #expect(direct.steps == replayed.steps)
    }

    // 4 / T12
    @Test func malformedAndUnsupportedDocuments() async throws {
        let cases: [(String, InvalidTraceReason.Code)] = [
            ("{", .malformedDocument),
            (#"{"schemaVersion":1,"steps":[]}"#, .malformedDocument),
            (#"{"format":"statecheck.trace","schemaVersion":2,"steps":[]}"#, .unsupportedSchemaVersion),
            (#"{"format":"other","schemaVersion":1}"#, .unsupportedSchemaVersion),
            (#"{"format":"statecheck.trace","steps":[]}"#, .malformedDocument),
            (#"{"format":"statecheck.result","schemaVersion":1}"#, .malformedDocument),
            ("[]", .malformedDocument),
            (#"{"format":1,"schemaVersion":2}"#, .malformedDocument),
            (#"{"format":"other","schemaVersion":false}"#, .unsupportedSchemaVersion),
            (#"{"format":"statecheck.trace","schemaVersion":"1","steps":[]}"#, .malformedDocument),
            (#"{"format":"statecheck.trace","schemaVersion":1.0000000000000001,"steps":[]}"#, .malformedDocument),
            (#"{"format":"statecheck.trace","schemaVersion":18446744073709551616,"steps":[]}"#, .malformedDocument),
            (#"{"format":"statecheck.trace","schemaVersion":2,"steps":false}"#, .unsupportedSchemaVersion),
            (#"{"format":"statecheck.result","schemaVersion":1,"trace":[]}"#, .malformedDocument),
            (#"{"format":"statecheck.result","schemaVersion":1,"trace":{"schemaVersion":2}}"#, .malformedDocument),
            (#"{"format":"statecheck.result","schemaVersion":1,"trace":{"format":"statecheck.result"}}"#, .unsupportedSchemaVersion),
            (#"{"format":"statecheck.result","schemaVersion":1,"trace":{"format":"statecheck.trace","schemaVersion":2}}"#, .unsupportedSchemaVersion),
        ]
        for (json, code) in cases {
            let replayed = try await replayInvalidCart(bytes(json))
            #expect(replayed.verdict == .invalidTrace(.init(code: code)), Comment(rawValue: json))
            #expect(replayed.inputStepCount == 0)
        }
    }

    // 5 / T12
    @Test func inconsistentExpectationIsMalformed() async throws {
        let invalid = [
            cartTraceJSON(steps: "", expectation: #"{"status":"violation","stepCount":0}"#),
            cartTraceJSON(steps: "", expectation: #"{"status":"passed","stepCount":1}"#),
            cartTraceJSON(steps: #"{"kind":"action","name":"add","redacted":true,"payload":{}}"#),
            cartTraceJSON(steps: "", expectation: #"{"status":"passed","stepCount":-1}"#),
            cartTraceJSON(steps: #"{"kind":"action"}"#),
        ]
        for json in invalid {
            let replayed = try await replayInvalidCart(json)
            #expect(replayed.verdict == .invalidTrace(.init(code: .malformedDocument)))
        }

        let unknown = TraceDocument.Step(
            kind: .init(rawValue: "event.future"), name: nil, actionKind: nil, payload: nil, isRedacted: false
        )
        let missingName = TraceDocument.Step(kind: .action, name: nil, actionKind: nil, payload: nil, isRedacted: false)
        let document = TraceDocument(expectation: nil, steps: [unknown, missingName])
        #expect(throws: TraceDecodingFailure(reason: .init(code: .malformedDocument, stepIndex: 1))) {
            try Trace(document: document, codec: cartCodec)
        }
    }

    // 6 / T12
    @Test func firstFailingStepWinsAndNothingIsSent() async throws {
        let json = cartTraceJSON(steps: addA + #",{"kind":"event.future"},{"kind":"action","name":"checkout","payload":{}}"#)
        let replayed = try await replayInvalidCart(json)
        #expect(replayed.verdict == .invalidTrace(.init(code: .unknownStepKind, stepIndex: 1)))
        #expect(replayed.inputStepCount == 3)
    }

    @Test func concreteActionStepWithoutActionIsMalformed() async throws {
        var missingAction = TraceStep(action: CartAction.add(id: "B"))
        missingAction.action = nil
        let trace = Trace(steps: [TraceStep(action: CartAction.add(id: "A")), missingAction])
        let replayed = try await replay(trace, specification: Cart.specification) {
            Issue.record("A malformed action step must stop before creating a system.")
            return Cart.makeSystem(.fixed)
        }
        #expect(replayed.verdict == .invalidTrace(.init(code: .malformedDocument, stepIndex: 1)))
        #expect(replayed.stopReason == .invalidTrace)
        #expect(replayed.sentStepCount == 0)
    }

    // 7 / T12
    @Test func laterBrokenStepStopsBeforeSending() async throws {
        let steps = [addA, addB, #"{"kind":"action","name":"add","redacted":true}"#]
        let replayed = try await replayInvalidCart(cartTraceJSON(steps: steps.joined(separator: ",")))
        #expect(replayed.verdict == .invalidTrace(.init(code: .redactedPayload, stepIndex: 2)))
    }

    // 8 / T12
    @Test func unknownNameAndUndecodablePayload() async throws {
        let cases: [(String, InvalidTraceReason.Code)] = [
            (#"{"kind":"action","name":"checkout","payload":{}}"#, .unknownActionName),
            (#"{"kind":"action","name":"add","payload":{"id":1}}"#, .actionDecodingFailed),
        ]
        for (step, code) in cases {
            let replayed = try await replayInvalidCart(cartTraceJSON(steps: step))
            #expect(replayed.verdict == .invalidTrace(.init(code: code, stepIndex: 0)))
        }
    }

    // 9 / T12
    @Test func stoppedBeforeEnd() async throws {
        let steps = [addA, addB, addC, decA, addB].joined(separator: ",")
        let expectation = #"{"specificationID":"cart.positive-quantity","status":"violation","stepCount":4}"#
        let replayed = try await replayCart(cartTraceJSON(steps: steps, expectation: expectation), on: .allowsZeroQuantity)
        #expect(replayed.inputStepCount == 5)
        #expect(replayed.sentStepCount == 4)
        #expect(replayed.observedStepCount == 4)
        #expect(replayed.stopReason == .violation)
        #expect(replayed.expectation == .notReproduced(.stoppedBeforeEnd))
    }

    // 10 / T12
    @Test func initialStateViolation() async throws {
        let expectation = #"{"specificationID":"cart.positive-quantity","status":"violation","stepCount":0}"#
        let empty = try await replayCart(cartTraceJSON(steps: "", expectation: expectation), on: .invalidInitialState)
        #expect(empty.sentStepCount == 0)
        #expect(empty.observedStepCount == 0)
        #expect(empty.stopReason == .violation)
        #expect(empty.expectation == .reproduced)

        let withStep = try await replayCart(cartTraceJSON(steps: addB, expectation: expectation), on: .invalidInitialState)
        #expect(withStep.expectation == .notReproduced(.stoppedBeforeEnd))
    }

    // 11 / T12
    @Test func differentSpecificationAndStepCount() async throws {
        let steps = [addA, decA].joined(separator: ",")
        let wrongID = #"{"specificationID":"cart.remove-deletes-only-target","status":"violation","stepCount":2}"#
        let wrongCount = #"{"specificationID":"cart.positive-quantity","status":"violation","stepCount":1}"#
        let idReplay = try await replayCart(cartTraceJSON(steps: steps, expectation: wrongID), on: .allowsZeroQuantity)
        let countReplay = try await replayCart(cartTraceJSON(steps: steps, expectation: wrongCount), on: .allowsZeroQuantity)
        #expect(idReplay.expectation == .notReproduced(.differentSpecification))
        #expect(countReplay.expectation == .notReproduced(.differentStepCount))
    }

    // 12 / T12
    @Test func systemErrorReplay() async throws {
        let steps = #"{"kind":"action","name":"increment","payload":"increment"},{"kind":"action","name":"explode","payload":"explode"}"#
        let expectation = #"{"reasonCode":"send","status":"systemError","stepCount":2}"#
        let replayed = try await replay(
            json: cartTraceJSON(steps: steps, expectation: expectation),
            codec: throwingCodec, specification: throwingSpecification
        ) {
            ThrowingSystem()
        }
        guard case .systemError(let error) = replayed.verdict else {
            Issue.record("Expected a send failure, got \(replayed.verdict)")
            return
        }
        #expect(error.phase == .send)
        #expect(error.stepIndex == 1)
        #expect(replayed.sentStepCount == 2)
        #expect(replayed.observedStepCount == 1)
        #expect(replayed.stopReason == .systemError)
        #expect(replayed.expectation == .reproduced)

        let wrongReason = #"{"reasonCode":"snapshot","status":"systemError","stepCount":1}"#
        let mismatch = try await replay(
            json: cartTraceJSON(steps: steps, expectation: wrongReason),
            codec: throwingCodec, specification: throwingSpecification
        ) {
            ThrowingSystem()
        }
        #expect(mismatch.expectation == .notReproduced(.differentReasonCode))
    }

    @Test func cancellationWithUnconfirmedIsolationStopsBeforeObservation() async throws {
        let replayed = try await Task { @MainActor in
            let trace = Trace(steps: [TraceStep(action: 1)])
            let specification = Specification<Int, Int> { Invariant("non-negative") { $0 >= 0 } }
            return try await replay(trace, specification: specification) { CancellingSystem() }
        }.value
        #expect(replayed.verdict == .incomplete(.init(code: .isolationNotConfirmed)))
        #expect(replayed.inputStepCount == 1)
        #expect(replayed.sentStepCount == 1)
        #expect(replayed.observedStepCount == 0)
        #expect(replayed.stopReason == .cancelled)
    }

    @Test func cancellationBeforeInitialObservationOfEmptyTraceIsCancelled() async throws {
        let replayed = try await Task { @MainActor in
            let specification = Specification<Int, Int> { Invariant("non-negative") { $0 >= 0 } }
            return try await replay(Trace<Int>(steps: []), specification: specification) {
                BoundaryCancellingSystem()
            }
        }.value
        #expect(replayed.verdict == .incomplete(.init(code: .isolationNotConfirmed)))
        #expect(replayed.inputStepCount == 0)
        #expect(replayed.sentStepCount == 0)
        #expect(replayed.observedStepCount == 0)
        #expect(replayed.stopReason == .cancelled)
    }

    // 13 / T12
    @Test func choiceBoundaryAndExhaustion() async throws {
        let boundary = try await replay(choices: cartChoices([0], [2]), specification: Cart.specification, actions: Cart.generator) {
            Issue.record("Invalid step ends must be rejected before creating a system.")
            return Cart.makeSystem(.fixed)
        }
        guard case .invalidTrace(let reason) = boundary.verdict else {
            Issue.record("Expected a boundary mismatch, got \(boundary.verdict)")
            return
        }
        #expect(reason.code == .choiceBoundaryMismatch)
        #expect(boundary.sentStepCount == 0)
        #expect(boundary.inputStepCount == 1)
        #expect(boundary.coverage.actionKinds == Dictionary(
            uniqueKeysWithValues: Cart.generator.kinds.map { ($0.name, ActionKindCounts()) }
        ))

        let exhausted = try await replayCart(cartChoices([0], [1]))
        #expect(exhausted.verdict == .invalidTrace(.init(code: .choicesExhausted, stepIndex: 0)))

        let secondStepExhausted = try await replayCart(cartChoices([0, 0, 0], [2, 3]))
        #expect(secondStepExhausted.verdict == .invalidTrace(.init(code: .choicesExhausted, stepIndex: 1)))
        #expect(secondStepExhausted.sentStepCount == 1)
        #expect(secondStepExhausted.observedStepCount == 1)
    }

    // 14 / T12
    @Test func choiceOutOfRangeAndRejected() async throws {
        let cases: [([UInt64], InvalidTraceReason.Code)] = [
            ([0, 5], .choiceOutOfRange), ([7, 0], .choiceOutOfRange), ([1, 0], .choiceRejected),
        ]
        for (values, code) in cases {
            let replayed = try await replayCart(cartChoices(values, [2]))
            guard case .invalidTrace(let reason) = replayed.verdict else {
                Issue.record("Expected invalid choices \(values), got \(replayed.verdict)")
                continue
            }
            #expect(reason.code == code)
            #expect(reason.stepIndex == 0)
        }
    }

    // 15 / T12
    @Test func choiceGeneratorAndMetadataMismatch() async throws {
        let wrongGenerator = try await replayCart(cartChoices([0, 0], [2], fingerprint: "gen/1;1:2;3:add"))
        #expect(wrongGenerator.verdict == .invalidTrace(.init(code: .generatorMismatch)))

        let golden = #"{"metadata":{"disabledKindPolicy":"reject","drawMapping":"multiplyHigh/1","format":"statecheck.choices","generatorFingerprint":"gen/1;1:1;3:add;9:decrement;6:remove","outOfRangePolicy":"clampAndNormalize","prng":"splitmix64/1","version":1},"stepEnds":[2,4],"values":["0","0","1","0"]}"#
        let wrongPolicy = golden.replacingOccurrences(of: "clampAndNormalize", with: "wrap")
        let missingField = golden.replacingOccurrences(of: #""version":1"#, with: #""unknown":1"#)
        let outOfRangeVersion = golden.replacingOccurrences(of: #""version":1"#, with: #""version":18446744073709551616"#)
        for json in [wrongPolicy, missingField, outOfRangeVersion, #"{"metadata":null,"stepEnds":[1],"values":[0]}"#] {
            #expect(throws: TraceDecodingFailure(reason: .init(code: .choiceMetadataMismatch))) {
                try ChoiceSequence(jsonBytes: bytes(json))
            }
        }

        let ignoredNumber = golden.replacingOccurrences(of: #""version":1"#, with: #""version":1,"extra":1e10000"#)
        #expect(try ChoiceSequence(jsonBytes: bytes(ignoredNumber)) == ChoiceSequence(jsonBytes: bytes(golden)))

        let wrongPRNG = golden.replacingOccurrences(of: "splitmix64/1", with: "xorshift/1")
        let decoded = try ChoiceSequence(jsonBytes: bytes(wrongPRNG))
        let replayed = try await replayCart(decoded)
        #expect(replayed.verdict == .invalidTrace(.init(code: .choiceMetadataMismatch)))

        let numericValues = golden.replacingOccurrences(
            of: #""stepEnds":[2,4],"values":["0","0","1","0"]"#, with: #""stepEnds":[1],"values":[0]"#
        )
        for json in [#"{"values":["0"],"stepEnds":[1]}"#, numericValues] {
            #expect(throws: TraceDecodingFailure(reason: .init(code: .malformedDocument))) {
                try ChoiceSequence(jsonBytes: bytes(json))
            }
        }
    }

    // 16 / T12, T14
    @Test func validChoicesReplay() async throws {
        let replayed = try await replayCart(cartChoices([0, 0, 1, 0], [2, 4]), on: .allowsZeroQuantity)
        #expect(replayed.verdict == .violated(Cart.positiveQuantityID))
        #expect(replayed.sentStepCount == 2)
        #expect(replayed.observedStepCount == 2)
        #expect(replayed.stopReason == .violation)
        #expect(replayed.expectation == nil)
        #expect(replayed.steps.map(\.action) == [.add(id: "A"), .decrement(id: "A")])
    }

    // 17 / T4
    @Test func counterexampleChoicesReproduceTheTrial() async throws {
        let explored = try await exploreCart(.allowsZeroQuantity)
        let counterexample = try #require(explored.counterexample)
        let choices = try ChoiceSequence(jsonBytes: counterexample.choices.jsonBytes())
        let shrunk = try await replayCart(choices, on: .allowsZeroQuantity)
        let original = try await replayCart(counterexample.originalChoices, on: .allowsZeroQuantity)
        #expect(shrunk.verdict == .violated(Cart.positiveQuantityID))
        #expect(original.verdict == .violated(Cart.positiveQuantityID))
        #expect(shrunk.steps.map(\.action) == counterexample.steps.map(\.action))
    }

    // 18
    @Test func configurationErrorsAreThrownFirst() async {
        let duplicate = Specification<CartState, CartAction> {
            Invariant("dup") { _ in true }
            Invariant("dup") { _ in true }
        }
        let negative = ObservationBudget(wallClock: .seconds(-1))
        let noActions = ActionGenerator<CartState, CartAction> {}
        let invalidChoices = cartChoices([0], [2])
        let makeSystem = { @MainActor in
            Issue.record("Invalid configuration must stop before creating a system.")
            return Cart.makeSystem(.fixed)
        }

        await #expect(throws: ConfigurationError.duplicateSpecificationID("dup")) {
            try await replay(json: bytes("{"), codec: cartCodec, specification: duplicate, makeSystem: makeSystem)
        }
        await #expect(throws: ConfigurationError.invalidBudget("observationBudget.wallClock")) {
            try await replay(Trace(steps: []), specification: Cart.specification, observationBudget: negative, makeSystem: makeSystem)
        }
        await #expect(throws: ConfigurationError.duplicateSpecificationID("dup")) {
            try await replay(
                choices: invalidChoices, specification: duplicate, actions: noActions,
                observationBudget: negative, makeSystem: makeSystem
            )
        }
        await #expect(throws: ConfigurationError.noActionKinds) {
            try await replay(
                choices: invalidChoices, specification: Cart.specification, actions: noActions,
                observationBudget: negative, makeSystem: makeSystem
            )
        }
    }

    // 19 / T20
    @Test func resolvedPolicy() {
        let full = OutputPolicy(mode: .full, includeChoices: true, includeFreeText: true, includeObservedStates: true)
        let redacted = OutputPolicy(mode: .redacted, includeChoices: false, includeFreeText: false, includeObservedStates: false)
        #expect(OutputPolicy().resolved(codecRedactsPayloads: false) == full)
        #expect(OutputPolicy().resolved(codecRedactsPayloads: true) == redacted)
        #expect(OutputPolicy(mode: .full).resolved(codecRedactsPayloads: true) == full)
        #expect(OutputPolicy(includeChoices: false).resolved(codecRedactsPayloads: false) == OutputPolicy(
            mode: .full, includeChoices: false, includeFreeText: true, includeObservedStates: true
        ))
        #expect(OutputPolicy(
            includeFreeText: true, includeObservedStates: true, includeErrorDescriptions: true, includeTimings: true
        ).resolved(codecRedactsPayloads: true) == OutputPolicy(
            mode: .redacted, includeChoices: false, includeFreeText: true, includeObservedStates: true,
            includeErrorDescriptions: true, includeTimings: true
        ))
    }

    // 20 / T20
    @Test func omittedItems() {
        #expect(OutputPolicy().omittedItems(codecRedactsPayloads: true) == ["choices", "originalChoices", "freeText", "observed"])
        #expect(OutputPolicy().omittedItems(codecRedactsPayloads: false) == [])
    }

    // 21
    @Test func violationDocument() async throws {
        let explored = try await exploreCart(.allowsZeroQuantity)
        let counterexample = try #require(explored.counterexample)
        let document = try explored.document(codec: cartCodec)
        #expect(document.status == .violation)
        #expect(document.specification?.id == Cart.positiveQuantityID)
        #expect(document.specification?.message == counterexample.violations.first?.message)
        #expect(document.violations.first?.specificationID == Cart.positiveQuantityID)
        #expect(document.violations == counterexample.violations)
        #expect(document.originalStepCount == counterexample.originalStepCount)
        #expect(document.shrunkStepCount == counterexample.steps.count)
        #expect(document.trace?.expectation == TraceExpectation(
            status: .violation, specificationID: Cart.positiveQuantityID, stepCount: counterexample.steps.count
        ))
        #expect(document.choices == counterexample.choices)
        #expect(document.originalChoices == counterexample.originalChoices)
        #expect(document.exploration.seed == 0)
        #expect(document.exploration.runsConfigured == 100)
        #expect(document.exploration.runsExecuted == explored.runsExecuted)
        #expect(document.exploration.failingRunIndex == counterexample.runIndex)
        #expect(document.exploration.runSeed == counterexample.runSeed)
        #expect(document.shrink == counterexample.shrink)
        #expect(document.coverage == explored.coverage)
        #expect(document.producer == .current)
        #expect(document.omitted == [])
        #expect(document.timings == nil)
    }

    // 22
    @Test func passedDocument() async throws {
        var explored = try await exploreCart(.fixed)
        let document = try explored.document(codec: cartCodec)
        #expect(document.status == .passed)
        #expect(document.specification == nil)
        #expect(document.violations == [])
        #expect(document.trace == nil)
        #expect(document.choices == nil)
        #expect(document.shrink == nil)
        #expect(document.exploration.failingRunIndex == nil)

        explored.configuration.observationBudget.wallClock = .seconds(Int64.max)
        explored.configuration.output = OutputPolicy(mode: .redacted, includeTimings: true)
        explored.timings = .init(exploration: .microseconds(1_999), shrinking: .microseconds(999))
        let redacted = try explored.document(codec: cartCodec)
        #expect(redacted.omitted == ["choices", "originalChoices", "freeText", "observed"])
        #expect(redacted.exploration.observationBudgetMilliseconds == Int64.max)
        #expect(redacted.timings == ResultDocument.Timings(explorationMilliseconds: 1, shrinkingMilliseconds: 0))
    }

    // 23
    @Test func systemErrorDocument() async throws {
        let defaultResult = try await explore(throwingSpecification, actions: ThrowingSystem.generator) {
            ThrowingSystem()
        }
        let document = try defaultResult.document(codec: throwingCodec)
        #expect(document.status == .systemError)
        #expect(document.systemError?.phase == .send)
        #expect(document.systemError?.errorDescription == nil)
        #expect(document.trace?.expectation?.reasonCode == "send")
        #expect(document.trace?.expectation?.stepCount == document.trace?.steps.count)

        var verboseResult = try await explore(
            throwingSpecification, actions: ThrowingSystem.generator,
            configuration: .init(output: OutputPolicy(includeErrorDescriptions: true))
        ) {
            ThrowingSystem()
        }
        let verbose = try verboseResult.document(codec: throwingCodec)
        let step = try #require(verbose.systemError?.stepIndex)
        #expect(verbose.systemError?.errorDescription == String(describing: ThrowingError.rejected(stepIndex: step)))
        verboseResult.configuration.output.includeErrorDescriptions = false
        #expect(try verboseResult.document(codec: throwingCodec).systemError?.errorDescription == nil)

        // 生成の失敗は選択列からは再現できないことの記録（ユーザー決定、PR-6 レビュー中程度 2）。
        let failingGenerator = ActionGenerator<ThrowingState, ThrowingAction> {
            ActionKind("empty") { _ in .element(of: []) }
        }
        let generationFailure = try await explore(throwingSpecification, actions: failingGenerator) {
            ThrowingSystem()
        }
        let generationDocument = try generationFailure.document(codec: throwingCodec)
        let committedChoices = try #require(generationDocument.choices)
        #expect(generationDocument.systemError?.phase == .generate)
        #expect(generationDocument.trace == nil)
        #expect(committedChoices.values.isEmpty)
        let replayed = try await replay(choices: committedChoices, specification: throwingSpecification, actions: failingGenerator) {
            ThrowingSystem()
        }
        #expect(replayed.verdict == .passed)
    }

    // 24 / T20
    @Test func observedStatesNeedCodecAndPolicy() async throws {
        var explored = try await exploreCart(.allowsZeroQuantity)
        let counterexample = try #require(explored.counterexample)
        let stateCodec = StateCodec<CartState>.encodable
        let document = try explored.document(codec: cartCodec, stateCodec: stateCodec)
        #expect(document.observed?.after == (try stateCodec.encodeState(counterexample.observation.after)))
        let withoutCodec = try explored.document(codec: cartCodec)
        #expect(withoutCodec.observed == nil)

        let throwsCodec = StateCodec<CartState> { _ in throw SecretError() }
        #expect(throws: TraceEncodingFailure(code: .codecThrew, stepIndex: nil)) {
            try explored.document(codec: cartCodec, stateCodec: throwsCodec)
        }
        let nonFinite = StateCodec<CartState> { _ in .array([.double(.infinity)]) }
        #expect(throws: TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: nil)) {
            try explored.document(codec: cartCodec, stateCodec: nonFinite)
        }

        explored.configuration.output = OutputPolicy(mode: .redacted)
        let redacted = try explored.document(codec: cartCodec, stateCodec: stateCodec)
        #expect(redacted.observed == nil)
        #expect(redacted.choices == nil)
        #expect(redacted.omitted == ["choices", "originalChoices", "freeText", "observed"])
    }

    // 25 / T20
    @Test func redactedOutputHasNoSecrets() async throws {
        let explored = try await explore(Secrets.specification, actions: Secrets.generator, configuration: .init(seed: 0)) {
            Secrets.makeSystem()
        }
        #expect(explored.verdict == .violated(Secrets.passwordNotInNotesID))
        let codec = TraceCodec<SecretsAction>.codable.redacting {
            if case .reveal = $0 { false } else { true }
        }
        let trace = try #require(explored.counterexampleTrace)
        let documents = [
            try explored.document(codec: codec, stateCodec: .encodable).jsonBytes(),
            try trace.document(codec: codec).jsonBytes(),
        ]
        for document in documents {
            let json = String(decoding: document, as: UTF8.self)
            for secret in Secrets.secretMarkers {
                #expect(!json.contains(secret))
            }
            for key in [#""choices":"#, #""originalChoices":"#, #""observed":"#, #""message":"#] {
                #expect(!json.contains(key))
            }
        }
    }

    // 26 / T20
    @Test func fullOutputShowsSecretsAsControl() async throws {
        let explored = try await explore(Secrets.specification, actions: Secrets.generator, configuration: .init(seed: 0)) {
            Secrets.makeSystem()
        }
        let document = try explored.document(codec: .codable, stateCodec: .encodable)
        let json = String(decoding: try document.jsonBytes(), as: UTF8.self)
        #expect(Secrets.secretMarkers.contains { json.contains($0) })
        #expect(json.contains(#""choices":"#))
    }

    // 27 / T20
    @Test func secretFreeTextAndErrorsAreRedacted() async throws {
        let actions = ActionGenerator<Int, Int> { ActionKind("tick", action: 1) }
        let specification = Specification<Int, Int> { Invariant("non-negative") { $0 >= 0 } }
        let configuration = ExplorationConfiguration(
            runs: 1, observationBudget: ObservationBudget(wallClock: .milliseconds(10)), output: OutputPolicy(mode: .redacted)
        )
        let codec = TraceCodec<Int>.codable(name: { _ in "tick" })
        let unobservable = try await explore(specification, actions: actions, configuration: configuration) {
            UnobservableSystem()
        }
        let throwing = try await explore(specification, actions: actions, configuration: configuration) {
            SecretErrorSystem()
        }
        #expect(unobservable.verdict.status == .notQuiescent)
        #expect(throwing.verdict.status == .systemError)
        let observationDocument = try unobservable.document(codec: codec)
        let observationTrace = try #require(observationDocument.trace)
        #expect(observationTrace.expectation?.reasonCode == observationDocument.notQuiescent?.code.rawValue)
        let replayed = try await replay(
            json: observationTrace.jsonBytes(), codec: codec, specification: specification,
            observationBudget: configuration.observationBudget
        ) { UnobservableSystem() }
        #expect(replayed.verdict.status == .notQuiescent)
        #expect(replayed.stopReason == .notQuiescent)
        #expect(replayed.expectation == .reproduced)
        for result in [unobservable, throwing] {
            let document = try result.document(codec: codec)
            let json = String(decoding: try document.jsonBytes(), as: UTF8.self)
            #expect(!json.contains("SECRET"))
        }
    }

    // 28 / T4
    @Test func documentBytesAreDeterministicInProcess() async throws {
        let specification = SyncSearch.specificationA(SyncSearchIndexedAction.self)
        let configuration = ExplorationConfiguration(seed: 0)
        let first = try await explore(specification, actions: SyncSearch.indexedGenerator, configuration: configuration) {
            SyncSearch.makeIndexedSystem(.buggy)
        }
        let second = try await explore(specification, actions: SyncSearch.indexedGenerator, configuration: configuration) {
            SyncSearch.makeIndexedSystem(.buggy)
        }
        #expect(try first.document(codec: .codable).jsonBytes() == second.document(codec: .codable).jsonBytes())
    }

    @MainActor
    private final class CancellingSystem: SynchronousTestSystem {
        func send(_ action: Int) async throws {
            withUnsafeCurrentTask { $0?.cancel() }
        }
        func snapshot() -> Int { 0 }
        func tearDown(_ end: TrialEnd) async -> IsolationReport {
            .notConfirmed(reason: "Test isolation could not be confirmed.")
        }
    }

    @MainActor
    private final class BoundaryCancellingSystem: TestSystem {
        func send(_ action: Int) async throws {}
        func snapshot() -> Int { 0 }
        func tearDown(_ end: TrialEnd) async -> IsolationReport {
            .notConfirmed(reason: "Test isolation could not be confirmed.")
        }
        func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
            withUnsafeCurrentTask { $0?.cancel() }
            return currentBoundary()
        }
        func currentBoundary() -> BoundaryResult { .quiescent }
    }

    @MainActor
    private final class UnobservableSystem: TestSystem {
        func send(_ action: Int) async throws {}
        func snapshot() -> Int { 0 }
        func tearDown(_ end: TrialEnd) async -> IsolationReport { .isolated }
        func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult { currentBoundary() }
        func currentBoundary() -> BoundaryResult {
            .notQuiescent(NotQuiescentReason(code: .observerCancelled, detail: "detail-SECRET"))
        }
    }

    private struct SecretError: Error {
        let text = "error-SECRET"
    }

    @MainActor
    private final class SecretErrorSystem: SynchronousTestSystem {
        func send(_ action: Int) async throws { throw SecretError() }
        func snapshot() -> Int { 0 }
    }
}
