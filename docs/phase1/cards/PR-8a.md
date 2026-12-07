# PR-8a — 文書の Codable 型とワイヤ表現

- 想定実装者: Claude Sonnet
- 推奨レビュー担当: Codex（作成者と別のモデル）
- 推定規模: ソース 約 550 行（Swift 約 400 行、JSON Schema 約 150 行）、テスト 約 400 行。M
- 根拠: DESIGN.md §5.1、§5.2、§5.3（ワイヤ表現、codec）、§8.2 の T24、§9.1。PR-0-review.md の PR-8 への申し送り、PR-1-review.md の PR-8 への申し送り

## 1. 目的と依存

3 つの文書（`statecheck.trace` / `statecheck.choices` / `statecheck.result`）の Swift の型と、JSON のバイト列への符号化・復号を実装する。あわせて、Action を JSON の値に変える codec（`TraceCodec`、`StateCodec`）と、トレースから文書を作る `DocumentWriter.trace` を実装する。再生、出力方針、結果の文書の組み立ては PR-8b が行う。

- 依存: PR-0、PR-1（`ChoiceSequence` の 10 進文字列の Codable）、PR-2（`CoverageReport` の Codable）。**PR-6 には依存しない。** PR-6 と並行して進めてよい。
- このカードは `Verdict.status`（PR-6 のスタブ）も `explore` も呼ばない。テストでも呼ばない。

## 2. 所有ファイル

作る・変える:

| ファイル | 内容 |
| --- | --- |
| `Sources/StateCheckCore/Trace/Trace.swift` | `TraceValue` の Codable、`EncodedAction.redacted`、`TraceCodec`（全部）、`StateCodec`（全部） |
| `Sources/StateCheckCore/Output/Documents.swift` | **`ResultDocument` と `TraceDocument` の struct の本体だけ。** 同じファイルの `extension ExplorationResult` と `extension Trace` は変えない（`counterexampleTrace` と `Trace.init(document:codec:)` の `fatalError("PR-8")` は PR-8b が置き換える） |
| `Sources/StateCheckCore/Output/DocumentWriter.swift` | `trace(_:codec:)` だけ。`result(_:codec:stateCodec:)` の `fatalError("PR-8")` は残す |
| `Sources/StateCheckCore/Output/JSON.swift`（新規） | 内部の JSON 補助と、公開の `jsonBytes()` |
| `docs/schemas/trace/v1.json`（新規） | JSON Schema |
| `docs/schemas/choices/v1.json`（新規） | JSON Schema |
| `docs/schemas/result/v1.json`（新規） | JSON Schema |
| `Tests/StateCheckCoreTests/TraceWireTests.swift`（新規） | テスト（スイート名 `TraceWireTests`） |

触ってはいけない: 上の表にないすべてのファイル。特に `Package.swift`、`.github/`、`Sources/StateCheckCore/Choices/`、`Replay/`、`Output/OutputPolicy.swift`、`Exploration/`、`Shrinking/`、`Sources/StateCheckFixtures/`、`Sources/StateCheckTesting/`、`Sources/DeterminismProbe/`、`docs/phase1/DESIGN.md`、既存のテストファイル。

## 3. シグネチャ

### 3.1 内部の JSON 補助（`Output/JSON.swift`、新規）

```swift
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// The only JSON encoder/decoder configuration StateCheck uses. Output is byte-deterministic.
enum StateCheckJSON {
    /// Compact (one line), `.sortedKeys`, `.withoutEscapingSlashes`. No trailing newline.
    static func encode<T: Encodable>(_ value: T) throws -> [UInt8]
    static func decode<T: Decodable>(_ type: T.Type, from bytes: [UInt8]) throws -> T
}

extension TraceValue {
    /// Encodes `value` with `StateCheckJSON` and decodes the bytes as a `TraceValue`.
    init<T: Encodable>(encoding value: T) throws
    /// Encodes `self` with `StateCheckJSON` and decodes the bytes as `T`.
    func decode<T: Decodable>(as type: T.Type) throws -> T
    /// `true` if every `.double` inside (recursively) is finite.
    var isFinite: Bool { get }
}
```

- `JSONEncoder` の `outputFormatting = [.sortedKeys, .withoutEscapingSlashes]`。`.prettyPrinted` は付けない。
- `Data` と `[UInt8]` の変換は `Array(data)` と `Data(bytes)`。
- Core のほかのファイルに `import Foundation` を足さない（JSON を使うのは `Output/` と `Trace/Trace.swift` だけ）。`Trace.swift` にも上と同じ `#if canImport(FoundationEssentials)` の import を書く。

### 3.2 公開の追加（このカードで決めた公開 API。これ以外は足さない）

```swift
// Output/JSON.swift
extension TraceDocument {
    /// One-line UTF-8 JSON with sorted keys. Fails only for a non-finite `.double`.
    public func jsonBytes() throws(TraceEncodingFailure) -> [UInt8]
}
extension ResultDocument {
    public func jsonBytes() throws(TraceEncodingFailure) -> [UInt8]
}
extension ChoiceSequence {
    /// One-line `statecheck.choices` v1 JSON with sorted keys. Never fails.
    public func jsonBytes() -> [UInt8]
}
```

- `jsonBytes()` の失敗は `TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: nil)` だけ（`EncodingError` をすべてこれに写す。非有限の `Double` 以外で JSON の符号化が失敗する経路はない）。
- `ChoiceSequence.jsonBytes()` は `try!` ではなく `do/catch` で書き、`catch` では `preconditionFailure("ChoiceSequence always encodes")` にする。

### 3.3 `TraceDocument`（`Output/Documents.swift` の struct 本体を置き換える）

```swift
public struct TraceDocument: Sendable, Hashable, Codable {
    public static let format = "statecheck.trace"
    public static let currentVersion = 1
    public static let schemaID = "https://yuta24.github.io/swift-statecheck/schemas/trace/v1.json"

    public var format: String
    public var schemaVersion: Int
    public var expectation: TraceExpectation?
    public var steps: [Step]

    /// Sets `format` and `schemaVersion` to the current values.
    public init(expectation: TraceExpectation?, steps: [Step])

    public struct Step: Sendable, Hashable, Codable {
        public var kind: TraceStepKind
        /// Required when `kind == .action`.
        public var name: String?
        /// Name of the `ActionKind` that produced the step. Informational.
        public var actionKind: String?
        /// `nil` = no payload (key absent). `.null` = JSON `null`.
        public var payload: TraceValue?
        /// Written as `"redacted": true`; absent when `false`.
        public var isRedacted: Bool

        public init(kind: TraceStepKind, name: String?, actionKind: String?, payload: TraceValue?, isRedacted: Bool)
    }
}
```

- `TraceDocument` 自身の Codable は合成でよい（キー: `expectation`、`format`、`schemaVersion`、`steps`。`expectation` が `nil` ならキーを書かない）。
- `Step` の Codable は手で書く（§4.3）。

### 3.4 `ResultDocument`（`Output/Documents.swift` の struct 本体を置き換える）

```swift
public struct ResultDocument: Sendable, Hashable, Codable {
    public static let format = "statecheck.result"
    public static let currentVersion = 1
    public static let schemaID = "https://yuta24.github.io/swift-statecheck/schemas/result/v1.json"

    public var format: String
    public var schemaVersion: Int
    public var producer: Producer
    public var status: Verdict.Status
    public var timingDependent: Bool
    /// The primary violation. Present only when `status == .violation`.
    public var specification: PrimaryViolation?
    /// All violations at the failing boundary, in report order. Empty unless `status == .violation`.
    public var violations: [Violation]
    public var notQuiescent: NotQuiescentReason?
    public var incomplete: IncompleteReason?
    public var systemError: SystemErrorInfo?
    public var invalidTrace: InvalidTraceReason?
    public var exploration: Exploration
    public var originalStepCount: Int?
    public var shrunkStepCount: Int?
    public var shrink: ShrinkStatistics?
    public var trace: TraceDocument?
    public var choices: ChoiceSequence?
    public var originalChoices: ChoiceSequence?
    public var observed: ObservedStates?
    /// Names of the items left out by `OutputPolicy`, in the fixed order
    /// `choices`, `originalChoices`, `freeText`, `observed`.
    public var omitted: [String]
    public var coverage: CoverageReport
    public var timings: Timings?

    public struct Producer: Sendable, Hashable, Codable {
        public var name: String       // "swift-statecheck"
        public var version: String    // "0.1.0"
    }

    public struct PrimaryViolation: Sendable, Hashable, Codable {
        public var id: SpecificationID
        public var kind: SpecificationKind
        public var message: String?
    }

    public struct Exploration: Sendable, Hashable, Codable {
        public var seed: UInt64                       // JSON: decimal string
        public var runsConfigured: Int
        public var runsExecuted: Int
        public var failingRunIndex: Int?
        public var runSeed: UInt64?                   // JSON: decimal string
        public var maxSteps: Int
        public var observationBudgetMilliseconds: Int64
    }

    public struct ObservedStates: Sendable, Hashable, Codable {
        /// `nil` = key absent. `.null` = JSON `null`.
        public var before: TraceValue?
        public var after: TraceValue
    }

    public struct Timings: Sendable, Hashable, Codable {
        public var explorationMilliseconds: Int64
        public var shrinkingMilliseconds: Int64
    }
}
```

- 公開の初期化子は足さない（入れ子の型も含めて、合成された internal の memberwise 初期化子を使う）。PR-8b の `DocumentWriter.result` が同じモジュールから組み立てる。
- 内部の定数: `extension ResultDocument.Producer { static let current = Self(name: "swift-statecheck", version: "0.1.0") }`。
- `ResultDocument` の Codable は合成でよい。ただし `Exploration` と `ObservedStates` は手で書く（§4.4）。
- `replay` フィールド（DESIGN §5.2 の `"replay": null`）は v1 の型に **入れない**（カードでの決定 D-8a-6）。

### 3.5 `Trace.swift` の実装

```swift
extension EncodedAction {
    public static func redacted(name: String) -> EncodedAction   // payload nil, isRedacted true
}

public struct TraceCodec<Action>: Sendable {
    // 追加する格納プロパティ（internal）
    let encodeAction: @MainActor @Sendable (Action) throws -> EncodedAction
    let decodeAction: @MainActor @Sendable (EncodedAction) throws -> Action
    let redactsPayloadsFlag: Bool

    public init(encode:decode:)                       // 既存のシグネチャのまま。flag = false
    public func redacting(_:) -> TraceCodec<Action>   // 既存のシグネチャのまま
    public var redactsPayloads: Bool { redactsPayloadsFlag }
}

extension TraceCodec where Action: Codable {
    public static var codable: TraceCodec<Action> { get }                    // 既存のシグネチャのまま
    public static func codable(name: @escaping @MainActor @Sendable (Action) -> String) -> TraceCodec<Action>
}

public struct StateCodec<State>: Sendable {
    let encodeState: @MainActor @Sendable (State) throws -> TraceValue      // 追加（internal）
    public init(encode:)                                                      // 既存のシグネチャのまま
}
extension StateCodec where State: Encodable {
    public static var encodable: StateCodec<State> { get }                  // 既存のシグネチャのまま
}
```

公開のシグネチャ（引数ラベル、`@MainActor @Sendable`、`throws` の型）は 1 文字も変えない。PR-0 で固定済み。

### 3.6 `DocumentWriter.trace`

```swift
@MainActor
enum DocumentWriter {
    static func trace<Action>(_ trace: Trace<Action>, codec: TraceCodec<Action>) throws(TraceEncodingFailure) -> TraceDocument
    // result(...) は fatalError("PR-8") のまま（PR-8b）
}
```

## 4. 振る舞いの規則

### 4.1 `TraceValue` の Codable（`Trace.swift`。enum の宣言と同じファイルに `init(from:)` と `encode(to:)` を書く。合成させない）

復号（`singleValueContainer` を使う）。上から順に試し、最初に成功したものを返す:

1. `decodeNil()` が真 → `.null`
2. `Bool` → `.bool`
3. `Int64` → `.int`
4. `UInt64` → `.uint`
5. `Double` → 有限で、整数値（`d.rounded(.towardZero) == d`）なら:
   - `Int64(exactly: d)` があれば `.int`、なければ `UInt64(exactly: d)` があれば `.uint`、どちらもなければ **`DecodingError.dataCorrupted` を投げる**（整数の範囲外。`Double` への退避はしない。DESIGN §5.3）
   - 整数値でなければ `.double(d)`
6. `String` → `.string`
7. `[TraceValue]` → `.array`
8. `[String: TraceValue]` → `.object`
9. どれでもなければ `DecodingError.dataCorrupted`

符号化: `.null` → `encodeNil()`、`.bool`/`.int`/`.uint`/`.string` はそのまま、`.double(d)` は有限なら `encode(d)`、非有限なら `EncodingError.invalidValue` を投げる、`.array` は配列、`.object` は `[String: TraceValue]` として符号化する（キーの順序は `StateCheckJSON` の `.sortedKeys` に任せる）。

### 4.2 `EncodedAction.redacted(name:)`

`var action = EncodedAction(name: name, payload: nil); action.isRedacted = true; return action`。

### 4.3 `TraceDocument.Step` の Codable

キー: `kind`、`name`、`actionKind`、`payload`、`redacted`。

復号の手順:

1. `kind` は必須（`TraceStepKind` として復号。未知の文字列もそのまま受け付ける。種別の検査は PR-8b の役目）。
2. `name`、`actionKind` は `decodeIfPresent`。
3. `payload`: `container.contains(.payload)` が真なら `container.decode(TraceValue.self, forKey: .payload)`（JSON の `null` は `.null` になる）。偽なら `nil`。**`decodeIfPresent` を使わない**（`null` が `nil` になり、欠落と区別できなくなる）。
4. `redacted`: キーがなければ `false`。あって値が `true` なら `true`。値が `false` または真偽値でなければ `DecodingError.dataCorrupted`（スキーマは `const: true`）。
5. `redacted == true` で `payload` のキーもあれば `DecodingError.dataCorrupted`。
6. `kind == .action` で `name` がなければ `DecodingError.keyNotFound`。

符号化: `kind` は常に、`name`・`actionKind` は非 `nil` のときだけ、`payload` は非 `nil` のときだけ（`.null` なら `"payload":null`）、`redacted` は `isRedacted` が真のときだけ `true` を書く。

### 4.4 `ResultDocument` の手書き部分

- `Exploration`: `seed` と `runSeed` を 10 進文字列で書く。読むときは、文字列が空でなく、すべて `0`〜`9` で、`UInt64(digits)` が成功することを確かめる（`ChoiceSequence` の値と同じ規則。先頭の 0 は受け付ける）。満たさなければ `DecodingError.dataCorrupted`。`runSeed` と `failingRunIndex` は `nil` ならキーを書かない。
- `ObservedStates.before`: §4.3 の `payload` と同じく `contains` で読む。`nil` ならキーを書かない。

### 4.5 `TraceCodec`

- `init(encode:decode:)`: 2 つのクロージャを保存し、`redactsPayloadsFlag = false`。
- `redacting(_ shouldRedact:)`: 新しい codec を返す。`encode` は「元の `encode` を呼び、`shouldRedact(action)` が真なら `EncodedAction.redacted(name: encoded.name)` を返す」。`decode` は元のまま。`redactsPayloadsFlag = true`。2 回重ねてもよい（どちらかの述語が真なら秘匿）。
- `codable`:
  - encode: `let value = try TraceValue(encoding: action)`。`EncodingError` は `TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: nil)` に写す（`JSONEncoder` が投げるのは非有限の `Double` のときだけ）。`value` が **キーがちょうど 1 つの `.object`** なら `EncodedAction(name: そのキー, payload: その値)`。それ以外は `throw TraceEncodingFailure(code: .unsupportedActionEncoding, stepIndex: nil)`。
  - decode: 秘匿されたもの（`isRedacted`）は呼ばれない前提だが、呼ばれたら `TraceDecodingFailure(reason: InvalidTraceReason(code: .redactedPayload))` を投げる。`let wrapped = TraceValue.object([encoded.name: encoded.payload ?? .object([:])])` を `wrapped.decode(as: Action.self)` する。`DecodingError` が投げられたら、そのエラーの `context.codingPath` が **空** なら `unknownActionName`、空でなければ `actionDecodingFailed` の `TraceDecodingFailure` を投げる（`stepIndex` と `detail` は `nil`）。`DecodingError` 以外のエラーは `actionDecodingFailed`。
- `codable(name:)`:
  - encode: `EncodedAction(name: name(action), payload: try TraceValue(encoding: action))`。`EncodingError` は `nonFiniteNumber` に写す。
  - decode: `payload` が `nil` なら `actionDecodingFailed`。`payload.decode(as: Action.self)` が失敗したら `actionDecodingFailed`。成功しても `name(action) != encoded.name` なら `unknownActionName`。
- `TraceDecodingFailure` と `InvalidTraceReason` の memberwise 初期化子は internal で、同じモジュールから使える。

### 4.6 `StateCodec`

- `init(encode:)`: クロージャを保存する。
- `encodable`: `StateCodec { state in try TraceValue(encoding: state) }`。

### 4.7 `DocumentWriter.trace`

1. `steps` を前から順に処理する（添字 `i`）。
2. `step.action` が `nil`（Phase 3 のステップ。Phase 1 では起きない）なら `Step(kind: step.kind, name: nil, actionKind: step.kindName, payload: nil, isRedacted: false)`。
3. そうでなければ `codec.encodeAction(action)` を呼ぶ。
   - `TraceEncodingFailure` が投げられたら、`stepIndex = i` にして投げ直す。
   - ほかのエラーなら `TraceEncodingFailure(code: .codecThrew, stepIndex: i)` を投げる。
4. 結果の `payload` が非 `nil` で `isFinite == false` なら `TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: i)` を投げる。
5. `Step(kind: .action, name: encoded.name, actionKind: step.kindName, payload: encoded.payload, isRedacted: encoded.isRedacted)`。秘匿なら `payload` は `nil`。
6. `TraceDocument(expectation: trace.expectation, steps: ...)` を返す。

### 4.8 JSON Schema ファイル

`docs/schemas/<文書>/v1.json`。GitHub Pages を `docs/` から配信すると、`$id` の URL になる（配信の設定は対象外）。中身:

- 共通: `"$schema": "https://json-schema.org/draft/2020-12/schema"`、`"$id"` は各型の `schemaID`（choices は `https://yuta24.github.io/swift-statecheck/schemas/choices/v1.json`）、`"title"`。
- `trace/v1.json`: DESIGN §5.2 の `statecheck.trace` v1 をそのまま JSON にする（コメントを除き、`expectation.status` の enum、`steps.items` の `if/then`、`redacted` の `const: true`）。加えて、`redacted` と `payload` が両方あるものを `"not": {"required": ["redacted", "payload"]}` で禁止する。
- `choices/v1.json`: `required: ["values", "stepEnds", "metadata"]`。`values` は `{"type":"array","items":{"type":"string","pattern":"^[0-9]+$"}}`、`stepEnds` は整数の配列、`metadata` は `required` に 7 つのキー（`format`（`const: "statecheck.choices"`）、`version`（`const: 1`）、`prng`、`drawMapping`、`outOfRangePolicy`、`disabledKindPolicy`、`generatorFingerprint`）。ポリシーは `enum` で書かず `type: string` にする（未知の値を復号の段階で弾かず、再生で `choiceMetadataMismatch` にするため）。
- `result/v1.json`: `required: ["format", "schemaVersion", "producer", "status", "timingDependent", "violations", "exploration", "omitted", "coverage"]`。`format` は `const: "statecheck.result"`、`schemaVersion` は `const: 1`、`status` は 6 つの値の `enum`、`exploration.seed` / `runSeed` は 10 進文字列の `pattern`、`trace` は `{"$ref": "https://yuta24.github.io/swift-statecheck/schemas/trace/v1.json"}`、`choices` と `originalChoices` は choices の `$ref`。ほかのフィールドは §3.4 の型どおりの `type`（オブジェクトの中身は `type: object` まででよい）。

### 4.9 カードでの決定

| # | 決定 | 理由 |
| --- | --- | --- |
| D-8a-1 | `nil` の任意フィールドは **キーを書かない**（`null` を書かない）。読むときは欠落と `null` の両方を `nil` として受け付ける。例外は `payload` と `observed.before`（`null` は `.null`） | 合成された Codable の既定と同じで、実装が単純。DESIGN §5.2 の例の `null` は説明のための表記とみなす |
| D-8a-2 | 小数表記でも整数値の JSON 数値（`2.0`、`1e3`）は `.int` / `.uint` に正規化する。`.double(2.0)` は `2` と書かれ、読み戻すと `.int(2)` になる | `Decodable` からは元の表記が見えない。整数の範囲外を `Double` に退避しない規則（§5.3）を守るため |
| D-8a-3 | `"redacted": false` は不正（`malformedDocument` になる） | スキーマの `const: true` に揃える |
| D-8a-4 | `.codable` の未知の名前の判定は、`DecodingError` の `codingPath` が空かどうかで行う | 合成された enum の復号は、未知のキーで最上位の `typeMismatch` を投げ、ペイロードの誤りでは `codingPath` にケース名が入る（推測。テスト 10 で確かめる） |
| D-8a-5 | 結果の文書は 1 行（`.prettyPrinted` なし）、`.sortedKeys` と `.withoutEscapingSlashes` | バイト列の一致（T4）と、`"splitmix64/1"` などを `\/` にしないため |
| D-8a-6 | `ResultDocument` に `replay` フィールドを入れない | 再生の結果から結果の文書を作る公開 API がない。任意フィールドの追加は版を上げないので、必要になったら足す（README の「設計への提案」） |
| D-8a-7 | `jsonBytes()` を 3 つの型に公開で足す | PR-9（別モジュール）と `DeterminismProbe` が、同じ符号化の設定でバイト列を作る必要がある |
| D-8a-8 | 秘匿されたステップの `actionKind` は書く | 種類の名前は「コードの識別子」で、§5.3 の表で `.redacted` でも載せる項目 |

## 5. テスト（`Tests/StateCheckCoreTests/TraceWireTests.swift`）

```swift
import Foundation
import StateCheckFixtures
import Testing
@testable import StateCheckCore

@MainActor
struct TraceWireTests { ... }
```

バイト列の比較は `String(decoding: bytes, as: UTF8.self) == "<期待する文字列>"` で行う。**鍵の順序についての注意**: 期待する文字列は「`.sortedKeys` が Unicode の順で並べる」前提で書いた。Foundation の `.sortedKeys` は大文字と小文字を区別しない比較を使う可能性がある（推測）。実際の出力と **鍵の順序だけ** が違う場合は、期待する文字列を実際の出力に合わせて直し、PR の説明に「`.sortedKeys` の順序の規則」として書く。鍵の順序以外の違いはバグとして直す。

| # | テスト名 | 入力 | 期待値 | T |
| --- | --- | --- | --- | --- |
| 1 | `integerBoundariesRoundTrip` | `[-9223372036854775808,9223372036854775807,9223372036854775808,18446744073709551615,9007199254740993]` を `[TraceValue]` に復号 | `[.int(Int64.min), .int(Int64.max), .uint(9223372036854775808), .uint(UInt64.max), .int(9007199254740993)]`。`StateCheckJSON.encode` で書き戻すと入力と同じ文字列 | T24 |
| 2 | `integersOutsideUInt64AreRejected` | `18446744073709551616` と `-9223372036854775809` をそれぞれ `TraceValue` に復号 | どちらも投げる | T24 |
| 3 | `doublesAndIntegralNumbers` | `[0.5,-1.25,2.0]` | `[.double(0.5), .double(-1.25), .int(2)]` | T24 |
| 4 | `boolNullStringArrayObject` | `{"a":true,"b":null,"c":"x","d":[1,"y"],"e":{}}` | `.object(["a": .bool(true), "b": .null, "c": .string("x"), "d": .array([.int(1), .string("y")]), "e": .object([:])])`。書き戻すと入力と同じ文字列 | T24 |
| 5 | `nonFiniteDoubleFails` | (a) `TraceDocument(expectation: nil, steps: [Step(kind: .action, name: "x", actionKind: nil, payload: .double(.nan), isRedacted: false)]).jsonBytes()`。(b) `TraceCodec<CartAction>(encode: { _ in EncodedAction(name: "x", payload: .double(.infinity)) }, decode: { _ in .add(id: "A") })` で `Trace(steps: [TraceStep(action: .add(id: "A"))]).document(codec:)` | (a) `TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: nil)`。(b) `TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: 0)` | T24 |
| 6 | `payloadNullAbsentAndRedacted` | `Step` に次の 4 つを復号: `{"kind":"action","name":"x"}`、`{"kind":"action","name":"x","payload":null}`、`{"kind":"action","name":"x","redacted":true}`、`{"kind":"event.future"}` | それぞれ `payload == nil && !isRedacted`、`payload == .null`、`payload == nil && isRedacted`、`kind.rawValue == "event.future" && name == nil`。4 つとも書き戻すと入力と同じ文字列 | T24 |
| 7 | `malformedStepsAreRejected` | `{"kind":"action","name":"x","redacted":true,"payload":1}`、`{"kind":"action","name":"x","redacted":false}`、`{"kind":"action","payload":1}`、`{"name":"x"}` | 4 つとも復号が投げる | T24 |
| 8 | `traceDocumentGoldenBytes` | `TraceDocument(expectation: TraceExpectation(status: .violation, specificationID: "cart.positive-quantity", stepCount: 2), steps: [Step(kind: .action, name: "add", actionKind: "add", payload: .object(["id": .string("A")]), isRedacted: false), Step(kind: .action, name: "decrement", actionKind: "decrement", payload: .object(["id": .string("A")]), isRedacted: false)])` の `jsonBytes()` | `{"expectation":{"specificationID":"cart.positive-quantity","status":"violation","stepCount":2},"format":"statecheck.trace","schemaVersion":1,"steps":[{"actionKind":"add","kind":"action","name":"add","payload":{"id":"A"}},{"actionKind":"decrement","kind":"action","name":"decrement","payload":{"id":"A"}}]}`。この文字列を `TraceDocument` に復号すると元と `==` | T24 |
| 9 | `choiceSequenceGoldenBytes` | `ChoiceSequence(values: [0, 0, 1, 0], stepEnds: [2, 4], metadata: ChoiceMetadata(generatorFingerprint: Cart.generator.fingerprint)).jsonBytes()` | `{"metadata":{"disabledKindPolicy":"reject","drawMapping":"multiplyHigh/1","format":"statecheck.choices","generatorFingerprint":"gen/1;1:1;3:add;9:decrement;6:remove","outOfRangePolicy":"clampAndNormalize","prng":"splitmix64/1","version":1},"stepEnds":[2,4],"values":["0","0","1","0"]}` | T24 |
| 10 | `codableCodecUsesCaseNameAndPayload` | `TraceCodec<CartAction>.codable` で `.add(id: "A")` を encode。`TraceCodec<SecretsAction>.codable` で `.reveal` と `.setPassword("p")` を encode。`EncodedAction(name: "reveal", payload: nil)` を decode | `EncodedAction(name: "add", payload: .object(["id": .string("A")]))`、`EncodedAction(name: "reveal", payload: .object([:]))`、`EncodedAction(name: "setPassword", payload: .object(["_0": .string("p")]))`、`.reveal` | T24 |
| 11 | `codableCodecRejectsUnsupportedEncoding` | `TraceCodec<ThrowingAction>.codable` で `.increment` を encode（文字列の raw value を持つ enum は `"increment"` に符号化される） | `TraceEncodingFailure(code: .unsupportedActionEncoding, stepIndex: nil)` | T24 |
| 12 | `codableCodecClassifiesDecodingFailures` | `TraceCodec<CartAction>.codable` で `EncodedAction(name: "checkout", payload: .object([:]))` と `EncodedAction(name: "add", payload: .object(["id": .int(1)]))` を decode | 前者は `TraceDecodingFailure` の `reason.code == .unknownActionName`、後者は `.actionDecodingFailed` | T24 |
| 13 | `namedCodableCodec` | `TraceCodec<ThrowingAction>.codable(name: { $0.rawValue })`。encode `.explode`。decode `(name: "explode", payload: .string("explode"))`、`(name: "increment", payload: .string("explode"))`、`(name: "explode", payload: nil)` | `EncodedAction(name: "explode", payload: .string("explode"))`、`.explode`、`unknownActionName`、`actionDecodingFailed` | T24 |
| 14 | `redactingCodec` | `let codec = TraceCodec<SecretsAction>.codable.redacting { if case .setPassword = $0 { true } else { false } }`。encode `.setPassword(Secrets.secretPassword)` と `.note("n")` | 前者は `EncodedAction.redacted(name: "setPassword")`（`payload == nil`、`isRedacted`）。後者は秘匿しない。`codec.redactsPayloads == true`、`TraceCodec<SecretsAction>.codable.redactsPayloads == false` | T20 の一部 |
| 15 | `documentWriterTrace` | (a) `Trace(steps: [TraceStep(action: CartAction.add(id: "A"), kindName: "add"), TraceStep(action: .decrement(id: "A"), kindName: "decrement")], expectation: TraceExpectation(status: .violation, specificationID: "cart.positive-quantity", stepCount: 2)).document(codec: .codable)`。(b) 2 ステップ目で `struct Boom: Error {}` を投げる codec | (a) テスト 8 と同じ文書（`==`）。(b) `TraceEncodingFailure(code: .codecThrew, stepIndex: 1)` | — |
| 16 | `stateCodecEncodable` | `StateCodec<CartState>.encodable.encodeState(CartState(items: [CartItem(id: "A", quantity: 1)]))` | `.object(["items": .array([.object(["id": .string("A"), "quantity": .int(1)])])])` | — |
| 17 | `resultDocumentGoldenRoundTrip` | 下の JSON を `ResultDocument` に復号し、`jsonBytes()` で書き戻す | 入力と同じ文字列。`doc.exploration.runSeed == UInt64.max`、`doc.exploration.seed == 42`、`doc.status == .violation`、`doc.producer == ResultDocument.Producer.current` | T24 |
| 18 | `exploredSeedMustBeDecimalString` | テスト 17 の JSON の `"seed":"42"` を `"seed":42` に変えたもの、`"seed":"4a"` に変えたもの | どちらも復号が投げる | T24 |
| 19 | `schemaFilesMatchConstants` | リポジトリの `docs/schemas/{trace,choices,result}/v1.json` を `JSONSerialization` で読む（パスは `#filePath` から 3 階層上がリポジトリのルート） | 各ファイルの `$id` が `TraceDocument.schemaID` / `"https://yuta24.github.io/swift-statecheck/schemas/choices/v1.json"` / `ResultDocument.schemaID`。trace と result の `properties.format.const` が `TraceDocument.format` / `ResultDocument.format` | — |

テスト 17 の JSON（1 行。ここでは読みやすさのために折り返していない）:

```
{"coverage":{"exploration":{"actionKinds":{"add":{"enabled":1,"generated":1}},"deadEnds":0,"selectionBoundaries":1,"specifications":{"cart.positive-quantity":{"evaluated":2,"notApplicable":0,"satisfied":1,"violated":1}},"steps":1,"trials":1},"warnings":[]},"exploration":{"failingRunIndex":0,"maxSteps":30,"observationBudgetMilliseconds":2000,"runSeed":"18446744073709551615","runsConfigured":100,"runsExecuted":1,"seed":"42"},"format":"statecheck.result","omitted":[],"originalStepCount":1,"producer":{"name":"swift-statecheck","version":"0.1.0"},"schemaVersion":1,"shrink":{"acceptedByPass":{},"candidatesAccepted":0,"candidatesTried":0,"rejections":{},"stoppedBy":"fixpoint","timingDependentRejections":0},"shrunkStepCount":1,"specification":{"id":"cart.positive-quantity","kind":"invariant"},"status":"violation","timingDependent":false,"violations":[{"kind":"invariant","specificationID":"cart.positive-quantity"}]}
```

`exploration` の中の `runSeed` / `runsConfigured` / `runsExecuted` は、大文字と小文字を区別しない比較なら `runsConfigured`、`runSeed`、`runsExecuted` の順になる（上の注意を参照）。

## 6. 完了条件と検証コマンド

```sh
xcrun swift build --build-tests > "$TMPDIR/pr8a-build.log" 2>&1
xcrun swift test --filter TraceWireTests
xcrun swift test
```

- ビルドのログに `warning:` と `error:` が 0 行（ログをファイルに出して検索する）。
- `--filter TraceWireTests` が 19 件すべて合格。全テストが合格（PR-6 が未完了でも、既存のテストとこのスイートは `explore` を呼ばないので合格する）。
- サンドボックスの中で SwiftPM が失敗する場合は、DESIGN §3.0 のオプション（`--disable-sandbox`、`--scratch-path`、`--cache-path`、`--config-path`、`--security-path`、`CLANG_MODULE_CACHE_PATH`）を足す。
- **PATH の `swift`（swiftly 6.3.3）は使わない。** 必ず `xcrun swift`。`xcrun swift --version` が `Apple Swift version 6.4.2` であることを最初に確かめる。

## 7. 実装者への注意

- **公開のシグネチャを変えない。** 足してよい公開 API は §3.2〜§3.4 に書いたものだけ。既存の公開宣言（`TraceCodec.init(encode:decode:)` など）の引数ラベル、`@MainActor @Sendable`、`throws(...)` の型を変えない。
- 型付きの `throws(TraceEncodingFailure)` の関数の中で、型のない `throws` の関数（`JSONEncoder.encode` など）を呼ぶときは `do { ... } catch { throw TraceEncodingFailure(...) }` で写す。`catch` の中の `error` は `any Error`。
- `TraceCodec` と `StateCodec` は `Sendable`。格納するクロージャは `@MainActor @Sendable` にする（`@Sendable` だけ、`@MainActor` だけにしない）。`static var codable` の中のクロージャには `@MainActor @Sendable` を明示する。
- `TraceValue` の `init(from:)` / `encode(to:)` は `Trace.swift` の中（enum の宣言と同じファイル）に書く。
- JSON の `Dictionary` の走査順を出力に使わない。`.sortedKeys` に任せる。
- `fatalError("PR-8")` のうち、このカードの対象外のもの（`DocumentWriter.result`、`counterexampleTrace`、`Trace.init(document:codec:)`、`Replay/Replay.swift` の 3 つ、`DeterminismProbe`）は残す。
- `git commit` しない。所有外のファイルを変えない。変える必要があると判断したら、変えずに報告する。
