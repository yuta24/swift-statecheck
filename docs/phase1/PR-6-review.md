# PR-6 レビュー: 試行ランナーと探索

対象: 作業ツリーの未コミットの変更。`Sources/StateCheckCore/Exploration/TrialRunner.swift`、`Exploration.swift`、`Results.swift`、`Tests/StateCheckCoreTests/PR6ExplorationTests.swift`、`PR6BoundaryTests.swift`、`PR6ConfigurationTests.swift`。
根拠: DESIGN.md 改訂 2（§3.1、§3.4、§3.5、§4.2、§5.4、§6.2、§6.3、§8.2、§9.2）、PR-0/1/3/5a のレビューの申し送り、`Internal/Boundaries.swift`。
レビュアー: Claude Opus 5.5（実装は Codex）。

## 総評

マージしてよい水準。重大な問題はない。

- §3.1 の境界の手順どおりに実装されている。`awaitBoundary` の後、`currentBoundary()`、`snapshot()`、仕様の評価を、`await` を挟まない 1 つの同期区間で行う（`TrialRunner.swift:287-336`）。再判定が観測不能なら、残りの予算で待ち直す。
- チェック点 C1〜C3 の位置と、§3.4 の優先順位は設計どおり。`tearDown` は、システムを作ったすべての経路でちょうど 1 回呼ばれる。インスタンスの再利用は弱参照で検出する。決定性と coverage の規則も守られている。
- テストは §8.2 の PR-6 の分（T1–T3、T4(a)、T7、T9、T10、T14、T18、T19、T22、T23、T25）をおおむね検証している。制御時計とゲートを使い、実時間の sleep には頼っていない。

直したほうがよい点が 4 つある（中程度 1〜4）。

1. 待ち直しのループに中断点がない。アダプターによっては MainActor を占有して空回りする。
2. 生成器の失敗（`systemError(generate)`）の `InconclusiveTrial.choices` を再生しても、その失敗は再現しない。
3. 期限で止まった試行の隔離を確認できなかった場合、探索では実時間依存の印が立つ。縮小の候補で同じことが起きた場合は、立てる手段がない。
4. `observe` の再判定が非 timing 系の観測不能理由を最終的に `observationBudgetExceeded` に置き換える。Phase 1 のコードでは起きないが、Phase 3 の理由コードが消える。

設計で決まっていなかった点についての Codex の判断は、どちらも妥当と判断した。

- `runsExecuted` は factory を呼んだ試行の数。factory の例外と再利用の検出を含み、C1 で止まった試行は含まない。§5.2 の例 `runsExecuted: 7, failingRunIndex: 6` と整合する。ただし公開のドキュメントコメントに定義を書く必要がある（軽微 5）。
- 期限で止まった試行の隔離が未確認なら `incomplete(isolationNotConfirmed)` にし、`isTimingDependent` を真にする。§3.4 の優先順位（isolationNotConfirmed > explorationTimeLimit）に合い、実時間の影響も失わない。ただし縮小の経路とは対称になっていない（中程度 3）。

## 重大な問題

なし。

## 中程度の問題

### 中程度 1. 待ち直しのループに中断点がなく、MainActor を占有して空回りしうる

- 場所: `TrialRunner.swift:286-307`（特に `continue` の 306 行）。
- 内容: 再判定が観測不能で予算が残っていると、`awaitBoundary` をもう一度呼ぶ。MainActor の上の `async` 関数を MainActor から呼んでも、関数の中で実際に中断しなければ、呼び出し側は実行を手放さない。そのため、`awaitBoundary` がすぐに戻り、`currentBoundary()` が観測不能のままのアダプターでは、ループが MainActor を占有して回り続ける。
  - 実時間の時計では、観測予算（既定 2 秒）を使い切るまで空回りする。その間 MainActor 上の Effect は進めないので、結果は必ず `observationBudgetExceeded` になる。
  - 制御時計（テスト）では、時計が進まないので終わらない。
  - §3.1 は「`awaitBoundary` の戻り値はヒントで、古いことがある」と想定している。古い `.quiescent` を即座に返すアダプターは十分ありうる。
  - 推測: 実行では確かめていない。Swift の実行器の意味論から導いた結論。
- 修正案: 待ち直しの前に `await Task.yield()` を入れて MainActor を手放し、さらにこの経路のテストを足す（`ScriptedSystem` の `.immediate` と、非 timing 系の理由の `boundaryOverride` を組み合わせ、制御時計を `.custom` で進めて終わることを確かめる）。

### 中程度 2. `systemError(generate)` の `InconclusiveTrial.choices` では、その失敗を再生できない

- 場所: `TrialRunner.swift:214-218`（生成の失敗は `finishStep()` の前に起きる）、`Exploration.swift:158-166`、`ChoiceSource.recordedSequence`（確定したステップだけを返す）。
- 内容: seed からの生成で `generate` が投げると、そのステップの値は確定していないので `choices` に入らない。そのため、`InconclusiveTrial.choices` を `replay(choices:)` に渡すと、失敗の直前の境界で入力が尽き、`passed` で終わる。この点は PR-1 のレビューで申し送られていたが（PR-1-review.md の PR-6 の項）、PR-6 では扱われていない。
  - PR-9 の T16（改訂 2）は、「`Replay choices:` の行を復号して `replay(choices:)` に渡すと元の結果を再現する（`notQuiescent` / `systemError` の各 1 例）」を合格条件にしている。`systemError` の例に `generate` を選ぶと成り立たない。
- 修正案: 次のどちらかを PR-7 より前に決める。
  - (a) 失敗したステップの未確定の値に終端を付けて `InconclusiveTrial.choices` に入れる（PR-1 所有の `ChoiceSource` に内部のアクセサを足す）。推測: 種類の添字だけを引いてから `emptyDomain` / `invalidCount` で失敗する場合は、厳密な再生でも同じ `systemError(generate)` になる。seed での `rejected` は、厳密な再生では `choiceRejected` になるので再現しない。
  - (b) 「`generate` の `systemError` は選択列からは再現しない」と `InconclusiveTrial.choices` に書き、T16 の `systemError` の例を `send` に固定する。

### 中程度 3. 期限と隔離の未確認が重なった場合、縮小の経路では実時間依存の印を立てられない

- 場所: `Exploration.swift:157`、`Exploration.swift:167-168`、`TrialRunner.swift:151-157`。
- 内容: 探索の試行が期限で止まり、`tearDown` が `.notConfirmed` を返した場合、判定は `incomplete(isolationNotConfirmed)` になる。探索の経路では `trial.end?.reason == .timeLimit` を見て `isTimingDependent` を真にしている（168 行）。
  - 縮小の候補で同じことが起きると、PR-7 は `stoppedBy: isolationNotConfirmed` にするはずで、157 行は `stoppedBy == .timeLimit` と `timingDependentRejections` しか見ない。そのため、縮小の期限が結果に影響したのに `isTimingDependent == false` になる。
  - `ShrinkStatistics` は公開型で、この情報を入れる場所がない。
- 修正案: 内部の `ShrinkOutcome`（Boundaries.swift。PR-0 の所有）に `isTimingDependent: Bool` を足し、PR-7 は候補の `end?.reason == .timeLimit` でそれを立て、157 行でそれも見るようにする（PR-7 の説明に所有外の変更として書く）。

### 中程度 4. アダプターが返した非 timing 系の観測不能理由が、予算切れで `observationBudgetExceeded` に置き換わる

- 場所: `TrialRunner.swift:291-301`。
- 内容: 再判定の理由が timing 系でも `observerCancelled` でもなければ、予算を使い切るまで待ち直し、`observationBudgetExceeded` を返す。§3.1 の手順 3 の文言には合う。しかし §6.2 は、Phase 3 で決定的な観測不能理由（制御外の子タスクなど）を足すと定めている。今のままでは、それらがすべて実時間依存の `observationBudgetExceeded` になる。具体的には、理由が消え、`isTimingDependent` が誤って真になり、待つ必要のない予算を使い切る。
  - Phase 1 で定義されているコードはどちらも特別扱いされているので、Phase 1 の判定は正しい。
- 修正案: 「待ち直しても変わらない理由」をどう区別するか（例: `NotQuiescentReason` に「終端」の属性を足す、または予算切れのときに最後の再判定の理由を `detail` に残す）を、PR-P3 の課題として §6.2 に書いておく。PR-6 で直す必要はない。

## 軽微な問題

1. **待ち直しの予算で `ObservationBudget` の他のフィールドが落ちる。** `TrialRunner.swift:287` は `ObservationBudget(wallClock: remaining)` で作り直している。§6.3 は Phase 3 で実時間に依存しない予算のフィールドを足すことを検討するとしており、その場合に既定値へ戻ってしまう。修正案: `var budget = plan.observationBudget; budget.wallClock = remaining` のようにコピーを変更する。
2. **探索タスクのキャンセルで `send` が `CancellationError` を投げると `systemError(send)` になる。** `TrialRunner.swift:272-276`。優先順位（systemError > cancelled）には合う。しかし §3.4 は `observerCancelled` については「探索タスクがキャンセルされていれば `incomplete(cancelled)`」と決めており、`send` の同じ状況は決まっていない。推測: Phase 2 のアダプターが Task のキャンセルを `send` の例外で伝えると、利用者にはシステムの失敗に見える。修正案: `error is CancellationError && Task.isCancelled` を `cancelled` に写すかどうかを DESIGN §3.4 で決める。
3. **選択境界の数え方が 2 か所に分かれ、補助関数のコメントと食い違っている。** `TrialRunner.swift:233-250`。動作は §3.5 の定義どおりで、テストもそれを固定している（C2 で止まった試行と生成の失敗で `selectionBoundaries == 1`。`PR6BoundaryTests.swift:343`、`PR6ConfigurationTests.swift:104`）。しかし `TrialStop.countsAsSelectionBoundary`（`Coverage.swift:116-126`。PR-2 の所有）のコメントは、`cancelled` / `timeLimit` / `systemError` を「数えない」としている。また 246 行は `Coverage` の API を通さずに `selectionBoundaries += 1` を直接書いている（寛容な読み取りで有効な種類がない境界は `deadEnds` に数えない）。修正案: 補助関数のコメントを「`complete(at:)` の経路だけに使う」と直し、246 行の操作は `Coverage` に内部メソッドとして足す。
4. **縮小の期限で止まった候補も `incomplete(explorationTimeLimit)` になる。** `TrialRunner.swift:70`。`TrialPlan.deadline` は探索と縮小の早い方なので、コードが区別しない。修正案: PR-7 は判定のコードではなく `stop == .timeLimit` を見るよう、このファイルの `interrupted` にコメントで書く。
5. **`runsExecuted` の定義が公開のドキュメントにない。** `Results.swift:135`。修正案: 「factory を呼んだ試行の数。factory の例外と再利用の検出を含み、C1 で止まった試行は含まない。`failingRunIndex == runsExecuted - 1`」とコメントに書き、DESIGN §3.5 にも足す。
6. **`explore` の `.invalidTrace` を `preconditionFailure` で落としている。** `Exploration.swift:169-170`。到達しないことは、`ChoiceSource` と `ActionGenerator` の実装（seed では `fail` を呼ばない。seed での `rejected` は `generatorFailure` に変える）から読み取れる。ただし不変条件は別の PR が所有するファイルにあり、そこが変わると利用者のテストプロセスが落ちる。修正案: `assertionFailure` にしたうえで `systemError(phase: .generate)` として扱い、プロセスを落とさない。
7. **テストの抜け。** いずれも挙動は読解では正しいが、回帰を防ぐテストがない。
   - `TrialIsolationTracker` の掃除（64 件を超えたときの `filter`。`TrialRunner.swift:33-36`）。
   - 待機中ではなく、`send` の途中で探索タスクがキャンセルされ、`send` が正常に戻る経路（T19 の「キャンセル」で、`TrialEnd.interruptedOperation == .awaitBoundary(stepCount: n)` になるはず）。
   - 非 timing 系の再判定理由で予算を使い切る経路（中程度 1、4）。
   - 寛容な読み取りで、有効な種類がない境界で入力が残っている経路（`deadEnds` に数えない動作）。

   修正案: 上の 4 つを `PR6BoundaryTests.swift` に足す。

## 後続 PR への申し送り

- **PR-7（縮小器）**
  - `runCandidate` は寛容な読み取りで実行し、記録した正規形を `choices` に入れている（`Exploration.swift:141`）。§9.2 の改訂 2 の条件を満たしており、縮小前の再現の確認にそのまま使える。PR-6 のテストは縮小のスタブの統計（`candidatesTried` など）を固定していない。`stoppedBy == .isolationNotConfirmed` の検査（`PR6BoundaryTests.swift:286`）は、縮小器を呼ばない経路のもの。
  - 候補の `isolation == nil` は「factory が投げてシステムがない」を意味する。隔離の未確認として扱わないこと。
  - 候補が期限で止まったかどうかは `stop == .timeLimit` か `end?.reason == .timeLimit` で判定する（軽微 4）。隔離の未確認と重なった場合の印は中程度 3 を参照。
  - T19 の「元の試行を閉じてから縮小が始まる」は、`runTrial` が `tearDown` を待ってから戻るので、構造上成り立つ。テストは PR-7 で書く。
  - `ShrinkOutcome.coverage` を、確認の 1 回を含めて埋めること。探索の coverage とは `Exploration.swift:156` で分けて渡される。
- **PR-8（再生）**
  - 厳密な再生は `runTrial(.strict(choices))` に `maxSteps = choices.stepEnds.count` を渡せば使える。上限で入力が残れば `choiceBoundaryMismatch` になる（`TrialRunner.swift:205-208`）。
  - `observedStepCount` は `end?.lastObservedStepCount ?? 0`、`sentStepCount` は `TrialOutcome.sentStepCount` から取る。
  - トレースの経路はステップを `TraceStep(action:)` で作り直すので、`kindName` は `nil` になる（`TrialRunner.swift:186`）。`TraceStep.kindName` のコメントと一致している。
  - `ExplorationConfiguration.validate()` は `private` なので、`replay` の `observationBudget` が負かどうかの検査は PR-8 で書く（`ActionGenerator.validate()` と `Specification.firstDuplicateID` は internal で再利用できる）。
- **PR-9（Swift Testing 連携）**
  - `generate` の `systemError` の選択列では再生できない（中程度 2）。T16 の例の選び方に注意する。
  - `.redacted` でも、メッセージ・状態・選択列はメモリ内の結果に残る（`retainsSecretsInMemoryUnderRedactedOutputPolicy` が固定している）。issue と添付に出す時点で方針を適用する。
- **PR-P3 / Phase 3**: 中程度 4（決定的な観測不能理由の扱い）と軽微 1（`ObservationBudget` のコピー）。
- **DESIGN.md**: 軽微 2（`send` が投げた `CancellationError`）と軽微 5（`runsExecuted` の定義）を §3.4 / §3.5 に追記する。

## 確認できたこと（実行したコマンドと結果つき）

### 実行したコマンド

PATH 上の swiftly 6.3.3 ではなく、`xcrun swift`（Apple Swift 6.4.2、arm64-apple-macosx27.2.0）を使った。

| コマンド | 結果 |
| --- | --- |
| `xcrun swift --version` | `Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1)` |
| `xcrun swift test --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-r6 --filter ExplorationTests` | 終了コード 0。`Test run with 33 tests in 1 suite passed` |
| `xcrun swift test --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-r6`（全テスト） | 終了コード 0。`Test run with 150 tests in 8 suites passed`。ログに `warning:` は 0 行 |
| `xcrun swift build --build-tests --scratch-path <新しいスクラッチ>` | 終了コード 0。`Build complete!`。`warning:` は 0 行（Swift 6 言語モードの並行性検査を含む） |

### 読解で確かめたこと

- **§3.1 の同期区間。** C3 の確認、`currentBoundary()`、`snapshot()`、`evaluateBoundary` / `evaluateInvariants` の間に `await` がない（`TrialRunner.swift:290-336`）。観測予算は境界ごとの最初の待機の開始時刻から測り、待ち直しには残りを渡す（284-300 行）。テスト `retriesUnobservableRecheckWithRemainingBudget` で、待機に渡した予算が 5 秒、3 秒の順であることを確認している。`rechecksAfterStateAdvancesDuringAwait` は、仕様に渡った状態（revision 1）と同時点の判定を照合しており、PR-3 レビューの指摘（生のイベントと仕様が受け取った状態も照合する）に応えている。
- **チェック点。**
  - C1 は `makeSystem` の前（`TrialRunner.swift:128`）。
  - C2 は `finishStep()` と `send` の前（257 行）。C2 で止まると、そのステップの値は選択列に入らない。
  - C3 は `awaitBoundary` が戻った後（290 行）。
  - C4 は縮小器に `checkpoint` として渡す（`Exploration.swift:143`）。
  - 実時間を読むのは、時計の `now()`（期限があるときのチェック点と、観測予算の計算）だけ。`SynchronousTestSystem` で期限を設定しなければ、判定に実時間を使わない（§3.4、§6.3）。
- **優先順位。** violation > systemError > notQuiescent > isolationNotConfirmed > cancelled > timeLimit が、各経路で設計どおりになっている。
  - `observerCancelled` は、探索タスクがキャンセルされたときだけ `cancelled` に負ける（302 行）。
  - 予算切れは期限に勝つ。
  - 隔離の未確認は、passed と incomplete だけを上書きする（151-157 行）。
  - それぞれ `cancellingWhileWaitingOutranksObserverCancellationAndDeadline`、`expiredObservationBudgetOutranksExplorationDeadline`、`sendErrorOutranksCancellationDeadlineAndUnconfirmedIsolation`、`confirmedViolationOutranksCancellationAndDeadline` が固定している。
- **`isTimingDependent`。**
  - 探索中の `observationBudgetExceeded` で真になる（アダプターのヒントの理由を使う場合も含む）。
  - `incomplete(explorationTimeLimit)` と、期限で止まった試行の隔離の未確認で真になる。
  - 縮小の統計（`timingDependentRejections > 0`、`stoppedBy == .timeLimit`）でも真になる（`Exploration.swift:157-168`）。
  - キャンセルと `observerCancelled` では偽。
- **隔離。**
  - `tearDown` は `execute` の後に 1 回だけ呼ぶ（`TrialRunner.swift:150`）。
  - factory が投げた場合と、再利用を検出した場合は呼ばない。再利用を検出した場合、そのインスタンスはすでに前の試行で 1 回呼ばれている。
  - `TrialEnd` の `interruptedOperation` と `lastObservedStepCount` は、`send` / `awaitBoundary` / `snapshot` の各中断と、境界での終了で正しい。初期境界も観測できなかった場合は `nil`。
  - 次の試行は、passed 以外では始めない（`Exploration.swift:172` の `break`）。違反しても、隔離を確認できなければ縮小しない（137 行）。
  - 再利用は、クラスのときだけ `ObjectIdentifier` と弱参照で検出する。解放済みのアドレスの再利用で誤検出しないこと、離れた試行の間（`first` → `second` → `first`）でも検出することを確認した（`stopsWhenIsolationIsUnconfirmedOrAnInstanceRecurs`）。
- **決定性。** run seed は master の SplitMix64 の `r` 回目の出力（`Exploration.swift:127`）。結果の内容と順序を決めるのに、`Dictionary` / `Set` の走査順を使っていない。`Coverage.merge` は加算だけで、tracker の辞書は出力に関わらない。T4(a) は、5 回の判定・coverage・`runsExecuted`・選択列・ステップ・run seed の一致と、厳密な再生での再現を検査している。
- **coverage。** 選択境界は、違反の境界と `maxSteps` に達した境界を除き、dead end を含む（`countsSelectionsAndAllEvaluationsAtViolation` の `maxSteps` 2 と 4）。違反の境界でもすべての仕様を評価して数える（`applied == 2`、`evaluated == 3`）。探索と縮小の coverage は別々に組み立てる。
- **生成器の失敗の分類。** seed での `emptyDomain` / `invalidCount` / `rejected` / `exhausted` は、どれも `systemError(generate)` で、`send` しない（`reportsSeededGeneratorFailuresWithoutSending`）。PR-1 の申し送り（`invalidTraceReason` をシステムを作る前に確認、`hasRemainingInput` をステップの前に確認、`finishStep()` を `send` の直前に呼ぶ、`strictReplayReason`、`generatorFailure` は systemError）はすべて守られている。
- **非 `Sendable`。** `exploresWithNonSendableStateAndAction` で、可変参照ではないクラスを含む State と Action の探索がコンパイルでき、動く（T25）。
- **クラッシュしうる箇所。**
  - `source!`（215 行）: 生成の入力では必ず値がある。
  - `preconditionFailure`（230 行）: 外側の Optional で観測済みを区別しているので、`State` が Optional でも到達しない（`executesConcreteTraceWithOptionalStateAndActions`）。
  - `makeCounterexample` の `preconditionFailure`: 生成された違反なら観測と選択列が必ずある。
  - いずれも到達しないと判断した（軽微 6 を除く）。
- **公開 API。** `Results.swift` の変更は `Verdict.status` の本体だけ。`DESIGN.md` の差分（U1 の決定の記録）は着手時からあったもので、PR-6 の変更ではない（実装者の報告による。差分の内容とも矛盾しない）。
