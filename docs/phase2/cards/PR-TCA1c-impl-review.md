# PR-TCA1c 実装レビュー

- レビュー　Pi（Task G62、2026-12-07）
- 対象　`main`（`7cf97bb`（旧 `dc4a568`））上の未コミット差分。新規 `Sources/StateCheckTCA/StoreDependencyScope.swift`・`Tests/StateCheckTCATests/StoreIsolationTests.swift`、修正 10 ファイル（`README.md`、`Sources/StateCheckTCA/{EffectTracker,StoreEffect,StoreSystem}.swift`、削除 `StateCheckTCA.swift`、`Tests/StateCheckTCATests/{StoreEffectFixture,StoreEffectTests,StoreSmokeTests}.swift`、`docs/phase2/DESIGN.md`、カード §5.2）。`StoreEffectTests.swift` の追従 9 行は X61 の範囲外停止後にオーケストレーターが適用済み。
- 方法　静的レビューのみ。指示どおりビルド・テストは実行していない。有効側（trait 有効 2 セル）の実行結果はオーケストレーターの検証（両版 321 件合格・コンパイル警告 0・`Suite StoreSmokeTests passed`）と [X61 報告](../../.build/agent-reports/X61-report.md)に依る。`/private/tmp/.../x61/` のログはリポジトリ外のため照合していない。前提資料はカード §2・§4.1・§4.3–4.4・§5.2、[DESIGN §3](../DESIGN.md)、[1b の実装レビューと申し送り](PR-TCA1b-impl-review.md)、Core の `TestSystem.swift` と `TrialRunner.swift`。
- 検算　tracked 差分 +192/−77 行、新規 2 ファイル 66 行・364 行。`StoreEffectTests.swift` の追従は 9 行（`snapshot()` の `try` 7 か所: 31・48・64・68・69・94・303 行、委譲 1 か所: 441 行、期待値変更 1 か所: 95 行）で、カード §5.2 行 240 の記録と一致。T08 は 8 テスト関数（うち 3 関数が 2 引数）。`public` 宣言は `Sources/StateCheckTCA` の 4 ファイルに 31 か所。`@unchecked Sendable`・`nonisolated(unsafe)` は 0 件。行番号は `nl -ba` による現ファイルのもの。

## 1. 正しさ — 合格（重大 0、軽微 1）

`TestSystem` の 5 要件と終了・隔離の契約はカード §4.1・§4.3・DESIGN §3.3 どおりに実装されている。

- **適合と `send` の順序。** `send` は `Task.checkCancellation()` → 配送ゲートと Store の存在 → `isExternalAction` → `store.send` で同期適用しつつ `StoreTask` を保存 → `Task.checkCancellation()` の順（`StoreSystem.swift:63–69`）。カード §4.2.1・U2 (b) の「適用済みの状態と保持したハンドルを残す」どおり。非外部 Action は配送前に `NonExternalActionError`（66 行、`13–15` 行）。
- **tearDown の順序。** `stopDelivery("trialTearDown")` → `dependencyScope.close()` → `prepareForCancellation`（`cancellationRequestedIDs = pendingIDs`）→ `StoreTask.cancel()` → `store = nil` の順で、すべて MainActor の同一同期区間（`StoreSystem.swift:85–91`）。カード §4.3.1・DESIGN §3.3-2 と一致。
- **取消継承のない隔離待機。** 探索 Task の取消状態を継承しない `Task { @MainActor }` を起動して `.value` を待つ（`94–100` 行）。期限は tearDown 入口で一度だけ確定し（85 行、`EffectTracker.swift:166`）、待機は bufferingNewest(1) の `AsyncStream` で待機開始前の本体終了も取りこぼさない（`EffectTracker.swift:168–176, 178–190`）。時計が失敗した場合は保守的にその時点の未終了 ID を返す（181–185 行）。
- **期限時点の証拠保持。** `end(id)` は ID 除去の前に `resolveBodyExit()` を呼ぶため、期限到達と同時の終了が証拠を消さない（`EffectTracker.swift:73–82`。コメントと二段呼び出しで意図明示）。T08 の `t08CancelledTearDownKeepsDeadlineEvidence` が両経路（本体が期限で終了 / 期限まで保留）で未終了 ID `[1]` を固定（`StoreIsolationTests.swift:120–129`）。
- **競合と二重記録。** 待機登録・状態検査・継続解放は MainActor で直列化され、`finishObserver` は除去に成功したときだけ再開（`EffectTracker.swift:232–236`）。予算切れは一度だけ確定し以後維持（107–112・219–229 行）。`onCancel` と観測者登録の競合は `resolveObservers` の取消フラグ走査で回収される（210–230 行）。`awaitBoundary` は `cancellationRequestedIDs != nil` や `Task.isCancelled` で即 return し、tearDown 後の待機が宙に浮かぶ経路はない（116–118 行）。`currentBoundary()` は閉鎖後も `tcaBoundaryPending` + `trialTearDown` を返し、T08 で固定（`StoreIsolationTests.swift:204–206`）。
- **`.deliveryClosed` と `.tornDown` の区別。** 配送閉鎖後の `send` は `.deliveryClosed`（`StoreSystem.swift:65`）、Store 解放後の `snapshot()` は `.tornDown`（77–80 行）。カード §5.2 行 241 の申し送りどおりで、閉ゲート対照の期待値更新（`StoreEffectTests.swift:95`）はこの区別の対照として正しい。
- **二重 tearDown。** 2 回目は最初の `Task` の結果を再待機して同一報告（`StoreSystem.swift:83, 101`）。Core 側の再利用検査（`TrialRunner.swift:144–147`）と併せて安全で、T08 の手動 2 回呼び出しがこの経路を通る。

**軽微 1（申し送り）。** 起動前取消の隔離報告は、取消済みでも `.run` 本体が起動するという I3 の両版実測に依存する（`StoreIsolationTests.swift:34–38, 41` が `startedCount == 1` を前提）。将来の TCA が取消済み Effect を起動前に落とす実装に変わると、対照は 2 秒後に `notConfirmed(effectBodiesUnfinished)` に倒れる（誤って `.isolated` を返す方向ではなく保守的で安全だが、テストの前提が崩れる）。I3 への依存を 1c の申し送りとして 1 行記録する価値がある。

## 2. 隔離（T08）— 合格

- **wrap。** 戻り値は `@MainActor @Sendable` で、入口と実体呼び出し前に `checkOpen()`（`StoreDependencyScope.swift:15–22`）。同期の `@MainActor` キー用（§4.1）。
- **wrapAsync。** 戻り値は非隔離の `@Sendable (Input) async throws -> Output`。内部の明示的な `await` で MainActor に移り、入口（36 行）と戻り値の前（38 行）に検査（26–40 行）。カード §4.1 の橋の形と一致。`Input`/`Output` の `Sendable` 制約は `wrapAsync` のみでカード案どおり。
- **宣言 API と報告理由。** `declareNoDependencies`・`declareAllDependenciesWrapped`・`markIsolationUnconfirmed` は閉鎖後の申告を無視し（47–58 行）、ゲート外の最初の理由は肯定宣言や後続申告で上書きされない（56–58・60–64 行）。報告は `effectBodiesUnfinished` → `dependencyOutsideGate` / `dependenciesUndeclared` の順で連結（`StoreSystem.swift:96–99`、scope の `close()` は `StoreDependencyScope.swift:60–64`）。カード §4.3.2・§4.3.4 の区別と一致し、T08 が両問題併存時の順序まで固定（`StoreIsolationTests.swift:120–122`）。
- **非隔離 async キーへの橋。** fixture の `IsolationDependencyKey` は非隔離 async のキー（`StoreEffectFixture.swift:78–89`）。T08 が wrapAsync 戻り値の注入（`StoreIsolationTests.swift:20`）、コピー経由の閉鎖（57–79・89 行）、await 復帰後の書き込み直前の遮断（`writes == 0`、94 行）を検査。
- ** unsafe の不在。** `@unchecked Sendable`・`nonisolated(unsafe)` は 0 件（grep 検算）。actor 外書き込みは観測者の取消フラグ（`OSAllocatedUnfairLock`）のみで、1b レビュー §2 の根拠を維持。
- **包み忘れの限界。** 宣言は利用者の監査に依存し、誤った全ラップ宣言で包み忘れを検出できないことを X61 報告とカード §5.2（248 行）に記録。テストはこの限界を仕様違反に変えない（`t08OutsideGateKeepsFirstReasonAndStopsBeforeShrinking` は申告ありの対照）。

## 3. 公開 API — 合格

- 公開面は grep 検算（31 か所の `public` 宣言）と X61 の symbolgraph 記録（45 シンボル・両版一致）に整合。カード §4.1 の案との差は 3 点で、いずれもカード §5.2 行 246 に理由付きで記録済み: (1) `.deliveryClosed` の追加、(2) `EffectTracker` と時計・追跡状態の内部化、(3) 公開初期化子が時計注入用の内部初期化子へ委譲（`StoreSystem.swift:29–37, 39–61`）。
- 内部に留めるべきものはすべて非公開: `tracker`・`tasks`（`StoreSystem.swift:20, 24`）、`Send.deliver`（`StoreEffect.swift:7`）、`StoreEffect.operation` と `Operation`（21–28 行）、`StoreDependencyScope.init`（`StoreDependencyScope.swift:13`）。テストの時計注入と計測点は `@testable import` 経由。
- 誤用しやすさ: `NonExternalActionError` は保存プロパティがなく memberwise init が内部のため、利用者が誤って構築する余地がない。誤った `declareAllDependenciesWrapped()` で `.isolated` が返り得る限界は §5.2 に記録済み。`StoreEffect` の生成口は 4 つの静的ファクトリのみで、公開 init はない（`StoreEffect.swift:30`）。

## 4. テスト — 合格（軽微 1）

T08 の 8 関数はカード §4.4 の T08 行を偽合格なしに検査する。時間依存はなく、同期はゲート・`AsyncStream`・注入時計で行い、実時間 `sleep` は使わない。スイートに 1 分の `timeLimit`（`StoreIsolationTests.swift:8`）。

| §4.4 T08 の項目 | 検査 |
| --- | --- |
| 起動前・起動後の順序と I3 対照 | `t08CancellationClosesTheDependencyBeforeTheBodyCanUseIt(started:)`（11–49 行）。ラッパー入口 1（43）、依存実体 0（45）、配送許可・到着 0（46–47）、本体終了 1（42）。取消後に本体が入口に到達する I3 の構造を両変体で固定。 |
| 非隔離 async キー・コピー経由の閉鎖・await 復帰後の遮断 | `t08AsyncDependencyRechecksAfterSuspension(checkBeforeWriting:)`（52–99 行）。`copied()` が `trialClosed`（89）、書き込み 0（94）、閉鎖後の戻り値も遮断（wrapAsync の入口／返却前検査の対照）。 |
| 取消済み tearDown・期限前終了と上限まで保留 | `t08CancelledTearDownKeepsDeadlineEvidence(bodyExitsAtDeadline:)`（102–135 行）。両経路で `effectBodiesUnfinished: [1]` とゲート外理由の併存順を固定（120–122）。 |
| 予算と隔離期限の独立・Core の停止 | `t08ObservationBudgetAndIsolationDeadlineStopExploration`（137–181 行）。`observationBudgetExceeded` の `detail` まで固定（173–175）、`factoryCalls == 1` で次の試行・縮小候補の停止（176）。 |
| 探索取消で期限切れを新設しない | `t08ExplorationCancellationDoesNotCreateObservationBudgetFailure`（183–208 行）。`incomplete(cancelled)` と閉鎖後の `currentBoundary` を固定（203–206）。 |
| 試行ごとの新規システムと scope | `t08EveryTrialHasAFreshSystemAndScope`（210–230 行）。前 scope の閉鎖と新 scope の開放を factory 内で検査（217–220）、`ObjectIdentifier` で 2 件ずつ（228–229）。 |
| 宣言なし・報告後の申告無効 | `t08CreatingAWrapperDoesNotDeclareIsolation`（232–247 行）。ラップだけでは未申告（241）、閉鎖後の `checkOpen`（243）、報告後の申告で結果が変わらない（244–246）。 |
| ゲート外の最初の理由・違反維持・縮小停止 | `t08OutsideGateKeepsFirstReasonAndStopsBeforeShrinking`（249–272 行）。`stoppedBy == .isolationNotConfirmed`・`candidatesTried == 0`（266–267）、最初の理由の保持（271）。 |

- **T01 の移行。** 通常 `import StateCheckTCA` と型付き公開 API、`declareNoDependencies()`、仕様評価による最終値（`observed == [0, 0]`、`StoreSmokeTests.swift:39–59`）、解放後の `.tornDown`（61 行）。CI の `StateCheckTCATests.StoreSmokeTests` と suite 名を維持（7–9 行）。旧 `SynchronousStoreSystem` の直接観測を仕様経路に置き換えた判断はカード §4.1「修正版の最終値は境界の仕様または終了前の観測で採る」どおり。
- **T04–T07 の追従。** `snapshot()` への `try` 追加は機械的で妥当。95 行の `.tornDown` → `.deliveryClosed` は新しいエラー区別に対応する正しい更新で、`t04ClosedGate…` の検査対象（配送ゲート自体の遮断）を変えない。
- **件数の表記。** カード §5.2 行 248 の「T08 8 件」は 8 テスト関数の検出数で、3 関数は各 2 ケースで実行されるため実行インスタンスは 11。X61 報告（「T08 の 8 テスト関数。3 関数は各 2 引数で実行」）と照応するが、カード上は関数数か実行ケース数かを 1 語添えると誤読を防げる。

**軽微 2。** §4.4 T08 行の「観測だけを取り消す対照の `observerCancelled` を検査する」は 1c の新規テストではなく、1b の `t06ObserverCancellationIsOnlyAnObservationHint`（`StoreEffectTests.swift:268–278`）で満たされている。X61 報告には「観測だけの取消は従来の T06 で確認」と記録があるが、カード §5.2 の受け入れ証跡（248 行）にはこの対応が見えない。§4.4 の行または §5.2 に「T06 と共通」の注記を 1 行加えるとよい。

## 5. 文書 — 合格（中程度 1、軽微 2）

- **DESIGN §3.1・§3.3。** 改訂は実装と一致する。§3.3-1 のラッパー契約と宣言、§3.3-2 の tearDown 順序、§3.3-3 の 2 秒期限・`.notConfirmed` の理由順・`.deliveryClosed` / `.tornDown` の区別は、それぞれ `StoreDependencyScope.swift`・`StoreSystem.swift:85–103` と一致。言い過ぎはない（「隔離の宣言には…を使う」「包み忘れは自動検出できない」は限界を含めた正確な記述）。
- **README。** trait の有効化、試行ごとの新規 `StoreSystem`、宣言の要否、`checkOpen()` の suspend 後再検査、観測対象、`.unobserved` の扱い、`Scope` / `ifLet` / `forEach` の移行条件はカード §4.1 と T11 追補の記録（カード §5.2 の `.merge`・ID 取消の分類）と一致。カード §4.1 の落とし穴（raw Effect を先に作ってクロージャへ捕捉しない）は README には明示がないが、正しい形（`.unobserved(...) { ... }` の中で作る）自体は示しており、移行ガイドは PR-TCA3 の担当範囲なので現状でよい。
- **カード §5.2 行 240（1b 所有ファイルの追従）。** 9 行の内訳は実差分と正確に一致（§ 検算参照）。ただし「fixture の委譲 1 か所」の実体は `StoreEffectFixture.swift` ではなく `StoreEffectTests.swift:441` の private `ExplorationSystem` の委譲で、誤読の余地がある。

**中程度 1。** カード §5.2 の X61 受け入れ証跡（248 行）の末尾が「`StoreEffectTests` は §2 の 1b 担当ファイルなので、作業ツリーへの追従適用と公開の受け入れは許可待ち」のまま残っている。追従は適用済みで（240 行）、オーケストレーターの判断も記録済みのため、コミット後は実態と食い違う未解決の状態記述になる。また、追従適用後の作業ツリー検証（両版 321 件合格・コンパイル警告 0・`Suite StoreSmokeTests passed`）がカードのどこにも記録されておらず、§5.2 がコミット対象の状態の受け入れ証跡を載せる慣例から漏れる。修正案: 248 行の末尾文を「追従は 1c として適用済み。作業ツリーで両版 321 件合格・警告 0」等に更新し、検証結果を 240 行か 248 行のいずれかに 1 行追記する。

**軽微 3。** 248 行の「322 件検出・321 件実行（TCA 27 件、うち T08 8 件）」の「T08 8 件」は関数数（§4 のとおり実行インスタンスは 11）。検出と実行の数え方の対応を 1 語明示すると将来の照合が容易になる。

## 総評

重大な指摘はない。`TestSystem` 適合・tearDown の順序・取消継承のない期限付き隔離待機・`.deliveryClosed` と `.tornDown` の区別・依存ゲートと宣言 API は、カード §4.1・§4.3・DESIGN §3.3 どおりで、T08 の 8 関数と型付き T01 が受け入れを偽合格なしに検査している。1b レビューの申し送り（`stopDelivery` の必須理由、`register()` の順序、時計注入の契約、`tcaBoundaryPending` の昇格先）もすべて実装・コメント・カードに反映されている。追従 9 行の適用とカード記録も正確。

コミット前に必要な修正は文書 1 件のみ:

- **中程度 1**　カード §5.2 行 248 の「許可待ち」末尾文の更新と、作業ツリー検証結果（両版 321 件合格・警告 0）の記録。

軽微 4 件（I3 依存の申し送り、`observerCancelled` の T06 対応の記録、追従行の「fixture の委譲」表現、T08 件数の関数/ケース区別）と README の `.cancel(id:)` 落とし穴の明示（PR-TCA3 向け）はコミット前の任意修正。

## Codex の対応

2026-12-07。軽微の番号は総評の記載順。

- **中程度 1（対応）。** カード §5.2 の許可待ち記述を解消した。オーケストレーターが追従 9 行を適用済みのため、作業ツリーの複製での検証結果を記録した。有効側は両版とも終了コード 0、322 件検出・321 件実行で合格、コンパイル警告 0 件、`Suite StoreSmokeTests passed`。無効側は終了コード 0、295 件合格、コンパイル警告 0 件。
- **軽微 1（対応）。** T08 の起動前取消の対照では、取消後も `.run` 本体が起動する I3 の挙動が必要になる。将来の TCA が起動を省略した場合に隔離確認が期限に達することをカード §5.2 の申し送りに記録した。
- **軽微 2（対応）。** 観測だけの取消は既存の T06 `t06ObserverCancellationIsOnlyAnObservationHint` が `observerCancelled` を検査しているため、カード §5.2 の受け入れ証跡にその対応を明記した。
- **軽微 3（対応）。** 「fixture の委譲」を `StoreEffectTests.swift` 内の `private` な `ExplorationSystem.snapshot()` からの委譲と明記した。追従した `try` の位置を特定できるようにした。
- **軽微 4（対応、本文 §5 の「軽微 3」）。** T08 の検出は 8 関数で、3 関数に各 2 ケースがあるため実行は 11 ケースになる。この数え方をカード §5.2 に明記した。
- **README の `.cancel(id:)`（対応）。** Effect を先に作って捕捉すると、生成時点で取消が起きる。README の TCA 節にその理由を添え、既存の `.unobserved` 内で生成する案内を補足した。

## G64 再確認

2026-12-07。Pi（Task G64）。X63 の変更は `docs/phase2/cards/PR-TCA1.md` §5.2 と `README.md` の TCA 節のみ（ソース・テスト・DESIGN の既存差分は無変更）。以下の行番号は `nl -ba` による現ファイルのもの。

- **中程度 1 — 解消。** §5.2 行 248 の末尾から「許可待ち」の文は消え、追従 9 行の適用済みであることが行 240 に記載された。行 250 に「追従適用後の作業ツリー検証（2026-12-07）」として、`bash x61/verify.sh 1.26.0`・`1.26.2` がともに終了コード 0、各版 322 件検出・321 件実行で合格・コンパイル警告 0 件・`Suite StoreSmokeTests passed`、`verify.sh off` が終了コード 0・295 件合格・警告 0 件と記録された。オーケストレーターの検証結果（両版 321 件合格・警告 0、trait 無効 295 件）および X63 報告の検証表と完全に一致する。カードのどこに記すかという修正案（240 か 248 への追記）に対し、独立した段落（250 行）での記録は要件を満たす。
- **軽微 1 — 解消。** 行 252 に「起動前取消の申し送り」が新設され、取消済みでも `.run` 本体が起動して終了する I3 の両版確認への依存と、将来の TCA が起動前に本体を省略した場合に 2 秒の隔離期限で `notConfirmed(effectBodiesUnfinished)` になることが記された。レビュー §1 の指摘（対照が 2 秒後に `notConfirmed` に倒れ、誤って `.isolated` を返す方向ではない）と矛盾なく、PR-P2 I3 への参照付きで対応版追加時の見直しを促す形も適切。
- **軽微 2 — 解消。** 行 248 に「§4.4 の観測だけを取り消す対照は、1b の T06 `t06ObserverCancellationIsOnlyAnObservationHint` で `observerCancelled` を確認した」と追記された。テスト名は `StoreEffectTests.swift:268` の実在関数と一致し、§4 の指摘どおり。
- **軽微 3 — 解消。** 行 240 が「同ファイル内の `private` な `ExplorationSystem.snapshot()` が `StoreSystem.snapshot()` に委譲する 1 か所」と明記した。実体は `StoreEffectTests.swift:441` の `func snapshot() throws -> State { try system.snapshot() }` で、委譲元の所在と `private` であることが記述と一致する。
- **軽微 4 — 解消。** 行 248 に「うち T08 は 8 関数で、3 関数を各 2 ケースで実行するため計 11 ケース」と明記され、検出（27 関数）と実行（321 件）の数え方の対応が示された。§4 の検算（8 関数・実行 11）と一致する。
- **README の `.cancel(id:)` — 解消。** README.md 50 行が「TCA applies `.cancel(id:)` when the effect is created, so creating it in advance and capturing it in the closure can cancel work too early.」と理由を添え、直前の文で `.merge`・`.cancellable`・`.cancel(id:)` を `.unobserved(.unsupportedEffect) { ... }` の中で生成する案内を維持している。カード §5.2 行 246 の T11 追補（`.merge` と ID 取消は `.unobserved` に分類、製品用の生成タイミングを保つ）と整合する。

**総評。** 6 件の指摘はすべて解消。X63 の文書追記はオーケストレーターの検証結果（両版 321 件合格・警告 0、trait 無効 295 件合格・警告 0）および X61・X63 の報告と食い違いがなく、言い過ぎも見当たらない。カード §5.2 の行 240・248・250・252 と README 50 行は実装・テスト・既存記録と一致しており、コミット前の文書修正は完了したと判断する。
