# Phase 1 — 先行実装の精読（Premise / SwiftQC）

DESIGN.md §3.3 と §9 の T0 の成果物。Premise と SwiftQC のソースを読み、縮小パス（DESIGN.md §4.2 の P1〜P6）の確定（PR-7）の前に、取り込む点、取り込まない点、DESIGN.md への変更提案をまとめる。

## 概要

### 調べた版

| リポジトリ | コミット | コミット日 | ライセンス |
| --- | --- | --- | --- |
| [brunogama/Premise](https://github.com/brunogama/Premise) | `e900438d443e23d39801bedadefbc825ff7feafb` | 2026-11-07 | MIT（`Premise/LICENSE`。著作権表示は "Conjecture Contributors"） |
| [Aristide021/SwiftQC](https://github.com/Aristide021/SwiftQC) | `f9f3fb1f33b54742e9863745db9ccd8dd47e1076` | 2025-07-17 | Apache-2.0（`SwiftQC/LICENSE`。NOTICE ファイルはない） |

- どちらも `git clone --depth 1` で取得し、ソースを読んだだけ。ビルドもテストの実行もしていない。以下で「挙動」と書いたことは、断りがない限りコードを読んで導いたもので、実行して確かめたものではない。
- 行番号は上のコミットでのもの。パスはリポジトリのルートからの相対パス。

### 結論

1. **縮小の機構として参考になるのは Premise だけ。** Premise はトレース（選択列）を縮小する。SwiftQC はコマンドの値の列を縮小する QuickCheck 系の方式。ただし Premise のパスは 3 種類（span の削除、整数の縮小、コレクションの要素削除）しかない。DESIGN.md の P2〜P6 に当たるものはなく、P3 の「小さい値の線形走査」も、P6 の「削除と後続の値の増加・再選択」もない。**seed 9 型の局所最小への対策は、どちらにもない。**
2. **採用条件・予算・重複除外は、どちらも DESIGN.md より緩い。** 両者とも「失敗すれば採用」で、「元より小さいか」を比べない。予算は採用回数で数えるか（Premise）、そもそもない（SwiftQC）。重複除外はどちらもない。Premise では、この組み合わせのせいで、値が 0 の整数より後ろの整数が縮まない（推論。§Premise の 2.4）。DESIGN.md §4.3・§4.2 の「正規形で比べる」「候補の回数で数える」「試した候補は数えない」は、この欠陥を防いでいる。現行の設計を維持する。
3. **stateful testing の API は、DESIGN.md の形のほうが縮小に向く。** Premise は「有効な規則の中の添字」を記録する。これは vertical-slice で問題になった「状態で意味が変わる添字」そのもので、DESIGN.md の D6（固定の添字と棄却）で避けた形である。SwiftQC は事前条件を生成の後に判定して棄却し直す。縮小中に事前条件を満たさない候補を反例として採用してしまう（§SwiftQC の 2.3）。
4. **取り込みたい工夫は小さい。** (a) 縮小の前に元の反例を 1 回再実行して、再現するかを確かめる（Premise）。(b) 配列の長さと要素の削除を同時に行うパス（Premise の `collectionPass`）を、P2 の変種として測る候補にする。(c) 再生用の選択列を issue の文面にも短く載せる（Premise の再現用 blob）。(d) 縮小中に利用者のコードが `#expect` を呼んだ場合の扱いを文書にする（SwiftQC の `withKnownIssue` による抑制は採らない）。
5. **コードは取り込まない。** 取り込むのは考え方だけで、ライセンス上の義務は生じない。コードを取り込む場合の条件は「取り込まない点」の最後に記す。

## Premise

### 1. 構成

- モジュール: `PremiseCore`（トレース、Runner、縮小）、`PremiseStrategies`（生成器）、`PremiseTesting`（Swift Testing 連携と状態機械）、`PremiseXCTest`、`PremiseDatabase`（失敗の保存）、ほかに Fuzzing、SMT、CoverageGuided、Ghostwriter、マクロなど（`Premise/Package.swift`）。
- Hypothesis を手本にした「トレースを記録し、トレースを縮小して再生する」方式（Integrated shrinking の Conjecture 型）。

### 2. 縮小

#### 2.1 トレースの表現

- `ChoiceTrace` は `entries: [Entry]` と `spans: [Span]` を持つ（`Premise/Sources/PremiseCore/ChoiceTrace.swift:4-15`）。
- `Entry` は型付きの列挙: `bits(BitEntry)`、`integer(UInt64)`、`boolean(Bool)`、`bytes([UInt8])`（`Premise/Sources/PremiseCore/ChoiceTraceEntry.swift:3-8`）。DESIGN.md の `values: [UInt64]` より型の情報が多い。
- `Span` は `label: String?`、`start`、`end`（排他的）（`Premise/Sources/PremiseCore/ChoiceTraceSpan.swift:3-22`）。生成器が `withSpan` で囲んだ範囲を記録する（`Premise/Sources/PremiseCore/ProviderState/PremiseData.swift:98-114`）。配列の各要素は span で囲まれる（`Premise/Sources/PremiseStrategies/CollectionStrategies.swift:30-38`）。
- **記録する値は正規化しない。** `drawInteger(in:)` は、範囲の幅から決めたビット数で生の値を引いて **そのまま記録** し、値は `lower + raw % (width + 1)` で作る（`PremiseData.swift:28-44`、ビット数は `216-237`）。たとえば `0...9` では 4 ビット（0〜15）を引くので、生の値 12 は値 2、生の値 6 は値 6 になる。縮小で生の値を半分にすると、値が大きくなることがある。DESIGN.md §3.3 の「剰余を使わない」「実際に使った値を記録する」（§4.1）とは逆の設計。
- 再生は `ReplayProvider`。トレースが尽きたら `exhausted` の印を付けて **0 を返し続ける**（`Premise/Sources/PremiseCore/ReplayProvider.swift:15-23, 71-74`）。Runner と縮小は、この印を見ない（`isExhausted` を見るのは Fuzzing だけ: `Premise/Sources/PremiseFuzzing/FuzzExecution.swift:24`）。そのため、途中で切れた候補は「残りを 0 で埋めた入力」として実行される。DESIGN.md §4.1 の寛容な読み取り（途中で尽きたらそのステップを実行せずに終える）とも、厳密な読み取り（`choicesExhausted`）とも違う。
- 共有用の形式として、版付きのバイナリと、コピー＆ペースト用の `premise-trace-v1:` + base64url の文字列がある（`ChoiceTrace.swift:39-87`）。版の範囲外は `unsupportedVersion` で拒否する。生成器の同一性は、保存の鍵 `fileID + functionName + strategyLabel` で区別する（`Premise/Sources/PremiseCore/PropertyIdentity.swift:3, 41`）。DESIGN.md のフィンガープリント（§3.3）に当たる仕組みはトレースの中にはない。

#### 2.2 パスと順序（汎用の `ShrinkMachine`）

`Premise/Sources/PremiseCore/ShrinkMachine.swift`。同じ処理が `DataAwareTraceShrinker.swift` と `AsyncShrinkMachine.swift` に複製されている。

| パス | 内容 | 場所 |
| --- | --- | --- |
| `deletionPass` | span を **後ろから** 1 つずつ削除する。削除した範囲に重なる span は捨て、後ろの span はずらす | `ShrinkMachine.swift:40-50, 111-140` |
| `integerPass` | `integer` の各位置を **前から**、候補 `[0, v/2, v−1]`（重複を除いて昇順）に置き換える | `ShrinkMachine.swift:53-68, 100-109` |
| `collectionPass` | span を後ろから選び、**span の削除と、直前の整数（配列の長さ）の 1 減少を同時に** 行う | `ShrinkMachine.swift:71-88` |

- 順序: `deletionPass() || integerPass() || collectionPass()`。どれかが 1 回改善したら、すぐに `deletionPass` から始め直す（`ShrinkMachine.swift:29-37`）。DESIGN.md の「改善したら P1 に戻る」と同じ形。
- `bits`、`boolean`、`bytes` の縮小はない。

#### 2.3 採用条件・予算・重複除外

- **採用条件**: 候補を再生して **何らかの失敗** が出れば採用する（`Premise/Sources/PremiseCore/Runner.swift:150-155`、`ShrinkMachine.swift:91-98`）。失敗の種類やメッセージが元と同じかは見ない。「元より小さいか」も比べない。保存するのは **作った候補の列** で、再生で記録し直した列ではない。
- **予算**: `maxShrinkIterations`（既定 500。`Premise/Sources/PremiseCore/PropertyConfig.swift:86`）は **採用の回数** の上限で、試した候補の数ではない（`ShrinkMachine.swift:30, 94`）。1 回のパスで試す候補の数には上限がない。
- **重複除外**: ない。
- **縮小前の再現の確認（flakiness）**: 縮小の前に元のトレースを 1 回再生し、失敗しなければ `failureNotReproducible`、メッセージが変われば `failureChanged` として報告し、縮小しない（`Premise/Sources/PremiseCore/Runner+Flakiness.swift:41-53`、`Premise/Sources/PremiseCore/ShrinkSession.swift:8-16`）。
- **時間**: 例ごとの期限と、プロパティ全体の期限がある（`PropertyConfig.swift:51-59`）。縮小中の期限の扱いは確認していない。

#### 2.4 汎用の縮小にある欠陥（推論）

`integerCandidates(0)` は `[0]` を返す（`ShrinkMachine.swift:100-109`）。値が 0 の位置では、候補が現在のトレースと同じになる。同じトレースは当然失敗するので採用され、`integerPass` は `true` を返す。次の周回も同じ位置で同じことが起きる。その結果、

- 最初の 0 より後ろの整数は、`integerPass` では縮まない。
- `maxShrinkIterations` に達するまで、同じ候補の再生を繰り返す。

状態機械の縮小器は `value > 0` で除外しているので、この欠陥はない（`Premise/Sources/PremiseTesting/StateMachineShrinking.swift:51`）。この欠陥は、DESIGN.md §4.3 の「正規形が現在の最良より小さいこと」と、§4.2 の重複除外があれば起きない。**コードからの推論で、実行して確かめてはいない。**

#### 2.5 その他の探索（縮小ではない）

- targeted search: スコアの高いトレースの 1 か所を、整数なら ±(1〜17)、真偽値なら反転、バイト列ならビット反転で変異させる（`Premise/Sources/PremiseCore/TargetedSearch.swift:3-37`）。**値を増やす方向の変異があるのはここだけ** で、縮小では使わない。
- 既定の段階は `explicit → replay → generate → shrink`（`Premise/Sources/PremiseCore/PropertyPhase.swift:21-26`）。保存した失敗を先に再生する（`Premise/Sources/PremiseDatabase/ReplayFirstExecutor.swift`）。

### 3. stateful testing

Premise には 3 つの API がある。

| API | 内容 | 生成と縮小 |
| --- | --- | --- |
| `RuleBasedStateMachine` + `checkRuleBasedStateMachine` | Hypothesis の RuleBasedStateMachine に相当。規則、初期化規則、不変条件、teardown、bundle | あり |
| `StatefulCommand` + `checkStateMachine(commands:...)` | モデルとシステムのコマンド。`canApply(to:)` が事前条件 | **ない**（渡された列を実行するだけ。`Premise/Sources/PremiseTesting/StatefulCommandTesting.swift:4-27`） |
| `ModelOperation` + `checkOperationSequence` | 操作の列をモデルとシステムに適用 | 配列の生成器（`Strategy.operationSequences`）で生成し、汎用の縮小で縮める（`Premise/Sources/PremiseTesting/OperationSequenceTesting.swift:18-43`）。状態依存の生成はできない |

以下は `RuleBasedStateMachine` について。

#### 3.1 規則の表現と事前条件

- 規則は名前、引数の `Strategy`、`precondition: @Sendable (State) async throws -> Bool`、本体 `@Sendable (inout State, Argument) async throws -> Void`（`Premise/Sources/PremiseTesting/StateMachineBuilder.swift:85-103`、`Premise/Sources/PremiseTesting/StateMachineRunTypes.swift:3-12`）。
- 事前条件は生成の **前** に評価する（`Premise/Sources/PremiseTesting/RuleBasedStateMachine.swift:50-74`）。DESIGN.md の `isEnabled` と同じ位置。
- **引数の生成は状態に依存しない。** 引数の `Strategy` は規則を作るときに固定する。状態から値を選ぶには bundle を使う（3.3）。DESIGN.md の `generate: (State) -> Gen<Action>` のほうが表現力が高い。

#### 3.2 規則の選択（**状態で意味が変わる添字**）

```swift
// Premise/Sources/PremiseTesting/StateMachineExecution.swift:90-104
let enabled = try await enabledRules(machine.rules, state: state, ...)
guard !enabled.isEmpty else { return false }
let start = data.drawInteger(in: 0...(enabled.count - 1))
for offset in enabled.indices {
  let rule = enabled[(start + offset) % enabled.count]
  if try await execute(rule, step: step) { return true }
}
```

- 記録するのは **有効な規則の中の添字** で、どの規則を指すかは状態で変わる。前のステップを削除すると、同じ値が別の規則を指す。vertical-slice の `Choices.swift:43-45` と同じ問題で、DESIGN.md D6 は「固定の添字を記録し、無効なら棄却」で避けた。
- 引数の生成が失敗（`filterExhausted` など）した規則は飛ばし、次の規則を試す（回転）。1 つの記録値が、状態によって別の規則になる。
- 重みはない。dead end（有効な規則がない）は、その例を正常に終える（`StateMachineExecution.swift:37-41, 97`）。DESIGN.md と同じ。

#### 3.3 ステップと span（**ステップ単位の削除ができない**）

- span で囲むのは **引数の生成だけ** で、規則を選ぶ値は span の外にある（`Premise/Sources/PremiseTesting/StateMachineRuleFactory.swift:26-34` と `StateMachineExecution.swift:98`）。引数を引かない規則は span を作らない（空の span は捨てる: `ChoiceTrace.swift:28-34`）。
- そのため、span の削除は「規則の選択値を残して引数だけ消す」操作になり、後続の値の読み方がずれる。**ステップを丸ごと消す候補がない。** DESIGN.md の `stepEnds` に沿った P1 に当たるものはない。
- bundle（規則の出力を後の規則の入力にする）は、実行ごとの `StateMachineRunContext` に保存し、TaskLocal で生成器に渡す。値は **現在の bundle の中の添字** で選ぶ（`Premise/Sources/PremiseTesting/StateMachineReferences/StateMachineRunContext.swift:13-35`）。これも状態依存の添字で、DESIGN.md §4.1「状態依存の添字について」の指針が当てはまる形。

#### 3.4 状態機械の縮小

`Premise/Sources/PremiseTesting/StateMachineShrinking.swift`。

- パス: span の削除（後ろから）→ 整数の縮小（前から、値が 1 以上の位置だけ、候補 `[0, v/2, v−1]`）。span の削除で改善すれば、また span の削除から（`28-38, 40-68`）。`collectionPass` はない。
- 採用条件: 失敗の `phase`、`ruleName`、`invariantName`、`underlyingDescription`（エラーの文字列）がすべて元と一致すれば採用（`StateMachineShrinking.swift:86-107`）。DESIGN.md §4.3 の「主違反の仕様 ID と種別が同じ」に近いが、エラーの **文字列** まで比べる。文字列に値（件数や ID）が入ると、より小さい反例を棄却する。「元より小さいか」は比べない。保存するのは作った候補の列（`92-96`）。
- 予算: `maxShrinkIterations`（既定 100。`Premise/Sources/PremiseTesting/StateMachineConfig.swift:42`）は採用の回数。重複除外はない。縮小前の再現の確認は、状態機械の経路にはない。
- 途中で尽きた候補は 0 で埋めて `maxSteps`（既定 50）まで実行する（2.1）。

#### 3.5 並行・非同期

- 規則、事前条件、不変条件はすべて `async throws` で、`@Sendable` のクロージャ。`State: Sendable` を要求する（`StateMachineBuilder.swift:4`）。
- 1 つの例の中は直列に実行する。並行の操作（線形化可能性の検査など）はない。`PremiseParallel` は、例を複数のタスクに分けて走らせるもので、操作の並行ではない（`Premise/Sources/PremiseParallel/ParallelRunner.swift`、細部は読んでいない）。
- 非同期のイベントや、静止の判定に当たるものはない。

#### 3.6 失敗の報告と再生

- `StateMachineFailure` は、base seed、例の番号、ステップ、段階（`stateFactory` / `initialize` / `precondition` / `rule` / `invariant` / `teardown`）、規則名、不変条件名、エラーの文字列、再生用トレース、表示用のプログラム、縮小回数を持つ（`Premise/Sources/PremiseTesting/StateMachineFailure.swift:4-24`）。段階を分けて記録する点は、DESIGN.md の `systemError(phase:)` に近い。
- プログラムは `index. rule(arg) -> bundle=value` の形で 1 行ずつ表示する（`Premise/Sources/PremiseTesting/StateMachineProgramStep.swift:27-32`）。
- 再生: 保存した失敗のトレースを、生成の前に再生する（`Premise/Sources/PremiseTesting/StateMachineCheckRunner.swift:10-20`）。例ごとの seed は `baseSeed &+ index`（`59-64`）。seed を省くと乱数で決める（`RuleBasedStateMachine.swift:16`）。DESIGN.md D5（既定 seed 0）とは逆。

### 4. Swift Testing との統合

- `forAll` は、実行の最後に、失敗なら `Issue.record` を **1 回** 呼ぶ（`Premise/Sources/PremiseTesting/ForAllExecution.swift:95-118`）。文面は seed、再生の手順、任意で再現用 blob（`Premise/Sources/PremiseTesting/FailureFormatter.swift:69-81`）。添付（`Attachment`）は使わない。
- `checkRuleBasedStateMachine` は `StateMachineFailure` を **throw** するだけで、`Issue.record` を呼ばない（`RuleBasedStateMachine.swift:5-19`）。テストの関数が throw して失敗になる。
- **探索中・縮小中に、利用者のプロパティが `#expect` を呼んだ場合の扱いはない。** エンジンが失敗と見なすのは throw されたエラーだけ（`Premise/Sources/PremiseCore/Runner+Execution.swift:37-52`）。ところが `forAll` の文書の例は `#expect` を使っている（`Premise/Sources/PremiseTesting/ForAll.swift:16-21`）。`#expect` の失敗は throw しないので、(a) エンジンは失敗を検出せず縮小もしない、(b) Swift Testing には、失敗した試行ごとに issue が記録される、と推測する。Premise 自身の失敗のテストは throw を使っている（`Premise/Tests/PremiseTestingIntegrationTests/ForAllIntegrationTests.swift:24-35`）。
- XCTest のアダプター（`PremiseXCTest`）もある。

### 5. Swift 6 の strict concurrency

- `swift-tools-version: 6.2`、`swiftLanguageModes: [.v6]`、macOS 13 / iOS 16 以上（`Premise/Package.swift:1, 166-168, 283`）。
- 公開型は `Sendable`、クロージャは `@Sendable`。**`@MainActor` は使わない。** 状態とシステムは `Sendable` でなければならない。MainActor の上の非 `Sendable` な Store（TCA）を直接扱う設計ではない。
- `@unchecked Sendable` は、ロック付きの bundle の保存（`StateMachineRunContext.swift:6-11`）、プロバイダの型消去（`Premise/Sources/PremiseCore/ProviderState/PrimitiveProviderBoxBase.swift:7`）、SQLite の接続の 3 か所。

## SwiftQC

### 1. 構成

- 生成は Point-Free の `swift-gen`（`Gen`、`Xoshiro`）に依存する。`swift-testing` をパッケージとして依存に持つ（`from: "0.7.0"`）（`SwiftQC/Package.swift:22-28`）。
- `Arbitrary`（型ごとの生成器と縮小器）、`forAll`、`stateful`、`parallel`、CLI。

### 2. 縮小

#### 2.1 値の縮小（`forAll`）

- 縮小器は値から候補の配列を返す `Shrinker` プロトコル（`SwiftQC/Sources/SwiftQC/Shrinkers/Shrinker.swift:12-17`）。トレースは記録しない。
- 整数: `[0, v/2, v∓1]` を絶対値の小さい順に（`SwiftQC/Sources/SwiftQC/Shrinkers/BuiltinShrinkers.swift:102-113`）。範囲付きは下限に向かって `[lower, lower + d/2, …]`（`116-133`）。
- 配列: 空、前半、末尾を 1 つ削除、先頭を 1 つ削除、各要素の縮小、の順に作り、長さで並べ替える（`BuiltinShrinkers.swift:135-162`）。
- ループ: 候補を順に試し、**失敗した最初の候補を採用** して最初からやり直す（`SwiftQC/Sources/SwiftQC/Runner/PropertyRunner.swift:151-173`）。エラーが元と同じかも、元より小さいかも見ない。予算も重複除外もない。

#### 2.2 stateful の縮小

`SwiftQC/Sources/SwiftQC/Stateful/StatefulRunner.swift:255-383`。

- 縮小の対象は **記号的なコマンドの列**（`[Model.CommandVar]`）。選択列ではない。
- 候補（`generateShrinkCandidates`、`341-383`）:
  1. 空の列。
  2. コマンドを 1 つずつ削除した列（すべての位置）。
  3. 各ステップのコマンドを、利用者の `shrinkCommand(_:inState:)` が返す候補に置き換えた列。
  
  これらを **長さだけで** 並べ替える（`382`）。重複除外は「`CommandVar` が `Hashable` なら可能」というコメントだけで、実装していない（`376-381`）。
- 採用条件: 候補を新しい SUT で実行し、**何らかの失敗** が出れば採用する（`306-317`）。予算はない（改善がなくなるまで続ける）。
- 連続する `k` ステップの削除（P1 の `k > 1`）、値の区間削除、入れ替え、組の調整、削除と後続の調整は、どれもない。`shrinkCommand` は状態を受け取るので、利用者が「増やす」候補を返すことはできる。ただし削除と組み合わせる仕組みはない。

#### 2.3 縮小の欠陥（推論）

- **事前条件を満たさない候補を反例として採用する。** 縮小中の実行で `runFake` が `PreconditionFailure` を返すと、それを `.failure` として返す（`StatefulRunner.swift:430-433`）。呼び出し側は `.failure` をすべて採用する（`306-317`）。前のコマンドを削除して後続の事前条件が崩れた候補が「より小さい反例」になり、最終的な反例が「事前条件の失敗」になりうる。DESIGN.md §4.1 の「無効な種類は棄却（`generationRejected`）」は、この欠陥を防いでいる。
- **参照を作るコマンドを削除すると、プロセスが落ちる。** 記号的な参照 `Var` を解決できないと `fatalError` を呼ぶ（`StatefulRunner.swift:420-425`。生成時は `162-167`）。事前条件（`runFake`）が参照の有無を確かめていなければ、縮小の候補でテストのプロセスごと止まる。

### 3. stateful testing の API

#### 3.1 コマンドの表現

- `StateModel` プロトコル（`SwiftQC/Sources/SwiftQC/Stateful/StateModel.swift:43-90`）。すべて `static` の要求:
  - `initialState`、`generateCommand(_ state:) -> Gen<CommandVar>`（**状態依存の生成**）、`shrinkCommand(_:inState:)`。
  - `runFake(_:inState:) -> Either<PreconditionFailure, (State, ResponseVar)>`: モデルの遷移と事前条件を兼ねる。
  - `runReal(_:sut:) -> CommandMonad<ResponseConcrete>`（`@Sendable () async throws -> A`）。
  - `concretizeCommand`、`areResponsesEquivalent`、`extractNewReferences`: 記号的な参照（`Var<ReferenceType>`）を、実行で得た具体的な参照に置き換える仕組み（Erlang QuickCheck / quickcheck-state-machine 由来）。
- 判定は「モデルの応答と SUT の応答が等価か」と「SUT が throw したか」だけ。状態の不変条件は API にない（`monitoring` は既定で何もしない: `StateModel.swift:98-105`）。

#### 3.2 事前条件と生成

- 事前条件は **生成の後** に `runFake` で判定し、満たさなければ捨てて引き直す。上限は `maxCommands * 2 + 1` 回で、超えたらその列を成功として打ち切る（`StatefulRunner.swift:146, 157-160, 173-176`）。DESIGN.md の「`isEnabled` で有効な種類を先に絞り、重みで選ぶ」より無駄が多く、dead end と区別できない。
- 生成の乱数は列ごとに `Xoshiro(seed: seed + sequenceIndex)`（`StatefulRunner.swift:67`）。選択列は記録しない。

#### 3.3 並行・非同期

- `runReal` は `async`。
- `parallel(...)` と `ParallelModel` がある。文書は「線形化可能性を検査する」と書く（`SwiftQC/Sources/SwiftQC/Parallel/ParallelModel.swift:13-20`）。実装は、計画したコマンドを `withTaskGroup` で並行に実行し、各コマンドの応答を、**その仮想スレッドの初期状態から `runFake` した応答** と比べるだけ（`SwiftQC/Sources/SwiftQC/Parallel/ParallelRunner.swift:248-300, 371-389`）。インターリーブの列挙や線形化の探索は見当たらない。
- 並行の縮小は実装されていない。結果は常に `shrinks: 0`（`ParallelRunner.swift:184`）、候補を作る関数は呼ばれていない（`194-219`）。

#### 3.4 失敗の報告と再生

- 縮小の後に、seed と縮小後の列の長さを文面にして `Issue.record` を **1 回** 呼ぶ（`StatefulRunner.swift:331-334`）。探索中・縮小中は `print` と `Reporter` で標準出力に書く（`89-99, 279, 485`）。
- 再生は seed だけ。列ごとの seed は `seed + sequenceIndex` なので、同じ seed で全体を回し直すことになる。縮小後の列を直接再生する API は見当たらない。

### 4. Swift Testing との統合

- `forAll` の縮小中は、候補の実行を `withKnownIssue(isIntermittent: true)` で囲み、候補が記録した issue を「既知の問題」として抑える（`PropertyRunner.swift:26-53, 160-162`）。最後に最小の反例を **もう一度実行** し、失敗すればその issue を 1 件記録する。成功すれば「最小の候補が予期せず通った」という issue を記録する（`179-200`）。
- この方式の問題（推論）:
  - 失敗の検出は throw だけなので、`#expect` だけで書いたプロパティは、縮小中に失敗として扱われない（Premise と同じ）。
  - 探索中（縮小の前）の実行は囲まないので、元の試行の `#expect` の失敗はそのまま issue になる（`PropertyRunner.swift:107-111`）。
  - `stateful` の縮小は `withKnownIssue` を使わない。
- `Attachment` は使わない。

### 5. Swift 6 の strict concurrency

- `swift-tools-version: 6.0`（`SwiftQC/Package.swift:1`）。`swiftLanguageModes` の指定はなく、tools 6.0 の既定（Swift 6 モード）で動く。
- 関連型に `Sendable` を課し、`runReal` と SUT のファクトリは `@Sendable`（`StatefulRunner.swift:31-49`）。`@MainActor` は使わない。
- `forAll` のプロパティのクロージャは `@Sendable` ではない（`PropertyRunner.swift:95`）。

## 縮小パスの対応表（P1〜P6 とそれぞれの相当物）

| DESIGN.md | Premise | SwiftQC | 備考 |
| --- | --- | --- | --- |
| P1 ステップのまとまりの削除（`k` = n, n/2, …, 1、後ろから） | **なし。** span の削除は 1 span ずつ後ろから（`ShrinkMachine.swift:40-50`、`StateMachineShrinking.swift:40-46`）。状態機械では、span が規則の選択値を含まないので、ステップ単位の削除にならない（§Premise 3.3） | 一部。空の列と、1 コマンドずつの削除（`StatefulRunner.swift:350-360`）。`k` = n と 1 だけで、中間の `k` はない | P1 は両者より強い。変更不要 |
| P2 選択値の区間削除（幅 8, 4, 2, 1） | **なし。** 近いのは `collectionPass`（span の削除と直前の長さの 1 減少を同時に。`ShrinkMachine.swift:71-88`）。状態機械の縮小器にはない | なし（選択列がない） | `collectionPass` は、`Gen.array` の「長さを先に引く」符号化（§3.3）と組み合わせると効く可能性がある。提案 2 |
| P3 値の最小化（0 → 1…4 → 二分 → `v−1`） | `[0, v/2, v−1]`。前から。値が 0 の位置の扱いに欠陥（§Premise 2.4） | `[0, v/2, v∓1]`（値の縮小器） | **小さい値の線形走査（P3 の (2)）はどちらにもない。** 「1 と 8 だけが違反」の性質では、両者とも 8 から `0, 4, 7` を試して止まる（推論）。P3 の設計を維持する |
| P6 削除と後続の調整（増加・再選択・減少） | **なし。** 値を増やす変異は targeted search にだけある（`TargetedSearch.swift:19-24`。±1〜17）。縮小では使わない | **なし。** `shrinkCommand` で利用者が増やす候補を返すことはできるが、削除と組み合わせない | seed 9 型への対策は、どちらにもない。P6 は独自の工夫として維持する |
| P4 隣接ステップの入れ替え | なし | なし | 両者に前例はない。PR-10 の除外実験の結果で決める方針を維持 |
| P5 値の組の調整（入れ替え、両方減らす、片方減らして片方増やす） | 2 か所を同時に動かすのは `collectionPass` だけ（削除＋減少） | なし | 同上 |
| 順序 | 削除 → 整数 → コレクション。改善したら削除から | 候補を長さ順に並べ、最初の失敗を採用して作り直す | Premise は DESIGN.md と同じ「改善したら最初に戻る」 |
| 採用条件 | 汎用: 何らかの失敗。状態機械: 段階、規則名、不変条件名、エラー文字列が一致。どちらも「小さいか」を比べない。作った候補を保存 | 何らかの失敗（事前条件の失敗も含む） | DESIGN.md §4.3（同じ仕様 ID と種別、正規形で比較、正規形を保存）が最も厳しい。維持する |
| 予算 | 採用の回数（汎用 500、状態機械 100）。候補の数は無制限 | なし | DESIGN.md §4.4（候補の回数）を維持 |
| 重複除外 | なし | なし（コメントだけ） | DESIGN.md §4.2 を維持 |
| 途中で尽きた候補 | 0 で埋めて続ける | 該当なし | DESIGN.md §4.1 の寛容な読み取りを維持 |
| 縮小前の再現の確認 | あり（汎用の経路だけ。`Runner+Flakiness.swift`） | なし（最後に最小の候補を再実行するだけ） | DESIGN.md にない。提案 1 |

## 取り込む点

1. **縮小の前に、元の反例を新しいシステムで 1 回再実行して、同じ主違反が再現するかを確かめる**（Premise の `failureNotReproducible` / `failureChanged`。`Runner+Flakiness.swift:41-53`）。DESIGN.md の縮小は、元の反例を「現在の最良」として、再現を確かめずに使い始める。同期の fixture では決定性の前提（§3.4）から再現するはずだが、Phase 2（TCA）と Phase 3（非同期）では、ここで再現しなければ縮小の結果全体が意味を失う。候補 1 回分の費用で検出できる。提案 1。
2. **長さと要素を同時に縮める操作**（Premise の `collectionPass`。`ShrinkMachine.swift:71-88`）。`Gen.array(of:count:)` は長さを先に引く（DESIGN.md §3.3）。P2 で要素の値だけを削除すると、長さが残るので、後ろの値（次のステップの種類の添字など）が要素として読まれてずれる。長さを 1 減らして要素 1 つ分の値を削除する候補なら、ずれない。ただし、要素の値の範囲を知るには、`Gen.array` が要素の境界を記録する必要がある（Premise の span に当たる情報）。Phase 1 の fixture（Cart、SyncSearch）は配列の payload をほぼ使わないので、効果は PR-10 で測ってから決める。提案 2。
3. **再生用の選択列を、issue の文面にも短く載せる**（Premise の `premise-trace-v1:` blob と「Replay:」の行。`FailureFormatter.swift:69-81`）。DESIGN.md §7.2 の文面は seed と試行番号を載せるが、§3.4 の 2 のとおり、seed だけでは単一の試行を再現できない。選択列は codec がなくても作れる（`UInt64` の列とメタデータ）ので、添付がない場合でも、文面から `replay(choices:)` に渡せる。提案 3。
4. **失敗の段階を分けて記録する**（Premise の `StateMachineFailure.Phase`: `stateFactory` / `initialize` / `precondition` / `rule` / `invariant` / `teardown`）。DESIGN.md は `systemError(phase:)` で `makeSystem` / `generate` / `send` / `snapshot` を分けている。Premise にあって DESIGN.md にないのは **事前条件（`isEnabled`）の評価中の失敗** と **teardown の失敗** の区別。`isEnabled` は throw しない設計（§3.3）なので前者は不要。`tearDown` の失敗の扱いは §3.1 を確認する必要がある（「確認できなかったこと」）。
5. **プログラムの 1 行表示**（Premise の `index. rule(arg) -> outputs`。`StateMachineProgramStep.swift:27-32`）。反例の文面の形として参考にする。DESIGN.md の文面の書式は §7.2 で「手数」を載せるとだけ書いている。具体的な書式は PR-9 で決める（変更提案にはしない）。

## 取り込まない点

| 項目 | どちらの | 理由 |
| --- | --- | --- |
| 有効な規則の中の添字を記録する | Premise（`StateMachineExecution.swift:97-103`） | 削除で意味が変わる。DESIGN.md D6（固定の添字、無効なら棄却）で解決済み |
| 引数の生成に失敗した規則を飛ばして次の規則を試す（回転） | Premise（同上） | 1 つの記録値が状態によって別の規則になり、再生の意味が不安定になる。DESIGN.md は棄却（`GenerationStop.rejected`）で扱う |
| span が規則の選択値を含まない | Premise（`StateMachineRuleFactory.swift:26-34`） | ステップ単位の削除ができない。DESIGN.md の `stepEnds` を維持 |
| 生の値を記録し、剰余で値にする | Premise（`PremiseData.swift:28-44`） | 生の値を縮めても値が小さくなるとは限らない。DESIGN.md の「使った値を記録」「multiplyHigh」を維持 |
| 途中で尽きた候補を 0 で埋めて続ける | Premise（`ReplayProvider.swift:15-23`） | 埋めた分だけステップが増えうる。厳密な再生でも尽きたことを検出できない。DESIGN.md の 2 つの読み取りの規則を維持 |
| 採用条件に「小さいか」の比較がない／作った候補を保存する | 両方 | §Premise 2.4 の欠陥の原因。DESIGN.md §4.3 を維持 |
| エラーの文字列で同じ失敗かを判定する | Premise（`StateMachineShrinking.swift:102-107`） | 文字列に値が入ると、より小さい反例を棄却する。DESIGN.md は仕様 ID と種別で判定する |
| 予算を採用の回数で数える／予算なし | Premise／SwiftQC | 試行の費用（新しいシステムの生成と `tearDown`）に比例しない。DESIGN.md の候補の回数を維持 |
| 事前条件を生成の後に判定し、引き直す | SwiftQC（`StatefulRunner.swift:173-176`） | dead end と区別できず、上限で打ち切ると成功扱いになる。DESIGN.md の `isEnabled` を先に評価する方式を維持 |
| 事前条件の失敗を縮小の候補の失敗として採用する | SwiftQC（`StatefulRunner.swift:430-433`） | 欠陥（§SwiftQC 2.3） |
| 記号的な参照（`Var`、`concretize`、`resolver`） | SwiftQC | Phase 1 は外部 Action だけを生成し、ID は State から選ぶ。参照の解決に失敗すると `fatalError` で落ちる設計は採らない。将来、参照が要る場合は、解決できなければ棄却する形にする |
| bundle（実行ごとの共有領域を TaskLocal で渡す） | Premise | `generate(state)` が状態を受け取るので、Phase 1 では不要。`@unchecked Sendable` とロックが要る |
| `withKnownIssue(isIntermittent: true)` で縮小中の issue を抑える | SwiftQC（`PropertyRunner.swift:26-53`） | 利用者の本物の issue まで「既知の問題」として隠す。DESIGN.md §7.2 のとおり Core は issue を出さず、判定は仕様の戻り値で行う。代わりに利用者向けの文書で制約を書く（提案 4） |
| 並行の検査（`parallel`） | SwiftQC | 線形化の検査も縮小も実装されていない（§SwiftQC 3.3）。Phase 1 の範囲外でもある |
| 保存した失敗を先に再生する database | Premise | DESIGN.md §1.2 の範囲外（保存は利用者の責任）。Phase 4 以降の候補 |
| seed を省くと乱数 | 両方 | DESIGN.md D5（既定 0） |
| `@MainActor` を使わず、状態に `Sendable` を要求する | 両方 | TCA の Store と非 `Sendable` な State を扱えない。DESIGN.md D2（`@MainActor @Sendable` のクロージャ）を維持 |

**コードを取り込む場合の条件（参考）。** 今回はコードを取り込まない。将来取り込むなら:

- Premise（MIT）: 取り込んだ部分に、著作権表示（"Copyright (c) 2026 Conjecture Contributors"）と許諾の文を残す。StateCheck は Apache-2.0 なので、MIT のコードを含めることはできる。
- SwiftQC（Apache-2.0）: ライセンスの写しを付け、変更したファイルに変更した旨を書く。NOTICE ファイルはないので、NOTICE の転記は要らない。StateCheck と同じライセンス。

## DESIGN.md への変更提案

この文書では DESIGN.md を変更していない。以下は提案。

1. **§4.2（または §4.3 の前）に「縮小前の再現の確認」を足す。** 元の反例の選択列を、新しいシステムで厳密な読み取りで 1 回再実行する。同じ主違反（仕様 ID と種別）が再現しなければ、縮小をせず、元の反例をそのまま返し、`ShrinkStatistics` に `originalNotReproduced`（仮称）を記録する。主違反が別の仕様に変われば `originalChanged`（仮称）。この 1 回は `maxCandidates` に数える。どちらの場合も結果を `isTimingDependent` と同様に「再現性が確認できない」と示す印を付けるかどうかは、§3.5 の結果型の変更になるので、PR-6 の前に決める。根拠: Premise の `Runner+Flakiness.swift:41-53`。Phase 2・3 で決定性の前提が崩れたときに、縮小の結果を誤って信用しないため。
2. **§4.2 の P2 に、長さと要素を同時に削除する変種を「測る候補」として足す。** 「`Gen.array` が記録した長さを 1 減らし、要素 1 つ分の値を削除する」。要素の境界を知るために、`ChoiceSequence` の内部（JSON には出さない）に、`Gen.array` の要素ごとの範囲を記録する。P4・P5 と同じく、PR-10 の除外実験で寄与を示せた場合だけ残す。根拠: Premise の `collectionPass`（`ShrinkMachine.swift:71-88`）。
3. **§7.2 の issue の文面に、縮小後の選択列を載せる。** `OutputPolicy` が許し、値の数が一定以下（例: 256 個以下、暫定）のときだけ。メタデータ（`generatorFingerprint` など）も含め、`replay(choices:)` にそのまま渡せる形にする。根拠: §3.4 の 2 のとおり seed だけでは単一の試行を再現できない。Premise の再現用 blob（`ChoiceTrace.swift:64-68`、`FailureFormatter.swift:78-81`）。
4. **§3.2 または §7 に、利用者向けの制約として「仕様、`isEnabled`、`generate`、アダプターの中で `#expect` / `Issue.record` を呼ばない」を書く。** 探索と縮小は同じコードを何百回も実行するので、そこで記録した issue は、候補ごとに重複して記録される。Core はそれを検出も抑制もできない（Core は Testing に依存しない。§7.2）。SwiftQC は `withKnownIssue` で抑えたが、利用者の本物の issue も隠すので採らない。
5. **§4.7 の T21 の隣に、「値が 0 の位置の後ろの値も縮む」回帰テストを足す。** 例: 選択列の先頭が 0 で、2 番目の値が 8 のときに違反する性質で、2 番目が 1 まで縮み、候補の数が一定以下で終わること。DESIGN.md の採用条件と重複除外ではこの欠陥は起きないはずだが、Premise の欠陥（§Premise 2.4）が示すとおり、パスの候補の作り方が「現在と同じ列」を出すと、採用条件の実装を誤ったときに無限に近い繰り返しになる。T21 と同じ PR-7 で入れる。
6. **§3.3 末尾の「既存ライブラリとの関係」の記述を、この文書への参照に置き換える。** 「T0 の結果: 縮小パスの P2〜P6 に相当するものは Premise にも SwiftQC にもない。取り込む点は prior-art.md を参照」。

変更しないことを確認した点: §4.1（固定の添字と棄却、使った値の記録、2 つの読み取りの規則）、§4.3（採用条件）、§4.4（候補の回数の予算）、P3 と P6 の設計、§7.2 の「探索中は報告しない」。いずれも、両ライブラリの欠陥を避ける形になっている。

## 確認できなかったこと

- **実行による確認はしていない。** §Premise 2.4（値が 0 の位置の欠陥）、§SwiftQC 2.3（事前条件の失敗の採用、`fatalError`）、両者の `#expect` の扱い、「1 と 8 だけが違反」の性質で 8 から縮まないことは、すべてコードからの推論。ビルドして確かめるなら、隔離した環境で行う。
- Premise の著作権表示が "Conjecture Contributors" で、リポジトリの所有者（brunogama）と違う理由。フォークや改名の経緯は調べていない。コードを取り込まないので、今回の結論には影響しない。
- Premise の縮小中の時間の上限（`timeoutSeconds`、`perExampleDeadlineSeconds`）が縮小の打ち切りに効くか。`Runner+Phases.swift`、`Runner+DetailedPhases.swift` の全体は読んでいない。
- Premise の `PremiseParallel`、`PremiseDatabase`、Fuzzing、SMT、CoverageGuided の詳細。縮小と stateful API に関係しないと判断して読んでいない。
- Premise の `Strategy` が持つ値ベースの `shrink`（`CollectionStrategies.swift:40-42` など）が、どの経路で使われるか。トレースの縮小とは別の古い経路と推測する。
- SwiftQC の `parallel` で、`property` クロージャが利用者に何を検査させる想定か（ドキュメント `SwiftQC/Documentation` は読んでいない）。
- SwiftQC が依存する `swift-testing` 0.7.0（パッケージ版）と、現在の Xcode 付属の Swift Testing を同時に使えるか。
- DESIGN.md §3.1 の `tearDown` の失敗をどう分類するか（取り込む点 4 に関連）。この文書の範囲では §3.1 を読み直していない。
