# PR-9 — Swift Testing 連携

- 想定実装者: Claude Sonnet
- 推奨レビュー担当: Codex（作成者と別のモデル）
- 推定規模: ソース 約 250 行、テスト 約 500 行。M
- 根拠: DESIGN.md §5.3（出力方針）、§7（改訂 2 の `Replay choices:` の行を含む）、§8.2 の T1–T3（Testing 経由）・T16・T20、§9.2 の PR-9。PR-0-review.md の PR-9 への申し送り

## 1. 目的と依存

探索の最終結果を、Swift Testing の issue **1 件** にする補助（`expectNoViolations`、`expectViolation(of:)`、`issueReport(codec:)`、`recordIssue`）を実装する。issue の文面は純粋関数で作り、単体テストで検査できるようにする。

- 依存: **PR-6**（`explore`）、**PR-8a・PR-8b**（`document(codec:)`、`jsonBytes()`、`OutputPolicy.resolved(codecRedactsPayloads:)`、`ChoiceSequence.init(jsonBytes:)`、`replay(choices:)`）。
- PR-7（縮小）の完了は前提にしない。縮小後の手数を固定するテストは書かない。`originalNotReproduced` の文面のテストは、合成した結果で行う。

## 2. 所有ファイル

作る・変える:

| ファイル | 内容 |
| --- | --- |
| `Sources/StateCheckTesting/StateCheckTesting.swift` | 4 つの公開関数の本体 |
| `Sources/StateCheckTesting/IssueText.swift`（新規） | 文面を作る内部の関数 |
| `Tests/StateCheckTestingTests/StateCheckTestingTests.swift` | 置き換え（スイート `StateCheckTestingTests`） |
| `Tests/StateCheckTestingTests/IssueTextTests.swift`（新規） | 文面の単体テスト（スイート `IssueTextTests`） |
| `Tests/StateCheckTestingTests/AttachmentSmokeTests.swift`（新規） | 添付の実ファイルの確認用（スイート `AttachmentSmokeTests`） |

触ってはいけない: `Sources/StateCheckCore/` のすべて、`Sources/StateCheckFixtures/`、`Package.swift`、`.github/`、ほかのテストターゲット。Core に足りない API があったら、足さずに報告する。

## 3. シグネチャ

公開（PR-0 で固定済み。1 文字も変えない）:

```swift
@MainActor @discardableResult
public func expectNoViolations<System: TestSystem>(_ specification: Specification<System.State, System.Action>, actions: ActionGenerator<System.State, System.Action>, configuration: ExplorationConfiguration = .init(), codec: TraceCodec<System.Action>? = nil, sourceLocation: SourceLocation = #_sourceLocation, makeSystem: @MainActor () async throws -> System) async -> ExplorationResult<System.State, System.Action>?

@MainActor @discardableResult
public func expectViolation<System: TestSystem>(of id: SpecificationID, _ specification: Specification<System.State, System.Action>, actions: ActionGenerator<System.State, System.Action>, configuration: ExplorationConfiguration = .init(), codec: TraceCodec<System.Action>? = nil, sourceLocation: SourceLocation = #_sourceLocation, makeSystem: @MainActor () async throws -> System) async -> ExplorationResult<System.State, System.Action>?

public struct IssueReport: Sendable, Hashable { public var comment: String; public var attachment: [UInt8]?; public var attachmentFailure: TraceEncodingFailure? }

extension ExplorationResult {
    @MainActor public func issueReport(codec: TraceCodec<Action>? = nil) -> IssueReport?
    @MainActor public func recordIssue(codec: TraceCodec<Action>? = nil, sourceLocation: SourceLocation = #_sourceLocation)
}
```

内部（`IssueText.swift`）:

```swift
/// Upper bound on the number of choice values shown in the `Replay choices:` line (provisional).
let replayChoicesLineLimit = 256

/// Builds the report for any verdict, including `.passed` (used by `expectViolation`).
@MainActor
func makeIssueReport<State, Action>(
    for result: ExplorationResult<State, Action>,
    codec: TraceCodec<Action>?,
    headline: String
) -> IssueReport

/// The first line's text after "StateCheck: " for the default report.
func defaultHeadline<State, Action>(for result: ExplorationResult<State, Action>) -> String

/// "passed", "a violation of \"<id>\"", "notQuiescent (<code>)", ...
func verdictDescription(_ verdict: Verdict) -> String

func configurationErrorComment(_ error: ConfigurationError) -> String
```

## 4. 振る舞いの規則

### 4.1 関数の流れ

```swift
// expectNoViolations
let result: ExplorationResult<System.State, System.Action>
do throws(ConfigurationError) {
    result = try await explore(specification, actions: actions, configuration: configuration, makeSystem: makeSystem)
} catch {
    Issue.record(Comment(rawValue: configurationErrorComment(error)), sourceLocation: sourceLocation)
    return nil
}
result.recordIssue(codec: codec, sourceLocation: sourceLocation)
return result
```

- `expectViolation(of:)`: 探索までは同じ。`result.verdict == .violated(id)` なら issue を記録せずに `result` を返す。それ以外なら `makeIssueReport(for: result, codec: codec, headline: "Expected a violation of \"\(id)\", but the verdict was \(verdictDescription(result.verdict)).")` を記録して（記録の仕方は `recordIssue` と同じ）、`result` を返す。
- `issueReport(codec:)`: `verdict == .passed` なら `nil`。それ以外は `makeIssueReport(for: self, codec: codec, headline: defaultHeadline(for: self))`。
- `recordIssue`: `guard let report = issueReport(codec: codec) else { return }`。`Issue.record(Comment(rawValue: report.comment), sourceLocation: sourceLocation)`。`report.attachment` があれば `Attachment.record(bytes, named: "statecheck-result.json", sourceLocation: sourceLocation)`。**`Issue.record` はちょうど 1 回。**
- `Issue.record` と `Attachment.record` は、呼び出し元のテストのタスクの中で（`await` を挟まずに）呼ぶ。新しい `Task` を作らない（DESIGN §7.3）。

### 4.2 添付

`codec` があるときだけ作る。

```swift
var attachment: [UInt8]? = nil
var failure: TraceEncodingFailure? = nil
if let codec {
    do throws(TraceEncodingFailure) {
        attachment = try result.document(codec: codec).jsonBytes()
    } catch {
        failure = error
    }
}
```

`stateCodec` は渡さない（Phase 1 の公開 API に `stateCodec` の引数がないため）。

### 4.3 文面（`comment`）

行を `"\n"` でつなぐ。最後に改行を付けない。行は次の順で、条件を満たすものだけを出す。`policy = result.configuration.output.resolved(codecRedactsPayloads: codec?.redactsPayloads ?? false)`、`ce = result.counterexample`、`inc = result.inconclusive`。

| # | 条件 | 行（`<…>` を値に置き換える。それ以外は文字どおり） |
| --- | --- | --- |
| 1 | 常に | `StateCheck: <headline>` |
| 2 | 常に | `Status: <verdict.status.rawValue>` |
| 3 | 常に | `Seed: <configuration.seed>; runs executed: <runsExecuted> of <configuration.runs>` |
| 4 | `ce` か `inc` がある | `Failing run: <runIndex> (run seed <runSeed>; diagnostic only, it does not reproduce the run)` |
| 5a | `ce` がある | `Steps: <ce.originalStepCount> -> <ce.steps.count> after shrinking (<ce.shrink.candidatesTried> candidates tried, stopped by <ce.shrink.stoppedBy.rawValue>)` |
| 5b | `ce` がなく `inc` がある | `Steps: <inc.steps.count> before the failure` |
| 6 | 常に | `isTimingDependent` が偽なら `Timing dependent: no`。真なら `Timing dependent: yes (wall-clock time affected this result; a larger observation budget or time limit may change it)` |
| 7a | `policy.includeFreeText!` が真で、`ce?.violations.first?.message` が非 `nil` | `Message: <message>` |
| 7b | `policy.includeFreeText!` が真で、判定が `.notQuiescent(r)` で `r.detail` が非 `nil` | `Detail: <detail>` |
| 8a | 判定が `.systemError(e)` | `Error type: <e.errorType>` |
| 8b | 判定が `.systemError(e)` で、`policy.includeErrorDescriptions` が真で `e.errorDescription` が非 `nil` | `Error description: <errorDescription>` |
| 9 | `ce` があり `ce.violations.count > 1` | `Also violated at the same boundary: <2 番目以降の ID を ", " でつなぐ>` |
| 10 | `ce` があり、`ce.shrink.rejections["originalNotReproduced", default: 0] > 0` か `ce.shrink.rejections["originalChanged", default: 0] > 0` | `The original counterexample did not reproduce on a fresh system (or its primary violation changed), so it was not shrunk. Check that the system, its dependencies, the generators and the specification are deterministic.` |
| 11a | 選択列 `c` があり（違反は `ce.choices`、`.notQuiescent` / `.systemError` は `inc.choices`）、`policy.includeChoices!` が真で、`c.values.count <= 256` | `Replay choices: <String(decoding: c.jsonBytes(), as: UTF8.self)>` |
| 11b | 11a と同じだが `c.values.count > 256` | `The choice sequence has <c.values.count> values (more than 256), so it is not shown here; use "choices" in the result JSON attachment.` |
| 12 | `failure` が非 `nil` | `The result JSON attachment could not be created (<failure.code.rawValue>)` に、`failure.stepIndex` があれば `, step index <n>` を足し、最後に `.` |

`defaultHeadline`:

| 判定 | 見出し |
| --- | --- |
| `.violated(id)` で `ce` がある | `Specification "<id>" (<ce.kind.rawValue>) was violated.` |
| `.violated(id)` で `ce` がない | `Specification "<id>" was violated.` |
| `.notQuiescent(r)` | `A boundary could not be observed (<r.code.rawValue>).` |
| `.systemError(e)` | `The system under test failed during <e.phase.rawValue>` に、`e.stepIndex` があれば ` at step index <n>` を足し、最後に `.` |
| `.incomplete(r)` | `The exploration stopped before finishing (<r.code.rawValue>).` |
| `.invalidTrace(r)` | `The input could not be replayed (<r.code.rawValue>).` |
| `.passed` | `All runs passed.`（`issueReport` は使わない。`makeIssueReport` に渡されたときのため） |

`verdictDescription`: `.passed` → `passed`、`.violated(id)` → `a violation of "<id>"`、`.notQuiescent(r)` → `notQuiescent (<code>)`、`.systemError(e)` → `systemError (<phase>)`、`.incomplete(r)` → `incomplete (<code>)`、`.invalidTrace(r)` → `invalidTrace (<code>)`。

`configurationErrorComment(error)` → `StateCheck: invalid configuration: \(error)`（`String(describing:)` の既定の表記）。

### 4.4 カードでの決定

| # | 決定 | 理由 |
| --- | --- | --- |
| D-9-1 | 文面の各行の文字列を §4.3 の表で固定する | 単体テストで完全一致を検査でき、出力方針の検査（T20）が行単位で書ける |
| D-9-2 | 選択列が長すぎるときの文は `Replay choices: ` で始めない | T16「257 個以上なら行がない」を、接頭辞の有無だけで判定できる |
| D-9-3 | `Error type:` は `.redacted` でも出す | 型名はコードの識別子で、§5.3 の表で値ではない扱い。説明文（`errorDescription`）は `includeErrorDescriptions` のときだけ |
| D-9-4 | `expectViolation(of:)` の不一致の issue にも、通常と同じ本文と添付を付ける（見出しだけ変える） | 期待と違った結果の調査に、同じ情報が要る。`passed` でも coverage を見られるよう添付を付ける |
| D-9-5 | 添付の名前は `statecheck-result.json` | スケッチ（`Spikes/Phase1APISketch/Sources/StateCheckTesting/StateCheckTesting.swift`）と同じ |
| D-9-6 | 添付の実ファイルの確認は、自動テストではなく手元のコマンド（§6）で行い、結果を PR の説明に書く | DESIGN T16 の「子プロセスの `swift test`」は、テストの中から実行するとビルドのロックで止まりうる。`swift test --attachments-path` は Swift 6.4.2 にあることを確かめた（`xcrun swift test --help`。「既存のディレクトリでなければならない」とある） |

## 5. テスト

共通: すべてのスイートは `@MainActor struct`。

```swift
import Foundation
import StateCheckFixtures
import StateCheckTesting
import Testing
@testable import StateCheckCore
```

issue を数える補助（`StateCheckTestingTests.swift` に置く）:

```swift
final class IssueLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Issue] = []
    func append(_ issue: Issue) { lock.lock(); recorded.append(issue); lock.unlock() }
    var issues: [Issue] { lock.lock(); defer { lock.unlock() }; return recorded }
}
// 使い方:
// let log = IssueLog()
// await withKnownIssue { ...対象の呼び出し... } matching: { issue in log.append(issue); return true }
// #expect(log.issues.count == 1)
```

合成した結果を作る補助（`IssueTextTests.swift` に置く。`@testable import StateCheckCore` で internal の初期化子を使う）:

```swift
func syntheticViolation(
    choiceCount: Int = 4,
    output: OutputPolicy = .init(),
    rejections: [String: Int] = [:],
    extraViolation: Bool = false
) -> ExplorationResult<CartState, CartAction>
```

中身（この値で固定する）:

- `verdict: .violated("cart.positive-quantity")`、`configuration: ExplorationConfiguration(seed: 42, output: output)`、`runsExecuted: 3`、`isTimingDependent: false`、`timings: nil`、`inconclusive: nil`。
- `coverage: CoverageReport(exploration: Coverage(specificationIDs: Cart.specification.ids, actionKindNames: ["add", "decrement", "remove"]), shrinking: nil, specificationIDs: Cart.specification.ids, actionKindNames: ["add", "decrement", "remove"])`。
- `counterexample`: `specificationID: "cart.positive-quantity"`、`kind: .invariant`、`violations: [Violation(specificationID: "cart.positive-quantity", kind: .invariant, message: "quantity 0 for A")]`（`extraViolation` なら 2 件目に `Violation(specificationID: "cart.unique-ids", kind: .invariant, message: nil)` を足す）、`steps: [TraceStep(action: .add(id: "A"), kindName: "add"), TraceStep(action: .decrement(id: "A"), kindName: "decrement")]`、`originalStepCount: 5`、`choices`: `choiceCount == 4` なら `values: [0, 0, 1, 0]`, `stepEnds: [2, 4]`、それ以外は `values: Array(repeating: 0, count: choiceCount)`, `stepEnds: [choiceCount]`。`metadata: ChoiceMetadata(generatorFingerprint: Cart.generator.fingerprint)`。`originalChoices` は `choices` と同じ。`runIndex: 2`、`runSeed: 7`、`observation: Observation(before: CartState(), after: CartState(items: [CartItem(id: "A", quantity: 0)]))`、`shrink: ShrinkStatistics(candidatesTried: 10, candidatesAccepted: 2, rejections: rejections, timingDependentRejections: 0, stoppedBy: .fixpoint, acceptedByPass: [:])`。

### 5.1 `IssueTextTests`（合成した結果。PR-6/7 の振る舞いに依存しない）

| # | テスト名 | 入力 | 期待値 | T |
| --- | --- | --- | --- | --- |
| 1 | `fullViolationCommentIsExact` | `syntheticViolation().issueReport()` | `comment` が下の「期待する文面 A」と完全一致。`attachment == nil`、`attachmentFailure == nil` | T16 |
| 2 | `passedHasNoReport` | `syntheticViolation()` の `verdict` を `.passed` にしたもの | `issueReport() == nil` | T16 |
| 3 | `limitIs256Values` | `syntheticViolation(choiceCount: 256)` と `(choiceCount: 257)` | 256: `Replay choices: ` で始まる行が 1 行ある。257: その行がなく、`The choice sequence has 257 values (more than 256), so it is not shown here; use "choices" in the result JSON attachment.` の行がある | T16 |
| 4 | `redactedPolicyHidesChoicesAndFreeText` | `syntheticViolation(output: OutputPolicy(mode: .redacted))`。`syntheticViolation(output: OutputPolicy(includeChoices: false))`。`syntheticViolation()` に `codec: TraceCodec<CartAction>.codable.redacting { _ in true }` | 1 つ目と 3 つ目: `Replay choices: ` で始まる行も `Message: ` で始まる行もない。2 つ目: `Replay choices: ` の行はなく、`Message: quantity 0 for A` はある | T16、T20 |
| 5 | `notReproducedSentence` | `syntheticViolation(rejections: ["originalNotReproduced": 1])` と `(["originalChanged": 1])` | どちらも §4.3 の行 10 の文がある。`syntheticViolation()` にはない | T16 |
| 6 | `alsoViolatedLine` | `syntheticViolation(extraViolation: true)` | `Also violated at the same boundary: cart.unique-ids` の行がある | — |
| 7 | `attachmentIsResultJSON` | `syntheticViolation().issueReport(codec: .codable)` | `attachment` を `JSONDecoder` で `ResultDocument` に復号でき、`status == .violation`、`format == "statecheck.result"`。`attachmentFailure == nil` | T16 |
| 8 | `codecFailureKeepsTheVerdictText` | `TraceCodec<CartAction>(encode: { _ in throw Boom() }, decode: { _ in throw Boom() })`（`struct Boom: Error {}`） | `attachment == nil`、`attachmentFailure?.code == .codecThrew`、`comment` の最後の行が `The result JSON attachment could not be created (codecThrew, step index 0).`、最初の行は期待する文面 A と同じ | T16 |
| 9 | `headlines` | 判定を `.notQuiescent(NotQuiescentReason(code: .observationBudgetExceeded, detail: "d"))`、`.systemError(SystemErrorInfo(phase: .send, stepIndex: 3, errorType: "E", errorDescription: "x"))`、`.incomplete(IncompleteReason(code: .cancelled))` に変えた合成の結果（`counterexample` は `nil`） | 1 行目がそれぞれ `StateCheck: A boundary could not be observed (observationBudgetExceeded).`、`StateCheck: The system under test failed during send at step index 3.`、`StateCheck: The exploration stopped before finishing (cancelled).`。2 つ目に `Error type: E` があり、`Error description: x` はない（`includeErrorDescriptions` が既定で偽） | T16 |

期待する文面 A（4 行目以降の値は合成の結果から来る）:

```
StateCheck: Specification "cart.positive-quantity" (invariant) was violated.
Status: violation
Seed: 42; runs executed: 3 of 100
Failing run: 2 (run seed 7; diagnostic only, it does not reproduce the run)
Steps: 5 -> 2 after shrinking (10 candidates tried, stopped by fixpoint)
Timing dependent: no
Message: quantity 0 for A
Replay choices: {"metadata":{"disabledKindPolicy":"reject","drawMapping":"multiplyHigh/1","format":"statecheck.choices","generatorFingerprint":"gen/1;1:1;3:add;9:decrement;6:remove","outOfRangePolicy":"clampAndNormalize","prng":"splitmix64/1","version":1},"stepEnds":[2,4],"values":["0","0","1","0"]}
```

最後の行の JSON は `ChoiceSequence.jsonBytes()`（PR-8a）の出力そのもの。PR-8a でキーの順序が変わった場合は、PR-8a のテスト 9 の文字列に合わせる。

### 5.2 `StateCheckTestingTests`（実際の探索）

| # | テスト名 | 入力 | 期待値 | T |
| --- | --- | --- | --- | --- |
| 1 | `detectsZeroQuantity` | `expectViolation(of: Cart.positiveQuantityID, Cart.specification, actions: Cart.generator) { Cart.makeSystem(.allowsZeroQuantity) }` | 戻り値が非 `nil`、`verdict == .violated(Cart.positiveQuantityID)`。issue なし（テストが issue なしで合格すること自体が検査） | T1 |
| 2 | `detectsWrongRemoval` | 同じく `.removesFirstItem`、ID は `Cart.removeDeletesOnlyTargetID` | `verdict == .violated(Cart.removeDeletesOnlyTargetID)` | T2 |
| 3 | `detectsInvalidInitialState` | 同じく `.invalidInitialState`、ID は `Cart.positiveQuantityID` | `verdict == .violated(...)`、`counterexample?.steps.count == 0` | T3 |
| 4 | `fixedCartPasses` | `expectNoViolations(Cart.specification, actions: Cart.generator, codec: .codable) { Cart.makeSystem(.fixed) }` | `verdict == .passed` | T1–T3 |
| 5 | `oneIssueAtTheCallSite` | `withKnownIssue` の中で、`let line = #line; await expectNoViolations(Cart.specification, actions: Cart.generator) { Cart.makeSystem(.allowsZeroQuantity) }`（**`let line = #line;` と呼び出しを同じ行に書く**） | `log.issues.count == 1`、`log.issues[0].sourceLocation?.line == line`、`sourceLocation?.fileID == #fileID` | T16 |
| 6 | `wrongExpectedViolationIsOneIssue` | `withKnownIssue` の中で `expectViolation(of: Cart.removeDeletesOnlyTargetID, ...)` を `.allowsZeroQuantity` に。別のテスト呼び出しで `.fixed` に | どちらも issue 1 件。前者の文面の 1 行目は `StateCheck: Expected a violation of "cart.remove-deletes-only-target", but the verdict was a violation of "cart.positive-quantity".`、後者は `StateCheck: Expected a violation of "cart.remove-deletes-only-target", but the verdict was passed.` | T16 |
| 7 | `configurationErrorIsOneIssue` | 仕様 `Specification<CartState, CartAction> { Invariant("dup") { _ in true }; Invariant("dup") { _ in true } }` で `expectNoViolations` | 戻り値 `nil`、issue 1 件、文面が `StateCheck: invalid configuration: ` で始まる | T16 |
| 8 | `codecFailureRecordsOneIssue` | `withKnownIssue` の中で、`expectNoViolations(..., codec: <5.1 のテスト 8 の codec>) { Cart.makeSystem(.allowsZeroQuantity) }` | issue 1 件。文面に `The result JSON attachment could not be created (codecThrew` がある | T16 |
| 9 | `replayChoicesLineReproducesViolation` | `explore`（seed 0）を `.allowsZeroQuantity` で。`issueReport()!.comment` から `Replay choices: ` で始まる行を取り出し、接頭辞を除いた部分を `ChoiceSequence(jsonBytes: Array(rest.utf8))`。それを `replay(choices:specification:actions:)` で同じ版に | 再生の `verdict == result.verdict`、`steps.map(\.action) == result.counterexample!.steps.map(\.action)` | T16 |
| 10 | `replayChoicesLineReproducesSystemError` | `ThrowingSystem`、`ThrowingSystem.generator`、仕様 `Specification<ThrowingState, ThrowingAction> { Invariant("throwing.non-negative") { $0.value >= 0 } }`、seed 0 | 探索は `.systemError`（`phase == .send`）。行から再生した `verdict == result.verdict` | T16 |
| 11 | `replayChoicesLineReproducesNotQuiescent` | `SlowSystem(slowAfter: 1)`、`SlowSystem.generator`、仕様 `Specification<SlowState, SlowAction> { Invariant("slow.non-negative") { $0.value >= 0 } }`、`ExplorationConfiguration(seed: 0, runs: 1, observationBudget: ObservationBudget(wallClock: .milliseconds(20)))`。再生も同じ `observationBudget` | 探索は `.notQuiescent`、`isTimingDependent == true`、文面に `Timing dependent: yes` がある。行から再生した判定も `.notQuiescent` | T16 |
| 12 | `redactedIssueHasNoSecrets` | `Secrets` を `Secrets.specification`、`Secrets.generator` で探索（seed 0）。codec は `TraceCodec<SecretsAction>.codable.redacting { if case .reveal = $0 { false } else { true } }`。`result.issueReport(codec:)` | 探索は `.violated(Secrets.passwordNotInNotesID)`。`comment` と `attachment` のバイト列のどちらにも `Secrets.secretMarkers` が現れない。`comment` に `Replay choices: ` の行がない | T20 |

`withKnownIssue` の使い方:

```swift
let log = IssueLog()
await withKnownIssue {
    let line = #line; await expectNoViolations(Cart.specification, actions: Cart.generator) { Cart.makeSystem(.allowsZeroQuantity) }
    // `line` を外に出すには、外側で `var line = 0` を宣言して代入する
} matching: { issue in
    log.append(issue)
    return true
}
```

文面は `issue.comments.first?.rawValue` で読める（`Issue.record(Comment(rawValue:))` で 1 つの `Comment` として記録するため）。

### 5.3 `AttachmentSmokeTests`

| # | テスト名 | 入力 | 期待値 |
| --- | --- | --- | --- |
| 1 | `resultJSONIsAttached` | `withKnownIssue` の中で `syntheticViolation()` と同じ値の結果（このファイルに同じ補助を複製してよい）の `recordIssue(codec: .codable)` | issue 1 件（自動の検査はここまで）。添付のファイルは §6 のコマンドで確かめる |

## 6. 完了条件と検証コマンド

```sh
xcrun swift build --build-tests > "$TMPDIR/pr9-build.log" 2>&1
xcrun swift test --filter StateCheckTestingTests
xcrun swift test --filter IssueTextTests
xcrun swift test
mkdir -p "$TMPDIR/pr9-attachments"
xcrun swift test --filter AttachmentSmokeTests --attachments-path "$TMPDIR/pr9-attachments"
ls -la "$TMPDIR/pr9-attachments"
```

- ビルドのログに `warning:` と `error:` が 0 行。
- 3 つのスイートが合格（`StateCheckTestingTests` 12 件、`IssueTextTests` 9 件、`AttachmentSmokeTests` 1 件）。全テストが合格。
- `$TMPDIR/pr9-attachments` の中（サブディレクトリを含む）に、名前に `statecheck-result` を含むファイルがあり、その中身が `"format":"statecheck.result"` を含む。ファイル名の付け方とディレクトリの構成は Swift Testing の実装による（推測）。見つかったパスと中身の先頭を PR の説明に書く。見つからなければ、見つからなかったことを書く（テストを変えて通そうとしない）。
- Linux での `Attachment.record` の動作は CI の `linux-integration` ジョブで確かめる（PR-0-review の申し送り）。
- PATH の swiftly 6.3.3 は使わない（`xcrun swift --version` が 6.4.2）。サンドボックスの中で失敗するときは DESIGN §3.0 のオプションを足す。

## 7. 実装者への注意

- `StateCheckTesting` 以外のモジュールを変えない。Core の internal に触れたくなったら、それは Core に公開 API がないということなので、報告する。
- `do throws(ConfigurationError) { ... } catch { ... }` と `do throws(TraceEncodingFailure) { ... } catch { ... }` を使う（`catch` の中の `error` がその型になる。`TraceEncodingFailure` には公開の初期化子がないので、型のない `catch` では値を作れない）。
- `makeSystem` は非 escaping のまま `explore` に渡す。
- `Issue.record` を 2 回以上呼ばない。codec の失敗で別の issue を記録しない（DESIGN §7.2）。
- テストで `withKnownIssue(isIntermittent: true)` を使わない（issue の件数を検査できなくなる）。
- `IssueLog` の `@unchecked Sendable` はロックで守った値だけに使う。ほかの型に `@unchecked` を付けない。
- テストで実時間の `sleep` を使わない（テスト 11 は `SlowSystem` が予算の分だけ待つ。20 ミリ秒）。
- `git commit` しない。
