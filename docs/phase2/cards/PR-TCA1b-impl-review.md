# PR-TCA1b 実装レビュー

- レビュー　Pi（Task G55、2026-12-06）
- 対象　`main`（`443be1f`（旧 `809ac26`））上の未コミット差分。`Sources/StateCheckTCA/{StoreEffect,StoreSystem,EffectTracker}.swift`、`Tests/StateCheckTCATests/{StoreEffectFixture,StoreEffectTests}.swift`、`docs/phase2/DESIGN.md` §3.1–3.2、カード §5.2。
- 方法　静的レビューのみ。指示どおりビルド・テストは実行していない。有効側（trait 有効 2 セル）の実行結果は [X53 報告](../../.build/agent-reports/X53-report.md)とカード §5.2 の記録に依る。`/private/tmp/.../x53/` のログはリポジトリ外のため照合していない。Spikes/Phase2T11Migration は対象外とした。
- 検算　新規 Swift 5 ファイル 905 行、文書 +18/−9 行、13 テスト関数、新規ファイルの `public` 宣言 0 件 — いずれも X53 報告の記録と一致。

## 1. 正しさ — 合格（重大 0、軽微 3）

生成・配送・観測の契約はカード §4.2・DESIGN §3.2 の「時点」表と一致して実装されている。

- **生成時 ID 登録（起動前から未完了）**。`.run` は `adapt` の同期区間で `tracker.register()` してからネイティブ Effect を返す（`StoreSystem.swift:84–88`）。`start` は本体起動時にのみ呼ばれ（`StoreSystem.swift:100`、`EffectTracker.swift:57–61`）、`pendingIDs` は `.registered` も未完了に数える。T04 が `send` 直後の `pendingIDs == [1]`・`startedCount == 0` を検査（`StoreEffectTests.swift:38–40`）。
- **配送ゲートと入口の再検査**。`send` は `checkCancellation → isOpen → isExternalAction → store.send → ハンドル保存 → checkCancellation` の順（`StoreSystem.swift:40–46`）。試行 reducer の入口で `acceptArrival` が全体のゲートを再検査し、閉鎖後は状態を進めず `.none` を返す（`StoreSystem.swift:33–35, 66–70`）。閉鎖→配送の順序の穴は、許可から TCA `Send` 呼び出し・reducer 到着までが同一の MainActor 同期区間で完了するため挟まる余地がない（`StoreSystem.swift:102–105`）。閉鎖後の遅延応答を Store 保持中に試す対照が T04 にある（`StoreEffectTests.swift:76–96`）。
- **終了の記録（一度だけ、送信口の無効化）**。`defer` で一度だけ `end(id)`（`StoreSystem.swift:101`）。送信口の無効化は ID の除去で表現され、終了後の使用は `invalidEffectSender` で全体の配送を閉じる（`EffectTracker.swift:80–83`）。カード §4.2.3 の「終了済み送信口は診断を残して全体の配送を閉じる」どおり。
- **単調時計の固定期限**。`ObservationClock.continuous()` は起点からの相対時刻と絶対指定の `sleep`（`EffectTracker.swift:10–20`）。期限は `awaitBoundary` 入口で一度だけ決め、状態変更で再登録せず同じ観測者・期限を保持し（`EffectTracker.swift:111–141`）、`t06StateChanges` が `deadlines == [5秒]` と期限保持を検査（`StoreEffectTests.swift:195–223`）。
- **観測者単位の取消**。取消フラグは `OSAllocatedUnfairLock` で観測者ごとに保持し（`EffectTracker.swift:114`）、actor 外から書かれる `onCancel` だけがロックを触る。フラグ付き観測者は `resolveObservers` の毎回の走査でも解放されるため、取消と観測者登録の競合で継続が宙に浮かぶ経路はない。探索 Task の取消では `currentBoundary()` をそのまま返し期限切れを新設しない（`EffectTracker.swift:136–141`）、観測だけの取消は `observerCancelled`（`EffectTracker.swift:122–129`）— `t06CallerCancellation`・`t06ObserverCancellation` が区別を検査。
- **競合と二重記録**。状態検査・待機登録・継続解放はすべて MainActor 上で直列化され、`finishObserver` は除去に成功したときだけ再開するため一度だけ解放（`EffectTracker.swift:170–174`）。予算切れは一度だけ確定し以後維持（`EffectTracker.swift:96–97, 157–161`）。`end` の期限直後の終了でも証拠を消さない意図がコメントと二段呼び出しで明示（`EffectTracker.swift:63–70`）。
- **MainActor.assumeIsolated の前提**。橋の根拠はカード §3.3 の 1a 実測（Store の同期 reducer 経路・`@MainActor` の `Send`）。前提が崩れた場合は `assumeIsolated` がトラップするので、静かな破れではなく即時検出になる。fixture の共有遷移にも `MainActor.preconditionIsolated()` を置き（`StoreEffectFixture.swift:33`）、実行面でも担保している。

**軽微 1。** `resolveObservers` の取消観測者ループが走査中の辞書を `finishObserver` 経由で変更する（`EffectTracker.swift:154–156`）。値型イテレータの CoW スナップショットで現状は正しく動くが、164 行目の `Array(observers.keys)` と流儀が不統一で、将来の変更で壊れやすい。修正案：164 行目と同様にキー列を先に複製して走査する。

**軽微 2。** `awaitBoundary` のタイマー catch は注入時計が投げた任意のエラーを、取消フラグに応じて `currentBoundary()` または `observerCancelled` に併合する（`EffectTracker.swift:122–129`）。素の `ContinuousClock` では CancellationError しか出ないため実害はないが、テスト注入の時計の誤実装が「観測取消」として偽装され得る。修正案：`CancellationError` 以外は診断に残すか、`do/catch` を `is CancellationError` で分岐する。

**軽微 3。** `end` の最初の `resolveObservers()`（期限到達直後の終了で失敗を維持する経路、`EffectTracker.swift:63–70`）に対応する直接テストがない。`t06StateChanges` は期限前の状態変更のみ。修正案：期限まで時計を進めた瞬間に本体を終了させる対照を 1 テスト追加し、`observationBudgetExceeded` が終了後も維持されることと `detail` の ID 列が確定時点のままであることを固定する。

## 2. isolation — 合格

カード §3.3 と決定 1 の形どおり。

- `StoreEffect` は非隔離の `Sendable` 値型（`StoreEffect.swift:7`）。`asEffect()` は `nonisolated`（`StoreEffect.swift:46`）で、ネイティブの `@Sendable` async operation から `@MainActor @Sendable` 本体を `await` する（`StoreEffect.swift:49–52`）。
- 共有遷移は非隔離の `(inout State, Action) -> StoreEffect<Action>`（`StoreSystem.swift:25`）で、橋の外で評価され `Sendable` な `StoreEffect` だけが橋に渡る（`StoreSystem.swift:34–35`）。試行側の配送は `@MainActor` の `StoreDelivery` に集約。
- `.run` の本体は `@MainActor @Sendable`（`StoreEffect.swift:11, 24`）で、製品・試行の両方で同じ本体を呼ぶ。`Send` は `Sendable` 構造体で `@MainActor @Sendable` の配送閉包を保持（`StoreEffect.swift:12–15`）。
- `@unchecked Sendable`・`nonisolated(unsafe)` は 1 行もない。actor 外書き込みが発生するのは観測者の取消フラグのみで、ロックの使用に根拠がある（§1 のとおり）。`isExternalAction` が複数回呼ばれる点（send・acceptArrival・permitDelivery）はカード §4.1 の「副作用なし」の前提の内側で、カードどおり。
- 製品側の `makeEffect` 評価は `asEffect()` だけで、試行の `adapt` は評価しない（`StoreEffect.swift:55–58`・`StoreSystem.swift:89–92`）。「製品側の Action 処理時にだけ評価」を型で満たす。

## 3. T04–T07 のテスト — 合格（偽合格の余地は見当たらない）

13 テスト関数はカード §4.4 の受け入れを実際に検査している。時間依存はなく、同期はゲートと `AsyncStream` のハンドオフで行い、`sleep` は使わない。スイートに 1 分の `timeLimit`（`StoreEffectTests.swift:10`）。

| 受け入れ | 検査 |
| --- | --- |
| T04 生成時登録・途中の観測不能・別 ID・終了後スナップショット・製品との一致 | `t04Registers…`（12–49 行）が `send` 先行・`pendingIDs` 遷移 `[1]→[2]`・計測点 5 種・製品 Store との状態一致を確認。`send` が本体を待たないことは「本体が閉ゲートで停止している構造」+ 直後の `startedCount == 0` で担保される。 |
| T04 再判定の対照（古い `.quiescent` を返して新 ID を残す） | `t04CoreRechecks…`（98–127 行）。ラッパーの `afterFirstQuiescent` で最初の `.quiescent` 直後に `.start` を一度だけ送り、Core の C3 再判定で仕様評価 0 回・最終 verdict の `detail` まで固定。ループ防止の自己クリアも実装（388–390 行）。 |
| T04 main queue 条件・同期 `.send` と直後の外部入力の順 | `t04SynchronousSend…`（51–74 行）。`isOnStoreMainQueue()` の前提を `#expect(onMainQueue, …)` で明示し、ネイティブ Store との順序・状態一致を確認。 |
| T04 閉鎖後の遅延応答（Store 保持中） | `t04ClosedGate…`（76–96 行）。許可・到着 0、終了 1、状態不変、以後の `send` は `.tornDown`。 |
| T05 生成・実行 0、メモリ/`.full`/`.redacted` の理由と `detail`、未終了 ID | `t05UnobservedNeverCreates…`（129–148 行）が 3 形 × 2 モードで `confirmation(expectedCount: 0)` を使い、理由コードと redacted での `detail` 落下を `checkSavedReason` で保存結果まで確認。`t05UnobservedKeeps…`（150–178 行）が最初の診断保持と安定順 `[1, 2]` を確認。手元のコンパイル正例・負例は §6.2 の固定ソースで版別に実施済み（§5.2 記録どおり）。 |
| T06 ゼロ予算・長寿命宣言・期限固定・取消の 2 種 | `t06ZeroBudget…`（180–193 行）が両変体で初期境界のみ・最後の観測済み手数 0・`choices` の値を固定。`t06StateChanges`（195–223 行）が再登録なしの単一期限。`t06CallerCancellation`（225–236 行）・`t06ObserverCancellation`（238–248 行）が「探索取消は期限切れを新設しない / 観測だけの取消は `observerCancelled` で失敗を確定しない」を区別。 |
| T07 診断の区別・外部 Action の同期/非同期・二重ゲート | `t07ExternalResponses…`（250–264 行）が同期/非同期の両方で許可・到着 0 と `externalActionFromEffect`。`t07Unattributed…`（266–286 行）が `unattributedEffect` と `invalidEffectSender` を別診断に。`t07OneBody…`（288–301 行）が片方だけ解けても ID が残ることを確認。「開始前に逃げた Task は検出できない」限界はカード §5.2 に記録（テストで表現できない限界として適切）。 |

テスト専用の `ExplorationSystem` ラッパーが `tearDown` を固定 `.isolated` にしている点は、X53 報告どおり「製品の隔離証明に使わない」建付けで、T08・隔離判定は 1c の担当と一致している。

## 4. 1b と 1c の境界 — 合格（中程度 1）

- 新規の `public` 宣言は 5 ファイルすべて 0 件（検算済み）。テストは `@testable import`。X53 報告の symbolgraph 0 シンボルと整合。`StoreDependencyScope.swift`・`StoreIsolationTests.swift`・`StateCheckTCA.swift` の仮 `SynchronousStoreSystem` は未着手で、1c 担当として正しく残っている。
- カード §5.2 に範囲の分割・T05 手元対照・1c 行の追加があり、X53 報告の「カードとの差」も TestSystem 適合・終了待機・依存ラッパー・T08・型付き T01 を 1c に回すと明示している。

**中程度 1。** カード §2 の所有表が分割に未追従（`docs/phase2/cards/PR-TCA1.md` §2 冒頭「PR-TCA1b は下表の残りと T01、T04–T08 の結果を担当する」および表の `StateCheckTCA.swift`・`StoreDependencyScope.swift`・`StoreIsolationTests.swift` 行）。§4 冒頭と §5.2 で 1b を内部実装に絞った記録はあるが、§2 の文と表が残ったままだと、仮 `SynchronousStoreSystem` の削除（表では 1b 担当）がどちらの担当か曖昧になる。X53 報告の差分説明にもこのファイルが列挙されていない。修正案：§2 の文に「1b は §5.2 の分割どおり内部の生成・配送・観測と T04–T07」を追記し、該当行に 1c 注記を付ける。報告の「カードとの差」にも `StateCheckTCA.swift` を加える。

## 5. DESIGN §3.1–3.2 の改訂 — 合格（軽微 2）

- §3.1 は決定 1 どおり非隔離の `reduce:` と `Action: Sendable`、`MainActor.assumeIsolated` の橋、橋の外での共有遷移評価に改訂され、実装（`StoreSystem.swift:21–38`）と一致。利用側の書き方例も `Reduce { state, action in transition(&state, action).asEffect() }` で fixture の `product` と一致。T11 の検証済み参照（`Spikes/Phase2T11Migration/README.md`）も実在する。
- §3.2 は「時点」表の各行（生成時登録・入口の再検査と送信元の有効性・終了の一度だけ記録と送信口無効化・最初の診断の保持と観測可能への不遷移・観測条件）が実装と一致。U2.6 (a) の理由整形（`observationBudgetExceeded` + `detail`、redacted で `detail` 落ち）も `checkSavedReason` の検査と一致。
- 他節との矛盾なし。§3.3（終了とキャンセル）と U2 (b) の送信経路は 1b では未着手の範囲を正しく残している。

**軽微 4。** §3.1 の「`StoreSystem` … は `TestSystem` に適合する設計とする」は完了形に近く、現コードは未適合（1c）。時制の明確化（「1c で適合する」等）を推奨。現状でも「公開時に境界と隔離の受け入れを揃える」で前方参照は読めるが、初読で実装済みと誤解し得る。

**軽微 5。** 「時点」表の境界行は「未完了 ID がなく、観測不能の診断もない場合に `.quiescent`」だが、実装はさらに `isOpen` を要求する（`EffectTracker.swift:98`）。本番経路の閉鎖は必ず診断を伴うため意味上の差は出ないが、理由なし閉鎖が 1c の tearDown から入ると表の言葉と実装の条件がずれる。次の「中程度 2」の修正で揃えられる。

**中程度 2。** `stopDelivery` の `reason` に既定値 `nil` があり（`EffectTracker.swift:72–76`）、理由なしで閉じると以後の境界が恒久的に `notQuiescent("deliveryClosed")` になる（`EffectTracker.swift:98, 146`）。本番の閉鎖経路はすべて理由を渡すため 1b では無害だが、テスト専用 `ExplorationSystem.tearDown` が既定値を使っており、1c が製品 tearDown の理由付けを設計するときにこの既定値を引き継ぐと、T08 の `dependencyOutsideGate` 等の理由区別と「後始末による閉鎖」が同じ無名状態に混ざる。修正案：既定引数を外して理由なし閉鎖を型で禁止するか、1c の tearDown 用の理由コード（例：`tornDown`）をあらかじめ定めて fixture も使う。

## 追加の申し送り（軽微 6）

- `currentBoundary` の保留理由コード `tcaBoundaryPending` が `Code(rawValue:)` の生文字列で作られている（`EffectTracker.swift:99`）。Core の終端判定には採用されないため安全（`TrialRunner.swift:358–389`、DESIGN §3.2 の「独自コードは現行の終端判定に採用されず」）だが、`TestSystem.swift:144–148` の規則では Phase 3 にコードの named 追加と受け入れテストを求めている。1c または Phase 3 で named code への昇格を申し送りに含めること。
- `StoreSystemError.tornDown` が現状「配送閉鎖後の `send`」でも投げられる（`StoreSystem.swift:42`）。カード §4.1 は 1c で「Store 解放後の `snapshot()` が `.tornDown`」を予定する。1c で「閉鎖後の send」と「解放後の観測」を同じケース名で区別せず扱わないよう注意。
- `register()` が本体追加の前に `resolveObservers()` を呼ぶ（`EffectTracker.swift:44–49`）。観測可能な瞬間に待機観測者は存在しないため実質 no-op だが、順序の意図（登録前の状態での通知）をコメントで残すと将来の読み替え事故を防げる。

## 総評

重大な指摘はない。実装はカード §3.3・§4.2 と DESIGN §3.1–3.2 の契約を内部 API の範囲で満たし、テストは受け入れを偽合格なしに検査している。公開と隔離（1c）に進む前に、中程度 1（カード §2 の追従）と中程度 2（`stopDelivery` の既定引数）を解消しておくことを勧める。軽微はコミット前の任意修正。

## Codex の対応

| 指摘 | 対応と理由 |
| --- | --- |
| 中程度 1 | 対応。カード §2 に分割後の担当を明記した。1b は内部の生成・配送・観測と T04–T07。1c は `TestSystem` 適合と終了・隔離、公開 API、仮の `SynchronousStoreSystem` の削除、依存ラッパー、型付き T01 と T08 を担当する。 |
| 中程度 2 | 対応。`stopDelivery(reason:)` は非 Optional の `String` を必須とし、最初の理由を保持する。テスト専用 `tearDown` は `trialTearDown`、配送ゲートのみを検査する対照は `testDeliveryStopped` を渡す。閉鎖理由は既存の境界理由の `detail` に入り、Core が即時終端に用いる理由コードの判定は従来どおり。 |
| 軽微 1 | 対応。取消観測者を解放するループは `Array(observers.keys)` を走査する。 |
| 軽微 2 | 対応。`CancellationError` 以外は独自コード `tcaObservationClockFailed` とエラー型名を観測者に返す。Core は独自コードを即時終端に採用しないため、境界の再判定と通常の予算処理を続ける。探索側の取消が確認できる場合は現在の境界を返す。時計のエラー通知と境界状態を別々に検査する対照を追加した。 |
| 軽微 3 | 対応。タイマーを待機させたまま、本体が戻る直前に注入時計を期限ちょうどへ進める。終了後の未完了 ID は空で、既存の待機・同期再判定・再待機が同じ `observationBudgetExceeded` と確定時の `unfinishedEffectIDs=[1]` を返すことを検査する。 |
| 軽微 4 | 対応。DESIGN §3.1 に `StoreSystem` の `TestSystem` 適合は 1c と記した。 |
| 軽微 5 | 対応。配送ゲートの開閉は理由の有無から導出し、DESIGN §3.2 の表に明示の閉鎖理由と `.quiescent` の条件を記した。 |
| 軽微 6 | 対応。3 点をコードのコメントとカード §5.2 の 1c 欄に記録した。`tcaBoundaryPending` の名前付きコードへの昇格は Phase 3 の Core 受け入れと合わせる。`.tornDown` の区別は 1c の解放処理に合わせる。`register()` の通知は期限を過ぎた観測者がいる場合に新規 ID の追加前の状態を確定するため、順序をコメントに明記した。 |

## G57 再確認

- 再確認　Pi（Task G57、2026-12-06）
- 方法　X56 の対応に対する静的再確認。ビルド・テストは実行していない（オーケストレーターが別に実行）。行番号は `nl -ba` による現ファイルのもの。Spikes/Phase2T11Migration は対象外。

| 指摘 | 判定 | 根拠 |
| --- | --- | --- |
| 中程度 1 | 解消 | カード §2 冒頭の文が 1b＝内部の生成・配送・観測と T04–T07・既存 T01 再検証、1c＝`TestSystem` 適合・終了・隔離・T08・公開 API・型付き T01 と分割を明記。表の各行に 1b／1c の注記が付き、`StateCheckTCA.swift` の仮 `SynchronousStoreSystem` の削除は 1c 担当と明確化。§1・§4（見出し「PR-TCA1b・1c」）と版別テスト確認手順（`StoreIsolationTests` を 1c）にも同じ分割が反映されている。 |
| 中程度 2 | 解消 | `stopDelivery(reason: String)` は既定値なしの必須引数（`EffectTracker.swift:73`）。理由なし閉鎖は型で不可能になり、`isOpen` は `diagnostic == nil` でゲートと理由が単一の値から決まる（`EffectTracker.swift:43`）。最初の理由の保持は `if diagnostic == nil { diagnostic = reason }`（`EffectTracker.swift:75`）。内部の全閉鎖呼び出しは開いている間にだけ到達する（`permitDelivery` の `guard isOpen`、`adapt` の `guard tracker.isOpen`、`StoreSystem.swift:80, 91`）ため理由の上書きが起きない。fixture の tearDown は `trialTearDown`（`StoreEffectTests.swift:446`）、閉ゲート対照は `testDeliveryStopped`（`StoreEffectTests.swift:88`）。閉鎖理由は `boundaryDetail` の先頭に入る（`EffectTracker.swift:153–156`）が、理由コード自体は変わらず Core の終端判定（`observationBudgetExceeded`）に影響しない。 |
| 軽微 1 | 解消 | `resolveObservers` の取消観測者ループは `Array(observers.keys)` を走査する（`EffectTracker.swift:163`）。最後の解放ループも同じ流儀（`EffectTracker.swift:175`）。 |
| 軽微 2 | 解消 | `CancellationError` 以外の catch（`EffectTracker.swift:129–137`）は独自コード `tcaObservationClockFailed` と `String(reflecting: type(of: error))` の型名だけを通知として返す。エラー本文の保存・観測取消への変換・予算切れの確定はしない。探索側の取消フラグが立っていれば `currentBoundary()` を返す（`EffectTracker.swift:131–132`）ので、取消経路の意味は従来と同じ。 |
| 軽微 3 | 解消 | `t06BodyEndingAtDeadlinePreservesUnfinishedIDs`（`StoreEffectTests.swift:225–253`）が追加。本体が戻る直前に `clock.advance(to: 5秒, notifyTimer: false)` でタイマーを駐留させ（`StoreEffectTests.swift:232`）、`end(id)` の最初の `resolveObservers()`（`EffectTracker.swift:66`）が期限切れを検出する。予算切れの `detail` は `budgetFailure` 生成時点の `boundaryDetail` で固定される（`EffectTracker.swift:171`、除去前の `unfinishedEffectIDs=[1]`）ため、除去後も `[1]` を保持することを `#expect` で固定（`StoreEffectTests.swift:246, 250–252`）。同期再待機も同じ結果（`StoreEffectTests.swift:252`）。決定的：ゲートと `AsyncStream` のみで実時間 sleep なし。X56 が最初の `resolveObservers()` を外した対照で 3 箇所失敗する陰性対照を実行済みと報告。 |
| 軽微 4 | 解消 | DESIGN §3.1 が「1c で `TestSystem` に適合し、公開時に境界と隔離の受け入れを揃える」と未完了の時制に改訂済み。 |
| 軽微 5 | 解消 | DESIGN §3.2 に「配送を閉じる」行（明示の理由と最初の理由の保持）が追加され、「境界を待つ」行は「予算切れが未確定で、配送ゲートが開き、未完了 ID がない場合に `.quiescent`」と実装の条件（`EffectTracker.swift:97–98`）と一致。閉鎖診断とゲート状態は同じ値から決まる。 |
| 軽微 6 | 解消 | `tcaBoundaryPending` の昇格申し送りはコード内コメント（`EffectTracker.swift:99`）とカード §5.2 の 1c 行（`PR-TCA1.md:240`）に記録。`.tornDown` の区別は `StoreSystem.swift:12–13` のコメントとカード 1c 行に。`register()` の順序は `EffectTracker.swift:51` のコメントに。 |

### 新規問題の確認

- **`tcaObservationClockFailed` が Core の終端判定に採用されない**。Core は即時終端の候補を「現在値または通知のうち `isTimingDependent`（`observationBudgetExceeded` に限定、`TestSystem.swift:152`）または `observerCancelled`」に限定し（`TrialRunner.swift:372–385`）、独自コードはどちらにも該当しない。再判定でも保留なら Core のループは予算を実時間で減らしながら継続する（`TrialRunner.swift:380–389`）。
- **時計エラー経路で無限ループや取りこぼしにならない**。時計が常に投げる注入でも、各 `awaitBoundary` は観測者を解放して戻り、Core は `await Task.yield()` を挟んで再待機するため停止しない。予算は Core の実時計（`plan.clock`）で減衰し、0 になればアダプターが `observationBudgetExceeded` を確定して終端になる（`EffectTracker.swift:111–116`）。探索全体の時刻上限（`plan.deadline`）も二重の上限として働く。終端候補に採用されない通知を捨てず再判定で回収するため、通知の取りこぼしもない。
- **追加テストの決定性**。2 件とも実時間 sleep を使わず、`TestObservationClock`（`AsyncStream` ベース、`StoreEffectTests.swift:459`）と注入時計の即時 throw で同期する。`t06UnexpectedClockErrorIsOnlyAnObservationHint`（`StoreEffectTests.swift:280–293`）はコードと `detail` を完全一致で固定し、境界が保留のまま変わらないことも検査するため偽合格の余地はない。
- **境界と隔離の変更有無**。`Sources/StateCheckTCA/*.swift` とテストに `public` 宣言なし（全行 grep で 0 件）。`git diff HEAD --name-only` は `docs/phase2/DESIGN.md` と `docs/phase2/cards/PR-TCA1.md` のみで、Core・Testing・`Package.swift` に HEAD との差分なし。
- **新規の軽微な観点（対処不要・申し送り）**。時計の `sleep` が取消以外のエラーを繰り返し投げる注入時計では、各再待機が即座に戻るため Core のループが予算減衰の間だけ `yield` 主体の密な再試行になる（停止はするが CPU を消費する）。注入時計はテスト専用で X56 の対照も 1 回の通知で完結しており、実害はない。1c で時計注入の契約を文書化するときに「`sleep` は取り得るなら解除されるまで待機する」旨を書くと親切。

### 総評

8 件の指摘（中程度 2、軽微 6）はすべて解消。実装は設計の意図（必須理由による閉鎖、最初の理由の保持、独自コードの非終端化、期限直後の終了での証拠保持）どおりで、追加テスト 2 件は決定的で偽合格の構造を持たない。Core・Testing・`Package.swift` への影響と新規 `public` 宣言はなく、1b の範囲内で閉じている。上記の「新規の軽微な観点」1 件は対処不要の申し送りとして 1c に渡す。
