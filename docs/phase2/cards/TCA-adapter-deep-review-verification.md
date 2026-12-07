# TCA アダプター精査（C77）の再現検証（Task G91）

検証者: Pi（G91）。オーケストレーター: Claude。

対象は C77 の [TCA-adapter-deep-review.md](TCA-adapter-deep-review.md) と、C90 の再現報告 `.build/agent-reports/C90-report.md`。C90 が実測した `ff47666`（旧 `2e7c69a`）と検証時点の main `a304367`（旧 `1481a72`）の間で `Sources/` と `docs/phase2/DESIGN.md` に差分がないことは `git diff ff47666..a304367 --stat`（旧 `2e7c69a..1481a72`）で確認した。方法は静的読解のみ（ビルド・テストは実行していない）。C90 の実測ログ（`c90-test.log`、`c90-test3.log`）も読み、§2.2 の 24 通りの表と突き合わせた。

## 結論: **同意**

C90 の結論 — 「2 件とも C77 の言うとおり再現するが、通常の `explore { StoreSystem(...) }` では到達しない。中程度 → 軽微に下げ、修正 1・2 と文書追記、回帰テスト 2 点を推奨。中程度 2 の (a) は見送り」 — に同意する。静的検証でも C90 が挙げた根拠に反する中断点は見つからず、重大度の引き下げと修正案の取捨選択は妥当と判断する。細かい指摘を §5 に 3 点。

## 1. 「通常の構成では到達しない」の静的検証

C90 の「Core は `awaitBoundary` から戻った後、再判定・`snapshot`・仕様評価・次の `send`／`tearDown` までを中断なしに進む」という主張は、コードから言える。見落とした中断点はなかった。

- **観測の直後（中程度 1・2 の窓）**。`observe` の再判定は、`await system.awaitBoundary` から戻ると `currentBoundary()` → `snapshot()` → 仕様評価 → 違反抽出まで同期で進む（`TrialRunner.swift:368–425`）。`Specification.evaluateBoundary`／`evaluateInvariants` は非 async ではない（`Specification.swift:139, 149`）。待機した観測者は `finishObserver` で一度だけ再開され（`EffectTracker.swift:232–236`）、再開後の当該 Task は同一 MainActor 上で次の suspend まで走る。
- **境界が `.quiescent` のときの `awaitBoundary` は実際には suspend しない**。`EffectTracker.awaitBoundary` は先頭の検査で即座に戻る経路を持つ（`EffectTracker.swift:108–110`）。よって「最後の観測 → verdict 確定」は同期区間である。
- **`notQuiescent` の再試行ループ**には `await Task.yield()` がある（`TrialRunner.swift:387`）。ここは中断点だが、このルールを通るのは「再判定でも観測不能で、理由が確定しない」経路、すなわち yields=0 の自然逃走（`observationBudgetExceeded` に落ちる）だけで、中程度 1・2 の窓（`.quiescent` を観測した後）ではない。
- **次の `send` まで**。`performStep` は `steps.append`（`TrialRunner.swift:345`）の後に `try await system.send(action)`（`:348`）を呼ぶ。`StoreSystem.send` は `Task.checkCancellation()` → `guard tracker.isOpen`（`StoreSystem.swift:64–65`）で、最初の suspend なしに閉鎖検査へ届く。両者とも `@MainActor` なので、同一 actor 上の非 suspend 呼び出しで executor が替わる経路はない。
- **verdict 確定から `tearDown` の閉鎖まで**。`.maxSteps`／`.completed` は `executeGenerated` の `complete(at:)`（`TrialRunner.swift:262–271`）で確定し、`TrialEnd` を組んで `await system.tearDown(end)`（`:149–155`）へ進む。`StoreSystem.tearDown` は最初の await（作成した確認 Task の `await …value`、`StoreSystem.swift:92–102`）の前に `stopDelivery(reason: "trialTearDown")`（`:86`）を実行する。つまり「tearDown が呼ばれる前」の窓は、Core の同一ジョブ内には存在しない。
- **実測との整合**。自然逃走のログは、yields ≥ 1 では `openAtCall=false` かつ呼び出し時点の `detail` がすでに `trialTearDown`（= 閉鎖が先に済んでいる）、yields=0 では `openAtCall=true`・`before=quiescent` で、上記の「再開から次の send／閉鎖まで一つのジョブ」という模型と一致する（`c90-test3.log`）。`systemError` と「観測後・tearDown 前」の呼び出しが 24 通りで一度も出なかったことも整合する。

留意点として、C90 自身が書いているとおり、これは「同一 actor の非 suspend 区間は割り込まれない」という現行 Swift 実行器の挙動に依存する判断で、言語仕様の保証として述べたものではない。将来 Core が観測と `send` の間に中断点（ログ出力の await、仕様評価の async 化など）を入れた場合はこの前提が崩れ、C77 の想定した窓が自然に開く。C90 の回帰テスト提案はまさにこの検知用で、目的に合っている。

## 2. 再現テスト（C90 §6）が C77 の主張を検査しているか

**検査できている。Probe ラッパーは結果をゆがめていない。**

- `Probe` は `awaitBoundary`／`currentBoundary`／`snapshot` を素通しし、`tearDown` は `StoreSystem` の `IsolationReport` を変更せず返す。ゆがみの入り口は「逃げた送信口をいつ呼ぶか」だけで、判定そのものには手を加えていない。
- `afterFinalObservation` は、C77 が示した「Core が `tearDown` を呼ぶ前」の窓を `Probe.tearDown` の入口で決定的に作る（§6 の `callExpired()`）。測定値（`passed`・`.isolated`・`detail=invalidEffectSender` が維持）は、自然にこの位置で呼ばれた場合と同じ整理になる。診断が隔離判定に使われない根拠は `StoreSystem.swift:95–99`（`failures` は未終了 ID と依存失敗のみ）で、実測と一致する。
- `betweenSteps` は `Probe.send` が 2 手目の `store.send` の直前に呼ぶ（§6 の `if timing == .betweenSteps, snapshots == [0, 1]`）。`StoreSystem.swift:65` の `guard tracker.isOpen` → `deliveryClosed` → `TrialRunner.swift:349–357` の `systemError(phase: .send)` という C77 の分類主張をそのまま検査している。
- `duringIsolationConfirmation` は、注入時計の `sleep` が `deadline == .seconds(2)` のとき（= tearDown の確認窓のタイマー）に `callExpired` を起こす作りで、`permitDelivery` の `guard isOpen` が送信元の検査（`EffectTracker.swift:90–91`）より先に効いて記録が残らないことを示す。C77 の「確認窓の最中は証拠すら記録されない」の検査になっている。
- 自然逃走テスト（`X83NaturalEscapeTests`）はラッパーなしで到達性を測る目的に合っており、`openAtCall` と呼び出し前後の境界の記録は分類の証拠になる。ただし `#expect` は `systems.count == 1` のみで分類を固定していない。到達性スイープとしては十分だが、C90 が提案する `yields=0`／`yields=1` の回帰テストに昇格させるときは、verdict・isolation・呼び出し時点の `detail` を明示的に assert する必要がある。

一つ、器具の脆弱さを記しておく（結果のゆがみではない）。注入時計は観測タイマー（30 秒）と確認窓タイマー（`isolationDeadline` の 2 秒）を共有し、`sleep` の `if deadline == .seconds(2)` 枝は `afterFinalObservation`／`betweenSteps` でも確認窓タイマーに一致しうる。このとき `expired` は消費済みで `pendingIDs == [2]` も成立しないため、テスト文脈の生きたまま発火すれば `Issue.record` で失敗するはずの構造だ。実測では 3 件とも数ミリ秒で通過し、`waitForBodyExit` のストリームに既に値が揃っているためタイマーは `defer` の取消（`EffectTracker.swift:185–188`）で発火しなかったと見られる。観測された判定値を歪めるものではないが、このフィクスチャを回帰テストに流用する場合は 2 秒枝の発火条件を絞るか、確認窓用の時計を分けるのが安全。

## 3. 重大度の引き下げと修正案

**中程度 → 軽微への引き下げ: 妥当。** C90 の「C77 は DESIGN の文言を読み過ぎた」という指摘は、DESIGN の本文から確認できる。

- §3.2 の表の「帰属・観測に失敗する」行が定めるのは「最初の診断を保持し、追加の配送を閉じ、観測可能へ遷移させない」ことで、隔離判定への反映は書かれていない（`docs/phase2/DESIGN.md:206–208`）。§3.3 手順 3 の `.isolated` の条件は「全登録の本体終了と依存の隔離」で（`DESIGN.md:234`）、Probe 版の中程度 1 は文字どおり満たす。よって「契約違反」ではなく「DESIGN が定めていない穴」が正確。一方、§3.2「Phase 3 への接続」の「別 Task・購読・コールバックを本体の外へ逃がさない契約」（`DESIGN.md:219`）から見れば逃げた送信口の使用はその違反の証拠で、C90 が「趣旨には反する」と評価した点も正しい。
- 中程度 2 も同様で、§3.3 手順 3 の「配送を閉じた後の `send` は `.deliveryClosed`」（`DESIGN.md:234`）と §3.2 の「診断が入ると配送ゲートは閉じる」を文字どおり読めば、手と手の間の閉鎖で `deliveryClosed` になるのは仕様の範囲内。「分類の一貫性の穴」であり契約違反ではない。
- 到達性の評価（経路 1: ラッパー、経路 2: tearDown の確認窓、経路 3: tearDown 返却後）も妥当。経路 3 が自然逃走の主体で、試行確定後はどの修正でも結果に反映できない — これは §3.3 手順 1 の「包み忘れは自動検出できない」と同型の協力契約の限界で、軽微扱いが適切。

**修正 1（閉鎖後も送信元の検査を先に行い記録を残す）: 推奨に同意。** `permitDelivery` の検査順序の入れ替え（`EffectTracker.swift:89–98`）は害がなく、「診断（最初の理由）」と「本体の寿命を超えた送信口の使用」を別に持つべきという条件付けも正しい。`stopDelivery` は `if diagnostic == nil` で最初の理由を保持する（`EffectTracker.swift:84–87`）ため、もし本件を `diagnostic` に書くと確認窓経路で `trialTearDown` が上書きされずに済む代わりに既存の `detail` の意味が変わる。別記録が正しい設計。

**修正 2（tearDown で `.notConfirmed(effectSenderOutlivedBody)`）: 推奨に同意。影響の評価も正しい。**

- `TrialRunner.swift:156–163` の分岐により、`notConfirmed` は verdict が `.violated`／`.systemError`／`.notQuiescent`／`.invalidTrace` のときは無視され、`.passed`／`.incomplete` のときだけ `incomplete(isolationNotConfirmed)` になる。よって yields=0 の経路（verdict=`notQuiescent(observationBudgetExceeded)`）では verdict が維持され、isolation の表示だけが変わる。DESIGN §3.3 手順 4 の「`notQuiescent` や既に得た違反は維持され、`passed`／`incomplete` は `incomplete(isolationNotConfirmed)`」（`DESIGN.md:236`）と一致する。
- 縮小への影響も安全側。`isolationNotConfirmed` は停止理由として既に存在し（`Results.swift:134`、`Exploration.swift:150`）、優先順位の定義もある（`Results.swift:7`）。縮小候補で発覚すれば縮小が止まる — T08 の「隔離未確認なら縮小が始まらない」の方針と整合する。
- 公開 API は `IsolationReport.notConfirmed(reason:)` の自由文字列が増えるだけ（`TestSystem.swift:103–107`）で、Core とワイヤは不変。T07 は tearDown を検査していないので（`StoreEffectTests.swift:311–331`）、壊れない。

**中程度 2 の (a) 見送り: 同意。** C90 の挙げた三つの代償はコードから確認できる。(1) 入力を捨てた直後の `observe` は `notQuiescent` の再試行ループに入り、既定 2 秒の観測予算を使い切る（`TrialRunner.swift:367–389`、`DESIGN.md:212`）。(2) `steps.append` は `send` より前（`TrialRunner.swift:345`）なので、適用されなかった手がトレースと選択列に残る。(3) 予算切れは実時間依存として分類される（`TestSystem.swift:152`）。通常の構成では到達しない穴のためにこの代償を払う理由がなく、「文書に明記し、必要なら `deliveryClosed` の `description` に閉鎖理由を出す（enum を増やさない）」という C90 の扱いが適切。

**文書追記（DESIGN §3.3 手順 3、§8）と回帰テスト 2 点: 同意。** §8 にはすでに「同期 reducer が MainActor を占有し続ける場合は中断点がない」（`DESIGN.md` の「時間と再現性」行）があるので、「逃げた非構造化 Task は観測待ちの最中に送信口を使ったときだけ検出される」の追記は自然な位置に収まる。回帰テストは §2 の注意（assert の明示化、フィクスチャの 2 秒枝）を踏まえて実装すること。

## 4. 補足（軽微 7 件について)

本カードの範囲外だが、C90 が §4.3 で述べた補足（軽微 6 の「誤検知を生まない」は言い過ぎ、軽微 4 の入口 skip は T05・T07 の計数に影響しうる）は、それぞれ `StoreDependencyScope.swift:47–54`、`StoreSystem.swift:150–155` の記述と突き合わせて疑問がない。C77 の根拠行番号のうち軽微 7 件の訂正も C90 の確認と一致する。

## 5. C90 への細かい指摘

1. 行番号の微修正: 「verdict が維持される」根拠は `TrialRunner.swift:156–158` ではなく `:156–163`（switch 全体）。
2. §2.2 の表の yields ≥ 1 の行は「tearDown の後（`trialTearDown`）」としているが、ログ上は呼び出し時点で `openAtCall=false`・`detail=trialTearDown` なので「閉鎖後（多くは tearDown 返却後）」と書くのがより正確。結論（記録なし・`passed`）には影響しない。
3. Probe の 3 件は器具として上記の 2 秒枝の脆弱さを持つ（§2）。再現自体の有効性には影響しない。

## 総評

C90 の再現は筋道どおりで、測定値は C77 の主張と一致し、さらに「通常の構成では窓が開かない」ことを 24 通りの自然逃走で裏取りした。静的検証でも反する中断点は見つからなかった。C77 が「契約違反」とした 2 点は、DESIGN の文言上は未定義の穴・分類の枯れであり、重大度の引き下げは適切。修正は 1（閉鎖後も送信元を記録）・2（tearDown で `.notConfirmed`）を入れ、中程度 2 は DESIGN §3.3・§8 への追記と `deliveryClosed` の説明補完で足りる。将来の Core への中断点追加を見張る回帰テスト（`yields=0`・`yields=1`）を入れておく価値がある。
