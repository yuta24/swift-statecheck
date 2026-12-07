# PR-TCA1a 実装レビュー（D50）

- 対象: Codex の Task X49 による PR-TCA1a 実装（main `30dd560`（旧 `bd53cd2`）、すべて未コミット）。カードは `PR-TCA1.md` の §3.1・§5.2、実装報告は `.build/agent-reports/X49-report.md`。ユーザーの決定（2026-12-06）: `swift-issue-reporting` への直接依存は足さず、`import ComposableArchitecture` 経由（TCA → Dependencies → IssueReporting の再エクスポート）で reporter を使う。`Package.swift` は基点と同じ。
- 見たもの: `Tests/StateCheckTCATests/StoreRuntimeIssueTests.swift`（新規）、`docs/phase2/cards/PR-TCA1.md`（X49 前の `card-before.md` との差分で変更範囲も確認）、`Package.swift`、`git status`／`git diff 30dd560`（旧 `bd53cd2`）（差分なし＝`Package.swift` を含め追跡ファイルの変更なし）、TCA 1.26.2 の checkout（`Sources/ComposableArchitecture/{Effect.swift,Core.swift}`）、`swift-issue-reporting` 2.1.2 の `IssueReporter.swift`、X49 のログ（`cell-*/swift64/{t14.log,on-test.log,on-tests.txt}`、`off-logs/test.log`）、`swift62-verify.sh`／`probe.sh`、SDK 26.2 と 27.2 の `_Concurrency.swiftmodule` の interface。
- 実行していない: ビルド・テスト（指示どおり）。以下の実行結果は X49 のログとソース読解に基づく。iOS Simulator 実行、Linux 実行、Swift 6.2.3 の全体テストは未確認（報告の記載どおり）。

| 観点 | 判定 |
| --- | --- |
| 1. T14 の 4 条件と陽性対照 | カード §3.1 の目的を満たす。重大な偽合格は見つからない。中 1・軽 3。 |
| 2. §5.2 の記録 | 数値・内容は報告とログに一致。言い過ぎ 1（T11 の総括）、記録漏れ 2。 |
| 3. カードの旧記述 | §2 の 3 か所（20・24・34 行）が決定と矛盾。他は整合。 |
| 4. Swift 6.2.3 の `TaskIdentity.swift:4` | SDK 26.2 の `withUnsafeCurrentTask` 宣言が原因の見立て。製品利用者のビルドには及ばず、1a の阻害要因でもない。 |

## 総評

1a の受け入れ（T14・T11・isolation・CI/API）はカードの要求を満たしており、PR-TCA1b に進めてよい。T14 のテストは 4 条件を実際に実行し、陽性対照で reporter の捕捉経路そのものを証明しているので、「issue が出ても捕まらない」型の偽合格はほぼ排除できている。残る弱点は、(a) 解放ケースの期待値が TCA の deinit 挙動（`.run` タスクの暗黙取消）に依存していること、(b) §5.2 の T11 総括が未実行の 4 形まで含むように読めること、(c) T11 試作の固定ソースが一時領域にしか無く、カード §2 が求める「§5 への記録」が済んでいないことの 3 点。いずれもコミット前の修正で足り、実装のやり直しは要らない。

## 1. T14 テスト（`Tests/StateCheckTCATests/StoreRuntimeIssueTests.swift`）

### 目的との対応（確認できたこと）

1. **4 条件**: `@Test(arguments: Operation.allCases, [false, true])`（14 行）で 取消／解放 × 起動前／後 の 4 通りを実際に回す。取消は `task.cancel()` 後に `weakStore != nil` と `task.isCancelled`、解放は `store = nil` 後に `weakStore == nil` かつ `!task.isCancelled`（31–41 行）で、カードが求める「取消と区別する対照」と「弱参照での解放確認」を満たす。実測ログ（`cell-1.26.2/swift64/t14.log:286–297`）でも `storeAlive` と `handleCancelled` が 4 通りで期待どおりに分かれている。
2. **起動前／後の到達**: 起動後は `waitUntilStarted()` で本体到達を待ち、`probe.events == ["started(cancelled=false)"]`（23–25 行）。起動前はその逆に「まだ何も起きていない」ことを確かめる（27 行）。`openGate()` → `task.finish()` の後に `started`/`resumed`/`ended` の完全一致を要求する（47–51 行）ので、本体が走らずに終わる偽合格はない。
3. **陽性対照**: 同じ `makeStore` 経路の `.fail` が raw `Effect.run` で非キャンセルエラーを投げ（88–89 行）、`withIssueReporters` の内側で `messages.count == 1` とメッセージ 2 断片を検査する（62–74 行）。TCA の `Effect.run` は失敗を `reportIssue` で報告する（`Effect.swift:114`）ため、この 1 件は「TCA の `.run` タスク → `IssueReporters.current`」の経路が生きた証拠になる。実測も `StateCheckTCATests/StoreRuntimeIssueTests.swift:89` を含む 1 件（`t14.log:299`）。
4. **reporter の伝播**: `withIssueReporters` は `IssueReporters.$_current` の `@TaskLocal`（`IssueReporter.swift:199, 241`）で、TCA の `.run` タスクは `store.send(.start)` の中で `Task { @MainActor [weak self] … }` として生成される（`Core.swift:157–193`）。TaskLocal は生成時に継承されるので、負例側でも捕捉は成立する。陽性対照が同じ生成経路を通るため、この前提が壊れた場合は対照が先に落ちる。
5. **スコープ**: `withIssueReporters` は Store 生成（19 行）から `finish()` と Store 解放（46–56 行）までを囲み、`messages.isEmpty` の判定はスコープの外（59 行）。カード §3.1 の要求どおり。
6. **決定性**: 待機は `AsyncStream` の到達通知と `CheckedContinuation` のゲートだけで、sleep も時間依存もない。`store.send` は同期（MainActor）なので、起動前の `probe.events.isEmpty`（27 行）と `weakStore == nil`（39 行）の間にも中断点がなく、競合しない。
7. **`#if TCA`**: ファイル全体（1–154 行）を囲み、trait 無効側で検出 0（`off-logs/test.log` に `StateCheckTCATests` なし、報告の 295 件）と整合。

### 偽合格の余地の検討

- **issue が出ても捕まらない**: 捕捉経路は陽性対照で証明済み。さらに reporter を外した場合でも、既定 reporter が swift-testing の失敗になるため、負例が素通りする経路は考えにくい。
- **待ちが足りず本体の前に終わる**: `ended` と `finish()` を要求しているので成立しない。
- **reporter が別 Task に届かない**: 上記 4 のとおり継承に依存する設計だが、陽性対照が同じ依存を通る。将来 TCA が `.run` を detached で起動するよう変えた場合は陽性対照が落ちるので、負例側の無言の偽合格にはならない。
- **「内部応答 0 件」だけは空振りし得る**: `send(.response)` が*届く*場合の対照がない。今は `.response` の reducer 分岐（85–87 行）が存在するので実害はないが、「到着 0 件」は「経路が壊れて 0 件」と区別できない（軽微 2）。

### 指摘

**中程度 1. 解放ケースの `resumed(cancelled=true)` が TCA の deinit 実装に依存している**（`StoreRuntimeIssueTests.swift:47–51`、§5.2 の T14 記録）。
- 根拠: TCA 1.26.2 の `RootCore` は `.run` のタスクを `effectCancellables[uuid] = AnyCancellable { task.cancel() }` で保持し（`Core.swift:194–196`）、`RootCore` の解放時にその `AnyCancellable` の deinit でタスクを cancel する。`.run` のタスク本体は `[weak self]`（`Core.swift:159`）なので Store は保持しない。つまり解放ケースでは「Store は消えるが StoreTask ハンドルは取消されない」一方で、**本体のタスクは TCA 側で取消される**。実測の `resumed(cancelled=true)`（`t14.log:294–297`）はこの副作用の結果で、「取消されていない本体がゲートを抜ける」対照にはなっていない。`Send` も `Task.isCancelled` で配送を落とす（`Effect.swift:191–193`）ため、応答 0 件も取消だけで説明できる。
- 影響: テストは TCA の（文書化されていない）deinit 挙動を `#expect` で固定する。両版の pin では成立しているが、上流の変更で「issue は 0 件なのにテストだけ落ちる」偽の失敗になり得る。また §5.2 の「解放時・解放後」の記録を、本体が取消されずに残る状況の観測と誤読し得る（1b の tearDown 設計の前提にも関わる）。
- 修正案: (a) `resumed(cancelled=...)` の値は `print` による記録に留め、`#expect` は「応答が reducer に届かない」「`ended` に到達する」「issue 0 件」に絞る。または (b) 期待値を残すなら、`StoreRuntimeIssueTests.swift:49` の近くに「解放時に TCA が `.run` タスクを cancel する（`effectCancellables` の deinit）ため」と根拠をコメントし、§5.2 の T14 記録に「解放でも effect タスクは取消される（ハンドルは非取消）」を 1 文足す。

**軽微 1. 応答 0 件の陽性対照がない**（同 47–51 行）。修正案: 取消も解放もしない 5 つ目のケースを足し、ゲート解放後に `"response delivered"` が現れることを 1 回だけ確かめる。

**軽微 2. 待機に上限がない**（24 行 `waitUntilStarted()`、46 行 `finish()`）。TCA が本体を起動しなくなると、失敗ではなくハングになる。固定 sleep を使わない方針とは両立するので、`withTimeout` 相当（イベント駆動）を 1 段入れるか、現状を許容するならその旨をコメントに残す。

**軽微 3. 失敗時に観測値が残らない**（29・42・57 行の `print` のみ）。`#expect(probe.events == […], "events: \(probe.events)")` のようにメッセージへ値を入れると、ログ保存に依存せず原因が分かる。

（`import os`（3 行）は Darwin 前提だが、trait 有効の Linux は対象外なので許容。`OSAllocatedUnfairLock` は macOS 13+ で、配置先 macOS 14 に収まる。）

## 2. §5.2 の記録（`PR-TCA1.md:228–262`）

### 報告・ログと一致した点

1. 有効側の `298` 検出は `cell-*/swift64/on-tests.txt` が各 298 行、実行は `on-test.log` の 25+3+10+245+14=297 で「1 件除外で 297 合格」と一致。T14 と smoke の検出・実行も `accept64-*.log` にある。
2. 無効側 `295` は `off-logs/test.log` の 25+0+10+246+14=295 と一致（ただし既知 issue 6、計測用 skip 5 を含む）。
3. 6.2.3 の絞り込みは `swift62-verify.sh` のとおり: 元 manifest の `build --target StateCheckTCATests` は 0、実行用コピーは manifest から無関係ターゲットを削除し、`cmp` で `Package.resolved` のバイト一致を確認してから `test --filter StoreRuntimeIssueTests`。報告の「lockfile は元のコピーとバイト一致」はこの `cmp` で裏づけられる。
4. T11 の `7 テスト`（`probe-macos.log:766`、3 スイート）は `probe/MigrationTests` の 4（うち 1 本は 2 モードのパラメータ化）+ `IsolationTests` の 2 + `ExecutorTests` の 1 と一致。外部 Action を内部応答へ分ける対照（`externalFollowUpCanBeSplitIntoInternalResponse`）も実在する。
5. 製品サイズ・時間、`LC_BUILD_VERSION`、iOS Simulator と Linux の未確認、`Core`/`Testing` の公開グラフ件数は報告と一致。カードの変更範囲も `card-before.md` との差分で §3.1 の項目 2 と §5.2 だけであることを確認した。

### 指摘

**中程度 1. T11 の総括が未実行の 4 形まで含むように読める**（235 行）。
- 根拠: 実測したのは有限検索・`cancelInFlight`・親子 1 組の `Scope` の 3 形だけで、`ifLet`／`forEach`／`.merge`／明示的な `.cancel(id:)` は未実行（257 行、報告の表の 4 行目）。235 行の「初回の契約に U2.5 (b) を加える根拠は生じなかった」は、この限定を落とすと T11 全体の結論に見える。§3.2.2／§3.2.3 は「ID 取消まで探索する場合は (b) を要する候補」「既存合成を無改修で追跡する形は (b) の要否を表に記す」としており、257 行は正しく限定している。
- 影響: 1b の公開 API を固定する判断材料になるため、範囲の読み違いは避けたい。
- 修正案: 235 行を「**調べた 3 形（有限検索・`cancelInFlight`・親子 1 組の `Scope`）を移行する範囲では**、初回の契約に U2.5 (b) を加える根拠は生じなかった。`ifLet`／`forEach`／`.merge`／明示的な `.cancel(id:)` と、既存合成を無改修で透過追跡する要件は未検証（257 行）」に。

**中程度 2. T11 試作の固定ソースと差分が §5.2 に無く、参照先が一時領域だけ**（230 行、250 行）。
- 根拠: カード §2（36 行）は「結果と再現に必要なソースや差分を §5 に記録する」と要求するが、§5.2 にあるのは `$X49`（`/private/tmp/claude-501/.../x48/x49`）の説明と `probe.sh` の実行名だけ。`probe/` の固定ソース、`probe/*.diff`、`MigrationTests/IsolationTests.swift` の中身はカードに無い。`/private/tmp/claude-501/...` はセッション用の一時領域で、消えると 1b が T11 の採用形を再確認できない。
- 修正案: 1a のコミット前に、(a) 試作の固定ソースと対照差分をリポジトリ内（例: `docs/phase2/cards/PR-TCA1-probe/` か既存の `Spikes/` 配下）へ移してカードから相対リンクする、または (b) 主要な遷移・fixture・`Package.swift` の追加ターゲット定義と差分を §5.2 に直接貼る。少なくとも「一時領域のみ」を「未記録」と明示しない限り、§2 の要求は満たしていない。

**軽微 1. 「295 件合格」「297 件合格」の内訳**（240 行）。ログの実体は「検出 295（既知 issue 6、計測用 skip 5）」「実行 297（既知 issue 6）」。カード §4.4 は件数と出所の記録を求めているので、「合格」ではなく「検出／実行」と内訳を書く方が正確。

**軽微 2. 6.2.3 の T14 成立条件が表の行から読めない**（234 行）。実際は「無関係ターゲットを除いた manifest の一時コピー」での成立（249 行に部分的に記載）。互換性対照としては妥当だが、行にも「manifest から無関係ターゲットを除いたコピー」と書くと誤読がない。

**軽微 3. 陽性対照メッセージの省略**（242 行）。`An "Effect.run" … threw an unhandled error.` の `…` で `StateCheckTCATests/StoreRuntimeIssueTests.swift:89` が落ちている。§3.1 が「メッセージと件数で証明」としているので、ログ（`t14.log:299`）の 1 行をそのまま引く。

**軽微 4. §4.4 が求める診断・警告の記録が無い**（240 行）。報告には「通常の 6.4.2 テストログに警告 0」「SwiftPM のユーザーキャッシュ DB 書き込み診断や verbose の manifest 起動表示が出たが必須セルは終了 0・pin 一致」「ネットワークは依存取得に限定」とある。§4.4 は「依存・ツールチェーンに診断があれば別に件数と出所を記録する」なので、有効セルの警告 0 とこの診断の 2 点を §5.2 に 1 行ずつ足す。

**軽微 5. 「内部応答の到着は 0 件」の原因**（242 行）。上記 1 の中程度 1 と同じく、0 件は「ゲート／解放が配送を止めた」のではなく「取消済みタスクからの `Send` が `Effect.swift:191–193` で落ちた」結果。T04（ゲートによる遮断）と混同しないよう「取消済み本体からの応答は 0 件」に。

## 3. カードの旧記述（決定との矛盾）

- **20 行**: 「PR-TCA1a は `Package.swift` と `StoreRuntimeIssueTests.swift`…を担当する」→ 1a は `Package.swift` を変更しない。修正案: 「PR-TCA1a は `StoreRuntimeIssueTests.swift`（新規）と、このカードの T14・T11・isolation の結果を担当する。`Package.swift` は変更しない。」
- **24 行**: 「T14 の `IssueReporting` の明示依存と `StateCheckTCATests` への trait 条件付き product 辺を追加する」→ 撤回済みの旧案。修正案: 「既存。1a では変更しない（基点 `30dd560`（旧 `bd53cd2`）とバイト一致）。T14 は `import ComposableArchitecture` 経由で reporter API を使う（§3.1）。」
- **34 行**: 「trait 内で `IssueReporting` を import し」→ 実装は `import ComposableArchitecture`（＋`os`・`Testing`）。修正案: 「新規。T14。`import ComposableArchitecture` から `withIssueReporters`／`IssueReporter`／`IssueSeverity` を使い、ファイル内 private の fixture（`ProbeAction`・`EffectProbe`・`RecordingReporter`）で `StateCheckTCA` に依存せず独立して動く。」
- 上記以外に決定と矛盾する箇所は見当たらない。§3.1 の項目 2、§5.2 の表、§6.1（無効側で reporter の成果物・pin が 0 であることの検査）、§6.2（`--traits TCA` の解決と `--filter StoreRuntimeIssueTests`）はいずれも基点 manifest ＋ TCA 経由の決定と整合する。§3.2.2 の「ユーザーに判断を求める」も 256 行の再判断条件として残っている。

## 4. Swift 6.2.3 の `StateCheckSimulationProbe/TaskIdentity.swift:4`（直さない）

- **事実**: 当該行は `await withUnsafeCurrentTask { owner in … }`（`TaskIdentity.swift:1–9`、`@available(macOS 15, …)`）。これは macOS 15 で追加された **async 版** `withUnsafeCurrentTask` の呼び出し。SDK 26.2（Xcode 26.2）の interface は `public func withUnsafeCurrentTask<T>(body: (UnsafeCurrentTask?) async throws -> T) async rethrows -> T`（`Xcode-26.2.0.app/…/MacOSX.sdk/usr/lib/swift/_Concurrency.swiftmodule/arm64e-apple-macos.swiftinterface:2700`、`@available` は 2699 行）で、実行文脈を呼び出し元に固定する注記がない。SDK 27.2 の同じ宣言は `@export(implementation) nonisolated(nonsending) public func withUnsafeCurrentTask<T>(body: nonisolated(nonsending) (UnsafeCurrentTask?) async throws -> T) async rethrows -> T`（`Xcode-27.2.0.app/…/arm64e-apple-macos.swiftinterface:2943`、既定実装は 2948–2949 行）で、SE-0461 の `nonisolated(nonsending)` が付く。
- **見立て**: SDK 26.2 の宣言では async 本体が呼び出し元と別の実行文脈で走るため、`@MainActor` 文脈で作られる非 Sendable な async クロージャ `(UnsafeCurrentTask?) async -> Bool` を「送る」必要が生じ、region 分離の検査が `SendingRisksDataRace` を出す。SDK 27.2 では本体が呼び出し元の隔離を保つので送りが不要になり通る。診断がクロージャ型そのものを名指ししている点、6.4.2 では同じソースが通る点と整合する。**ただしこれは interface の差分からの推測で、コンパイルは実行していない。**
- **確認方法（提案）**: 同一ソースを「Swift 6.4.2 のコンパイラ＋SDK 26.2」と「Swift 6.2.3 のコンパイラ＋SDK 27.2」で `-typecheck` し、どちらで再現するかを見れば、SDK 宣言差かコンパイラ差かが確定する。最小再現は当該 1 ファイルで足りる。
- **影響**: `StateCheckSimulationProbe` はターゲットのみで `products` に無く（`Package.swift:13–17`、ターゲット定義は 34 行）、3 製品（`StateCheckCore`／`StateCheckTesting`／`StateCheckTCA`）はこれを参照しない。したがって **製品利用者のビルドには及ばない**。及ぶのはこのリポジトリで `swift build`／`swift test`（`StateCheckSimulationProbeTests` が依存: `Package.swift:49`）を Xcode 26.2 で走らせる場合だけ。CI は Xcode 27.2 固定（`.github/workflows/ci.yml:21, 156`）で、6.2.3 のジョブは無い。1a の受け入れにも影響しない（6.2.3 は CI 対象外の互換性対照で、絞った実行で記録済み。基点 `30dd560`（旧 `bd53cd2`）でも再現する既存事象で、1a の変更に起因しない）。
- **修正の方向（別カード）**: プローブの意図（macOS 15 の async 版を呼ぶこと）を保ったまま、呼び出し元の隔離を持つ非 Sendable クロージャを「送らない」形にする。たとえば隔離の異なるヘルパへの切り出しや、async 版を呼ぶ位置を `@MainActor` の外へ移す案が考えられるが、`UnsafeCurrentTask` をクロージャの動的範囲の外へ出さない制約を保つ必要があり、SDK 26.2 での `-typecheck` による確認が前提。当面は「Xcode 27.x でビルドする」ことを README か §5.2 に書き、§5.2 には原因（SDK 26.2 の宣言差）と影響（製品外）を 2 行で残すのが安全。

## 未確認・限界

1. ビルド・テストは実行していない（指示どおり）。6.2.3 の原因分析は SDK interface の比較に基づく推測で、コンパイルによる裏づけは無い。
2. T11 の実測は X49 のログとテストソースの存在確認までで、再実行はしていない。`ifLet`／`forEach`／`.merge`／`.cancel(id:)`、既存合成を無改修で追跡する形は未検証のまま。
3. iOS Simulator 実行、Linux 実行は報告どおり未確認。`off` 側の「295 件」は 5 つのテストバイナリの合計として読んだ。

## 対応（Codex）

| 指摘 | X51 の対応 |
| --- | --- |
| §1 中程度 1 | 案 (b) を採用し、`resumed(cancelled=true)` を維持した。1.26.0／1.26.2 のタグと checkout を照合し、両版の `Core.swift:59,194–196` をテストに明記した。カード §5.2 に effect 本体の取消と未取消の `StoreTask` ハンドルを記録した。 |
| §1 軽微 1 | Store を保持し、取消せずにゲートを開く 5 つ目のケースを追加した。`response delivered` が 1 回現れ、issue は 0 件だった。 |
| §1 軽微 2 | 到達通知と `finish()` のイベント駆動を維持した。タイムアウトとの競争を追加しても `finish()` が effect の終了を待つため、待機に上限を設けていない理由をテストにコメントした。 |
| §1 軽微 3 | イベントと捕捉した issue の実値を `#expect` の失敗メッセージに含めた。 |
| §2 中程度 1 | U2.5 (b) の総括を有限検索・`cancelInFlight`・親子 1 組の `Scope` に限定し、未検証の形と透過追跡要件を明記した。 |
| §2 中程度 2 | X49 の固定ソースと差分を移し、独立した manifest、版別 lockfile、再現コマンドを置いた。Swift 6.4.2 で両版の macOS 各 7 テストと iOS Simulator 向けビルドを確認した。 [Phase2T11Migration](../../../Spikes/Phase2T11Migration/README.md) |
| §2 軽微 1 | 検出・実行集計、Core グラフ検査の除外、既知 issue と計測用 skip を記録した。 |
| §2 軽微 2 | Swift 6.2.3 の T14 は、manifest から無関係なターゲットを除いた一時コピーでの成立と結果表に明記した。 |
| §2 軽微 3 | X51 の両版で捕捉した陽性対照のログを、ファイル・行番号と件数を含めてカードに転記した。 |
| §2 軽微 4 | 6.4.2 の通常テストの警告 0 と、SwiftPM の DB 診断、詳細ログの manifest 起動表示、strict グラフの非推奨警告を出所・件数とともに記録した。 |
| §2 軽微 5 | 取消済み本体からの応答が 0 件であることと、`Send` の取消チェックを記録した。 |
| §3 の 3 か所 | 1a の所有範囲、基点と同じ manifest、再エクスポート経由の reporter とファイル内 fixture に記述を揃えた。 |
| §4 | コンパイラと SDK を交差させた。`-emit-sil` では Swift 6.4.2 でも SDK 26.2 で同じ診断が出た。Swift 6.2.3 と SDK 27.2 の組み合わせは標準ライブラリの読み込みで止まり、逆方向の切り分けは未確定と記録した。 |

コマンド、結果、ログの場所は `/private/tmp/claude-501/s/737580278225/scratchpad/logs/X51-report.md` に記録した。

## 対応の確認（Pi GLM）

X51 の対応を 4 点から確認した。重大・中程度の指摘はなく、軽微 2・注記 2。TCA の行番号根拠は実 checkout で確かめた。

| 確認点 | 判定 |
| --- | --- |
| 1. 対応表どおりの修正 | すべて修正済み。中 3・軽 8・カード旧記述 3 に未充足や新規の矛盾はない。 |
| 2. 5 つ目のケースと TCA 行番号 | 対照として意味がある。行番号は 1.26.0・1.26.2 の両 checkout で一致。 |
| 3. `Spikes/Phase2T11Migration/` | README の手順で再現可能。ルートへの影響なし。リンク正しい。一時領域参照は手順内の `mktemp` のみ。軽微 2。 |
| 4. §5.2 の Swift 6.2.3 記録 | X51 の結果の範囲内。逆方向未確定と影響範囲を明示。 |

### 1. 対応表どおりの修正

- 中程度 1: テストの解放ケースに `RootCore` の `effectCancellables` と `AnyCancellable` の deinit 取消の根拠コメントが入り（`StoreRuntimeIssueTests.swift:45–48`）、§5.2:245 に「解放でも effect のタスクは取り消される（`StoreTask` のハンドルは未取消）」が 1 文ある。案 (b) の要件を満たす。
- 軽微 1–3（§1）: 5 つ目のケース追加、待機上限を設けない理由のコメント（`StoreRuntimeIssueTests.swift:21–22`）、`#expect` 失敗メッセージへの実値埋め込み（`"events: \(probe.events)"`・`"issues: \(reporter.messages)"`）を確認。
- 中程度 1（§2）: §5.2:235 が 3 形に限定し、未検証の 4 形と透過追跡要件を明記。
- 中程度 2（§2）: 固定ソース 10 ファイル・差分 2 本・独立 manifest・版別 lockfile（`Package.resolved` と `Pins/1.26.0/Package.resolved`）が `Spikes/Phase2T11Migration/` にあり、§5.2:262 からリンク。
- 軽微 1–5（§2）: §5.2:240（検出・実行集計と内訳）、§5.2:234（一時コピーの条件）、§5.2:248–249（陽性対照の実ログ転記）、§5.2:242（警告 0 と診断の出所・件数）、§5.2:245（取消済み本体からの応答 0 件）を確認。
- 旧記述 3 か所: §2:20（1a の所有範囲と manifest）、§2:24（基点とバイト一致＋再エクスポート経由）、§2:34（`import ComposableArchitecture` とファイル内 private fixture）が案どおりに書き換わっている。実ファイルとも一致（テストの import は `ComposableArchitecture`・`os`・`Testing`）。§2:36 の「再現手順と結果を §5.2 に記録する」は、§5.2:262 が再現コマンド本体をスパイク README に置いてリンクする形（レビュー中程度 2 の修正案 (a) 採用）で、充足と判断した。

### 2. 5 つ目のケースと TCA 行番号

- `gatedEffectDeliversResponseWithLiveStore`（`StoreRuntimeIssueTests.swift:67–88`）は、Store を強参照で保持し、取消せずにゲートを開き、`"response delivered"` が reducer に 1 回届くことと issue 0 件を `#expect` する。同じ `makeStore` 経路なので、解放ケースの応答 0 件が「経路の破損」ではなく「取消による配送停止（`Effect.swift:191–193`）」だと切り分けられる。軽微 1（§1）の意図に沿う、意味のある陽性対照である。
- 行番号の根拠: TCA 1.26.0（`e2fa1df6…`）と 1.26.2（`377da4061…`）の checkout で、`Core.swift:59` が `RootCore`（42 行目で宣言）の `effectCancellables`、`Core.swift:194–196` が `.run` タスクを `task.cancel()` する `AnyCancellable` であることを確認した。テストコメント（45–48 行）と §5.2:245 の `Core.swift:59,194–196` は両版とも正しい。`Effect.swift:191–193` の `Send` の取消チェックも一致。§5.2:249 の `StoreRuntimeIssueTests.swift:117` は現ファイルの `return .run { _ in throw PositiveControl.t14UnhandledControl }` の行と一致。

### 3. `Spikes/Phase2T11Migration/`

- README の手順は copy → 版別 lockfile 配置 → strict `swift test --only-use-versions-from-resolved-file` → lockfile `cmp` → iOS Simulator 向け `swift build --build-tests` で完結し、依存源はリポジトリ内と Xcode の SDK のみ。
- ルートの `Package.swift` には影響しない（独立パッケージ。X51 の `scope.sh` が `Package.swift`・`Package.resolved`・`Sources` の基点との差分 0 を確認済み。オーケストレーターが trait 無効のビルド・テストも確認済み）。
- §5.2:262 からの相対リンク `../../../Spikes/Phase2T11Migration/README.md` は正しい。README からの逆リンク `../../docs/phase2/cards/PR-TCA1.md#52-実装時の記録欄` も正しい。
- 一時領域への参照は `README.md:19` の `mktemp -d /private/tmp/phase2-t11.XXXXXX` のみで、これは再現手順自身が作る作業ディレクトリであり、消失済みの X49・X51 領域への依存ではない。`Diffs/`・`Sources/`・`Tests/` には `/tmp` 参照が無い。§5.2:230 の `$X49`（`/private/tmp/claude-501/…`）は §2:36 が許す「計測用のスクリプトとログ」の保存場所の記録で、固定ソースは移設済み。矛盾なし。
- **軽微 1.** README の iOS Simulator 手順（43–48 行付近）が前ブロックのシェル変数 `$case_dir`・`$version` に依存する。`for` ループ終了後の `case_dir` は 1.26.2 のケースしか指さないため、1.26.0 の iOS ビルドをこの 2 コマンドだけで再現するには変数の再設定が要る。修正案: iOS 手順に `version` と `case_dir` の設定例（例: `version=1.26.0`、`case_dir="$work/1.26.0"`）を 1 行ずつ足す。
- **軽微 2.** README の再現コマンドに `--disable-sandbox` が無い。X51 の検証では付けて実行しており、この環境では SwiftPM のサンドボックスが動かない。修正案: README に 1 行注記するか、コマンド例に `--disable-sandbox` を入れる（環境依存の注記として）。

### 4. §5.2 の Swift 6.2.3 の記録

- §5.2:259–260 は X51 の交差検証（`-typecheck`: 6.4.2/26.2・6.4.2/27.2・6.2.3/26.2 が 0、6.2.3/27.2 が標準ライブラリ読み込みで 1。`-emit-sil`: 6.4.2/27.2 が 0、SDK 26.2 の 2 組み合わせが 1、6.2.3/27.2 は未実施）と一致し、「逆方向の組み合わせでの切り分けは未確定」と「影響は製品外の `StateCheckSimulationProbe` に限る」を明示している。未確定の切り分けを確定事実のように述べる言い過ぎはない。

### 未確認・限界

1. ビルド・テストは実行していない（指示どおり）。T14 の実行結果は X51 のログとオーケストレーターの確認に依る。
2. README の再現手順は読解のみで、実行はしていない。スパイクのテスト実行結果は X51 の報告に依る。
3. TCA の行番号は手元に残る 1.26.0・1.26.2 の checkout（`/private/tmp/claude-501/…/x41`・`x48` 配下）で確認した。git タグとの照合は当該 checkout の `git rev-parse HEAD`（X51 の報告の revision と一致）まで。

**指摘の集計** 重大 0・中程度 0・軽微 2（`README.md` の iOS 手順の変数依存、`--disable-sandbox` 未記載）・注記 2（README:19 の `mktemp` は自己完結、§2:36 の「§5.2 に記録」はリンクで充足）。コミット前の修正は不要で、軽微 2 点は PR-TCA3 の README 整備時に合わせてよい。

### 対応の確認への対応（Claude Opus 5.5）

| 指摘 | 対応 |
| --- | --- |
| 軽微 1（iOS 手順の変数依存） | README の iOS 手順の先頭に `version` と `case_dir` の設定を足した |
| 軽微 2（`--disable-sandbox` 未記載） | README に、サンドボックスが使えない環境では `--disable-sandbox` を足すと注記した |
