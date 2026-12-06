# U2 (b) レビュー（G29）

対象: X28 が実装した U2 (b)（`TestSystem.send` が `CancellationError` を投げ、その時点で `Task.isCancelled` が真なら探索タスクのキャンセルとして扱う。それ以外は `systemError(phase: .send)`）。実装者の報告は `.build/agent-reports/X28-report.md`。

## 検証

- `xcrun swift build --build-tests --disable-sandbox --scratch-path .build/agent-g29` — 成功。警告なし。
- `xcrun swift test --disable-sandbox --scratch-path .build/agent-g29 --filter SendCancellationTests` — 5 関数 6 ケース（再生は 3 引数）すべて合格。
- 全体の `xcrun swift test`（同じ scratch-path）も追加で実行し、Core 245 / Testing 25（既知 issue 6） / SPI 10 / Acceptance 14、失敗 0 を確認。既存テストの後退なし。

## 確認できたこと

1. **規則は決定 (b) どおり**。`TrialRunner.swift:347-357` の catch で、`error is CancellationError` と `Task.isCancelled` の両方を満たすときだけ `.interrupted(.cancelled, during: .send(stepIndex:))` にし、それ以外は従来どおり `systemError(error, phase: .send, ...)`。決定の条件より広くも狭くもない。Task.isCancelled は throw の直後の同一同期区間で調べるので、MainActor 直列実行で競合の余地はない。
2. **SPI イベントの除外は妥当**。`performStep` の `operation` は 2 種類だけで、アクション手は `system.send(action)`、イベント手は `simulation.applySimulationEvent(event)`。決定 (b) は `TestSystem.send` に限定しているので、`step.kind == .action` による除外は決定に合う。Core 内の `send` 呼び出しはこの 1 か所だけ（grep で確認）なので、探索・縮小候補（lenient 再生）・トレース再生・選択列再生・SPI 再生（アクション手）のすべてで規則が効く。
3. **手数の扱いは既存経路と一致**。ステップの記録（`steps.append`・`coverage.recordStep`・`recordGenerated`・`source?.finishStep()`）は送信の前に済む（`TrialRunner.swift:322-346`）。C2 の取り消しは記録前に止まる（`TrialEnd.interruptedOperation` は nil = 境界で終わった場合）のに対し、送信中の取り消しはすでに記録した手を `steps`・`sentStepCount`（= `steps.count`）・Coverage に含め、`lastObservedStepCount` は直前の境界のまま。これは送信中の `systemError` と同じ扱いで、§3.1 の「初回観測前の失敗」と「send が一部を処理した後の失敗」の区別、追加された §5.4 の文（DESIGN.md:785）と矛盾しない。`tearDown` は `TrialExecution.run` の 1 か所だけでちょうど 1 回呼ばれ、縮小のテストが 4 システム全部で `[1,1,1,1]` を確認。
4. **縮小は違反のまま `stoppedBy: cancelled`**。`Shrink.swift` の `run()` は `candidate.stop == .cancelled` で `stoppedBy = .cancelled` として `nil` を返し、`best` は据え置き。再生の確認が中断された場合も `finish(.cancelled)` で `best = original`。テスト `cancelledCandidateSendStopsShrinkingAndPreservesTheViolation` が `verdict == .violated`、`choices == originalChoices`、`stoppedBy == .cancelled`、中断した候補の送信とステップが `candidatesTried` / `coverage.shrinking`（steps == 3）に数えることを確認。§4.2（DESIGN.md:479）の確認 1 回の集計規則とも一致。
5. **隔離と優先順位**。`.incomplete(cancelled)` の判定は `.isolated` のときそのまま通る。`.notConfirmed` なら既存の規則で `isolationNotConfirmed` に昇格し（`TrialExecution.run`）、§3.4 の優先順位（isolationNotConfirmed > cancelled）どおり。
6. **再生**。`.incomplete` は `stopReason = .cancelled`（`ReplayRunner.swift:35`）。`ranEveryStep` は送信 2 / 入力 3 で偽になり、期待値との一致も `notReproduced(.stoppedBeforeEnd)` になる。§5.4 の一致条件（最後の入力手まで送ってから止まること）と整合。
7. **テストは決定的で、5 つの場面を確かめている**。すべて `ScriptedGate` の継続で同期を取り、実時間・スリープに依存しない。`send` の本体の中の `#expect(!Task.isCancelled)` / `#expect(Task.isCancelled)` が条件の後半をその場で検証する。(a) 探索の停止と `TrialEnd`・tearDown 1 回、(b) キャンセルされていないタスクからの `CancellationError` は `systemError`、(c) キャンセル済みタスクでの別のエラーは `systemError`（条件が `Task.isCancelled` だけ、`error is CancellationError` だけのどちらかでも誤分類しないことの両方が確認できる）、(d) 通常トレース・選択列・SPI トレースの 3 再生で手数と停止理由、(e) 縮小候補の中断で違反と反例を保持。
8. **公開 API と v1 ワイヤは不変**。差分は内部の catch の分岐、`Verdict` のドキュメントコメント、文書だけ。公開シグネチャの変更なし。`incomplete(cancelled)` と `stopReason: cancelled` は C2 経路で既に存在する値なので、v1 の出力形は変わらない（X28 の報告にあるゴールデン差分 0 と符合。API 比較スクリプトの再実行は今回は行っていない——報告に基づく記述）。
9. **文書は実装と一致**。DESIGN §3.4（:387-388）、§5.4（:785）、§10.1 U2 行（:1097）、`Results.swift` の `Verdict` コメント、README の制約 6、connection-probes.md のいずれも「send が投げ、Task.isCancelled が真のとき」と書いており、実装の条件と一致する。

## 指摘

### 重大

なし。

### 中程度

1. **`error is CancellationError` は「素の」`CancellationError` しか捕まえない（`TrialRunner.swift:352`）**。実装は決定 (b) の文言どおりで広がりはないが、決定の動機（Phase 2 の TCA アダプターがキャンセルを送信の例外で伝える）に対しては、アダプターがキャンセルを別のエラー型に包んで再送出すると（推測: `URLError(.cancelled)` や独自エラーへの含め直しなど）この規則は効かず、利用者には `systemError(phase: .send)` に見える。修正案: DESIGN §10.1 の U2 行に「包まれたキャンセルエラーは対象外で systemError のまま。Phase 2 でアダプターの実際の伝え方を確認して再判断する」旨を 1 文加える。実装を変える（例: `error as? CancellationError` や原因連鎖を辿る）のは決定の範囲を超えるので、Phase 2 のデータが出てからにすべき。

### 軽微

1. **SPI イベント手の除外が文書に明記されていない**。`step.kind == .action` による除外は X28 の報告にはあるが、DESIGN §3.4 / §10.1 と README は「`TestSystem.send` が」とだけ書いており、`applySimulationEvent` のエラーが対象外であることは読み手がプロトコルの対応から推論する必要がある。修正案: §10.1 U2 行に「SPI のイベント適用（`applySimulationEvent`）のエラーは対象外で、従来どおり systemError」の 1 文を足す。
2. **イベント手のエラーが `phase: .send` と `InterruptedOperation.send(stepIndex:)` で報される（`TrialRunner.swift:351`）**。`applySimulationEvent` の失敗なのにラベルが send になるのは、今回の差分で新しく入ったものではなく既存の振る舞い。`InterruptedOperation` にイベント用のケースがないため。Phase 1 では影響は報告の読みにくさだけ。修正案（任意）: イベント手用の中断操作ラベルを Phase 2 以降で検討。
3. **縮小テストのスクリプトが生成順に依存**。`ScriptedSystemFactory` の `call == 3` 分岐（`SendCancellationTests.swift:169`）は「確認が 1 回、削除候補の最初が 0 手、次が 1 手」という現在のパスの順序に固定されている。今日は決定的だが、`ShrinkPass.selected` の順序が変わると前提が崩れる。ファクトリ API が作成順でしか分岐できないため現状は許容。修正案（任意）: コメントに依存を明記（すでに「The first deletion candidate has zero steps…」と書いてあり、十分）。

## 推測と明示

- 中程度 1 の「アダプターがキャンセルを包む」シナリオは Phase 2 の実データがない時点での推測であり、実際の TCA アダプターが素の `CancellationError` を伝えるなら問題は起きない。
- 公開 API 差分 0 と v1 ゴールデン差分 0 は X28 の報告と差分の目視に基づく確認で、比較スクリプトの独立再実行はしていない。
