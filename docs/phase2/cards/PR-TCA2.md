# PR-TCA2 — 外部入力と Core 統合の受け入れ

- 作成　Codex（Task X65、2026-12-07）
- 基点　`main` の `e938faf`（旧 `9eb3ee4`）（PR-TCA1c）。CI 6 ジョブ成功を前提とする。
- 根拠　[Phase 2 DESIGN §3・§5–7](../DESIGN.md#3-公開-api-案)・[PR-TCA1 §1・§5.2](PR-TCA1.md#1-目的と範囲)・[Phase 1 U2 レビュー](../../phase1/U2-review.md)

## 1. 目的と範囲

状態に応じた外部入力を通常の TCA `Store` へ送り、内部応答を Effect 経由で適用する。外部入力の拒否と送信中の取消を Core がどう報告するか、Plain Swift と同じ探索・縮小・具体トレース再生を使えるか、同じプロセスの並行試行で状態と依存が隔離されるかを確かめる（T03、T09、T10、T12）。入力述語と送信前後の取消チェックは PR-TCA1 で実装済み。送信中の取消は Phase 1 U2 (b)、観測不能は Phase 2 U2.6 (a)、対応する Effect と移行の前提は U2.2 (a)・U2.5 (c) に従う。 [DESIGN §5–7](../DESIGN.md#5-テスト計画)・[PR-TCA1 §1](PR-TCA1.md#1-目的と範囲)

| 後続 | 担当範囲 |
| --- | --- |
| PR-TCA3 | README、移行ガイド、実行可能な利用側、local Git / HTTPS と Xcode からの導入、macOS 14 / iOS 17 配置先と利用側での `expectNoViolations` / `expectViolation`（T02、T11、T13）。PR-TCA1 の T11 結論表を引き継ぐ。有限検索と調べた合成分岐は公開の型付き契約を使う。未移行の合成が持つ子の自動取消や欠落時の診断、`.merge` と ID 取消を試行で追跡できる範囲は同表に従う。 |
| Phase 3 以降 | 制御待機、仮想時間、非同期イベントを選ぶ探索・縮小・再生、Task 照合、`tcaBoundaryPending` の名前付きコードの受け入れ。任意の既存 Store、raw Effect や合成・ID 取消の透過追跡を必要とする場合は U2.2・U2.5 の再判断。 |

## 2. 所有ファイル

2a は外部入力と同一仕様での Core 統合、2b は取消と並行試行を担当する（§5.1）。新規 Swift ファイルの import と宣言は `#if TCA` で囲う。ファイル名と suite 名は以下を使い、PR 説明と検証ログで対応づける。

| 担当 | ファイル | 変更 |
| --- | --- | --- |
| 2a | `Tests/StateCheckTCATests/StoreInputFixture.swift` | 新規。共通の値型、遷移、依存、仕様、生成器、codec、Plain Swift / Store の factory。 |
| 2a | `Tests/StateCheckTCATests/StoreInputTests.swift`、`StoreCoreIntegrationTests.swift` | 新規。T03、T10。製品の入口の受け入れは通常の `import StateCheckTCA` を使う。 |
| 2b | `Tests/StateCheckTCATests/StoreTrialProbe.swift` | 新規。実 Store を包む委譲と呼び出し記録、Task ハンドル、待機登録と本体のテスト用ゲート。 |
| 2b | `Tests/StateCheckTCATests/StoreSendCancellationTests.swift`、`StoreParallelTrialTests.swift` | 新規。T09、T12。計測に必要な内部時計と追跡器は既存の `@testable import StateCheckTCA` で参照する。 |
| 2b | `.github/workflows/stability.yml` | 変更。Phase 1 のジョブに、trait 有効・版別の T12 検証を加える（§6.3）。 |
| 2a・2b | `docs/phase2/cards/PR-TCA2.md` | 担当分の結果・差分・申し送りを §5.2 に記録。 |

Core の `TestSystem` に試行のラッパーを適合させれば `TrialEnd` と隔離報告を受け取れる。探索の送信手数は coverage、再生の送信・観測手数は `ReplayResult`、最後の状態は仕様の記録または再生結果から採る。T10 の縮小結果、具体トレースの保存・読込も既存の公開 API で取得できる。Testing のアサーションは T01 で回帰し、T11 の利用側で再度受け入れる。Core・Testing・アダプターの製品ソース、既存テスト、`Package.swift`、v1 スキーマは所有範囲外。既存 `macos-tca` ジョブの全テスト実行に各 suite が入る。既存テスト専用ヘルパーに必要な公開度がなければ、2b のテスト用ファイルに必要な分だけ置く。 [TestSystem](../../../Sources/StateCheckCore/System/TestSystem.swift)・[探索と再生の結果](../../../Sources/StateCheckCore/Exploration/Results.swift)・[T01](../../../Tests/StateCheckTCATests/StoreSmokeTests.swift)・[CI](../../../.github/workflows/ci.yml)

## 3. 外部入力と Core 統合（2a）

### 3.1 共通 fixture

`@ObservableState` の値型 State に `noted = false`、`requested: Int? = nil`、`received: Int? = nil` を持たせる。Action は `Equatable & Codable & Sendable` とし、外部の `.note`、`.submit(Int)` と内部の `.receipt(Int)` を定義する。共有の非隔離遷移で `.note` は `noted` を立て、`.submit(n)` は `requested = n` にして依存への応答要求を返し、`.receipt(n)` は `received = n` を適用する。

応答要求に対して、両側で同じ試行専用の応答計算を 1 回呼び、正常版は入力値、バグ版は入力値 + 1 で `.receipt` を組み立てる。Store 側は有限の `StoreEffect.run` から `.receipt` を配送し、reducer で共有遷移を呼ぶ。Plain Swift 側は `SynchronousTestSystem.send` の中で `.receipt` を共有遷移へ同期適用する。Store の依存は試行の scope でラップし `declareAllDependenciesWrapped()` を使う。仕様 `receipt.matches-request` は `requested == nil || received == requested`。どちらにも同じ `Specification<State, Action>` と生成器を渡す。

| 固定順 | `ActionKind` | 有効な State | payload |
| --- | --- | --- | --- |
| 0 | `note` | 未送信かつ `noted == false` | `.note` |
| 1 | `submit` | 未送信（`requested == nil`） | `Gen.element(of: …)` で、`noted == false` なら `[1]`、真なら `[1, 2]` から選ぶ。 |

分類述語は Action の種類だけで外部入力を判定する。状態による有効条件は生成器で評価する。名前付きの `TraceCodec<Action>.codable(name:)` で `note`、`submit`、`receipt` を符号化し、負例でも `receipt` は正常に decode できるようにする。各 trial・縮小候補・再生で新規インスタンスと依存を作る。受け取った外部操作、reducer 到達、依存呼び出し、観測 State は試行ごとに記録する。 [ActionGenerator](../../../Sources/StateCheckCore/Generation/ActionGenerator.swift)・[TraceCodec](../../../Sources/StateCheckCore/Trace/Trace.swift)

### 3.2 T03 — 状態依存の生成と内部入力の拒否

| 経路 | 手順と検査値 |
| --- | --- |
| 正常な外部入力と内部応答 | 正常版を `runs: 1, maxSteps: 3`、縮小なしで master seed 0 と 2 それぞれで探索する。外部列は順に `[.submit(1)]` と `[.note, .submit(2)]`。reducer 到達はそれぞれ末尾に `.receipt(1)` と `.receipt(2)` を一度加えた列。依存は順に `[1]`、`[2]`、仕様で見た最終 `requested` / `received` は 1 / 1、2 / 2。送信後は使える種類がなく `coverage.exploration.steps` は 1、2、`deadEnds` は各 1。生成器の `kinds.map(\.name)` は `["note", "submit"]`、coverage の `actionKinds` もこの 2 種のみ。seed 0 の有効／生成数は note が 1 / 0、submit が 1 / 1。seed 2 は note が 1 / 1、submit が 2 / 1。両方とも `verdict == .passed`。T10 で保存する具体トレースも外部 Action だけであることを確認する。 |
| 具体トレースで不正な内部入力 | `.receipt(1)` を唯一の action step にした `Trace` を `document(codec:).jsonBytes()` で符号化し `replay(json:codec:specification:makeSystem:)` へ渡す。`.systemError`、`phase == .send`、`stepIndex == 0`、`errorType == "NonExternalActionError"`、`errorDescription == nil`、`stopReason == .systemError`。入力 1・送信手数 1・観測手数 0、記録 step は `.receipt(1)`、実 reducer 到達と依存呼び出しは 0、初期 State のみ観測する。同じ codec と factory の `.submit(1)` 一手は配送・観測とも 1 手で通過する。 |
| 誤った生成器と診断の opt-in | 内部 `.receipt(1)` を唯一の手として生成する別の生成器を渡し、`OutputPolicy(includeErrorDescriptions: true)` と既定値で各 1 回探索する。両方とも `.systemError`、同じ型名、`.send`、index 0、coverage 1 手、実 reducer 到達と依存呼び出しは 0。前者だけ `errorDescription == "外部 Action として宣言されていない Action が入力に含まれる"`。 `inconclusive` に初期 State と記録 step、`.send(stepIndex: 0)` を確認する。 |

seed 0 は初期状態で `submit` が選ばれ、payload 候補 `[1]` の経路を通る。seed 2 は `note` 後に `submit` が選ばれ、候補 `[1, 2]` から 2 が出る。両 seed で状態ごとの生成を確かめる。 [X67 の実測](PR-TCA2-review.md#codex-の対応)

**DESIGN との差。** 具体再生の標準入口には `includeErrorDescriptions` がなく、型名を使う。説明の opt-in は探索で検査する。Core の送信手数は `send` の試行を数えるため、内部入力の拒否でも 1 になる。Effect が外部 Action を送ろうとした場合は T07 が同期・非同期を検査済みで、U2.6 (a) の予算切れに `externalActionFromEffect` の detail が付く。T03 の直接入力には送信エラーが適用される。判定と保存形式は DESIGN §3.1–3.2・T03 のとおり。 [StoreSystem.send](../../../Sources/StateCheckTCA/StoreSystem.swift#L63)・[TrialRunner](../../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L322)・[既存 T07](../../../Tests/StateCheckTCATests/StoreEffectTests.swift#L296)

### 3.3 T10 — 同じ仕様で探索・縮小・具体トレース再生

1. §3.1 の fixture で両アダプターを正常版とバグ版で動かす。`seed: 2, runs: 1, maxSteps: 2`。正常版は両方 `.passed`、反例なし、外部列 `[.note, .submit(2)]`、依存の呼び出し `[2]`、最終 `requested` / `received` は 2 / 2。バグ版は両方 `.violated("receipt.matches-request")`。各 factory の最初の試行で同じ外部列、同じ観測境界、Store の内部到達 `.receipt(3)` を確認する。観測予算切れと縮小の時間依存棄却は 0。
2. 縮小ありのバグ版で `originalStepCount == 2`、`originalChoices.values == [0, 1, 1]`、`stepEnds == [1, 3]`。両アダプターで元の選択列と縮小後の `ChoiceSequence`（値・手境界・メタデータ）、同じ仕様 ID と種別、判定、反例の外部列を比較する。縮小後は 1 手 `[.submit(1)]`、値 `[1, 0]`、手境界 `[2]`、`candidatesAccepted > 0`、`stoppedBy == .fixpoint`、`requested` / `received` は 1 / 2。最初の試行から縮小候補まで Store の送信と内部応答が実際に通った記録を採る。パスごとの採用回数は受け入れ値に使わない。
3. Store の `counterexampleTrace` を `document(codec:)` で v1 の `TraceDocument` にし、`jsonBytes()` を試験ごとの一時ファイルへ書く。保存したファイルを読み直し、step の name が `submit`、`Trace(document:codec:)` で復元した唯一の Action が `.submit(1)`、期待値が `.violation`、仕様 ID `receipt.matches-request`、手数 1 であることを確かめる。`replay(json:codec:specification:makeSystem:)` に読込バイトを渡す。新規のバグ版 Store で入力・送信・観測が各 1、`stopReason == .violation`、`expectation == .reproduced`、外部列は `[.submit(1)]`、内部到達は `.receipt(2)`、最後の観測値は 1 / 2。同じファイルを正常版 Store で再生して `.passed`、`.completed`、`.notReproduced(.differentStatus)`、1 / 1 の状態を確かめる。Plain Swift の両版でも同じファイルを読ませ、対応する判定・手数・外部列・観測値を比較する。一時ファイルは後始末で削除する。
4. 初期 State でも `submit` が有効なので、余分な `note` を消す候補が成立する。残る payload は初期状態の選択範囲に従って縮み、違反は内部応答で再現する。

X67 の Plain Swift プローブでは seed 2 の反例が `[0, 1, 1]`・手境界 `[1, 3]` から `[1, 0]`・手境界 `[2]` に縮小し、採用 1 件、`.fixpoint`、時間依存棄却 0 件だった。 [X67 の実測](PR-TCA2-review.md#codex-の対応)

**DESIGN との差。** 探索が通過したときの公開結果には選択列がない。正常版の比較は factory と仕様で得た操作列と状態を使い、選択列の比較はバグ版の公開反例を使う。具体再生には seed、選択列、生成器の引数がない。 [探索結果](../../../Sources/StateCheckCore/Exploration/Results.swift)・[縮小候補の規則](../../../Sources/StateCheckCore/Shrinking/Shrink.swift)・[保存 API](../../../Sources/StateCheckCore/Output/Documents.swift#L255)・[具体再生 API](../../../Sources/StateCheckCore/Replay/Replay.swift#L50)

## 4. 取消と並行試行（2b）

### 4.1 T09 — 実 Store の同期送信中に探索 Task を取り消す

`@MainActor` の試験用ラッパーを `TestSystem` に適合させ、実 `StoreSystem` の各要件に委譲する。`tearDown` の入口で `TrialEnd` と呼び出し回数を記録し、実際の隔離報告も記録する。通常の経路では `send` の catch で型と `Task.isCancelled` を記録して同じエラーを再送出する。二重呼び出しを内側の冪等性で見落とさないよう、外側で回数を数える。

値型 State は `count = 0`。同期の `.increment` で 1 増やし、2 回目の reducer で `@Dependency` の試行専用同期キーを呼ぶ。キーには `scope.wrap` で包んだ `@MainActor @Sendable (Void) throws -> Void` を設定して全経路のラップを申告する。必要な actor の橋は非隔離の `reduce` 内で `MainActor.assumeIsolated` を使う既存の形に合わせる。キーは呼び出し元の `Task` ハンドルを同期に `cancel()` する。テストの MainActor 同期区間で Task を作り、初回 suspend の前にハンドルを設定する。探索は単一 ActionKind、`runs: 3, maxSteps: 3`、再生は `.increment` 3 手。いずれも 2 手目に取消を起こす。

探索の `runs: 3` は、残りの試行枠があっても初回の取消で探索が止まることを factory の呼び出し回数で検査するために指定する。

| 経路 | 検査値 |
| --- | --- |
| 探索と具体再生 | reducer 到達 2 回、依存実行 1 回、catch 時の Store の `count == 2` と `tasks.count == 2`、素の `CancellationError` と取消フラグ真。仕様が読んだ値は `[0, 1]`、最後に観測した手数 1。両方とも `.incomplete(.init(code: .cancelled))`、時間依存なし、`TrialEnd(reason: .cancelled, interruptedOperation: .send(stepIndex: 1), lastObservedStepCount: 1)` で tearDown 1 回、`.isolated`。探索は factory 1 回、`runsExecuted == 1`、coverage と生成は各 2 手、反例・縮小なし。再生は入力 3、送信 2、観測 1、記録列は `[.increment, .increment]`、最後の値 1、`stopReason == .cancelled`。 |
| 取消なし | 同じ設定で同期キーを呼び出すが取消を無効にした 1 試行／3 手再生。送信・観測とも 3 手、仕様の値 `[0, 1, 2, 3]`、`.passed`、tearDown 1 回で `.isolated`。 |
| 事前取消 | 入口前に Task を取り消す。探索と再生の C1 は factory 0 回、送信 0 手、tearDown 0 回で `incomplete(cancelled)`。別途、既に作った実 Store に取消済み Task から直接 `send` し、同じエラー型、reducer 到達 0、`count == 0`、`tasks.isEmpty` を検査する。この直接呼び出しはテストが終了処理を 1 回行う。 |
| 別型のエラー | テスト用ラッパーの明示的な対照で、実 Store の同期送信取消を捕捉した後に専用のエラー型で包む。Task は取消済み、Store の副作用と観測手数は通常の送信中取消と同じ。Core は `.systemError`、`.send`、index 1、包んだ型名を返し、`TrialEnd` の理由は `.systemError`。取消フラグのない `CancellationError`、choices・SPI の経路と縮小中止は既存 `SendCancellationTests` の対照を回帰実行する。 |
| 観測中の取消 | 第 1 手で保留できる有限の `.run` を起動し、依存本体と観測タイマーの開始通知を両方受けてから探索 Task を取り消す。内部の時計を `.continuous()` に委譲し、観測者の登録済みをタイマー開始の通知で確かめる。探索は `incomplete(cancelled)`、送信 1 手・観測 0、最後の仕様評価は初期値のみ。`TrialEnd(.cancelled, .awaitBoundary(stepCount: 1), 0)` 相当で tearDown 1 回、StoreTask の取消に応じて本体が戻り、配送許可・到達は 0、終了 1、`.isolated`。終了処理前の待機結果に `observationBudgetExceeded` は出ない。取消なしでゲートを開く対照は内部配送 1、初期境界と応答後を観測する。 |

**DESIGN との差。** `.incomplete` の探索結果には `inconclusive` が作られない。探索の観測手数と `TrialEnd` は実 `StoreSystem` への委譲と仕様の記録で検査する。C1 は試行生成前なので、事前取消の Store 入口自体は直接の対照で検査する。TCA の同期 reducer と `Store.send` は非 throwing であり、別型を投げる対照にはテスト専用の委譲を使う。U2 (b) と Core API の意味は DESIGN §3.3 のとおり。 [StoreSystem](../../../Sources/StateCheckTCA/StoreSystem.swift)・[Core の C1–C3 と tearDown](../../../Sources/StateCheckCore/Exploration/TrialRunner.swift)・[SendCancellationTests](../../../Tests/StateCheckCoreTests/SendCancellationTests.swift)

### 4.2 T12 — 依存・待機・配送・tearDown の並行回帰

1. 一つのテスト内で別々の MainActor Task から一手の具体トレースを同時に再生する。両方とも外部 Action は `.start`。試行 A・B は別の Store、scope、ゲート、観測時計を持つ。同じ `DependencyValues` キーにそれぞれ 11・22 を返す非隔離 async 依存を `wrapAsync` で注入する。依存は自身の値を記録してゲートで待ち、復帰直後に `checkOpen()` してから結果を返す。有限の `.run` は成功したときだけ内部 `.response(token)` を送る。両方の本体が開始し、両方の観測タイマーが待機登録後に始まった通知を受けてからゲートを操作する。その時点で両 State は未応答で、両方の `pendingIDs == [1]`、仕様は各初期値 1 回のみ。並列を既定にした suite を別のテストと実行し、この重なりを毎回テスト内の同期で証明する。
2. 通常完了のケースは A の応答だけ解放し、A は入力・送信・観測各 1、`.passed`、A の仕様が読む値は `[nil, 11]`、配送許可と到達は各 1、本体終了 1、`TrialEnd(.completed, nil, 1)` 相当で隔離成功する。その時点で B は保留 ID `[1]`、配送・終了 0、tearDown 0 回、scope は開いたまま。B を解放して 22 のみを観測し、同じ回数で正常終了・隔離する。応答と依存実体の記録は A が `[11]`、B が `[22]`。
3. 取消のケースでは同じ重なりを作って A の再生 Task を取り消す。A の保留本体を StoreTask の取消で復帰するゲートに置き、復帰後の `checkOpen()` で `StoreDependencyError.trialClosed` を検査する。`.run` 本体で `trialClosed` を捕捉して 1 回記録し、`.response` の配送前に return する。他のエラーはテストの失敗として記録する。A は入力 1、送信 1、観測 0 で `incomplete(cancelled)`、`TrialEnd(.cancelled, .awaitBoundary(stepCount: 1), 0)` 相当、取消要求 ID `[1]`、配送許可・到達 0、本体終了 1。B は A の終了時点でも保留のまま。B を解放し、22 の配送・観測と通常終了を確認する。試行ごとの tearDown は各 1 回、終了報告は `.isolated`。残った依存のコピーは閉鎖時に使えなくなる。B は A の閉鎖後も使える。
4. 時計は `.continuous()` の `now` と絶対期限の `sleep` を組にして使い、sleep 開始の通知だけを足す。T09 の待機対照と T12 は観測予算を 15 秒とし、通常の進行は通知とゲートで同期する。テストの本体とタイマーはゲート、キャンセル通知、または期限で解放し、一度しか継続を再開しない。失敗経路でもゲート解放・Task 取消と回収を行う。進行順を固定 sleep で作らず、suite の time limit と実行ジョブの上限を持つ。Task ごとの実体の隔離を受け入れ、プロセス共通 executor、依存のグローバル上書き、suite の `.serialized` は使わない。 [既存の待機と通知の対照](../../../Tests/StateCheckTCATests/StoreEffectTests.swift#L195)・[既存の隔離対照](../../../Tests/StateCheckTCATests/StoreIsolationTests.swift#L137)・[DESIGN D2.5](../DESIGN.md#7-決定事項)

### 4.3 既存 API と要判断

今回の検査は `StoreSystem`、`StoreEffect`、`StoreDependencyScope`、`TestSystem`、`explore`、`replay`、`TraceDocument` と現行の内部時計・カウンターで組める。アダプターに公開 API の追加候補はない。時計の開始通知で待機登録済みを証明できないことが実装時に判明した場合は、既存時計を使える試験構成に直す案を優先する。登録点自体が必要と確認できた場合の最小案は、`EffectTracker` の内部の待機登録直後にテスト用通知を一つ置くこと。再現と必要性を提示し、§2 の所有追加を判断してから着手する。待機のシグネチャや公開の観測契約は現行のものを使う。

| 要判断 | 選択肢と推奨 |
| --- | --- |
| 送信中の取消が必須版で素の `CancellationError` と取消フラグにそろわない | (a) 実 Store と依存で最小再現を取り、アダプターの伝達を現行 U2 (b) に合わせる。(b) Phase 1 の分類を広げる。**推奨 (a)**。Core の分類を広げるにはエラー型、巻き戻さない副作用、再生と縮小への影響を合わせて判断する。現行コードに変更を要する差は調査で確認されていない。 |
| ステップ拒否に専用コード、または既知の観測不能に即時終端が必須になった | (a) T03 は `systemError(.send)`、既知の観測不能は実予算切れと detail を使う。(b) `invalidTrace` の専用理由や U2.6 (b) の終端契約を Core に追加する。**推奨 (a)**。理由の優先順位、再生手数と v1 出力の互換性を見直す根拠が出た場合に判断する。 |

## 5. 実装の分割と記録

### 5.1 規模と停止条件

| 担当 | 範囲 | 差分行数の見積もり | レビューの目安 |
| --- | --- | --- | --- |
| 2a | fixture、T03、T10、保存ファイルの対照 | 400–530 行 | 40–55 分 |
| 2b | 試行の計測、T09、T12、Stability | 460–620 行 | 45–65 分 |
| 合計 | カードへの結果追記を含む | 860–1,150 行 | 85–120 分 |

Phase 1 §9 の M（約 800 行まで）の目安を超えるため、2a → 2b の順に分ける。2a は公開経路の探索・具体再生と既存行列で独立に受け入れ、2b はその基点で T09・T12 と両版の繰り返し・TSan を受け入れる。見積もりは試験実装と CI の差分で、X65 のカード新規作成は別に扱う。 [Phase 1 §9](../../phase1/DESIGN.md#9-実装計画)・[PR-TCA1 の分割と実績](PR-TCA1.md#52-実装時の記録欄)

**停止条件。** Core・Testing・v1 ワイヤ、製品側の公開 API、Phase 1 U2 (b) または Phase 2 U2.2・U2.5・U2.6 の判断を変える必要が出た場合、対象を最小化し、両版の結果と選択肢を §5.2 に残して該当実装を止める。macOS の必須版で解決・ビルド・正常経路の配送・縮小再現・隔離が成立しない、予期しない通常 Store の runtime issue が出る、繰り返しで混入・ハングが出る、実行できる TSan で競合が報告される場合も同様。下限の変更や既知 issue 扱いは最小再現を示して判断を求める。TSan 自体を使えないセルの扱いは §6.3 に従う。

### 5.2 実装時の記録欄

| 担当 | 結果 | 記録項目 |
| --- | --- | --- |
| 2a | T03・T10 合格（X69） | TCA 1.26.0・1.26.2 の実 Store と Plain Swift で X67 の seed と縮小を再現。下の 2a 実測に記録。 |
| 2b | T09 合格（X73） | 取消前後の同期適用と `StoreTask` 保存、エラー型・フラグ、境界の手数と `TrialEnd`、隔離報告、各対照および `SendCancellationTests` の実行結果。 |
| 2b | T12 合格。並列 TSan で停止（X73）、直列 TSan は両版合格（X74） | 依存値、両方の保留と片方だけの解放、通知・到着・`trialClosed` の捕捉・本体終了・tearDown の件数。通常反復と TSan の結果は下の 2b 実測に記録。 |
| 2a・2b | 行列と API 差分（実装後記入） | 基点・差分、OS/SDK・Swift、版と pin/revision、関数の検出数と引数展開後の実行数、既知 issue・skip、警告数、API グラフ差分、CI と生ログの場所。 |
| 2a・2b | DESIGN との差・要判断（実装後記入） | §3.2・§3.3・§4.1・§4.3 との照合、追加の差、判断者と理由、後続への申し送り。 |

**X65・X67 の調査。** 基点には両版で使う送信前後の取消チェックと型付きの入力拒否、試行の終了報告、内部時計がある。X67 は §3.1 と同じ生成器・仕様の Plain Swift fixture を Core の公開 `explore` で実行した。master seed 0・1・2 の外部列は順に `[.submit(1)]`、`[.note, .submit(1)]`、`[.note, .submit(2)]`。縮小を無効にしたバグ版の反例が返す選択値・手境界は順に `[1, 0]`・`[2]`、`[0, 1, 0]`・`[1, 3]`、`[0, 1, 1]`・`[1, 3]`。実装時に実 Store で T03 と T10 を再確認し、外部列・手数・coverage・反例の選択値と手境界の実測値をこの §5.2 に記録する。 [実行コマンドと出力](PR-TCA2-review.md#codex-の対応)

#### 2a の実測（X69）

TCA 1.26.0・1.26.2 の各セルで、実 Store と `ReducerSystem` の外部列、到達列、依存呼び出し、仕様評価境界が一致した。下表は正常版の探索と縮小を無効にしたバグ版の元の選択列。seed 1 は X67 との照合用プローブで実施した。

| seed | 正常版の外部列 → 到達列 | 依存・最終 `requested/received` | 送信手数 / `deadEnds` | 有効／生成 `note`、`submit` | 元の選択値・手境界 |
| --- | --- | --- | --- | --- | --- |
| 0 | `[.submit(1)]` → `[.submit(1), .receipt(1)]` | `[1]`・1/1 | 1 / 1 | 1/0、1/1 | `[1, 0]`・`[2]` |
| 1 | `[.note, .submit(1)]` → `[.note, .submit(1), .receipt(1)]` | `[1]`・1/1 | 2 / 1 | 1/1、2/1 | `[0, 1, 0]`・`[1, 3]` |
| 2 | `[.note, .submit(2)]` → `[.note, .submit(2), .receipt(2)]` | `[2]`・2/2 | 2 / 1 | 1/1、2/1 | `[0, 1, 1]`・`[1, 3]` |

- T03 の具体再生は TCA 1.26.0・1.26.2 の各セルで実 Store 経路のみ実行した。`.receipt(1)` は `.systemError`／`.send`／index 0、`NonExternalActionError`、説明 `nil`、停止理由 `.systemError`。入力／送信／観測は 1/1/0、記録 step は `.receipt(1)`、実 reducer 到達・依存呼び出しは各 0、初期状態のみ観測した。正常な `.submit(1)` の対照は 1/1/1、`.passed`／`.completed`、`.receipt(1)` が一度到達し最終 1/1。誤生成の探索も両設定で同じ型名・phase・index、coverage 1 手、到達・依存各 0、`inconclusive` に初期状態と `.receipt(1)` の step、停止箇所 `.send(stepIndex: 0)`。説明は既定 `nil`、opt-in `外部 Action として宣言されていない Action が入力に含まれる`。
- T10 の正常版は両アダプターとも seed 2 の外部 2 手を通過し反例なし。バグ版の元の到達は `[.note, .submit(2), .receipt(3)]`、依存 `[2]`、観測は `nil/nil → nil/nil → 2/3`。`receipt.matches-request`（`.invariant`）で違反し、元の 2 手 `[0, 1, 1]`・`[1, 3]` から `[1, 0]`・`[2]` の 1 手 `[.submit(1)]` に縮小した。元と縮小後のメタデータも一致。縮小候補は `.receipt(2)` が一度到達、依存 `[1]`、最終 1/2。採用 1 件、`.fixpoint`、観測予算切れと時間依存棄却は各 0、Store の終了報告は `.isolated`。
- 保存した `statecheck.trace` v1 の action step は `submit` 1 件（復元 `.submit(1)`）。期待値は `.violation`／`receipt.matches-request`／1 手。両アダプターのバグ版と正常版とも入力／送信／観測は 1/1/1、外部列は `[.submit(1)]`、依存 `[1]`。バグ版は `.receipt(2)`／最終 1/2／`.violation`／`.reproduced`。正常版は `.receipt(1)`／最終 1/1／`.passed`／`.completed`／`.notReproduced(.differentStatus)`。

検証基点 `d3ca02d`（旧 `34b05b8`）、macOS 27.2.1 arm64（26B131）、Xcode 27.2（27B52）、macOS SDK 27.2、Apple Swift 6.4.2（`swiftlang-6.4.2.1.9`）。§6.1・§6.2 を X61 の lockfile と依存キャッシュの複製で実行した。`symbolgraph-extract` は `--show-bin-path` の `build/out/Products/Debug` を `-I` に指定。`StateCheckTCA.swiftmodule` と `ComposableArchitecture.swiftmodule` は両版とも同じディレクトリにあった。

| セル | TCA pin / revision | 検出 / テスト集計 / 引数展開後の実行 | 結果 |
| --- | --- | --- | --- |
| trait 無効 | 依存・trait とも空 | 295 / 295 / 548（実行関数 290、skip 5、TCA 0） | `build --build-tests`・`test --skip-build` 合格、警告 0 |
| TCA 1.26.0 | 15 pins、`e2fa1df6cd9eec6fa6314aa20513e47da576f24e` | 326 / 325 / 593（実行関数 320、skip 5） | `StateCheckTCA` build・全テスト合格、警告 0 |
| TCA 1.26.2 | 14 pins、`377da4061db10d26337a71bb279c506bb951f50f` | 326 / 325 / 593（実行関数 320、skip 5） | `StateCheckTCA` build・全テスト合格、警告 0 |

有効セルはカード指定の Core 依存グラフ検査 1 件を除外。各版で TCA は 31 関数／46 ケース、2a は 4 関数／6 ケース、`SendCancellationTests` の別実行は 5 関数／7 ケース。全セルの既知 issue 6 件は従来どおり。両版とも T14 陽性対照が診断 1 件を捕捉し、通常 Store の予期しない issue は 0。基点との差は Core 663 シンボル／986 関係、Testing 7／8（Core 拡張 2／2）、StateCheckTCA 両版各 45／67 の全グラフで 0。TCA 版間差も 0。ルートの `Package.resolved` は前後とも存在しなかった。

§3.2・§3.3 に記載済みの DESIGN との差の範囲で受け入れ条件を満たした。Swift 6.4.2 のマクロ展開で Core の `Observation` 型が `Observation` モジュール名と競合するため、fixture は Core の使用宣言を選択 import した。2a の停止条件は該当せず、2b に進める。CI は PR-TCA1c の 6 ジョブ成功を基点とし、X69 の検証はローカルで実施。報告は `/private/tmp/claude-501/s/737580278225/scratchpad/logs/X69-report.md`、生ログ・再現スクリプト・symbolgraph は同 scratchpad の `x69/`。

**2b への申し送り。** `StoreInputFixture.Run` の観測記録は `trials.last` に書き込むため、逐次試行専用。T12 の並行試行では試行ごとに観測記録を持たせる。

**PR-TCA1 からの申し送り。** 1b レビューと 1c の追従で、閉鎖後の入力は `.deliveryClosed`、解放後の snapshot は `.tornDown`。観測者の取消と探索 Task の取消を区別し、最初の期限と終了前の未完了 ID を保持する。時計の `sleep` は期限まで駐留し、連続して即時エラーを出す注入を避ける。T08 の起動前取消は両版の I3 の挙動に依存するので、T09・T12 の観測中取消は本体の起動と待機登録の通知を先に受ける。依存のラップ漏れは肯定宣言から自動検出できない。正常経路の issue は D2.5 に従い調査する。T11 の未走行の合成分岐と試行の自動取消・診断の差は PR-TCA3 に渡す。 [PR-TCA1 §5.2](PR-TCA1.md#52-実装時の記録欄)・[1a レビュー](PR-TCA1a-impl-review.md)・[1b レビュー](PR-TCA1b-impl-review.md#追加の申し送り軽微-6)・[1c レビュー](PR-TCA1c-impl-review.md#g64-再確認)

#### 2b の実測（X73・X74）

基点 `836d6ea`（旧 `6ef87ac`）。macOS 27.2.1 arm64（26B131）、Xcode 27.2（27B52）、macOS SDK 27.2、Apple Swift 6.4.2（`swiftlang-6.4.2.1.9`）。X61 の同版 lockfile と依存キャッシュを版別に複製した。2a の逐次専用 fixture から独立し、T12 は試行ごとの Store・scope・時計・ゲート・記録を使う。

- **T09。** 両版の探索・具体再生で実 reducer 到達 2、依存呼び出し 1、送信 catch の count と StoreTask 数は各 2、素の `CancellationError` と取消フラグ真。仕様は `[0, 1]` を評価し、`incomplete(cancelled)`、`TrialEnd(.cancelled, .send(stepIndex: 1), 1)`、tearDown 1 回、`.isolated`。探索は factory／runsExecuted 各 1、coverage／生成各 2、反例・縮小なし、時間依存なし。再生は入力／送信／観測 3/2/1、記録した外部 Action 2 件、最後の count 1、停止 `.cancelled`。無取消の両対照は送信・観測 3 手、仕様の値 `[0, 1, 2, 3]`、`.passed`、隔離成功。C1 は factory・送信・終了処理が各 0。作成済み Store への直接送信では同じ型・フラグ、reducer／count／StoreTask 各 0、手動 tearDown 1 回。ラップエラーの両対照は `.systemError`／`.send`／index 1／`WrappedSendCancellation` を得た。観測中の取消では送信 1・観測 0、初期値だけ、`TrialEnd(.cancelled, .awaitBoundary(stepCount: 1), 0)`、配送許可・到達 0、本体終了 1、隔離成功。観測予算切れは出ず、対照の通常解放は配送・到達各 1 と応答後の観測を得た。
- **T12。** 両本体の開始と観測タイマー開始が重なり、各 pending ID は `[1]`、観測は初期値のみ。A の完了または取消後も B は保留で、配送・終了・tearDown 各 0、依存コピーは 22 を返した。完了時の入力／送信／観測は各 1。依存・応答は A が 11、B が 22、配送許可／到達／本体終了は各 1、`TrialEnd(.completed, nil, 1)`。A の取消では入力／送信／観測 1/1/0、`incomplete(cancelled)`、取消要求 ID `[1]`、`TrialEnd(.cancelled, .awaitBoundary(stepCount: 1), 0)`。取消から復帰した本体が `trialClosed` を 1 回記録して配送前に戻り、配送許可・到達は各 0、本体終了は 1。各試行で tearDown 1 回・`.isolated`、依存コピーは当該試行が終わると `trialClosed`。

| セル | pin / revision | 検出／テスト集計／引数展開後の実行 | 通常実行と反復 | 並列 TSan（X73、各 1 回） |
| --- | --- | --- | --- | --- |
| trait 無効 | 依存・trait とも空 | 295 / 295 / 548 | `build --build-tests`・`test --skip-build` 合格、警告 0 | 2b の対象外 |
| 1.26.0 | 15 pins、`e2fa1df6cd9eec6fa6314aa20513e47da576f24e` | 331 / 330 / 604 | 全テスト合格、警告 0、反復 10/10（207.44 秒） | 70.80 秒、exit 1。既存テストのアサーション失敗 14 件、競合診断 0。T09・T12 は通過。 |
| 1.26.2 | 14 pins、`377da4061db10d26337a71bb279c506bb951f50f` | 331 / 330 / 604 | 全テスト合格、警告 0、反復 10/10（203.97 秒） | 67.17 秒、exit 1。既存テストのアサーション失敗 16 件、競合診断 0。T09・T12 は通過。 |

有効セルの Core 依存グラフ検査 1 件を除外し、無効／有効の実行関数は 290／325。各セルで既知 issue 6、skip 5。有効の TCA は 36 関数／57 ケース、2b は 5 関数／11 ケース。既存 `SendCancellationTests` の別実行は両版で 5 関数／7 ケースが通過。T14 陽性対照は意図した診断 1 件、通常 Store の予期しない runtime issue は 0。API 結果は `836d6ea`（旧 `6ef87ac`）との差分 0。Core 663 シンボル／986 関係、Testing 7／8（Core 拡張 2／2）、StateCheckTCA は両版各 45／67 で版間差も 0。ルートの `Package.resolved` は前後とも存在しなかった。

X73 は並列 TSan で既存 T03・T10 が壁時計の観測予算（2 秒）を超え、§5.1 の停止条件として作業を止めた。両版で T08、1.26.2 では T07 も失敗した。基点 `836d6ea`（旧 `6ef87ac`）のテストに差し替えて同じ構成を再ビルドすると、1.26.0 は T03 で 8 件、1.26.2 は T03・T10 で 11 件のアサーション失敗が観測予算切れに伴って再現した。1.26.2 で T03 だけを選んだ TSan 実行は 2 ケースとも通過した。基点の再現も含め、並列 TSan の競合診断は 0 件だった。

ユーザーの判断に従い、オーケストレーターが 2026-12-07 に `x73/verify-serial.sh` で TSan の TCA suite を版ごとに 1 回再試行した。テストの検査は維持し、TSan のテストコマンドに `--no-parallel` を指定した。生ログは各版の `x73/<版>/tsan-serial.log`。

| TCA | 直列 TSan | Swift Testing | 壁時計（ビルド込み） |
| --- | --- | --- | ---: |
| 1.26.0 | exit 0、失敗 0、TSan 診断 0 | 8 suite、36 テスト合格、3.930 秒 | 63.95 秒 |
| 1.26.2 | exit 0、失敗 0、TSan 診断 0 | 8 suite、36 テスト合格、4.032 秒 | 63.88 秒 |

Stability は trait 有効の反復・TSan を別の版別 matrix に分ける。`tca-repeat` は既定の Swift Testing 並列で全テストを 10 回実行し、`tca-thread-sanitizer` は別の scratch で TCA suite を各版 1 回直列実行する。§6.3 の TSan 手順を使う場合も、そのテストコマンドに限り `--no-parallel` を指定する。各ジョブは 30 分、テストの実行ステップは 25 分。ローカルの依存準備と製品 build は版順に 32.11／35.29 秒、通常の全検査を経た 10 回までの合計は約 4.7／5.2 分。X73 の並列 TSan は依存準備 8.53／5.58 秒、build 37.10／36.31 秒、依存準備込みの全体 79.33／72.75 秒だった。既存 Stability の実測 6 分／8 分と通常 TCA CI の約 3.5 分を踏まえ、依存取得と runner の遅延に余裕を取り、ジョブ上限まで 5 分を artifact 保存用に残した。版、構成、取得済み lockfile、途中のログを失敗時にも保存する。workflow の YAML・Bash と失敗伝播はローカルで検証し、GitHub Actions 上での実行は未確認。通常反復の各回、TSan、再現は scratchpad の `x73/`、報告は `logs/X73-report.md` と `logs/X74-report.md`。 [Stability](../../../.github/workflows/stability.yml)

X73 時点の Swift と workflow は計 727 行。対照の個別検査、失敗経路の Task 回収、pin と途中ログ保存を含めて見積もりを超えた。同期キーは Swift 6.4.2 の警告回避のため同型の `(())` 表記を使った。

**PR-TCA3 の判断。** §4.3 の同期取消の型・フラグは両版で一致し、直列 TSan も両版で合格した。TSan による着手保留を解除し、PR-TCA3 に進める。利用者が TSan や負荷の高い環境でテストを並列実行すると `observationBudgetExceeded` が発生しうる。対処として、テストの直列実行と観測予算の指定方法を README と移行ガイドに記載する。

## 6. 検証コマンド

実装後、リポジトリ直下から macOS の Bash で実行する。ルートの `Package.resolved` をコピーせず、前後の状態を照合する。SwiftPM は `--disable-sandbox`、別々の scratch/cache/config/security とモジュールキャッシュを使う。マクロで `sandbox_apply: Operation not permitted` が出た場合は、該当する build/test に `-Xswiftc -disable-sandbox` を加え、最初の診断を保存する。X61 と同じ対応版の lockfile と依存キャッシュを使う場合は `PIN_CELLS` に X61 のセルの親を指定し、版別に複製する。クリーン解決時の通信は依存とその成果物の取得に限る。 [PR-TCA1 §6](PR-TCA1.md#6-検証コマンド)

以下の JSON 検査は `jq` を使用する。手元にない場合は `python3` で、グラフの依存と trait が空であること、TCA pin が指定版で revision を持つことを同じ条件で検査する。pin の実装例は現行 CI の `pin()` を参照する。 [CI の pin 検査](../../../.github/workflows/ci.yml#L195)

```bash
set -euo pipefail
ROOT="$PWD"
CHECK="$(mktemp -d "${TMPDIR:-/tmp}/statecheck-tca2.XXXXXX")"
BASE=e938faf  # 旧 9eb3ee4
X65_PART="${X65_PART:-2b}"  # 2a の実装受け入れでは 2a
SUITES=(StoreSmokeTests StoreInputTests StoreCoreIntegrationTests)
if [[ "$X65_PART" == 2b ]]; then
  SUITES+=(StoreSendCancellationTests StoreParallelTrialTests)
fi
xcodebuild -version
xcrun swift --version
sw_vers
uname -m
xcrun --sdk macosx --show-sdk-version
git status --porcelain=v1 --untracked-files=all --ignored=matching -- Package.resolved > "$CHECK/lock-before.txt"
test ! -e "$ROOT/Package.resolved"

copy_root() {
  mkdir -p "$1/docs"
  cp -R "$ROOT/Package.swift" "$ROOT/Sources" "$ROOT/Tests" "$ROOT/README.md" "$1/"
  cp -R "$ROOT/docs/schemas" "$1/docs/"
}

spm() {
  local area="$1" root="$2" command="$3"
  shift 3
  mkdir -p "$area/tmp" "$area/xdg"
  TMPDIR="$area/tmp" XDG_CACHE_HOME="$area/xdg" \
    CLANG_MODULE_CACHE_PATH="$area/clang" SWIFTPM_MODULECACHE_OVERRIDE="$area/swift" \
    xcrun swift "$command" --package-path "$root" --disable-sandbox \
    --scratch-path "$area/build" --cache-path "$area/cache" \
    --config-path "$area/config" --security-path "$area/security" "$@"
}

extract_api() {
  local area="$1" root="$2" output="$3" module="$4" bin
  shift 4
  bin="$(spm "$area" "$root" build "$@" --show-bin-path)"
  mkdir -p "$output" "$area/symbol-cache"
  xcrun swift symbolgraph-extract -module-name "$module" -minimum-access-level public \
    -target "$(uname -m)-apple-macosx14.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -module-cache-path "$area/symbol-cache" -I "$bin" -I "$bin/Modules" -output-dir "$output"
}

tca_pin() {
  jq -er --arg version "$2" '
    [.pins[] | select(.identity == "swift-composable-architecture") | .state]
    | if length == 1 and .[0].version == $version
      then .[0].revision | select(type == "string" and length > 0)
      else error("unexpected TCA pin") end
  ' "$1"
}

seed_cache() {
  local source="$1" area="$2" name
  mkdir -p "$area/cache"
  for name in repositories prebuilts; do
    if [[ -d "$source/$name" ]]; then
      cp -cR "$source/$name" "$area/cache/"
    fi
  done
}
```

### 6.1 無効側と公開 API の基点

```bash
OFF="$CHECK/off"
BEFORE="$CHECK/base"
copy_root "$OFF"
mkdir -p "$BEFORE"
git archive "$BASE" Package.swift Sources Tests README.md docs/schemas | tar -x -C "$BEFORE"
spm "$CHECK/core-only" "$OFF" build --target StateCheckCore 2>&1 | tee "$CHECK/off-core.log"
spm "$CHECK/off-run" "$OFF" package --disable-default-traits resolve
spm "$CHECK/off-run" "$OFF" package --disable-default-traits show-dependencies --format json > "$CHECK/off-graph.json"
jq -e '.dependencies == [] and .traits == []' "$CHECK/off-graph.json"
spm "$CHECK/off-run" "$OFF" build --build-tests 2>&1 | tee "$CHECK/off-build.log"
spm "$CHECK/off-run" "$OFF" test --skip-build list > "$CHECK/off-tests.txt"
spm "$CHECK/off-run" "$OFF" test --skip-build 2>&1 | tee "$CHECK/off-test.log"
if grep -Fq StateCheckTCATests "$CHECK/off-tests.txt"; then exit 1; fi
test -z "$(find "$CHECK/core-only/build" -iname 'StateCheckTCA*' -o -iname 'libStateCheckTCA*')"
test -n "$(find "$CHECK/off-run/build" -name StateCheckTCA.swiftmodule)"
test -n "$(find "$CHECK/off-run/build" -name StateCheckTCATests.swiftmodule)"
test -z "$(find "$CHECK/core-only" "$CHECK/off-run" \( -iname '*composablearchitecture*' \
  -o -iname '*swift-composable-architecture*' -o -iname '*issuereporting*' \
  -o -iname '*swift-issue-reporting*' -o -iname '*xctest-dynamic-overlay*' \))"
if [[ -f "$OFF/Package.resolved" ]] &&
  grep -Eq 'swift-composable-architecture|swift-issue-reporting|xctest-dynamic-overlay' "$OFF/Package.resolved"; then
  exit 1
fi
spm "$CHECK/base-off" "$BEFORE" build --build-tests
for module in StateCheckCore StateCheckTesting; do
  extract_api "$CHECK/base-off" "$BEFORE" "$CHECK/api/base/off" "$module"
  extract_api "$CHECK/off-run" "$OFF" "$CHECK/api/after/off" "$module"
done
```

### 6.2 有効側 2 版と公開 API 差分

```bash
LOCKED=(--only-use-versions-from-resolved-file --traits TCA)
SKIP_CORE_GRAPH=(--skip 'CoreDependencyTests.*packageHasNoExternalDependencies')
for version in 1.26.0 1.26.2; do
  CELL="$CHECK/$version"
  ON="$CELL/package"
  AREA="$CELL/run"
  copy_root "$ON"
  if [[ -n "${PIN_CELLS:-}" ]]; then
    cp "$PIN_CELLS/$version/package/Package.resolved" "$ON/Package.resolved"
    seed_cache "$PIN_CELLS/$version/run/cache" "$AREA"
    spm "$AREA" "$ON" package "${LOCKED[@]}" resolve 2>&1 | tee "$CELL/resolve.log"
  else
    spm "$AREA" "$ON" package --traits TCA resolve 2>&1 | tee "$CELL/resolve.log"
    spm "$AREA" "$ON" package --traits TCA resolve swift-composable-architecture \
      --version "$version" 2>&1 | tee "$CELL/pin.log"
  fi
  cp "$ON/Package.resolved" "$CELL/Package.resolved"
  tca_pin "$CELL/Package.resolved" "$version" > "$CELL/tca-revision.txt"
  spm "$AREA" "$ON" build "${LOCKED[@]}" --product StateCheckTCA 2>&1 | tee "$CELL/build-product.log"
  spm "$AREA" "$ON" test "${LOCKED[@]}" "${SKIP_CORE_GRAPH[@]}" 2>&1 | tee "$CELL/test.log"
  spm "$AREA" "$ON" test "${LOCKED[@]}" --skip-build list > "$CELL/tests.txt"
  for suite in "${SUITES[@]}"; do
    grep -F "StateCheckTCATests.$suite" "$CELL/tests.txt"
    grep -F "Suite $suite passed" "$CELL/test.log"
  done
  spm "$AREA" "$ON" test "${LOCKED[@]}" --skip-build --filter 'StateCheckCoreTests[.]SendCancellationTests' \
    2>&1 | tee "$CELL/core-send-cancellation.log"
  grep -F 'Suite SendCancellationTests passed' "$CELL/core-send-cancellation.log"
  cmp "$CELL/Package.resolved" "$ON/Package.resolved"
  git -C "$AREA/build/checkouts/swift-composable-architecture" rev-parse HEAD | diff - "$CELL/tca-revision.txt"

  BASE_ON="$CELL/base-package"
  BASE_AREA="$CELL/base-run"
  mkdir -p "$BASE_ON"
  git archive "$BASE" Package.swift Sources Tests README.md docs/schemas | tar -x -C "$BASE_ON"
  cp "$CELL/Package.resolved" "$BASE_ON/Package.resolved"
  seed_cache "$AREA/cache" "$BASE_AREA"
  spm "$BASE_AREA" "$BASE_ON" build "${LOCKED[@]}" --product StateCheckTCA
  cmp "$CELL/Package.resolved" "$BASE_ON/Package.resolved"
  extract_api "$BASE_AREA" "$BASE_ON" "$CHECK/api/base/$version" StateCheckTCA "${LOCKED[@]}"
  extract_api "$AREA" "$ON" "$CHECK/api/after/$version" StateCheckTCA "${LOCKED[@]}"
done
```

PR-P3 §6.2 の `read_graphs` と通常グラフ比較部を使い、`api/base/off` と `api/after/off` の Core・Testing、各版の `api/base/<版>` と `api/after/<版>` の StateCheckTCA を比較する。各 primary graph が非空で、拡張グラフを含めた識別子・シグネチャ・制約・可用性・関係の差分は 0。ソース位置と文書コメントを除き順序を正規化する。両版の StateCheckTCA も相互に比較する（基点は各版 45 公開シンボル）。版別の lockfile とログ、既知 issue・skip、コンパイル警告 0 の確認を §5.2 に残す。CI での保存 pin による独立再ビルド・再検出は現行の `macos-tca` が引き続き検査する。 [PR-P3 §6.2](../../phase1/cards/PR-P3.md#62-通常の公開-api-差分-0)・[PR-TCA1 §5.2](PR-TCA1.md#52-実装時の記録欄)

X61 は両版とも `-I "$area/build/out/Products/Debug"` で抽出し、その直下に `StateCheckTCA.swiftmodule` と `ComposableArchitecture.swiftmodule` があった。実装時は `--show-bin-path` の出力と実際のモジュールの配置を照合する。依存モジュールが見つからない場合は、その `.swiftmodule` を含むディレクトリを `-I` に追加して切り分け、実行コマンドを §5.2 に記録する。

### 6.3 T12 の 10 回実行と TSan（2b）

```bash
for version in 1.26.0 1.26.2; do
  CELL="$CHECK/$version"
  ON="$CELL/package"
  AREA="$CELL/run"
  for attempt in {1..10}; do
    spm "$AREA" "$ON" test "${LOCKED[@]}" "${SKIP_CORE_GRAPH[@]}" --skip-build \
      2>&1 | tee "$CELL/repeat-$attempt.log"
    grep -F 'Suite StoreParallelTrialTests passed' "$CELL/repeat-$attempt.log"
  done
  cmp "$CELL/Package.resolved" "$ON/Package.resolved"
done
```

TSan は同じ macOS の両版で、通常ビルドと別の作業コピー・scratch で実行する。各版を指定して下記を実行する。対象 suite の通過、終了コード、ThreadSanitizer の診断の有無を記録する。TSan 診断はログを確認し、終了コードが 0 の場合も競合報告があれば失敗とする。

```bash
version="${TCA_VERSION:-1.26.0}"  # 1.26.2 も実行
CELL="$CHECK/$version"
TSAN_ON="$CELL/tsan-package"
TSAN_AREA="$CELL/tsan-run"
copy_root "$TSAN_ON"
cp "$CELL/Package.resolved" "$TSAN_ON/Package.resolved"
seed_cache "$CELL/run/cache" "$TSAN_AREA"
spm "$TSAN_AREA" "$TSAN_ON" test "${LOCKED[@]}" --sanitize=thread --filter StateCheckTCATests --no-parallel \
  2>&1 | tee "$CELL/tsan.log"
grep -F 'Suite StoreParallelTrialTests passed' "$CELL/tsan.log"
if grep -Eq 'WARNING: ThreadSanitizer|SUMMARY: ThreadSanitizer|FATAL: ThreadSanitizer' "$CELL/tsan.log"; then exit 1; fi
cmp "$CELL/Package.resolved" "$TSAN_ON/Package.resolved"
```

- **PR と常設 CI。** PR 上の通常回帰は現行の `macos-tca` 両版に含める。既存の Stability の Phase 1 ジョブに加え、夜間・手動の macOS 版別ジョブで trait 有効の全テストを既定の Swift Testing 並列で 10 回、別 scratch の TCA suite を TSan で各版 1 回動かす。§5.2 に記録した観測予算切れを避けるため、TSan のテストコマンドに限り `--no-parallel` を指定する。テストログ、構成・版と lockfile を残す。executor の上書き、リトライでの失敗隠しは用いない。各反復は新しいテストプロセスで走り、同一プロセスの試行の重なりは §4.2 が検査する。Linux の実 TCA は現行行列に含まれず、無効とダミーのジョブを使う。 [CI](../../../.github/workflows/ci.yml)・[Stability](../../../.github/workflows/stability.yml)
- **Stability の時間枠とログ。** 通常の 10 回実行と TSan を別ジョブにし、それぞれ TCA の版を matrix で分ける。依存解決・ビルド・テストの所要時間を版と構成ごとに測り、既存ジョブの 120 分を目安に `timeout-minutes` を決める。失敗時にもその時点までのログ・構成・取得済みの lockfile を保存する。所要時間と採用した時間枠を §5.2 に記録する。
- **TSan が実行できない環境。** 同じツールチェーン・アーキテクチャで小さな instrumented Swift プログラムをビルド・起動し、オプション非対応、runtime 不在、runner の起動制約などを切り分ける。小プログラムが通り TCA 付きビルドが失敗する場合は、同じ版・pin の通常ビルドと初出の診断を照合し、マクロの展開や plugin 起動を切り分ける。sandbox の診断が出た場合は §6 冒頭の手順で再試行し、元の診断と結果を残す。TSan のセルを実行不能として OS・ツールチェーン・診断と通常の 10 回の結果を記録し、TSan を実行できる macOS で補う。プログラムの検出競合やテストの失敗は §5.1 の停止条件。実行不能だけを確認した場合は TSan 成功として集計せず、必須の macOS 構成で確認できなければ §5.2 に未検証として残し、別 runner での確認か受け入れの扱いを判断する。

最後に実ルートの状態を照合する。中断した場合も同じ照合を行う。

```bash
git status --porcelain=v1 --untracked-files=all --ignored=matching -- Package.resolved > "$CHECK/lock-after.txt"
cmp "$CHECK/lock-before.txt" "$CHECK/lock-after.txt"
test ! -e "$ROOT/Package.resolved"
```

## 7. レビューで見ること

- T03 が生成器の kind と payload の State 依存を通り、内部応答が Effect から一度だけ届くか。具体トレースの拒否は decoder を通過した入力で、Core の試行手数、実 reducer 到達、最後の観測を区別しているか。
- T09 の Task ハンドルが実 Store の同期 reducer から取り消され、同じ `send` の末尾で型と取消フラグを採っているか。副作用と `StoreTask` が保存され、探索・再生の `TrialEnd` と最後の観測、隔離、対照と整合するか。
- T10 が同じ State・Action・仕様・生成器と固定依存を使い、同一仕様の縮小を実際に採用したか。保存した v1 の具体トレースを読み戻し、バグ版の違反と正常版の通過を seed なしで区別できるか。
- T12 は同じプロセスで両方の本体と待機が重なったことを確認し、片方の完了・取消で他方の値・待機・配送・終了が進んでいないことを観測するか。失敗しても保留を解放できるか。
- 必須版と無効側で対象テストが検出・実行され、pin と公開 API が一致するか。10 回の各結果と TSan の証跡があり、環境事情と回帰を区別しているか。PR-TCA3 と Phase 3 への申し送りに未確認事項が残っているか。
