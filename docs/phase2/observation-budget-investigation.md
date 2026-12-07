# 観測予算切れ（observationBudgetExceeded）の調査（C78）

対象: HEAD `836d6ea`（旧 `6ef87ac`）（main）と作業ツリーの未コミット変更（読むだけ）。ビルドとテストは実行していない。コードと X73 のログ（`/private/tmp/claude-501/s/737580278225/scratchpad/x73/`、以下 `x73/`）を読んで判断した。行番号は `836d6ea`（旧 `6ef87ac`）時点のもの。

## 1. 結論

- **筋道（確度: 高）。** 予算は Effect 本体の処理時間ではなく、**送信から本体の終了までにかかる時間を、MainActor の待ち行列も含めて壁時計で**測る。並列＋TSan では、テストプロセス内の全 `@MainActor` テストと全 Effect 本体が 1 本の main queue に並ぶ。本体の MainActor ジョブが実行されるまでに 2 秒以上かかると、本体が中身のない `.run { _ in }` でも予算切れになる。
- **混雑の出どころ（確度: 中〜高）。** 1.26.2 の TCA テスト全体の所要時間は、通常並列の 0.035 秒に対し並列 TSan で 4.105 秒だった（約 117 倍、MainActor 外の処理とテストランナーの固定費を含む。出典は §2）。両版とも並列 TSan の全体時間 4.09〜4.11 秒は直列 TSan の 3.93〜4.03 秒に近い。この結果は MainActor や TSan の内部ロックなど、プロセス内で直列化される処理が律速するという説明と整合する。個々の MainActor ジョブの実行時間と混雑の内訳は未計測（§4.1）。
- **判定: (b) 製品の問題。** 発端はテスト環境だが、仕組みは製品の観測契約そのもので、利用者の並列テストや遅い CI でも同じ筋道で起こる。ただし誤判定（偽の合格や偽の違反）にはならない。結果は `notQuiescent` と `isTimingDependent == true` として扱われ、Issue の文面にも「Timing dependent: yes」と出る。影響は**誤検知による不安定なテスト**に限られる。
- **推奨。** 短期は PR-TCA3 の README・移行ガイドで案内し、Stability の TSan は `--no-parallel` を維持する（作業ツリーのカード §5.2 の判断と同じ）。中期はアダプター内で診断を細かくすること（本体の未起動と実行中を区別する）と、期限判定を MainActor の待ち行列を消化した後に移す案を、実測してから判断する。既定予算の変更とターン数による予算は Core・公開 API・ワイヤに関わり、停止条件に当たる。Phase 1 D11 の見直しと Phase 3 の課題として扱う。

## 2. 事実（X73 のログから）

| 項目 | 値 | 出典 |
| --- | --- | --- |
| 並列 TSan、1.26.2 | 36 テスト、4.105 秒、失敗 16 件、TSan 警告 0 件 | `x73/1.26.2/tsan.log:614`、`grep -c "WARNING: ThreadSanitizer"` = 0 |
| 並列 TSan、1.26.0 | 36 テスト、4.086 秒、失敗 14 件 | `x73/1.26.0/tsan.log:611` |
| 直列 TSan | 1.26.2 は 4.032 秒、1.26.0 は 3.930 秒、全件合格 | `x73/1.26.2/tsan-serial.log:316`、`x73/1.26.0/tsan-serial.log:320` |
| T03 だけの TSan | 2 ケース 0.126 秒で合格 | `x73/1.26.2/tsan-focused-T03.log:28,30` |
| TSan なしの並列（反復 1） | 1.26.2 は TCA の 36 テスト全体で 0.035 秒、各 suite は 0.027〜0.034 秒。1.26.0 は全体で 0.048 秒、各 suite は 0.034〜0.048 秒 | `x73/1.26.2/repeat-1.log:222–253`、`x73/1.26.0/repeat-1.log:219–253` |
| 並列 TSan の各テストの完了時刻 | 最初の合格が 3.026 秒（`tsan.log:283`）。ほぼ全テストが 3.0〜3.8 秒に集中 | `x73/1.26.2/tsan.log:283–614` |
| 直列 TSan の各テスト | 1 ケースあたり約 0.05 秒。最初の T10 だけ 0.604 秒（初回の初期化を含むと推定） | `x73/1.26.2/tsan-serial.log:179–316` |
| T03 の判定 | 両版の seed 0・2 で `.notQuiescent(observationBudgetExceeded)`、`effectBodiesPending, unfinishedEffectIDs=[1]` | `x73/1.26.2/tsan.log:439–446,567–574`、`x73/1.26.0/tsan.log:333–340,370–377` |
| T10・T08 の outside gate の判定 | いずれも `.notQuiescent(observationBudgetExceeded)`、`effectBodiesPending, unfinishedEffectIDs=[1]`。1.26.2 の T10 の結果は `isTimingDependent: true`、`interruptedOperation: .awaitBoundary(stepCount: 2)` | `x73/1.26.2/tsan.log:314–330,454–465`、`x73/1.26.0/tsan.log:388–395,488–495` |
| T08 の起動前取消（`started: false`） | `tearDown(interrupted) == .isolated` が不成立 | `x73/1.26.2/tsan.log:309` |
| T07 の expired send（1.26.2 だけ） | `awaitBoundary(budget: .default) == .quiescent` が不成立。後続の予算ゼロの判定は、最初の確定済み理由が残るため詳細が一致しない | `x73/1.26.2/tsan.log:292–300`、`StoreEffectTests.swift:321,327` |
| TCA 1.26.0 と 1.26.2 の差 | `Core.swift`・`Effect.swift` は両タグで同一。`Sources/ComposableArchitecture` の差分は `Internal/NotificationName.swift` の削除と `Documentation.docc` 配下の更新 | SwiftPM の依存キャッシュで、両タグの `Sources/ComposableArchitecture/{Core,Effect}.swift` を `git show` で確認し、同ディレクトリをタグ間で `git diff` |

観測予算切れが出たテストの Effect 本体は、どれも開始後に中断点を持たない。

- T03・T10 はどちらも `StoreInputFixture.Run.makeStore(response: .matching)` を使う（`Tests/StateCheckTCATests/StoreInputTests.swift:9–23`、`Tests/StateCheckTCATests/StoreCoreIntegrationTests.swift:10–22`）。本体は `.run` から同期の `respond` を呼び、`send(.receipt(try respond(request)))` で応答する（`Tests/StateCheckTCATests/StoreInputFixture.swift:94–100,124–145,199`）。
- T08 の outside gate: `.run { _ in }`（`Tests/StateCheckTCATests/StoreIsolationTests.swift:260`）。
- T07 の expired: `.run { capture.send = $0 }`（`Tests/StateCheckTCATests/StoreEffectTests.swift:319`）。

失敗したのは、`.continuous()` の時計と既定値 2 秒を使うテストだけである。手動時計（`TestObservationClock`）を使う T06・T08 の期限系テストは、並列 TSan でも合格した（`tsan.log:583–606`）。

## 3. 観測予算の仕組み

### 3.1 Core

- 型と既定値: `ObservationBudget.wallClock: Duration`、既定 `.seconds(2)`（`Sources/StateCheckCore/System/TestSystem.swift:111–122`）。コメントは「単調時計の壁時計上限。超えると `observationBudgetExceeded` で、時間依存として扱う。`SynchronousTestSystem` は消費しない」（同 `:112–114`）。設計上は暫定値（`docs/phase1/DESIGN.md:356,860,1085` D11）。
- 指定口: `ExplorationConfiguration.observationBudget`（既定 `.default`、`Sources/StateCheckCore/Exploration/Exploration.swift:12,24`）、各 `replay` の引数（`Sources/StateCheckCore/Replay/Replay.swift:9,33,57`）。負の値は検証で拒否する（`Exploration.swift:203`）。
- 時計: `TrialClock.continuous()` は `ContinuousClock` を探索開始時点からの `Duration` に変換したもの（`Sources/StateCheckCore/Internal/Boundaries.swift:5–15`）。探索・縮小・再生で共有する（`Exploration.swift:100,113–119`、`Sources/StateCheckCore/Replay/ReplayRunner.swift:12`）。
- 消費の始点と単位: **境界ごと**。`send` が戻った直後に `observe` が `started = clock.now()` を記録する（`Sources/StateCheckCore/Exploration/TrialRunner.swift:359,362–366`）。`awaitBoundary(budget:)` を呼び（`:368`）、戻ったら `currentBoundary()` で再判定する（`:372`）。理由が時間依存か `observerCancelled` ならすぐに終える（`:374–378,383–384`）。それ以外は経過時間が予算以上なら Core が自ら `observationBudgetExceeded` を作る（`:380–381`）。予算が残っていれば `Task.yield()` してから、残りの予算で待ち直す（`:387–389`）。予算は 1 回の待ちではなく、同じ境界での待ち直しの合計に効く（`docs/phase1/DESIGN.md:387`）。
- 結果の扱い: `isTimingDependent` は `code == .observationBudgetExceeded` のとき真（`TestSystem.swift:152`）。探索は最初の `.notQuiescent` で終わる（`docs/phase2/DESIGN.md:215`）。`StateCheckTesting` は `.passed` 以外を Issue として 1 件記録し（`Sources/StateCheckTesting/StateCheckTesting.swift:95–123`）、「Timing dependent: yes …」の行を付ける（`Sources/StateCheckTesting/IssueText.swift:68–71`）。
- ワイヤ: 保存結果には `observationBudgetMilliseconds` だけが入る（`Sources/StateCheckCore/Output/Documents.swift:54`、`DocumentWriter.swift:46`）。

### 3.2 TCA アダプター

- 時計: `EffectTracker.ObservationClock.continuous()` は、アダプター生成時を原点とする `ContinuousClock`（`Sources/StateCheckTCA/EffectTracker.swift:13–20`）。公開初期化子は常にこの時計を使う（`Sources/StateCheckTCA/StoreSystem.swift:35`）。差し替えは `internal` の初期化子からだけできる（`StoreSystem.swift:39–45`）。
- 期限の決め方: `awaitBoundary` の入口で、境界がまだ観測できないとき `deadline = clock.now() + budget.wallClock` を確定する（`EffectTracker.swift:125`）。途中のイベントで延長しない（`docs/phase2/cards/PR-TCA1.md:181`）。タイマーは `Task { @MainActor in try await clock.sleep(deadline); resolveObservers() }`（`EffectTracker.swift:132–135`）。**タイマーの判定も MainActor 上で動く。**
- 予算切れの確定: `resolveObservers()` が「期限を過ぎた観測者がいて、境界が観測できない」ことを見て `budgetFailure` を固定する（`EffectTracker.swift:210–223`）。以後は `currentBoundary()` が常にこの理由を返す（`:108`）。
- **期限の証拠を残す仕組み:** `register()` と `end()` は、本体の登録・削除の**前に** `resolveObservers()` を呼ぶ（`EffectTracker.swift:59–61,73–76`。コメント「A late exit cannot erase the evidence present at an observer's deadline」）。`stopDelivery` も同様（`:84–85`）。期限を過ぎてから本体が終わると、終了と同じ MainActor の区間で予算切れが先に確定する。
- 本体の登録と起動: reducer の中で `tracker.register()` を呼び、ID を発行する（`StoreSystem.swift:134–135`）。本体は TCA の `.run` として返り、`start` → 本体 → `defer end` の順に動く（`StoreSystem.swift:136–138,145–156`）。TCA 1.26.0 と 1.26.2 はどちらも `.run` ごとに `Task(name:priority:) { @MainActor … }` を作る（両タグの `Sources/ComposableArchitecture/Core.swift:157–162`）。**本体の開始は、MainActor の待ち行列でこのジョブの順番が来たとき**になる。
- 診断: `detail` は `"<理由>, unfinishedEffectIDs=[…]"` の形で、理由の既定値は `effectBodiesPending`（`EffectTracker.swift:204–208`）。登録済み・未起動（`.registered`）と実行中（`.running`）は区別しない（`:30,38,53`）。
- 隔離期限: `tearDown` の入口で `isolationDeadline() = now + 2 秒` を決める（`EffectTracker.swift:166`、`StoreSystem.swift:85`）。固定値で、公開 API から変えられない。期限の判定は `end()` 内の `resolveBodyExit()`（`EffectTracker.swift:76,192–195`）と MainActor のタイマー（`:178–190`）で行う。

## 4. 並列＋TSan で予算を超える筋道

1. Core が `send` を呼ぶ。reducer が `.run` を返すと、`register()` で ID 1 が発行され、TCA が `@MainActor` の Task を作る。この時点で本体のジョブが main queue に積まれる（`StoreSystem.swift:63–68,134–138`、TCA `Core.swift:159`）。
2. `send` が戻ると、Core は同じ MainActor の区間のまま `awaitBoundary` に入る。アダプターは `now + 2 秒` を期限に決めてタイマーを起動し、待機に入る（`TrialRunner.swift:348,359,368`、`EffectTracker.swift:125–157`）。
3. main queue には、並列で動いているほかのテストの MainActor ジョブ（テスト本体、Core の探索ループ、他の Store の reducer・Effect 本体、Swift Testing の処理）が先に積まれている。Swift Testing は全 suite・全ケースを同時に始め（`tsan.log:198–209`）、TCA の全テストは `@MainActor`（各 suite の宣言、例 `StoreInputTests.swift:6–7`）。そのため、待ち時間は**プロセス全体の MainActor の仕事量**で決まる。
4. 1.26.2 の TCA テスト全体の所要時間は、通常並列の 0.035 秒から並列 TSan の 4.105 秒に延び、並列 TSan で最初のテストが合格したのは 3.026 秒だった（§2）。テストランナーの固定費も含む集計であり、本体ジョブの開始までの時間は未計測だが、完了が 3 秒台に集中したことはジョブが滞留したという推定と整合する。
5. 本体ジョブの番が来た時点で 2 秒を過ぎていると、`start` → 本体 → `end()` の流れで、`end()` が削除より前に `resolveObservers()` を呼び、`budgetFailure` を確定する（`EffectTracker.swift:73–76,219–223`）。本体の番が来る前にタイマーの番が来た場合も、同じく確定する。どちらの順でも結果は `effectBodiesPending, unfinishedEffectIDs=[1]` になる。
6. Core は時間依存の理由を見てすぐに終える（`TrialRunner.swift:374–375,383–384`）。T03 では、verdict に加え、Plain 側との coverage 比較・`deadEnds`・観測列の検査が連鎖して不一致になり、両版で seed ごとに 4 件の Issue が出た（`x73/1.26.2/tsan.log:417,439,447,450`〔seed 2〕、`:545,567,575,578`〔seed 0〕、`x73/1.26.0/tsan.log:311,333,341,344`〔seed 0〕、`:348,370,378,381`〔seed 2〕）。

テストの本体はすぐに終わるはずなのに未完了のまま期限を迎える理由は、**本体が実行を始めていない（MainActor の順番待ち）か、始まったのが期限の後だった**ためである。T08 の outside gate は本体が空（`StoreIsolationTests.swift:260`）でも予算切れになったので、本体の処理時間は原因ではない（確度: 高）。

T08 の起動前取消（`started: false`）も同じ筋道で起きる。取消済みでも TCA は本体を起動して終了させる（I3、`docs/phase2/cards/PR-TCA1.md:252`）。その MainActor ジョブが隔離期限の 2 秒以内に回ってこないため、`effectBodiesUnfinished` となり `.notConfirmed` になる（`StoreSystem.swift:85–102`、`EffectTracker.swift:178–195`）。ログには式しか残っていないので、ここは推測（確度: 中〜高）。

TCA の `.run` の実装は 1.26.0 と 1.26.2 で同一（§2・§3.2）。T07 が 1.26.2 だけで失敗したことや、T03・T10 の失敗が実行条件によって変わることは、行列の中での位置による揺らぎと考える（推測、確度は中）。

### 4.1 未確定の点

- 混雑の内訳はまだ分かっていない。各テストの MainActor 処理の積み重ね、一度きりの重い初期化、TSan 実行時の内部ロックの競合は、いずれも本体の開始が遅れたという推定と両立する。直列で最初の T10 が 0.604 秒かかったこと、直列の 1 ケースが約 52 ms の倍数に揃うこと（`tsan-serial.log:183–263`）の理由も未解明。
- 本体が「未起動」だったか「期限後に起動」だったかは、`detail` が区別しないため確定できない（`EffectTracker.swift:204–208`）。
- main queue が FIFO で、期限前に積まれた本体ジョブがタイマーのジョブより先に実行されるという前提（§6 の案 E）は、実測で確かめていない。
- 確認方法の案（未実施）: (1) 並列 TSan で、該当テストの予算だけを 30 秒にして再実行する。合格すれば予算の問題と確定する。(2) テスト専用の時計で `register`・`start`・`end`・期限の時刻を記録し、本体の開始遅延を直接測る。

## 5. 判定: (b) 製品の問題（ただし誤判定ではなく誤検知）

**製品の問題とする理由。** 予算は、利用者の Effect が 2 秒以内に終わるかではなく、送信からプロセスの MainActor が本体を実行し終えるまでを測る。これは Core の公開既定値（`TestSystem.swift:117`）とアダプターの公開経路（`StoreSystem.swift:35` は常に `.continuous()`）だけで決まり、テスト固有の設定ではない。利用者が StateCheck の TCA テストを、ほかの `@MainActor` テストと同じプロセスで Swift Testing の既定の並列で動かすと、同じ筋道で起こる。

**深刻度。** 結果は `notQuiescent`、`isTimingDependent: true` で、仕様違反や合格を偽ることはない（`TestSystem.swift:152`、`IssueText.swift:68–71`）。ただし Issue が記録されるので、テストとしては失敗する。現れ方は CI でたまに落ちる不安定なテストになる。

**影響の大きさ（推定）。**

- 発生条件: 「境界の送信から 2 秒の間に、同じプロセスの MainActor に、その本体より前に 2 秒分以上の仕事が積まれる」か「MainActor が同期的に 2 秒以上ふさがる」こと。
- サニタイザー付き CI では、X73 の並列 TSan で両版とも発生した（TCA の 36 テスト、引数を展開すると 57 ケース。§2、`x73/test-counts.log:2–3,5–6`）。ASan や利用者の CI での発生頻度は未測定。
- X73 の通常並列では両版で合格した（§2）。スナップショットテストや SwiftUI のホスティングが同じプロセスで MainActor を長くふさぐ場合や、共有 CI runner の CPU 競合が激しい場合は、同じ仕組みで起こりうる（推定）。
- 探索では、試行数×手数の境界それぞれがこの条件にさらされる（既定は runs 100、maxSteps 30。`docs/phase1/DESIGN.md:1085`）。負荷が高い時間帯に重なれば、境界の数だけ発生の機会が増える。
- 隔離期限（固定 2 秒）は、中断で終わった試行の後片付けにだけ効く。正常に完了した試行では本体がすでに終わっているので待たない（`EffectTracker.swift:192–195`）。利用者への影響は、すでに失敗または取消の経路で `incomplete(isolationNotConfirmed)` が重なる程度にとどまる。ただし公開 API から延ばせない。
- 影響しないもの: `ReducerSystem` などの同期システムは予算を消費しない（`TestSystem.swift:112–114,53–57`）。Xcode の並列テストのようにプロセスを分ける実行では、MainActor はプロセスごとにあるので、混雑はプロセス内の分だけになる。
- 利用者側の回避策の注意: `@Suite(.serialized)` が直列にするのはその suite の中だけで、ほかの suite の MainActor テストとは重なる。全体を直列にするには `swift test --no-parallel` などの実行単位での指定が要る。

## 6. 対処の選択肢

| 案 | 内容 | 効果 | 影響範囲 | 停止条件（PR-TCA2 §5.1、`docs/phase2/cards/PR-TCA2.md:117`） |
| --- | --- | --- | --- | --- |
| A. 利用者向けの案内（PR-TCA3） | README と移行ガイドに書く。①観測予算は MainActor の待ち時間を含む壁時計であること。②TSan・ASan や負荷の高い CI では、StateCheck のテストを `--no-parallel` や別プロセス・別ターゲットで動かすこと（`.serialized` は suite の中だけ）。③`ExplorationConfiguration(observationBudget: .init(wallClock: …))` と `replay(…observationBudget:)` で予算を広げること。正常な境界は本体が終われば即座に戻るので、広げても合格時の時間は増えない。増えるのは失敗するまでの待ち時間だけ。④Issue に「Timing dependent: yes」と `Detail` が出たら負荷を疑うこと。⑤隔離期限 2 秒は固定であること | 誤検知の切り分けと回避ができる。根本は残る | 文書のみ | 該当しない。作業ツリーのカード §5.2 の判断（`PR-TCA2.md:189`）と同じ |
| B. リポジトリのテストの予算 | `.continuous()` と既定予算を使う T03・T10・T08 outside gate・T07 expired に、明示の大きな予算（例: 30 秒）を渡す。あるいは Stability の TSan で `--no-parallel` を維持する（作業ツリーの workflow、`PR-TCA2.md:379`） | 自リポジトリの CI が安定する。T08 起動前取消の隔離期限は公開 API では延ばせない。延ばすには `@testable` の internal 時計を注入する必要がある | テストまたは workflow のみ | テストの受け入れ設定の変更にあたる。「下限の変更や既知 issue 扱いは判断を求める」の対象。`--no-parallel` は判断済み |
| C. 既定予算の見直し | `ObservationBudget()` の既定値を 2 秒から、例えば 10〜30 秒に上げる | 誤検知の閾値が上がる。ただし U2.6 (a) では未対応 Effect の報告も既定予算いっぱい待つので（`docs/phase2/DESIGN.md:215`）、失敗が報告されるまでの時間が同じ倍率で延びる | Core の公開既定値（挙動の変更）。ワイヤは `observationBudgetMilliseconds` に値が入るだけで、スキーマは変わらない | **該当する**（Core の変更）。Phase 1 D11 の「暫定値。測ってから見直す」（`docs/phase1/DESIGN.md:860,1085`）の材料として、ユーザーの判断に回す |
| D. 診断を細かくする（アダプター内） | `detail` で未起動（`.registered`）と実行中（`.running`）の ID を分ける。例: `effectBodiesPending, unfinishedEffectIDs=[1], notStartedEffectIDs=[1]` | 予算切れが「スケジューリング待ち」か「本体が遅い」かを利用者が見分けられる | `StateCheckTCA` 内部と、`detail` の文字列を照合しているテスト（T05・T06・T08 ほか）。`detail` は自由記述なので、Core・公開 API・ワイヤのスキーマは変わらない | 該当しない見込み。ただし DESIGN §3.2 の `detail` の記述（`docs/phase2/DESIGN.md:213`）を更新する |
| E. 期限の判定を待ち行列の消化後に移す（アダプター内） | 正の観測予算の期限切れの確定を MainActor のタイマージョブに限る。状態変化や待機登録時の通知と期限の判定を分ける（下記） | 本体ジョブがタイマーの判定より先に実行され、境界が観測可能になれば、壁時計の期限を過ぎていても観測できる。期限前に積まれたジョブが先に実行されるという FIFO の前提は未検証。待機から戻っても観測不能なら Core の自前判定が残る | `StateCheckTCA` の観測期限の確定経路と、タイマーを止めたまま本体が終了した場合に期限時点の未完了 ID を検査する T06（`StoreEffectTests.swift:225–252`） | U2.6 (a) の「実際の予算終了時」に確定する契約に触れる（`docs/phase2/DESIGN.md:209,213,318–322`、`docs/phase2/cards/PR-TCA1.md:181`）。**ユーザーの判断が必要** |
| F. 時計でない予算（ターン数など） | `ObservationBudget` に、ランタイムが数える処理のターン数などを足す（`docs/phase1/DESIGN.md:861` が Phase 3 の検討事項として記載） | 負荷に左右されない。決定性が上がる | Core の公開 API に追加。ワイヤに新しいフィールドが要る。TCA 側でターンを数える手段も要る | **該当する**。Phase 3 の課題 |
| G. MainActor の扱いを変える | 本体を MainActor の外で動かす、executor を差し替える、など | 期待できない。TCA の `.run` の Task 自体が `@MainActor`（TCA `Core.swift:159`）で、Core・Store・reducer も MainActor が前提（`TestSystem.swift:19`、`docs/phase2/DESIGN.md:198`）。executor の上書きはカードで禁止されている（`PR-TCA2.md:379`） | 公開 API と設計の前提 | **該当する**。非推奨 |
| H. 観測予算の起点を Effect 本体の起動へ移す | `tracker.start(id)` の時点を起点の候補とする（`EffectTracker.swift:67–71`、`StoreSystem.swift:145–152`）。複数・後続 Effect がある境界の起点と、起動前の待機や本体のない観測不能の打ち切り条件も定義する | 起点に選んだ本体の MainActor 上の起動待ちを観測予算から外せる。送信後から観測までの上限は起動待ちの打ち切り条件にも依存する | 起点は Core とアダプターで共有する必要がある。Core の独自判定・残予算の計算（`TrialRunner.swift:365–381,387–389`）、境界ごとの合計に予算を適用する契約と通知で期限を延ばさない契約を見直す（`docs/phase1/DESIGN.md:387`、`docs/phase2/DESIGN.md:209,213`、`docs/phase2/cards/PR-TCA1.md:181`） | **該当する**。Core の変更と U2.6 (a) の見直しに当たる。Phase 1 D11 の観測予算の意味（`docs/phase1/DESIGN.md:860,1085`）にも関わる。両版の結果と選択肢を PR-TCA2 §5.2 に残し、採否はユーザーが判断する |

案 E では、MainActor のタイマー（`EffectTracker.swift:132–135`）から呼ぶ期限判定と、`register`・`end`・`stopDelivery`・待機登録から呼ぶ状態通知（`:59–61,73–85,153–156,210–228`）を分ける必要がある。本体終了後に `.quiescent` を通知し、予算ゼロでは入口で即時判定する（`:119–122`）。

タイマーが判定した時点でまだ観測不能なら、アダプターが予算切れを確定する。加えて Core は `awaitBoundary` が戻った後の `currentBoundary()` が観測不能で、採用できる終端理由がなく、境界の待機開始からの経過が予算以上なら、`detail` なしの `observationBudgetExceeded` を作る（`TrialRunner.swift:362–384`、`docs/phase2/DESIGN.md:211`）。案 E が変えるのはアダプターが期限切れを確定する時点であり、期限後も観測まで進めるかはタイマーと本体ジョブの実行順や、後続の Effect・診断によって決まる。

### 6.1 推奨

1. **今（PR-TCA3）:** A を行う。Stability の TSan は B のうち `--no-parallel` の維持で受け入れる（判断済み）。リポジトリのテストの予算は変えない。直列の TSan と並列の非 TSan（10 回）がすでに通っているため。
2. **次（Phase 2 の残りで、アダプター内）:** D を入れて、利用者が原因を見分けられるようにする。E は §4.1 の確認方法 (1)(2) で、FIFO と本体の開始遅延を実測してから、ユーザーに判断を求める。
3. **見直しの論点として残す:** C（Phase 1 D11 の暫定値の見直し）、H（期限の起点を本体の起動に移す。Core と観測契約の変更で停止条件に当たる）と F（Phase 3）。C は失敗報告までの時間とのトレードオフがあるので、実際の TCA 利用者の環境での本体開始遅延を測ってから決める。

## 7. 書き込み範囲

C78 の初稿の書き込みはこのファイルのみ。X85 は HEAD `ff47666`（旧 `2e7c69a`）上で参照先と既存ログを再照合し、このファイルの修正とレビュー文書への対応の追記を行った。ビルドとテストは実行していない。
