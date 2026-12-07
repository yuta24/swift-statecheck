# PR-8b — 再生、理由コード、期待値との一致、出力方針、DeterminismProbe

- 想定実装者: Codex
- 推奨レビュー担当: Claude（Sonnet か Opus。作成者と別のモデル）
- 推定規模: ソース 約 700 行、テスト 約 650 行。L
- 根拠: DESIGN.md §3.4「決定性」、§3.5、§5.2〜§5.4、§7.2（文面の条件の一部）、§8.2 の T4 (b)・T5・T12・T20、§9.1、§9.2 の PR-8。PR-0-review.md 軽微 3、PR-1-review.md 中程度 1 と軽微 6

## 1. 目的と依存

保存した具体的トレースと選択列を再生する 3 つの `replay` と、`statecheck.trace` / `statecheck.result` を読むときの理由コードと検査の優先順位、期待値との一致、`OutputPolicy` を通した結果の文書の組み立て、別プロセスでの決定性の確認（`DeterminismProbe`）を実装する。

- 依存: **PR-6**（`runTrial`、`explore`、`Verdict.status`）と **PR-8a**（文書の型、codec、`jsonBytes()`）。N0 は決定済み。
- PR-7（縮小）には依存しない。縮小がスタブでも、このカードのテストは合格するように書く（縮小後の手数を固定しない）。
- **PR-6 の内部実装には依存しない。** 使うのは PR-0 で固定した境界（`TrialPlan`、`TrialOutcome`、`TrialStop`、`runTrial`、`TrialClock`）と、公開の結果型だけ。§8 に、PR-6 の完了後に確かめる前提を挙げる。

## 2. 所有ファイル

作る・変える:

| ファイル | 内容 |
| --- | --- |
| `Sources/StateCheckCore/Replay/Replay.swift` | 3 つの公開の `replay` の本体 |
| `Sources/StateCheckCore/Replay/ReplayRunner.swift`（新規） | 内部の補助（§3.2） |
| `Sources/StateCheckCore/Output/Documents.swift` | **`extension ExplorationResult` の `counterexampleTrace` と `extension Trace` の `init(document:codec:)` だけ。** struct の本体（PR-8a）は変えない |
| `Sources/StateCheckCore/Output/DocumentWriter.swift` | `result(_:codec:stateCodec:)` |
| `Sources/StateCheckCore/Output/OutputPolicy.swift` | `resolved(codecRedactsPayloads:)` と内部の `omittedItems` |
| `Sources/StateCheckCore/Output/ChoiceSequenceJSON.swift`（新規） | `ChoiceSequence.init(jsonBytes:)` |
| `Sources/DeterminismProbe/main.swift` | 置き換え |
| `Package.swift` | **1 行だけ**: `DeterminismProbe` の依存に `"StateCheckFixtures"` を足す（PR-0 の所有。PR の説明に理由を書く） |
| `.github/workflows/ci.yml` | **macOS ジョブにステップを 1 つ足すだけ**（§4.9。PR-0 の所有。PR の説明に書く） |
| `Tests/StateCheckCoreTests/TraceTests.swift`（新規） | テスト（スイート名 `TraceTests`） |

触ってはいけない: 上の表にないすべて。特に `Exploration/`（PR-6）、`Shrinking/`（PR-7）、`Choices/`（PR-1）、`Trace/Trace.swift` と `Output/JSON.swift` と `Documents.swift` の struct 本体（PR-8a）、`Internal/Boundaries.swift`、`Sources/StateCheckFixtures/`、`Sources/StateCheckTesting/`、既存のテスト。`runTrial` の不具合を見つけたら、直さずに報告する。

## 3. シグネチャ

### 3.1 公開（既存のシグネチャは変えない。追加は 2 つだけ）

```swift
// Replay/Replay.swift（既存のまま本体を書く）
@MainActor public func replay<System: TestSystem>(choices: ChoiceSequence, specification: Specification<System.State, System.Action>, actions: ActionGenerator<System.State, System.Action>, observationBudget: ObservationBudget = .default, makeSystem: @MainActor () async throws -> System) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action>
@MainActor public func replay<System: TestSystem>(_ trace: Trace<System.Action>, specification: Specification<System.State, System.Action>, observationBudget: ObservationBudget = .default, makeSystem: @MainActor () async throws -> System) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action>
@MainActor public func replay<System: TestSystem>(json: [UInt8], codec: TraceCodec<System.Action>, specification: Specification<System.State, System.Action>, observationBudget: ObservationBudget = .default, makeSystem: @MainActor () async throws -> System) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action>

// Output/Documents.swift（既存のまま本体を書く）
extension ExplorationResult { public var counterexampleTrace: Trace<Action>? { get } }
extension Trace { @MainActor public init(document: TraceDocument, codec: TraceCodec<Action>) throws(TraceDecodingFailure) }

// 追加 1: Output/OutputPolicy.swift
extension OutputPolicy {
    /// The policy with every `nil` replaced by its effective value once the codec is known.
    /// `includeObservedStates` is the policy's answer; a state is written only if a `StateCodec`
    /// is also given.
    public func resolved(codecRedactsPayloads: Bool) -> OutputPolicy
}

// 追加 2: Output/ChoiceSequenceJSON.swift
extension ChoiceSequence {
    /// Decodes `statecheck.choices` v1 JSON (for example the `Replay choices:` line of an issue).
    /// Metadata that cannot be decoded (an unknown policy, a missing metadata field) is
    /// `choiceMetadataMismatch`; anything else that is not a valid sequence is `malformedDocument`.
    /// Known-but-unsupported metadata values (format, version, prng, drawMapping) decode here and
    /// are reported by `replay(choices:)`.
    public init(jsonBytes: [UInt8]) throws(TraceDecodingFailure)
}
```

### 3.2 内部（`Replay/ReplayRunner.swift`）

```swift
/// Runs one replay trial and turns its outcome into a `ReplayResult`.
@MainActor
func runReplay<System: TestSystem>(
    input: TrialPlan<System.State, System.Action>.Input,
    inputStepCount: Int,
    expectation: TraceExpectation?,
    specification: Specification<System.State, System.Action>,
    observationBudget: ObservationBudget,
    makeSystem: @MainActor () async throws -> System
) async -> ReplayResult<System.State, System.Action>

/// A replay that stopped before creating a system.
func invalidReplayResult<State, Action>(
    _ reason: InvalidTraceReason,
    inputStepCount: Int,
    specificationIDs: [SpecificationID]
) -> ReplayResult<State, Action>

/// DESIGN.md §5.4 "期待値との一致".
func matchExpectation(
    _ expectation: TraceExpectation,
    verdict: Verdict,
    sentStepCount: Int,
    inputStepCount: Int
) -> ExpectationMatch

/// Throws for problems in the setup, before any decoding (DESIGN.md §5.4: every entry throws these).
func validateReplayConfiguration<State, Action>(
    specification: Specification<State, Action>,
    actions: ActionGenerator<State, Action>?,
    observationBudget: ObservationBudget
) throws(ConfigurationError)

/// Stages 1–3 of DESIGN.md §5.4 for `replay(json:)`.
func decodeTraceDocument(fromJSON json: [UInt8]) -> Result<TraceDocument, InvalidTraceReason>

extension OutputPolicy {
    /// Names for `ResultDocument.omitted`, in the fixed order.
    func omittedItems(codecRedactsPayloads: Bool) -> [String]
}
```

## 4. 振る舞いの規則

### 4.1 構成の検査（3 つの入口で共通。何かを復号する前に行う）

順に調べ、最初に見つかったものを投げる。

1. `specification.firstDuplicateID` があれば `ConfigurationError.duplicateSpecificationID(id)`。
2. `actions` があれば（`replay(choices:)` だけ）`try actions.validate()`。
3. `observationBudget.wallClock < .zero` なら `ConfigurationError.invalidBudget("observationBudget.wallClock")`（作業中の PR-6 の `explore` と同じ文字列）。

### 4.2 `runReplay` と `ReplayResult` の作り方

1. `TrialPlan(input: input, maxSteps: inputStepCount, observationBudget: observationBudget, clock: .continuous(), deadline: nil)` で `runTrial` を呼ぶ。
2. `ReplayResult` の各フィールド:

| フィールド | 値 |
| --- | --- |
| `verdict` | `outcome.verdict` |
| `inputStepCount` | 引数の `inputStepCount` |
| `sentStepCount` | `outcome.sentStepCount` |
| `observedStepCount` | `outcome.end?.lastObservedStepCount ?? 0`（初期境界は数えないので、最後に観測した境界の手数がそのまま「ステップの後に観測した境界の数」になる） |
| `stopReason` | `verdict` から: `.passed` → `.completed`、`.violated` → `.violation`、`.notQuiescent` → `.notQuiescent`、`.systemError` → `.systemError`、`.invalidTrace` → `.invalidTrace`、`.incomplete(c)` で `c == .cancelled` → `.cancelled`、`c == .isolationNotConfirmed` → 全ステップを送り、最後のステップの後の境界まで観測していれば `.completed`、それより前なら `.cancelled`（全ステップを送って観測した後に `tearDown` が `.notConfirmed` を返した場合、判定は書き換えずにそのまま返す。それより前の取り消しでは、判定が `incomplete(isolationNotConfirmed)` でも停止理由は `.cancelled`。0 手では、初期境界を観測したかどうかを条件にする。作業中の PR-6 の `runTrial` は、違反などのない試行でこの判定を返す。判定は書き換えずにそのまま返す）。`c == .explorationTimeLimit` は `deadline == nil` なので起きない。起きたら `.cancelled` にし、§8 の見直し点として報告する |
| `expectation` | `expectation` が `nil`、または `verdict` が `.invalidTrace` なら `nil`。それ以外は `matchExpectation(...)` |
| `steps` | `outcome.steps` |
| `lastObservedState` | `outcome.lastObservedState` |
| `coverage` | `outcome.coverage` |
| `isTimingDependent` | `verdict` が `.notQuiescent(r)` で `r.isTimingDependent` のときだけ `true` |

### 4.3 `matchExpectation`

この順に調べ、最初に該当したものを返す。どれにも該当しなければ `.reproduced`。

1. `verdict.status != expectation.status` → `.notReproduced(.differentStatus)`
2. `verdict` が `.violated(id)` で `id != expectation.specificationID` → `.differentSpecification`
3. `verdict` が `.notQuiescent(r)` で `expectation.reasonCode != nil && expectation.reasonCode != r.code.rawValue` → `.differentReasonCode`。`.systemError(e)` で `expectation.reasonCode != nil && expectation.reasonCode != e.phase.rawValue` → `.differentReasonCode`
4. `sentStepCount != inputStepCount` → `.stoppedBeforeEnd`
5. `sentStepCount != expectation.stepCount` → `.differentStepCount`

「止まった手数」は、DESIGN §5.4 のどの場合も `sentStepCount` に等しい（違反・観測不能は止まった境界の手数 = 送った手数、`systemError(send)` は投げたステップの番号 + 1 = 送った手数、`passed` は全部送った手数）。5. はそれを使う。

### 4.4 `replay(_ trace:)`

1. §4.1（`actions` なし）。
2. `trace.steps` の中に `kind != .action` または `action == nil` のステップがあれば、最初のものについて `invalidReplayResult(InvalidTraceReason(code: .unknownStepKind, stepIndex: i), inputStepCount: trace.steps.count, ...)`（Phase 1 では起きない。防御）。
3. `runReplay(input: .trace(trace), inputStepCount: trace.steps.count, expectation: trace.expectation, ...)`。

（改訂注記。Phase 1 監査）現行の実装（`Sources/StateCheckCore/Replay/Replay.swift`）では、`kind != .action` のステップだけが `unknownStepKind` になり、`kind == .action` で `action == nil` のステップは `malformedDocument`（`stepIndex: i`）になる。

### 4.5 `replay(choices:)`

1. §4.1（`actions` あり）。
2. `let reason = ChoiceSource(strict: choices, generatorFingerprint: actions.fingerprint).invalidTraceReason`。`nil` でなければ `invalidReplayResult(reason, inputStepCount: choices.stepEnds.count, ...)`（システムを作らない。DESIGN §4.1 の「実行の前に検査する」）。
3. `runReplay(input: .generated(actions: actions, choices: .strict(choices)), inputStepCount: choices.stepEnds.count, expectation: nil, ...)`。

### 4.6 `replay(json:)` と `decodeTraceDocument`（DESIGN §5.4 の優先順位）

1. §4.1（`actions` なし）。
2. `decodeTraceDocument(fromJSON:)`:
   1. `StateCheckJSON.decode(TraceValue.self, from: json)` が失敗、または結果が `.object` でない → `malformedDocument`。
   2. `format` キーがない、または `.string` でない → `malformedDocument`。
   3. `format` が `TraceDocument.format` でも `ResultDocument.format` でもない → `unsupportedSchemaVersion`。
   4. `schemaVersion` キーがない、または `.int` でない → `malformedDocument`。`1` 以外 → `unsupportedSchemaVersion`。
   5. `format` が結果の文書なら: `trace` キーがない、または `.object` でない → `malformedDocument`。その中の `format` について 2.〜4. と同じ検査をし、`format` が `TraceDocument.format` でなければ `unsupportedSchemaVersion`。
   6. `TraceDocument` を復号する（トレースの文書なら `json` から。結果の文書なら `struct ResultTraceMember: Decodable { let trace: TraceDocument }` を `json` から復号して `.trace`）。失敗 → `malformedDocument`。
   7. ここまでの `InvalidTraceReason` は `stepIndex: nil`、`detail: nil`。
3. 失敗なら `invalidReplayResult(reason, inputStepCount: 0, ...)`。
4. `Trace(document:codec:)`。`TraceDecodingFailure` なら `invalidReplayResult(failure.reason, inputStepCount: document.steps.count, ...)`。
5. `runReplay(input: .trace(trace), inputStepCount: trace.steps.count, expectation: trace.expectation, ...)`。

（改訂注記。Phase 1 監査）現行の実装（`Sources/StateCheckCore/Replay/ReplayRunner.swift` の `decodeTraceDocument(fromJSON:)`）では、2. の冒頭の「文書全体を `TraceValue` として復号する」の代わりに、ヘッダー（`format`・`schemaVersion`、結果の文書なら `trace` キー）と必要なメンバーだけを先に読む。そのため、再生に関係しないメンバーの巨大な数値や非対応の値で失敗しない。

### 4.7 `Trace.init(document:codec:)`

前から順に調べ、最初の問題で `TraceDecodingFailure(reason:)` を投げる。

1. `document.format != TraceDocument.format` または `document.schemaVersion != 1` → `unsupportedSchemaVersion`（`stepIndex: nil`）。
2. 期待値の矛盾 → `malformedDocument`（`stepIndex: nil`）: `stepCount < 0`、`stepCount > steps.count`、`status == .violation && specificationID == nil`。
3. **すべてのステップの構造** を前から調べる → `malformedDocument`（`stepIndex: i`）: `kind == .action && name == nil`、`isRedacted && payload != nil`。
   - （PR-8b レビュー軽微 2 で追記）JSON の入口（`replay(json:)`）では、`isRedacted && payload != nil` のステップは PR-8a の `TraceDocument.Step` の復号が先に拒否するので、`malformedDocument` の `stepIndex` は `nil` になる。`stepIndex: i` が付くのは、メモリ上の `TraceDocument` を渡した場合だけ。
4. **すべてのステップの復号** を前から行う。ステップ `i` で:
   1. `kind != .action` → `unknownStepKind`
   2. `isRedacted` → `redactedPayload`
   3. `codec.decodeAction(EncodedAction(name: name!, payload: payload))`。`TraceDecodingFailure` が投げられたら、その `reason.code` で `stepIndex: i`、`detail: nil` にして投げ直す。ほかのエラーなら `actionDecodingFailed`（`stepIndex: i`、`detail: nil`）。
   4. 成功したら `TraceStep(action: action, kindName: nil)`（DESIGN の `TraceStep.kindName` のコメント「トレースから再生したときは nil」に従う）。
5. `Trace(steps: steps, expectation: document.expectation)`。

`detail` に `String(describing: error)` を入れない（ペイロードの秘密を含みうる）。

### 4.8 `ChoiceSequence.init(jsonBytes:)`

1. `TraceValue` として復号できない、または `.object` でない → `malformedDocument`。
2. `metadata` キーがない → `malformedDocument`。
3. `metadata` の値を `ChoiceMetadata` として復号する（`value.decode(as: ChoiceMetadata.self)`）。失敗 → `choiceMetadataMismatch`（PR-1 レビュー中程度 1、DESIGN §5.4 の 2026-12-05 の追記）。
4. 全体を `ChoiceSequence` として復号する（`StateCheckJSON.decode(ChoiceSequence.self, from:)`）。失敗 → `malformedDocument`。
5. どれも `stepIndex: nil`、`detail: nil`。

（改訂注記。Phase 1 監査）現行の実装（`Sources/StateCheckCore/Output/ChoiceSequenceJSON.swift`）では、1. の「全体を先に `TraceValue` として復号する」の代わりに、`metadata` の有無と復号可能性だけを検査する専用の struct で先に読み、その後に `ChoiceSequence` として復号する。既知の型で未対応の `metadata` の値（`format`・`version`・`prng`・`drawMapping`）はここでは復号でき、`replay(choices:)` が報告する。

### 4.9 `OutputPolicy.resolved` と `omittedItems`

```
mode                  = policy.mode ?? (codecRedactsPayloads ? .redacted : .full)
includeChoices        = policy.includeChoices        ?? (mode == .full)
includeFreeText       = policy.includeFreeText       ?? (mode == .full)
includeObservedStates = policy.includeObservedStates ?? (mode == .full)
includeErrorDescriptions, includeTimings はそのまま
```

`omittedItems` は、`resolved` の結果で `includeChoices == false` なら `"choices"`、`"originalChoices"`、`includeFreeText == false` なら `"freeText"`、`includeObservedStates == false` なら `"observed"` を、この順に並べる。項目が結果に実際にあるかどうかにはよらない（`passed` でも同じ）。

### 4.10 `counterexampleTrace`

| 判定 | 返すトレース |
| --- | --- |
| `.violated(id)` | `Trace(steps: counterexample.steps, expectation: TraceExpectation(status: .violation, specificationID: id, stepCount: counterexample.steps.count))` |
| `.notQuiescent(r)` | `Trace(steps: inconclusive.steps, expectation: TraceExpectation(status: .notQuiescent, reasonCode: r.code.rawValue, stepCount: inconclusive.steps.count))` |
| `.systemError(e)` で `e.phase` が `.send` / `.snapshot` / `.makeSystem` | `Trace(steps: inconclusive.steps, expectation: TraceExpectation(status: .systemError, reasonCode: e.phase.rawValue, stepCount: inconclusive.steps.count))` |
| `.systemError(e)` で `e.phase == .generate`、`.passed`、`.incomplete`、`.invalidTrace` | `nil`（生成の失敗は具体的トレースでは再現できない） |

`counterexample` / `inconclusive` が `nil` なら `nil`。

### 4.11 `DocumentWriter.result`

`let policy = result.configuration.output.resolved(codecRedactsPayloads: codec.redactsPayloads)`。`free(_ s: String?) = policy.includeFreeText! ? s : nil`。

| フィールド | 値 |
| --- | --- |
| `format` / `schemaVersion` | `ResultDocument.format` / `1` |
| `producer` | `ResultDocument.Producer.current` |
| `status` | `result.verdict.status` |
| `timingDependent` | `result.isTimingDependent` |
| `specification` | 違反なら `PrimaryViolation(id: ce.specificationID, kind: ce.kind, message: free(ce.violations.first?.message))`。ほかは `nil` |
| `violations` | 違反なら `ce.violations`（各 `message` を `free` に通す）。ほかは `[]` |
| `notQuiescent` | `.notQuiescent(r)` なら `NotQuiescentReason(code: r.code, detail: free(r.detail))` |
| `incomplete` | `.incomplete(r)` なら `r` |
| `systemError` | `.systemError(e)` なら `e` の `errorDescription` を `policy.includeErrorDescriptions ? e.errorDescription : nil` にしたもの |
| `invalidTrace` | `.invalidTrace(r)` なら `detail` を `free` に通したもの（探索の結果では起きない） |
| `exploration` | `seed: configuration.seed`、`runsConfigured: configuration.runs`、`runsExecuted`、`failingRunIndex: ce?.runIndex ?? inconclusive?.runIndex`、`runSeed: ce?.runSeed ?? inconclusive?.runSeed`、`maxSteps`、`observationBudgetMilliseconds`（`Duration` をミリ秒に。§4.12） |
| `originalStepCount` / `shrunkStepCount` / `shrink` | 違反なら `ce.originalStepCount` / `ce.steps.count` / `ce.shrink`。ほかは `nil` |
| `trace` | `counterexampleTrace` があれば `try DocumentWriter.trace(t, codec: codec)` |
| `choices` | `policy.includeChoices!` が真なら、違反は `ce.choices`、観測不能・システムエラーは `inconclusive.choices`。偽なら `nil` |
| `originalChoices` | `policy.includeChoices!` が真で違反なら `ce.originalChoices` |
| `observed` | `stateCodec` があり `policy.includeObservedStates!` が真のとき。違反: `before` = `ce.observation.before` を符号化したもの（`nil` ならキーなし）、`after` = `ce.observation.after`。観測不能・システムエラー: `inconclusive.lastObservedState` があれば `after` だけ。ほかは `nil` |
| `omitted` | `configuration.output.omittedItems(codecRedactsPayloads: codec.redactsPayloads)` |
| `coverage` | `result.coverage` |
| `timings` | `policy.includeTimings` が真で `result.timings` があれば、2 つの `Duration` をミリ秒に |

- `stateCodec.encodeState` が投げたら `TraceEncodingFailure(code: .codecThrew, stepIndex: nil)`。結果の `TraceValue` が `isFinite == false` なら `.nonFiniteNumber`（`stepIndex: nil`）。
- トレースの符号化の失敗（`TraceEncodingFailure`）はそのまま投げる。

### 4.12 `Duration` をミリ秒に

`let (seconds, attoseconds) = duration.components; return seconds * 1_000 + attoseconds / 1_000_000_000_000_000`（`Int64`。切り捨て）。

### 4.13 DeterminismProbe（`Sources/DeterminismProbe/main.swift`）

（改訂注記。Phase 1 監査）現行の `main.swift` は、このカードの Cart と SyncSearch に `ThrowingSystem` を加えた **3 つ**の結果文書を 1 行ずつ出す。codec は Cart と SyncSearch が `.codable`、ThrowingSystem が `codable(name:)`。CI のステップ（2 回の実行と `cmp`）はこのカードのとおり変わっていない。

```swift
import StateCheckCore
import StateCheckFixtures

// T4 (b): run twice in separate processes and compare stdout with `cmp`.
// Prints one result document per line, in this order. Output depends only on the fixed
// configurations below (no timings, no error descriptions).

let cart = try await explore(
    Cart.specification,
    actions: Cart.generator,
    configuration: ExplorationConfiguration(seed: 0, runs: 100, maxSteps: 30)
) {
    Cart.makeSystem(.removesFirstItem)
}
let search = try await explore(
    SyncSearch.specificationA(SyncSearchIndexedAction.self),
    actions: SyncSearch.indexedGenerator,
    configuration: ExplorationConfiguration(seed: 0, runs: 100, maxSteps: 30)
) {
    SyncSearch.makeIndexedSystem(.buggy)
}
for bytes in [
    try cart.document(codec: .codable).jsonBytes(),
    try search.document(codec: .codable).jsonBytes(),
] {
    print(String(decoding: bytes, as: UTF8.self))
}
```

- `main.swift` の最上位のコードは MainActor の上で動く（Swift 6）。上の `try await` はそのまま書ける。型の推論が通らなければ、`ExplorationResult<CartState, CartAction>` のように型を明示する（それ以外は変えない）。
- `Package.swift` の変更: `.executableTarget(name: "DeterminismProbe", dependencies: ["StateCheckCore", "StateCheckFixtures"]),`
- `ci.yml` の macOS ジョブの最後（`Run all tests` の後）に足すステップ:

```yaml
      - name: Determinism probe (T4 b)
        run: |
          xcrun swift build --product DeterminismProbe
          BIN="$(xcrun swift build --show-bin-path)/DeterminismProbe"
          "$BIN" > "$RUNNER_TEMP/probe-1.json"
          "$BIN" > "$RUNNER_TEMP/probe-2.json"
          cmp "$RUNNER_TEMP/probe-1.json" "$RUNNER_TEMP/probe-2.json"
          test -s "$RUNNER_TEMP/probe-1.json"
```

- `AcceptanceTests` の `DeterminismProbe` への依存（`Package.swift:27`）は **変えない**（PR-0-review 軽微 3。テストから実行ファイルを起動しないので、外すかどうかは PR-12 以降の判断に残す。README の見直し点）。

### 4.14 カードでの決定

| # | 決定 | 理由 |
| --- | --- | --- |
| D-8b-1 | 選択列の JSON の入口を `ChoiceSequence.init(jsonBytes:)` として公開で足す | DESIGN §5.4 は「選択列の JSON を受け取る入口（PR-8）」で `metadata` の復号エラーを写すとするが、3 つの `replay` に選択列の JSON を受け取るものはない。PR-9 の `Replay choices:` の行を読む手段にもなる |
| D-8b-2 | `OutputPolicy.resolved(codecRedactsPayloads:)` を公開で足す | PR-9（別モジュール）が、文面に選択列や自由文を載せてよいかを、Core と同じ規則で決める必要がある |
| D-8b-3 | `omitted` は方針で省いた項目を、結果に実際にあるかどうかによらず固定の順に並べる | 判定によって `omitted` が変わらず、利用者が方針を読み取りやすい |
| D-8b-4 | 構成の検査（`ConfigurationError`）は、文書の復号より前に行う | DESIGN §5.4「`ConfigurationError` だけはどの入口でも投げる」。復号できない文書でも、設定の誤りを先に知らせる |
| D-8b-5 | 復号の段階で失敗した `invalidTrace` の結果は、`expectation == nil`、`inputStepCount` は分かれば文書のステップ数、分からなければ 0 | 期待値を読めた保証がない。T12 の「`sentStepCount == 0`」を満たす |
| D-8b-6 | `observedStepCount` は `TrialEnd.lastObservedStepCount` から作る | `TrialOutcome` に観測数のフィールドがない。境界は手数の順にしか観測されないので等しい |
| D-8b-7 | `counterexampleTrace` は `systemError(generate)` では `nil` | 具体的トレースには生成がないので、その結果を再現できない |
| D-8b-8 | `TraceStep.kindName` は、トレースから復号したステップでは `nil` | `Trace.swift` の既存のドキュメントコメントに従う |
| D-8b-9 | `ConfigurationError.invalidBudget` の文字列は `"observationBudget.wallClock"` | 作業中の PR-6 の `explore` の検査と同じ文字列。PR-6 のマージ版で変わっていたら、PR-6 に合わせる（§8 の見直し点） |
| D-8b-11 | 再生で `tearDown` が `.notConfirmed` を返し、試行の判定が `passed` または `incomplete` だったとき（`runTrial` が判定を `incomplete(isolationNotConfirmed)` にする場合。`violated` / `systemError` などはそのまま返り、停止理由もその判定に従う）は、`runTrial` の判定（`incomplete(isolationNotConfirmed)`）をそのまま返し、`stopReason` は `.completed`。ただし `.completed` になるのは、全ステップを送って最後のステップの後の境界まで観測したときだけ。それより前なら `stopReason` は `.cancelled`（判定は常に `incomplete(isolationNotConfirmed)` のまま） | 再生には次の試行がないが、隔離を確認できなかったことを利用者に知らせる手段は判定しかない。全ステップは送って観測しているので、停止理由は `completed`。それより前の取り消しでは、判定が `incomplete(isolationNotConfirmed)` でも停止理由は `.cancelled`。0 手では初期境界の観測を条件にする |
| D-8b-10 | 別プロセスでの比較はテストではなく CI のステップと手元のコマンドで行う | `swift test` の中から `swift run` を呼ぶとビルドのロックで止まりうる。テストから実行ファイルの場所を探す方法はプラットフォームごとに違う（PR-0-review 軽微 3） |

（PR-8b レビュー軽微 5 で追記）結果の文書の再生では、`trace` 以外の既知のフィールド（`status` など）の型を調べない。DESIGN §5.4 の「必須フィールドの欠落」は、結果の文書では `trace` にだけ適用する（テスト 2 が `"status": false` を受け付けることを固定している）。

## 5. テスト（`Tests/StateCheckCoreTests/TraceTests.swift`）

```swift
import Foundation
import StateCheckFixtures
import Testing
@testable import StateCheckCore

@MainActor
struct TraceTests { ... }
```

共通の補助（テストファイルの中に書く）:

```swift
let cartCodec = TraceCodec<CartAction>.codable
let throwingCodec = TraceCodec<ThrowingAction>.codable(name: { $0.rawValue })
func bytes(_ s: String) -> [UInt8] { Array(s.utf8) }
func cartTraceJSON(steps: String, expectation: String? = nil) -> [UInt8]
// → {"expectation":<expectation>,"format":"statecheck.trace","schemaVersion":1,"steps":[<steps>]}（expectation が nil ならキーなし）
let addA = #"{"kind":"action","name":"add","payload":{"id":"A"}}"#
let addB = #"{"kind":"action","name":"add","payload":{"id":"B"}}"#
let addC = #"{"kind":"action","name":"add","payload":{"id":"C"}}"#
let decA = #"{"kind":"action","name":"decrement","payload":{"id":"A"}}"#
func cartChoices(_ values: [UInt64], _ stepEnds: [Int], fingerprint: String = Cart.generator.fingerprint) -> ChoiceSequence
```

縮小後の手数や選択列の具体的な値は、PR-7 の実装で変わるので固定しない。

| # | テスト名 | 入力 | 期待値 | T |
| --- | --- | --- | --- | --- |
| 1 | `savedTraceReplaysWithoutSeed` | `explore(Cart.specification, actions: Cart.generator, configuration: .init(seed: 0))` を `.removesFirstItem` で。`result.document(codec: cartCodec).trace!.jsonBytes()` を `replay(json:codec:specification:)` で同じ版に | 探索は `.violated(Cart.removeDeletesOnlyTargetID)`。再生は同じ判定、`expectation == .reproduced`、`sentStepCount == inputStepCount == trace.steps.count`、`stopReason == .violation` | T5 |
| 2 | `savedResultDocumentReplays` | 1 と同じ探索の `document(codec:).jsonBytes()`（結果の文書）を `replay(json:)` | 1 と同じ | T5 |
| 3 | `fixedVersionDoesNotReproduce` | 1 のトレースのバイト列を `.fixed` で再生 | `verdict == .passed`、`stopReason == .completed`、`expectation == .notReproduced(.differentStatus)` | T5 |
| 4 | `malformedAndUnsupportedDocuments` | 次の各 JSON を `replay(json:)`（`.fixed`）: `{`、`{"schemaVersion":1,"steps":[]}`、`{"format":"statecheck.trace","schemaVersion":2,"steps":[]}`、`{"format":"other","schemaVersion":1}`、`{"format":"statecheck.trace","steps":[]}`、`{"format":"statecheck.result","schemaVersion":1}` | 順に `malformedDocument`、`malformedDocument`、`unsupportedSchemaVersion`、`unsupportedSchemaVersion`、`malformedDocument`、`malformedDocument`。すべて `sentStepCount == 0`、`stopReason == .invalidTrace`、`expectation == nil` | T12 |
| 5 | `inconsistentExpectationIsMalformed` | `cartTraceJSON(steps: "", expectation: #"{"status":"violation","stepCount":0}"#)`、`cartTraceJSON(steps: "", expectation: #"{"status":"passed","stepCount":1}"#)`、`cartTraceJSON(steps: #"{"kind":"action","name":"add","redacted":true,"payload":{}}"#)` | 3 つとも `malformedDocument` | T12 |
| 6 | `firstFailingStepWinsAndNothingIsSent` | steps = `addA, {"kind":"event.future"}, {"kind":"action","name":"checkout","payload":{}}` | `unknownStepKind`、`stepIndex == 1`、`sentStepCount == 0`、`inputStepCount == 3` | T12 |
| 7 | `laterBrokenStepStopsBeforeSending` | steps = `addA, addB, {"kind":"action","name":"add","redacted":true}` | `redactedPayload`、`stepIndex == 2`、`sentStepCount == 0` | T12 |
| 8 | `unknownNameAndUndecodablePayload` | steps = `{"kind":"action","name":"checkout","payload":{}}`、別の入力で steps = `{"kind":"action","name":"add","payload":{"id":1}}` | `unknownActionName`（`stepIndex == 0`）、`actionDecodingFailed`（`stepIndex == 0`） | T12 |
| 9 | `stoppedBeforeEnd` | `.allowsZeroQuantity`。steps = `addA, addB, addC, decA, addB`、expectation = `{"specificationID":"cart.positive-quantity","status":"violation","stepCount":4}` | `inputStepCount == 5`、`sentStepCount == 4`、`observedStepCount == 4`、`stopReason == .violation`、`expectation == .notReproduced(.stoppedBeforeEnd)` | T12 |
| 10 | `initialStateViolation` | `.invalidInitialState`。(a) steps 空、expectation `{"specificationID":"cart.positive-quantity","status":"violation","stepCount":0}`。(b) steps = `addB`、同じ expectation | (a) `sentStepCount == 0`、`observedStepCount == 0`、`stopReason == .violation`、`.reproduced`。(b) `.notReproduced(.stoppedBeforeEnd)` | T12 |
| 11 | `differentSpecificationAndStepCount` | `.allowsZeroQuantity`、steps = `addA, decA`。(a) expectation の ID を `cart.remove-deletes-only-target`、`stepCount: 2`。(b) ID は `cart.positive-quantity`、`stepCount: 1` | (a) `.differentSpecification`。(b) `.differentStepCount` | T12 |
| 12 | `systemErrorReplay` | `ThrowingSystem()`、`throwingCodec`、`ThrowingSystem` 用の仕様（`Specification<ThrowingState, ThrowingAction> { Invariant("throwing.non-negative") { $0.value >= 0 } }`）。steps = `{"kind":"action","name":"increment","payload":"increment"}`, `{"kind":"action","name":"explode","payload":"explode"}`、expectation `{"reasonCode":"send","status":"systemError","stepCount":2}` | `verdict` が `.systemError`（`phase == .send`、`stepIndex == 1`）、`sentStepCount == 2`、`observedStepCount == 1`、`stopReason == .systemError`、`.reproduced` | T12 |
| 13 | `choiceBoundaryAndExhaustion` | `replay(choices:)` に Cart で `cartChoices([0], [2])`、`cartChoices([0], [1])` | 前者 `choiceBoundaryMismatch`（`sentStepCount == 0`、`inputStepCount == 1`）、後者 `choicesExhausted`（`stepIndex == 0`） | T12 |
| 14 | `choiceOutOfRangeAndRejected` | `cartChoices([0, 5], [2])`、`cartChoices([7, 0], [2])`、`cartChoices([1, 0], [2])` | `choiceOutOfRange`（`stepIndex == 0`）、`choiceOutOfRange`、`choiceRejected`（`stepIndex == 0`。空のカートで `decrement`） | T12 |
| 15 | `choiceGeneratorAndMetadataMismatch` | (a) `cartChoices([0, 0], [2], fingerprint: "gen/1;1:2;3:add")`。(b) `ChoiceSequence(jsonBytes:)` に、PR-8a のテスト 9 の JSON の `"outOfRangePolicy":"clampAndNormalize"` を `"wrap"` にしたもの。(c) 同じ JSON の `"prng":"splitmix64/1"` を `"xorshift/1"` にしたものを復号して `replay(choices:)`。(d) `{"values":["0"],"stepEnds":[1]}`。(e) `{"metadata":{…正しいもの…},"stepEnds":[1],"values":[0]}` | (a) `generatorMismatch`（`stepIndex == nil`）。(b) 投げる、`reason.code == .choiceMetadataMismatch`。(c) 復号は成功、再生は `choiceMetadataMismatch`。(d)(e) 投げる、`malformedDocument` | T12 |
| 16 | `validChoicesReplay` | `.allowsZeroQuantity`、`cartChoices([0, 0, 1, 0], [2, 4])` | `.violated(Cart.positiveQuantityID)`、`sentStepCount == 2`、`observedStepCount == 2`、`stopReason == .violation`、`expectation == nil`、`steps.map(\.action) == [.add(id: "A"), .decrement(id: "A")]` | T12、T14 |
| 17 | `counterexampleChoicesReproduceTheTrial` | `explore` を `.allowsZeroQuantity`、seed 0 で。`counterexample.choices` と `originalChoices` をそれぞれ `replay(choices:)` | どちらも `.violated(Cart.positiveQuantityID)`。`choices` の再生の `steps.map(\.action)` が `counterexample.steps.map(\.action)` と等しい | T4 |
| 18 | `configurationErrorsAreThrownFirst` | 仕様 ID が重複した仕様（`Invariant("dup") { _ in true }` を 2 つ）で、壊れた JSON `{` を `replay(json:)`。`ObservationBudget(wallClock: .seconds(-1))` で `replay(trace)` | 前者は `ConfigurationError.duplicateSpecificationID("dup")` を投げる。後者は `.invalidBudget("observationBudget.wallClock")` | — |
| 19 | `resolvedPolicy` | `OutputPolicy().resolved(codecRedactsPayloads: false)`、`(true)`、`OutputPolicy(mode: .full).resolved(codecRedactsPayloads: true)`、`OutputPolicy(includeChoices: false).resolved(codecRedactsPayloads: false)` | 1: `.full`・3 つの include が `true`。2: `.redacted`・3 つとも `false`。3: `.full`・`true`。4: `includeChoices == false`、ほかは `true` | T20 |
| 20 | `omittedItems` | `OutputPolicy().omittedItems(codecRedactsPayloads: true)`、`(false)` | `["choices", "originalChoices", "freeText", "observed"]`、`[]` | T20 |
| 21 | `violationDocument` | テスト 17 の探索の `document(codec: cartCodec)` | `status == .violation`、`specification?.id == Cart.positiveQuantityID`、`violations.first?.specificationID == Cart.positiveQuantityID`、`originalStepCount == ce.originalStepCount`、`shrunkStepCount == ce.steps.count`、`trace?.expectation == TraceExpectation(status: .violation, specificationID: Cart.positiveQuantityID, stepCount: ce.steps.count)`、`choices == ce.choices`、`originalChoices == ce.originalChoices`、`exploration.seed == 0`、`exploration.runsConfigured == 100`、`producer == .current`、`omitted == []`、`timings == nil` | — |
| 22 | `passedDocument` | `.fixed` の探索の文書 | `status == .passed`、`specification == nil`、`violations == []`、`trace == nil`、`choices == nil`、`shrink == nil`、`exploration.failingRunIndex == nil` | — |
| 23 | `systemErrorDocument` | `ThrowingSystem` と `ThrowingSystem.generator`、テスト 12 の仕様、`throwingCodec`。既定の方針と、`OutputPolicy(includeErrorDescriptions: true)` の 2 回 | 1 回目: `status == .systemError`、`systemError?.phase == .send`、`systemError?.errorDescription == nil`、`trace?.expectation?.reasonCode == "send"`、`trace?.expectation?.stepCount == trace?.steps.count`。2 回目: `errorDescription == String(describing: ThrowingError.rejected(stepIndex: s))`（`s` は `systemError.stepIndex`） | — |
| 24 | `observedStatesNeedCodecAndPolicy` | テスト 17 の探索で `document(codec: cartCodec, stateCodec: .encodable)`。同じ結果の `configuration.output = OutputPolicy(mode: .redacted)` にしたものでも | 1 回目: `observed?.after` が `ce.observation.after` を `.encodable` で符号化したものと等しい。2 回目: `observed == nil`、`choices == nil`、`omitted == ["choices", "originalChoices", "freeText", "observed"]` | T20 |
| 25 | `redactedOutputHasNoSecrets` | `Secrets` を `Secrets.generator`、`Secrets.specification`、`Secrets.makeSystem()` で探索（seed 0）。codec は `TraceCodec<SecretsAction>.codable.redacting { if case .reveal = $0 { false } else { true } }`、`stateCodec: .encodable` を渡す。結果の文書の `jsonBytes()` と、`counterexampleTrace!.document(codec:).jsonBytes()` | 探索は `.violated(Secrets.passwordNotInNotesID)`。2 つのバイト列のどちらにも `Secrets.secretMarkers` のどれも現れない。どちらにも `"choices":` と `"originalChoices":` と `"observed":` と `"message":` の部分文字列がない | T20 |
| 26 | `fullOutputShowsSecretsAsControl` | 25 と同じ探索で codec を `.codable`（秘匿なし）、`stateCodec: .encodable` | 結果の文書のバイト列に、`Secrets.secretMarkers` の少なくとも 1 つが現れ、`"choices":` がある（対照） | T20 |
| 27 | `secretFreeTextAndErrorsAreRedacted` | テストの中に定義する 2 つのシステム: (a) `awaitBoundary` / `currentBoundary` が `.notQuiescent(NotQuiescentReason(code: .observerCancelled, detail: "detail-SECRET"))` を返す `@MainActor final class` の `TestSystem`（`State = Int`、`Action = Int`、`send` は何もしない、`snapshot` は `0`、`tearDown` は `.isolated`）。(b) `send` で `struct SecretError: Error { let text = "error-SECRET" }` を投げる `SynchronousTestSystem`。どちらも `ActionGenerator { ActionKind("tick", action: 1) }`、`ExplorationConfiguration(runs: 1, observationBudget: ObservationBudget(wallClock: .milliseconds(10)), output: OutputPolicy(mode: .redacted))`、codec は `TraceCodec<Int>.codable(name: { _ in "tick" })` | (a) は `.notQuiescent`（理由コードは PR-6 の扱いによるので固定しない）、(b) は `.systemError`。どちらの結果の文書のバイト列にも `SECRET` がない（`SecretError` は大文字の `SECRET` を含まない） | T20 |
| 28 | `documentBytesAreDeterministicInProcess` | 同じ設定（`SyncSearch` の添字版のバグ版、仕様 A、seed 0）で `explore` を 2 回 | 2 つの `document(codec: .codable).jsonBytes()` が等しい | T4 |

## 6. 完了条件と検証コマンド

```sh
xcrun swift build --build-tests > "$TMPDIR/pr8b-build.log" 2>&1
xcrun swift test --filter TraceTests
xcrun swift test --filter TraceWireTests
xcrun swift test
xcrun swift build --product DeterminismProbe
"$(xcrun swift build --show-bin-path)/DeterminismProbe" > "$TMPDIR/probe-1.json"
"$(xcrun swift build --show-bin-path)/DeterminismProbe" > "$TMPDIR/probe-2.json"
cmp "$TMPDIR/probe-1.json" "$TMPDIR/probe-2.json"
```

- ビルドのログに `warning:` と `error:` が 0 行。
- `--filter TraceTests` が 28 件すべて合格。全テストが合格。
- `cmp` が何も出さず終了コード 0。`$TMPDIR/probe-1.json` が 2 行で、各行が `{"coverage":` で始まる（キーの順序の規則で先頭が変わる場合は、2 行とも同じ先頭であればよい）。
- サンドボックスの中で SwiftPM が失敗する場合は DESIGN §3.0 のオプションを足す。PATH の swiftly 6.3.3 は使わない（`xcrun swift --version` が 6.4.2）。

## 7. 実装者への注意

- すべての `replay` と `DocumentWriter` は `@MainActor`。`makeSystem` は非 escaping の `@MainActor () async throws -> System` のまま `runTrial` に渡す（escaping にしない）。
- 型付きの throws: `replay` は `throws(ConfigurationError)`。`validateReplayConfiguration` の中の `actions.validate()` は同じ型を投げるのでそのまま `try` できる。`Trace.init(document:codec:)` の中で codec の型のないエラーを受けるときは `do { ... } catch let failure as TraceDecodingFailure { ... } catch { ... }`。
- `ReplayResult` / `ExplorationResult` の初期化子は internal で、同じモジュールから使える。新しい公開の初期化子を足さない。
- 公開 API の追加は §3.1 の 2 つだけ。既存の公開シグネチャを変えない。
- 秘密を `detail` に入れない（§4.7）。エラーの説明文は `includeErrorDescriptions` のときだけ。
- テストで実時間の `sleep` を使わない（テスト 27 のシステムはすぐに観測不能を返す）。
- `runTrial` の振る舞いが §8 の前提と違ったら、PR-6 のファイルは直さず、差分を PR の説明に書いて報告する。
- `git commit` しない。

## 8. PR-6 の完了後に見直す前提

このカードは、`runTrial`（PR-6）が次のようにふるまうと仮定している。PR-6 のマージ後、実装の前に読んで確かめる。違っていたら、このカードのどこを直すかをオーケストレーターに報告する。

1. `TrialPlan.input == .trace(t)` で `maxSteps == t.steps.count` のとき、全ステップを送って違反がなければ `verdict == .passed`。
2. `.strict(choices)` で、実行中の読み取りの問題は `verdict == .invalidTrace(reason)`（`ChoiceSource.strictReplayReason(for:)` の値）になり、そこまでに送った手数が `sentStepCount` に入る。生成器の失敗（`.generatorFailure`）は `systemError(phase: .generate)`。
3. 違反・システムエラー・観測不能・`invalidTrace` のない試行で `tearDown` が `.notConfirmed` を返すと、`verdict == .incomplete(.isolationNotConfirmed)`、`stop == .isolationNotConfirmed`（作業中の PR-6 の `TrialRunner.swift` でこの形を確認した。D-8b-11 の前提）。`isolationTracker` を渡さなければ、インスタンスの再利用の検出はしない。期限（`deadline == nil`）では止まらない。
4. `outcome.end?.lastObservedStepCount` が、最後に観測した境界の手数（初期境界なら 0、観測できなければ `nil`）になっている。
5. `send` が投げたステップは `steps` に入り、`sentStepCount` に数えられる（`InconclusiveTrial.steps` も同じ）。
6. `ConfigurationError.invalidBudget` に使う文字列（D-8b-9。作業中の版は `"observationBudget.wallClock"`）。
7. `SystemErrorInfo.errorDescription` は、作業中の PR-6 では `includeErrorDescriptions` のときだけ埋まる（`runTrial` の引数。既定 `false`）。`replay` は `runTrial` にこの引数を渡さない（既定のまま）。テスト 23 の 2 回目は `explore` の設定で有効にするので成り立つ。
8. 作業中の PR-6 の `runTrial` は `isolationTracker:` と `includeErrorDescriptions:` の引数（既定値つき）を足している。`replay` は `runTrial(plan:specification:makeSystem:)` の形で呼ぶ。マージ版で既定値がなくなっていたら、`nil` と `false` を渡す。
