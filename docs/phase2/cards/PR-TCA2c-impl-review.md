# PR-TCA2c 実装レビュー（Task G95）

レビュー対象: 未コミットの作業ツリー（基点 `a304367`（旧 `1481a72`））。Codex X93 の実装。報告は `.build/agent-reports/X93-report.md`。経緯は [TCA-adapter-deep-review.md](TCA-adapter-deep-review.md)（C77、冒頭追記あり）・[同 reproduction](TCA-adapter-deep-review-reproduction.md)（C90）・[同 verification](TCA-adapter-deep-review-verification.md)（G91）。

対象ファイル: `Sources/StateCheckTCA/{EffectTracker,StoreSystem}.swift`、`Tests/StateCheckTCATests/{StoreIsolationTests,StoreTrialProbe}.swift`、`docs/phase2/DESIGN.md`（§3.3・§8）、`TCA-adapter-deep-review.md` の冒頭追記。

方法は静的読解のみ（ビルド・テストは実行していない）。行番号は作業ツリーのもの。

## 総評

**重大 0、中程度 0、軽微 3。**

修正 1・2 は C90 §4.2 の推奨（修正 1・2 のみをコードに入れ、中程度 2 は文書追記で扱う）にそのまま沿っている。回帰テスト 4 関数（5 ケース）は、X93 が主張する内容を偽合格なしに検査している。公開 API・Core・ワイヤの差分 0 の主張も、diff の範囲（内部メンバーとテストヘルパーだけ）から裏づけられる。コミットを妨げる修正はない。

## 1. 修正内容の照合

### 修正 1 — `permitDelivery` の検査順序と閉鎖後の記録

`EffectTracker.swift:51` に `effectSenderOutlivedBody` を `diagnostic` と別の記録として追加し、`permitDelivery(from:)`（`EffectTracker.swift:90–103`）で送信元の本体検査を `guard isOpen, !Task.isCancelled`（`:96`）より先に行う。本体が `.running` でなければ `effectSenderOutlivedBody = true` を記録し、`stopDelivery(reason: "invalidEffectSender")`（`:93`）を呼んで配送を破棄する。

- **C90 §4.2 修正 1 どおり**。「診断（最初の理由）」と「寿命を超えた送信口の使用」を別に持つという条件付けも守られている。`stopDelivery` は `if diagnostic == nil` で最初の理由を保持する（`EffectTracker.swift:85–87`）ため、確認窓で `trialTearDown` が先に設定されていても `invalidEffectSender` で上書きされず、境界 `detail` の意味は変わらない（テスト `StoreIsolationTests.swift:34–39` が `trialTearDown` の維持を固定）。
- **MainActor の前提**。`bodies`・`diagnostic`・`effectSenderOutlivedBody` の読み書きはすべて MainActor の同期区間で行われる。`permitDelivery` を呼ぶのは `StoreDelivery.run` の送信口クロージャと `.send` 変換（`StoreSystem.swift:133, 154`）だけで、どちらも MainActor 上。競合の入り口はない。
- **取消との順序**。送信元検査が `Task.isCancelled` より先になったが、偽記録はない。本体が生きている間は `bodies[id] == .running` なので送信元検査を通過し、取消済みなら従来どおり `:96` で捨てられる（何も記録しない）。本体が終わった後の送信は本体からは届かず、子 Task・コールバックなど試行外の経路だけが `:91–94` に届くため、記録されるのは「寿命を超えた使用」の証拠のみ。偽陽性の経路は見つからなかった。
- **既存の診断との整合**。ゲートが開いている場合の `invalidEffectSender`（T07、`StoreEffectTests.swift:311–331`）と、生きた本体からの `externalActionFromEffect`（同 `:296–309`）の挙動は不変。既存テストで壊れる箇所はない（§3 を参照）。
- 軽微な副作用 2 点は §4.2・§4.3 に記す。

### 修正 2 — `tearDown` の `.notConfirmed` と理由の順序

`StoreSystem.swift:98` で `effectSenderOutlivedBody` を `failures` に加える。順序は未終了 ID（`:97`）→ 送信口（`:98`）→ 依存（`:99`）で、C90 §4.2 修正 2 の指定（本体 → 本件 → 依存）どおり。隔離判定は確認 Task（`:94–101`）の中で行われ、閉鎖は `tearDown` の同期区間（`:85–91`）で済んでいるため、確認窓の中で検出した使用も記録に反映される。二回目以降の `tearDown` は保存済み Task の値を返す（`:83, 102–103`）ため、報告確定後の使用は報告に反映されない — これは DESIGN §8 の限界の記述（`DESIGN.md:334`）と一致し、テスト `expiredSenderAfterIsolationReport`（`StoreIsolationTests.swift:75–91`）が固定している。

### 中程度 2 をコードで変えなかった判断

`StoreSystem.send` の `guard tracker.isOpen`（`StoreSystem.swift:65`）は変更されておらず、手と手の間の閉鎖でも `.deliveryClosed` を投げる。X93 の理由（値を持たない既存の enum ケースに理由を渡せない、通常の `explore` ではこの区間に中断点がないため `deliveryClosed` に到達しない、Core・ワイヤを変えずに済む）は、C90 §4.2（「いま (a) を入れる利点は小さい」）と G91 §3（(a) の三つの代償を確認し見送りに同意）と一致する。DESIGN §3.3 手順 3 への「手と手の間の診断で配送が閉じた場合も `.deliveryClosed` を投げる。通常の `explore …` では、観測から次の `send` まで中断点がないため、この区間に診断は入らない」（`DESIGN.md:225`）の追記も、C90 §4.2 の推奨文言に沿っている。判断は妥当。C90 が「必要なら」とした `deliveryClosed` の `CustomStringConvertible` 化（閉鎖理由の description への載せ方）は実装されていないが、任意の提案なので不足ではない。

## 2. 回帰テストの検査（4 関数・5 ケース）

| テスト | 対象 | 偽合格の有無 |
| --- | --- | --- |
| `expiredSenderDuringIsolationConfirmation`（`StoreIsolationTests.swift:10–47`） | 修正 1 の閉鎖後記録（確認窓）＋修正 2 | なし |
| `expiredSenderAfterFinalObservation`（`:49–73`） | 最後の観測の直後（C77 のラッパー窓）→ `passed` が `incomplete(isolationNotConfirmed)` になる | なし |
| `expiredSenderAfterIsolationReport`（`:75–91`） | 報告確定後の限界（キャッシュされた `.isolated`）と tracker への記録 | なし |
| `naturallyEscapedSender(yields:)`（`:93–148`、[0, 1]） | C90 §4.2 の回帰テスト提案 2 点。Core への中断点追加の検知（canary） | なし（軽微 1 の留意あり） |

- **決定性**。新規テストに実時間の `sleep` はない。順序は通知で作る: `IsolationClock` のゲート（`:31`、2 秒の確認窓タイマーのみに使用）、`BodyHold`、`Fixture.Gate`。`naturallyEscapedSender` の `yields=0` 経路だけは観測予算 1 秒が実時間で満了する（`:99`）が、これは予算機構そのものの検査で、verdict を `notQuiescent(observationBudgetExceeded)` と `isTimingDependent == true`（`:129–133`）に固定している。既存の T06/T07 と同じ作法。
- **テスト用タイマーの使い分け**。`expiredSenderDuringIsolationConfirmation` は最初の本体の終了を `await firstTask.finish()` と `tracker.endedCount == 1` の追跡状態（`:24–25`）で確認し、`IsolationClock` のタイマーを確認窓の 2 秒だけに使う（`:31–32`）。このテスト内で `clock.sleep` が他に起きる経路はなく、G91 §2 が指摘した「2 秒枝が観測タイマーに一致しうる」脆弱さは解消されている。
- **`yields=1` が `incomplete(isolationNotConfirmed)` になった点の説明**。X93 は「C90 の閉鎖後の観測だけでは隔離報告が確定済みかは分からない」と説明し、テストは 2 手目まで進めて送信口を呼んだ時点の閉鎖を `wasOpen`（`:111, 135`）で検査し、隔離結果の両順序を switch で受け入れる（`:138–146`）。筋が通っている。この switch が偽合格にならないことは次の理由で確認した。`.isolated` かつ `passed` の分岐に届くには、フラグが未記録のまま確認 Task の `failures` 計算を過ぎる必要があり、それは閉鎖後の送信（`wasOpen == false`）を意味する。一方 Core に中断点が入って送信が開いた窓に届いた場合は、フラグが立ち、`notQuiescent` または `systemError` になるため、どちらの分岐の期待（`:142` `:144–145`）にも合わず失敗する。証拠喪失（`passed` ＋ `.isolated` ＋ フラグ記録あり）は起こり得ない。
- `expiredSenderAfterFinalObservation` は、`StoreTrialProbe.beforeTearDown`（`StoreTrialProbe.swift:29, 60`）で観測直後・閉鎖前の窓を決定的に作り、境界が `.quiescent` であること（`:56`）と verdict・隔離・計数（`:67–72`）を明示的に assert する。G91 §2 の「回帰テストへの昇格時は assert の明示化を」という条件を満たす。

## 3. 既存テスト・API への影響

- **既存テスト**: T05（`StoreEffectTests.swift:130–179`）・T07（`:296–344`）・T08（`StoreIsolationTests.swift:150–412`）を読んだ。T07 の終了済み送信口はゲートが開いた状態で呼ばれ、送信元検査は旧順序と同じ結果（`invalidEffectSender` 記録・配送拒否）になる。T08 系は終了済み送信口を使わないため、`effectSenderOutlivedBody` が立つ経路はなく、期待する `notConfirmed` の理由文字列（例: `:263–265`）に影響しない。T05・T06 は `tearDown` の隔離理由を検査しない。影響なし。
- **公開 API の差分 0**: `effectSenderOutlivedBody` は internal の `EffectTracker` への `private(set)` 追加（`EffectTracker.swift:51`）、`StoreSystem` へは private な `failures` 計算の追加のみ。`StoreTrialProbe` はテストターゲットの型。diff に public 宣言の追加・変更はなく、X93 の symbolgraph 比較（差分 0）の主張と矛盾しない。
- **Core・ワイヤ不変**: `Sources/StateCheckCore` とワイヤ関連の diff は 0。`IsolationReport.notConfirmed(reason:)` の自由文字列に `effectSenderOutlivedBody` が加わるだけで、G91 §3 が確認した `TrialRunner` の verdict 規則（`notQuiescent` は維持、`passed`／`incomplete` は `incomplete(isolationNotConfirmed)`）と `yields=0`・`expiredSenderAfterFinalObservation` の期待値は一致する。

## 4. 文書との整合

- **DESIGN §3.3 手順 3**（`DESIGN.md:225`）: `.isolated` の条件への「送信口の使用が記録されていなければ」の追加、理由の三順序、閉鎖後も記録し最初の境界診断を保持する、手と手の間の `.deliveryClosed`、中断点がないため到達しない — すべて実装と一致。言い過ぎはない。
- **DESIGN §8**（`DESIGN.md:334`）: 「観測待ちの最中に使った場合に限り観測不能として検出」「隔離確認中の使用は隔離報告に残る」「`tearDown` が返った後は報告に反映できない」— 3 文とも実装（`:96` の経路、`StoreSystem.swift:98`、`:83` のキャッシュ）と一致。
- **精査カードの冒頭追記**（`TCA-adapter-deep-review.md` 冒頭）: C90・G91 への引き下げの経緯、PR-TCA2c の修正内容、DESIGN への追記の要約 — 実装・文書と一致し、言い過ぎはない。

## 5. 軽微

### 軽微 1 — `yields=0` 分岐は MainActor のジョブ順序と実時間の予算窓に依存する

`naturallyEscapedSender` の `yields=0`（`StoreIsolationTests.swift:127–133`）は、逃げた Task が本体終了の後処理より先に走ること（MainActor のジョブの FIFO 順序）と、その送信が Core の観測待ちの最中に届くことに依存する。C90 §5 と G91 §1 自身が「Swift の言語仕様の保証ではない」と注意している挙動で、実行器の変更や Core への中断点追加が起きると `#expect(wasOpen)`（`:128`）や verdict の期待が偽失敗（flaky）になり得る。canary としての目的（変化の検知）には合致するが、偽合格ではなく偽失敗のリスクがある点を記録する。テスト内コメントは `yields=1` の順序（`:138–139`）にのみあるため、`yields=0` の依存もコメントで明記するか、将来の flaky 時はこの依存を疑うこと。

### 軽微 2 — 終了済み送信口＋外部 Action の診断が `externalActionFromEffect` から `invalidEffectSender` に変わる

検査順序の入れ替えにより、終了済み送信口からの外部 Action は送信元検査で先に落ちるため、診断は `externalActionFromEffect` ではなく `invalidEffectSender` になる（`EffectTracker.swift:91–97`）。より根本的な違反を先に報告する改善と考えられるが、診断の優先順位の変更としては無自覚なままだと追跡を混乱させ得る。該当する既存テストはなく、影響は確認済み。DESIGN §3.2 の診断表に優先順位を一言添えるか、テストを一つ足すと親切。

### 軽微 3 — 閉鎖後の送信元検査失敗でも `resolveObservers()` が走る

ゲートが閉じた状態での送信元検査失敗は `stopDelivery`（`EffectTracker.swift:93` → `:85–87`）経由で `resolveObservers()` を呼ぶ。確認窓では観測者が空なので無害で、診断で閉じた後の活動中の観測でも、影響は取消済み観測者の解放がわずかに前倒しになるだけ（解放値は `currentBoundary()` で、診断が消えることはないため同値）。害を確認できなかったが、検査の順序変更に付随する副作用として記録する。

## 6. コミット前に必要な修正

なし。軽微 1–3 はいずれも記録・任意改善であり、コミットを妨げない。X93 の検証（両 TCA 版と trait 無効の 3 構成で全スイート合格、追加ケース 5 回反復合格、symbolgraph 差分 0）は報告の範囲で整合し、本レビューは静的読解で矛盾を見つけられなかった。

## Codex の対応

- 軽微 1（対応）`naturallyEscapedSender` の `yields=0` 分岐に、MainActor のジョブ順序と実時間の観測予算に依存することを明記した。
- 軽微 2（対応）DESIGN §3.2 に、終了済み送信口からの外部 Action では送信元の検査が優先されると追記した。既存の fixture から、配送が開いた状態で終了済み送信口に外部 Action を渡し、`invalidEffectSender` と配送件数 0 を確かめる回帰テストを追加した。
- 軽微 3（見送り）境界診断は保持され、隔離確認窓に観測者はいない。指摘を §5 に記録し、`resolveObservers()` の呼び出し順序は維持した。

## G98 再確認

Codex X97 の対応を、作業ツリーの行番号で静的に照合した（ビルド・テストは実行していない）。見る範囲は PR-TCA2c の差分（`Tests/StateCheckTCATests/StoreIsolationTests.swift`、`docs/phase2/DESIGN.md`、本レビュー文書）。

### 軽微 1 — 解消

`naturallyEscapedSender` の `yields == 0` 枝に、依存の説明コメントが追加された（`StoreIsolationTests.swift:146–148`）。本文は「MainActor のジョブ順序に依存する canary であり、逃げた送信が本体終了の後・試行の観測再開の前・実時間の予算が開いたままの間に走る必要がある」と述べており、§5 軽微 1 で指摘した依存（ジョブ順序と実時間の予算窓）を正確に記している。`#expect(wasOpen)`（`:149`）の前に置かれているため、将来の flaky 時にまずこの依存を疑う導線にもなる。§5 軽微 1 の要請を満たす。

### 軽微 2 — 解消

- **テスト**。`expiredSenderDiagnosticTakesPrecedenceForAnExternalAction`（`StoreIsolationTests.swift:10–26`）を追加。既存 fixture と同じ作法で、本体終了後にゲートが開いた状態で終了済み送信口から外部 Action を渡し、境界が `notQuiescent(observationBudgetExceeded, detail: "invalidEffectSender, unfinishedEffectIDs=[]")`（`:21–23`）で、`permittedDeliveries == 0` と `reducerArrivals == 0`（`:24–25`）を assert する。偽合格の経路は見つからなかった。外部 Action の検査が先に行われる旧順序なら診断は `externalActionFromEffect` になり detail が変わって失敗する。Action が reducer に届けば `reducerArrivals` が 1 以上になり、届けられずに新しい本体が登録されても `unfinishedEffectIDs` が空でなくなる。検査順序の実装（`EffectTracker.swift:91–99`、送信元検査が `:96` の開閉・取消検査と `:97` の外部 Action 検査より先）とも一致する。
- **文書**。DESIGN §3.2 の「帰属・観測に失敗する」行に「終了済み送信口からの外部 Action では、送信元の検査が優先され、この送信の診断は `invalidEffectSender` になる」を追記（`DESIGN.md:207`）。実装どおりで、`.send` 変換（送信元 ID を持たない経路、`StoreSystem.swift:133`）には及ばない限定の書き方なので言い過ぎはない。
- 留意（記録のみ）。新規テストの `awaitBoundary(budget: .default)`（`:16, 21`）は、返る前に既定の予算を実時間で満了まで待つ（`EffectTracker.swift:118–127` の経路。診断で閉じた後の current は `.notQuiescent` なので観測可能にならない）。結果は決定的で偽合格ではないが、`.zero` でも同値ですぐ返る。既存の `expiredSenderAfterIsolationReport`（`:99`）と同じ作法であり、変更を求めない。

### 軽微 3 — 見送り（妥当）

`stopDelivery` は引き続き先頭で `resolveObservers()` を呼ぶ（`EffectTracker.swift:85–88`）。コードの変更はなく、見送り理由（最初の境界診断は保持される、隔離確認窓に観測者はいない）は §5 軽微 3 に記録済みで、G95 時点の害の分析に変わりはない。見送りは妥当。

### 新規問題

なし。製品ソース（`EffectTracker.swift`・`StoreSystem.swift`）は X93 から変更されておらず、本レビューが引用した行番号（`:51`・`:85–87`・`:90–103`、`StoreSystem.swift:98`）が現行ツリーと一致することで確認した。§3.2 追記により文書と実装の矛盾は生まれていない。X97 の報告にある全構成合格（296/337 件）は報告の範囲で整合し、静的読解で矛盾を見つけられなかった。

### 総評

指摘 3 件のうち軽微 1・2 は解消、軽微 3 は見送りの理由が妥当。新規問題 0。**コミット可能。**
