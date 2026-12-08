import Foundation
import StateCheckFixtures
import Testing
@testable import StateCheckCore

@MainActor
struct TraceWireTests {
    private func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }
    private func text(_ bytes: [UInt8]) -> String { String(decoding: bytes, as: UTF8.self) }
    private func decodeValue(_ json: String) throws -> TraceValue {
        try StateCheckJSON.decode(TraceValue.self, from: bytes(json))
    }
    private func decodeStep(_ json: String) throws -> TraceDocument.Step {
        try StateCheckJSON.decode(TraceDocument.Step.self, from: bytes(json))
    }

    // 1
    @Test func integerBoundariesRoundTrip() throws {
        let json = "[-9223372036854775808,9223372036854775807,9223372036854775808,18446744073709551615,9007199254740993]"
        let values = try StateCheckJSON.decode([TraceValue].self, from: bytes(json))
        #expect(values == [.int(Int64.min), .int(Int64.max), .uint(9223372036854775808), .uint(UInt64.max), .int(9007199254740993)])
        #expect(text(try StateCheckJSON.encode(values)) == json)
    }

    // 2
    @Test func integersOutsideUInt64AreRejected() {
        #expect(throws: (any Error).self) { try decodeValue("18446744073709551616") }
        #expect(throws: (any Error).self) { try decodeValue("-9223372036854775809") }
    }

    // 3
    @Test func doublesAndIntegralNumbers() throws {
        let values = try StateCheckJSON.decode([TraceValue].self, from: bytes("[0.5,-1.25,2.0]"))
        #expect(values == [.double(0.5), .double(-1.25), .int(2)])
    }

    // 4
    @Test func boolNullStringArrayObject() throws {
        let json = #"{"a":true,"b":null,"c":"x","d":[1,"y"],"e":{}}"#
        let value = try decodeValue(json)
        #expect(value == .object([
            "a": .bool(true), "b": .null, "c": .string("x"),
            "d": .array([.int(1), .string("y")]), "e": .object([:]),
        ]))
        #expect(text(try StateCheckJSON.encode(value)) == json)
    }

    // 5
    @Test func nonFiniteDoubleFails() {
        let document = TraceDocument(expectation: nil, steps: [
            TraceDocument.Step(kind: .action, name: "x", actionKind: nil, payload: .double(.nan), isRedacted: false)
        ])
        #expect(throws: TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: nil)) {
            try document.jsonBytes()
        }

        let codec = TraceCodec<CartAction>(
            encode: { _ in EncodedAction(name: "x", payload: .double(.infinity)) },
            decode: { _ in .add(id: "A") }
        )
        let trace = Trace(steps: [TraceStep(action: CartAction.add(id: "A"))])
        #expect(throws: TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: 0)) {
            try trace.document(codec: codec)
        }
    }

    // 6
    @Test func payloadNullAbsentAndRedacted() throws {
        let absent = #"{"kind":"action","name":"x"}"#
        let null = #"{"kind":"action","name":"x","payload":null}"#
        let redacted = #"{"kind":"action","name":"x","redacted":true}"#
        let future = #"{"kind":"event.future"}"#

        let a = try decodeStep(absent)
        #expect(a.payload == nil && !a.isRedacted)
        let n = try decodeStep(null)
        #expect(n.payload == .null)
        let r = try decodeStep(redacted)
        #expect(r.payload == nil && r.isRedacted)
        let f = try decodeStep(future)
        #expect(f.kind.rawValue == "event.future" && f.name == nil)

        for json in [absent, null, redacted, future] {
            #expect(text(try StateCheckJSON.encode(try decodeStep(json))) == json)
        }
    }

    // 7
    @Test func malformedStepsAreRejected() {
        let inputs = [
            #"{"kind":"action","name":"x","redacted":true,"payload":1}"#,
            #"{"kind":"action","name":"x","redacted":false}"#,
            #"{"kind":"action","payload":1}"#,
            #"{"name":"x"}"#,
        ]
        for json in inputs {
            #expect(throws: (any Error).self, "\(json)") { try decodeStep(json) }
        }
    }

    private var goldenTraceDocument: TraceDocument {
        TraceDocument(
            expectation: TraceExpectation(status: .violation, specificationID: "cart.positive-quantity", stepCount: 2),
            steps: [
                TraceDocument.Step(kind: .action, name: "add", actionKind: "add", payload: .object(["id": .string("A")]), isRedacted: false),
                TraceDocument.Step(kind: .action, name: "decrement", actionKind: "decrement", payload: .object(["id": .string("A")]), isRedacted: false),
            ]
        )
    }

    private let goldenTraceJSON =
        #"{"expectation":{"specificationID":"cart.positive-quantity","status":"violation","stepCount":2},"format":"statecheck.trace","schemaVersion":1,"steps":[{"actionKind":"add","kind":"action","name":"add","payload":{"id":"A"}},{"actionKind":"decrement","kind":"action","name":"decrement","payload":{"id":"A"}}]}"#

    // 8
    @Test func traceDocumentGoldenBytes() throws {
        let document = goldenTraceDocument
        #expect(text(try document.jsonBytes()) == goldenTraceJSON)
        let decoded = try StateCheckJSON.decode(TraceDocument.self, from: bytes(goldenTraceJSON))
        #expect(decoded == document)
    }

    // 9
    @Test func choiceSequenceGoldenBytes() {
        let sequence = ChoiceSequence(
            values: [0, 0, 1, 0], stepEnds: [2, 4],
            metadata: ChoiceMetadata(generatorFingerprint: Cart.generator.fingerprint)
        )
        #expect(text(sequence.jsonBytes()) == #"{"metadata":{"disabledKindPolicy":"reject","drawMapping":"multiplyHigh/1","format":"statecheck.choices","generatorFingerprint":"gen/1;1:1;3:add;9:decrement;6:remove","outOfRangePolicy":"clampAndNormalize","prng":"splitmix64/1","version":1},"stepEnds":[2,4],"values":["0","0","1","0"]}"#)
    }

    // 10
    @Test func codableCodecUsesCaseNameAndPayload() throws {
        let cart = TraceCodec<CartAction>.codable
        #expect(try cart.encodeAction(.add(id: "A")) == EncodedAction(name: "add", payload: .object(["id": .string("A")])))
        let secrets = TraceCodec<SecretsAction>.codable
        #expect(try secrets.encodeAction(.reveal) == EncodedAction(name: "reveal", payload: .object([:])))
        #expect(try secrets.encodeAction(.setPassword("p")) == EncodedAction(name: "setPassword", payload: .object(["_0": .string("p")])))
        #expect(try secrets.decodeAction(EncodedAction(name: "reveal", payload: nil)) == .reveal)
    }

    // 11
    @Test func codableCodecRejectsUnsupportedEncoding() {
        let codec = TraceCodec<ThrowingAction>.codable
        #expect(throws: TraceEncodingFailure(code: .unsupportedActionEncoding, stepIndex: nil)) {
            try codec.encodeAction(.increment)
        }
    }

    // 12
    @Test func codableCodecClassifiesDecodingFailures() {
        let codec = TraceCodec<CartAction>.codable
        do {
            _ = try codec.decodeAction(EncodedAction(name: "checkout", payload: .object([:])))
            Issue.record("expected a failure")
        } catch let failure as TraceDecodingFailure {
            #expect(failure.reason.code == .unknownActionName)
        } catch {
            Issue.record("unexpected error \(error)")
        }
        do {
            _ = try codec.decodeAction(EncodedAction(name: "add", payload: .object(["id": .int(1)])))
            Issue.record("expected a failure")
        } catch let failure as TraceDecodingFailure {
            #expect(failure.reason.code == .actionDecodingFailed)
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    // 13
    @Test func namedCodableCodec() throws {
        let codec = TraceCodec<ThrowingAction>.codable(name: { $0.rawValue })
        #expect(try codec.encodeAction(.explode) == EncodedAction(name: "explode", payload: .string("explode")))
        #expect(try codec.decodeAction(EncodedAction(name: "explode", payload: .string("explode"))) == .explode)
        do {
            _ = try codec.decodeAction(EncodedAction(name: "increment", payload: .string("explode")))
            Issue.record("expected a failure")
        } catch let failure as TraceDecodingFailure {
            #expect(failure.reason.code == .unknownActionName)
        }
        do {
            _ = try codec.decodeAction(EncodedAction(name: "explode", payload: nil))
            Issue.record("expected a failure")
        } catch let failure as TraceDecodingFailure {
            #expect(failure.reason.code == .actionDecodingFailed)
        }
    }

    // 14
    @Test func redactingCodec() throws {
        let codec = TraceCodec<SecretsAction>.codable.redacting {
            if case .setPassword = $0 { true } else { false }
        }
        let secret = try codec.encodeAction(.setPassword(Secrets.secretPassword))
        #expect(secret == EncodedAction.redacted(name: "setPassword"))
        #expect(secret.payload == nil && secret.isRedacted)
        let note = try codec.encodeAction(.note("n"))
        #expect(!note.isRedacted && note.payload != nil)
        #expect(codec.redactsPayloads)
        #expect(!TraceCodec<SecretsAction>.codable.redactsPayloads)
    }

    // 15
    @Test func documentWriterTrace() throws {
        let trace = Trace(
            steps: [
                TraceStep(action: CartAction.add(id: "A"), kindName: "add"),
                TraceStep(action: .decrement(id: "A"), kindName: "decrement"),
            ],
            expectation: TraceExpectation(status: .violation, specificationID: "cart.positive-quantity", stepCount: 2)
        )
        #expect(try trace.document(codec: .codable) == goldenTraceDocument)

        struct Boom: Error {}
        let codec = TraceCodec<CartAction>(
            encode: { action in
                if case .decrement = action { throw Boom() }
                return EncodedAction(name: "add", payload: nil)
            },
            decode: { _ in .add(id: "A") }
        )
        #expect(throws: TraceEncodingFailure(code: .codecThrew, stepIndex: 1)) {
            try trace.document(codec: codec)
        }
    }

    @Test(arguments: [false, true])
    func v1WritersRejectEventPayloadsBeforeRunningCodecs(disguisedAsAction: Bool) {
        var event = TraceStep<Int>(event: .advanceTime(from: .zero, to: SimulationInstant(tick: 5)!))
        if disguisedAsAction {
            event.kind = .action
            event.action = 2
        }
        let trace = Trace(steps: [TraceStep(action: 1), event, event])
        let failure = TraceEncodingFailure(code: .unsupportedStepKind, stepIndex: 1)
        let codec = TraceCodec<Int>(
            encode: { _ in
                Issue.record("The action codec ran before event preflight")
                return EncodedAction(name: "action", payload: nil)
            },
            decode: { _ in 1 }
        )
        #expect(throws: failure) { try trace.document(codec: codec) }

        let id = SpecificationID("invariant")
        let choices = ChoiceSequence(values: [], stepEnds: [], metadata: .init(generatorFingerprint: ""))
        let counterexample = Counterexample(
            specificationID: id, kind: .invariant, violations: [], steps: trace.steps,
            originalStepCount: trace.steps.count, choices: choices, originalChoices: choices,
            runIndex: 0, runSeed: 0, observation: Observation(before: 0, after: 1),
            shrink: .init(
                candidatesTried: 0, candidatesAccepted: 0, rejections: [:], timingDependentRejections: 0,
                stoppedBy: .disabled, acceptedByPass: [:]
            )
        )
        let result = ExplorationResult(
            verdict: .violated(id), configuration: .init(), runsExecuted: 1, counterexample: counterexample,
            inconclusive: nil, coverage: .init(
                exploration: Coverage(specificationIDs: [id], actionKindNames: []), shrinking: nil,
                specificationIDs: [id], actionKindNames: []
            ), isTimingDependent: false, timings: nil
        )
        let stateCodec = StateCodec<Int> { _ in
            Issue.record("The state codec ran before event preflight")
            return .null
        }
        #expect(throws: failure) { try result.document(codec: codec, stateCodec: stateCodec) }
    }

    @Test(arguments: [TraceStepKind.dependencyCompletion, .advanceTime, .timerWake])
    func v1TraceWriterRejectsEventKindsWithoutPayloads(kind: TraceStepKind) {
        var step = TraceStep(action: 1)
        step.kind = kind
        step.action = nil
        #expect(throws: TraceEncodingFailure(code: .unsupportedStepKind, stepIndex: 0)) {
            try Trace(steps: [step]).document(codec: .codable(name: { _ in "one" }))
        }
    }

    // 16
    @Test func stateCodecEncodable() throws {
        let value = try StateCodec<CartState>.encodable.encodeState(CartState(items: [CartItem(id: "A", quantity: 1)]))
        #expect(value == .object(["items": .array([.object(["id": .string("A"), "quantity": .int(1)])])]))
    }

    private let resultJSON =
        #"{"coverage":{"exploration":{"actionKinds":{"add":{"enabled":1,"generated":1}},"deadEnds":0,"selectionBoundaries":1,"specifications":{"cart.positive-quantity":{"evaluated":2,"notApplicable":0,"satisfied":1,"violated":1}},"steps":1,"trials":1},"warnings":[]},"exploration":{"failingRunIndex":0,"maxSteps":30,"observationBudgetMilliseconds":2000,"runSeed":"18446744073709551615","runsConfigured":100,"runsExecuted":1,"seed":"42"},"format":"statecheck.result","omitted":[],"originalStepCount":1,"producer":{"name":"swift-statecheck","version":"0.1.0"},"schemaVersion":1,"shrink":{"acceptedByPass":{},"candidatesAccepted":0,"candidatesTried":0,"rejections":{},"stoppedBy":"fixpoint","timingDependentRejections":0},"shrunkStepCount":1,"specification":{"id":"cart.positive-quantity","kind":"invariant"},"status":"violation","timingDependent":false,"violations":[{"kind":"invariant","specificationID":"cart.positive-quantity"}]}"#

    // 17
    @Test func resultDocumentGoldenRoundTrip() throws {
        let document = try StateCheckJSON.decode(ResultDocument.self, from: bytes(resultJSON))
        #expect(text(try document.jsonBytes()) == resultJSON)
        #expect(document.exploration.runSeed == UInt64.max)
        #expect(document.exploration.seed == 42)
        #expect(document.status == .violation)
        #expect(document.producer == ResultDocument.Producer.current)
    }

    // 18
    @Test func exploredSeedMustBeDecimalString() {
        let numeric = resultJSON.replacingOccurrences(of: #""seed":"42""#, with: #""seed":42"#)
        let hex = resultJSON.replacingOccurrences(of: #""seed":"42""#, with: #""seed":"4a""#)
        #expect(numeric != resultJSON && hex != resultJSON)
        #expect(throws: (any Error).self) { try StateCheckJSON.decode(ResultDocument.self, from: bytes(numeric)) }
        #expect(throws: (any Error).self) { try StateCheckJSON.decode(ResultDocument.self, from: bytes(hex)) }
    }

    // 19
    @Test func schemaFilesMatchConstants() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func schema(_ name: String) throws -> [String: Any] {
            let url = root.appendingPathComponent("docs/schemas/\(name)/v1.json")
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
            return try #require(object as? [String: Any])
        }
        func formatConst(_ schema: [String: Any]) -> String? {
            let properties = schema["properties"] as? [String: Any]
            let format = properties?["format"] as? [String: Any]
            return format?["const"] as? String
        }
        let trace = try schema("trace")
        let choices = try schema("choices")
        let result = try schema("result")
        #expect(trace["$id"] as? String == TraceDocument.schemaID)
        #expect(choices["$id"] as? String == "https://yuta24.github.io/swift-statecheck/schemas/choices/v1.json")
        #expect(result["$id"] as? String == ResultDocument.schemaID)
        #expect(formatConst(trace) == TraceDocument.format)
        #expect(formatConst(result) == ResultDocument.format)
    }

    // MARK: - Review fixes (PR-8a-review.md)

    // 重大 1
    @Test func runSeedAbsentNullAndStringRoundTrip() throws {
        let withSeed = #""runSeed":"18446744073709551615","#
        #expect(resultJSON.contains(withSeed))
        // 欠落: 書き出し → 読み戻しが往復する
        let absentJSON = resultJSON.replacingOccurrences(of: withSeed, with: "")
        let absent = try StateCheckJSON.decode(ResultDocument.self, from: bytes(absentJSON))
        #expect(absent.exploration.runSeed == nil)
        #expect(text(try absent.jsonBytes()) == absentJSON)
        let reread = try StateCheckJSON.decode(ResultDocument.self, from: try absent.jsonBytes())
        #expect(reread == absent)
        // 明示的な null: nil になり、キーなしで書き戻される
        let nullJSON = resultJSON.replacingOccurrences(of: withSeed, with: #""runSeed":null,"#)
        let null = try StateCheckJSON.decode(ResultDocument.self, from: bytes(nullJSON))
        #expect(null.exploration.runSeed == nil)
        #expect(text(try null.jsonBytes()) == absentJSON)
        // 10 進文字列
        let decimal = try StateCheckJSON.decode(ResultDocument.self, from: bytes(resultJSON))
        #expect(decimal.exploration.runSeed == UInt64.max)
    }

    // 重大 2
    @Test func decimalNotationsAreJudgedExactly() throws {
        let accepted: [(String, TraceValue)] = [
            ("-9223372036854775808.0", .int(Int64.min)),
            ("-9223372036854775808", .int(Int64.min)),
            ("9223372036854775807.0", .int(Int64.max)),
            ("9223372036854775808.0", .uint(9223372036854775808)),
            ("18446744073709551615.0", .uint(UInt64.max)),
            ("18446744073709551615", .uint(UInt64.max)),
            ("9007199254740993.0", .int(9007199254740993)),
            ("10000000000000000000", .uint(10_000_000_000_000_000_000)),
            ("1e19", .uint(10_000_000_000_000_000_000)),
            ("1e3", .int(1000)),
            ("2.0", .int(2)),
            ("-0.0", .int(0)),
        ]
        for (json, expected) in accepted {
            #expect(try decodeValue(json) == expected, "\(json)")
        }
        let rejected = [
            "-9223372036854775809", "-9223372036854775809.0",
            "18446744073709551616", "18446744073709551616.0", "1e20", "1e400",
        ]
        for json in rejected {
            #expect(throws: (any Error).self, "\(json)") { try decodeValue(json) }
        }
    }

    @Test func fractionsAreNeverTurnedIntoIntegers() throws {
        let value = try decodeValue("9007199254740992.5")
        guard case .double = value else {
            Issue.record("expected .double, got \(value)")
            return
        }
        #expect(try decodeValue("0.5") == .double(0.5))
        #expect(try decodeValue(#""12""#) == .string("12"))
    }

    // 再レビュー 重大 1
    @Test func tinyFiniteDoublesRoundTripInDocuments() throws {
        let tiny: [Double] = [1e-200, 1e-130, Double.leastNormalMagnitude, Double.leastNonzeroMagnitude]
        let steps = tiny.map {
            TraceDocument.Step(kind: .action, name: "x", actionKind: nil, payload: .double($0), isRedacted: false)
        }
        let document = TraceDocument(expectation: nil, steps: steps)
        let decoded = try StateCheckJSON.decode(TraceDocument.self, from: try document.jsonBytes())
        #expect(decoded.steps.map(\.payload) == tiny.map { TraceValue.double($0) })
        #expect(try decodeValue("-1e-200") == .double(-1e-200))
    }

    @Test func tinyDoubleActionPayloadBuildsDocumentWithBothCodecs() throws {
        enum Tiny: Codable, Equatable, Sendable { case scale(Double) }
        let trace = Trace(steps: [TraceStep(action: Tiny.scale(1e-200))])
        let synthesized = try trace.document(codec: TraceCodec<Tiny>.codable)
        let named = try trace.document(codec: TraceCodec<Tiny>.codable(name: { _ in "scale" }))
        #expect(synthesized.steps.count == 1 && named.steps.count == 1)
        _ = try synthesized.jsonBytes()
        _ = try named.jsonBytes()
    }

    @Test func hugeMagnitudesWithoutDecimalAreRejected() {
        #expect(throws: (any Error).self) { try decodeValue("1e200") }
        #expect(throws: (any Error).self) { try decodeValue("-1e200") }
    }

    // 再々レビュー 中程度 1: 指数付きのゼロは、指数の大きさによらず整数の 0 になり、往復で型が変わらない。
    @Test func zerosWithAnyExponentDecodeAsIntegerZero() throws {
        for text in ["0", "-0.0", "-0.0e0", "0e200", "-0.0e-200", "0e-500"] {
            #expect(try decodeValue(text) == .int(0), "\(text)")
        }
        #expect(throws: (any Error).self) { try decodeValue("1e-400") }
        #expect(throws: (any Error).self) { try decodeValue("-2e-324") }
    }

    @Test func moreThan38DigitsRoundToDecimalPrecision() throws {
        // 制限の固定: Decimal の精度（38 桁）に丸めてから整数かどうかを判定する。
        #expect(try decodeValue("1.00000000000000000000000000000000000000000001") == .int(1))
        #expect(try decodeValue("1.5") == .double(1.5))
    }

    // 再レビュー 軽微 2
    @Test func unknownStepKindAcceptsExplicitNullNameAndActionKind() throws {
        let step = try decodeStep(#"{"kind":"event.future","name":null,"actionKind":null}"#)
        #expect(step.name == nil && step.actionKind == nil)
    }

    // 中程度 1
    @Test func redactedStepNeverWritesPayload() throws {
        let step = TraceDocument.Step(
            kind: .action, name: "x", actionKind: "k", payload: .string("secret"), isRedacted: true
        )
        let document = TraceDocument(expectation: nil, steps: [step])
        let json = text(try document.jsonBytes())
        #expect(!json.contains("secret") && !json.contains("payload"))
        #expect(json.contains(#""redacted":true"#))
        let decoded = try StateCheckJSON.decode(TraceDocument.self, from: bytes(json))
        #expect(decoded.steps[0].payload == nil && decoded.steps[0].isRedacted)
    }

    // 中程度 3
    @Test func customEncodeErrorIsCodecThrewNotNonFinite() {
        struct Custom: Codable, Sendable {
            func encode(to encoder: any Encoder) throws { throw CustomError() }
            init() {}
            init(from decoder: any Decoder) throws { self.init() }
        }
        let trace = Trace(steps: [TraceStep(action: Custom())])
        for codec in [TraceCodec<Custom>.codable(name: { _ in "custom" })] {
            #expect(throws: TraceEncodingFailure(code: .codecThrew, stepIndex: 0)) {
                try trace.document(codec: codec)
            }
        }
        #expect(throws: CustomError.self) {
            _ = try TraceCodec<Custom>.codable(name: { _ in "custom" }).encodeAction(Custom())
        }
    }

    // 中程度 4
    @Test func traceSchemaAppliesRedactionRulesToEveryStepKind() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("docs/schemas/trace/v1.json"))
        let schema = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let steps = try #require((schema["properties"] as? [String: Any])?["steps"] as? [String: Any])
        let items = try #require(steps["items"] as? [String: Any])
        let properties = try #require(items["properties"] as? [String: Any])
        let redacted = try #require(properties["redacted"] as? [String: Any])
        #expect(redacted["const"] as? Bool == true)
        let not = try #require(items["not"] as? [String: Any])
        #expect(not["required"] as? [String] == ["redacted", "payload"])
        let then = try #require(items["then"] as? [String: Any])
        #expect(then["required"] as? [String] == ["kind", "name"])
        #expect(then["not"] == nil && then["properties"] == nil)
        // Swift の復号器も同じ規則で未知の種別を拒否する
        #expect(throws: (any Error).self) { try decodeStep(#"{"kind":"event.future","redacted":false}"#) }
        #expect(throws: (any Error).self) { try decodeStep(#"{"kind":"event.future","redacted":true,"payload":null}"#) }
    }

    // 軽微 1
    @Test func namedCodecReportsRedactedActionAsDecodingFailure() {
        let codec = TraceCodec<ThrowingAction>.codable(name: { $0.rawValue })
        do {
            _ = try codec.decodeAction(EncodedAction.redacted(name: "explode"))
            Issue.record("expected a failure")
        } catch let failure as TraceDecodingFailure {
            #expect(failure.reason.code == .actionDecodingFailed)
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    // 軽微 2
    @Test func seedErrorKindsAreDistinguished() {
        let numeric = resultJSON.replacingOccurrences(of: #""seed":"42""#, with: #""seed":42"#)
        let numericRunSeed = resultJSON.replacingOccurrences(
            of: #""runSeed":"18446744073709551615""#, with: #""runSeed":7"#
        )
        let missing = resultJSON.replacingOccurrences(of: #","seed":"42""#, with: "")
        #expect(missing != resultJSON)
        func isDataCorrupted(_ json: String) -> Bool {
            do { _ = try StateCheckJSON.decode(ResultDocument.self, from: bytes(json)) } catch DecodingError.dataCorrupted {
                return true
            } catch {}
            return false
        }
        func isKeyNotFound(_ json: String) -> Bool {
            do { _ = try StateCheckJSON.decode(ResultDocument.self, from: bytes(json)) } catch DecodingError.keyNotFound {
                return true
            } catch {}
            return false
        }
        #expect(isDataCorrupted(numeric))
        #expect(isDataCorrupted(numericRunSeed))
        #expect(isKeyNotFound(missing))
    }
}

private struct CustomError: Error {}
