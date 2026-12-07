# PR-TCA2b 実装レビュー（Task G75）

- レビュー　Pi（GLM、Task G75、2026-12-07）
- 対象　Codex の X73 実装と X74 の TSan 直列化（未コミット、基点 `836d6ea`（旧 `6ef87ac`） = PR-TCA2a）
- 方法　静的レビュー。ビルド・テストは実行せず、値の再計算もしない。根拠は `nl -ba` の行番号と実装ソースの照合。実測値は X73・X74 の報告を前提とする。
- 対象ファイル　`Tests/StateCheckTCATests/StoreTrialProbe.swift`（199 行）、`StoreSendCancellationTests.swift`（279 行）、`StoreParallelTrialTests.swift`（122 行）、`.github/workflows/stability.yml`（+129 行）、`docs/phase2/cards/PR-TCA2.md` §5.2。

## 総評

T09・T12 はカード §4 の受け入れ値を偽合格なしに検査しており、Stability も §6.3 の要件（両版 matrix、pin 検証、失敗伝播、TSan 診断あり終了 0 の失敗化、artifact 保存、時間枠）を満たす。決定性の規則（§4.2・D2.5）に反する固定 sleep や共有状態はなく、T12 の「2 本の本体と観測待機が重なる」はテスト内の通知で毎回証明されている。X73 の停止条件（並列 TSan の観測予算切れ）は基点再現で新規 fixture と切り分けられており、`--no-parallel` の直列化とカード §5.2 の記録は妥当。コミット前の必須修正は 1 件（カード §6.3 と §5.2 の矛盾）。重大な問題はない。

## 重大

なし。

## 中程度

### 中程度 1 — カード §6.3 が `--no-parallel` 禁止を述べたまま残留し、§5.2 と workflow と矛盾する

- 根拠　`nl -ba docs/phase2/cards/PR-TCA2.md` 379 行（§6.3「PR と常設 CI」）: `` `--parallel` / `--no-parallel`、executor の上書き、リトライでの失敗隠しは用いない ``。一方、workflow は TSan 分岐で `--no-parallel` を使用し（`nl -ba .github/workflows/stability.yml` 166 行）、§5.2 は 178・185 行で「TSan のテストコマンドに限り `--no-parallel` を指定する」と新規定している。
- 影響　§6.3 は TSan 手順の規範的な節であり、今後この節だけを読んで §6.3 の手順をそのまま実行すると、並列 TSan で X73 と同じ観測予算切れ（基点でも再現済み）を再発させる。直列化の理由と適用範囲は §5.2 に記録済みなので、事実の記載不足ではなく規範文の未更新。
- 修正　コミット前に 379 行の当該文を「反復は既定の並列、TSan のテストコマンドのみ `--no-parallel`（§5.2 参照）」のように更新する。

## 軽微

### 軽微 1 — `StoreResponseTrial` の依存・reducer・仕様クロージャが `[unowned self]` を使う

- 根拠　`nl -ba Tests/StateCheckTCATests/StoreTrialProbe.swift` 133–134 行（configureDependencies、wrapAsync 本体）、141 行以降（reduce）、123 行（時計の sleep は `[weak self]`）。`nl -ba Tests/StateCheckTCATests/StoreSendCancellationTests.swift` 211–218 行も同様。
- 影響　StoreSystem が保持するクロージャ群が試行インスタンスを unowned 参照する。試行終了後の呼び出しは scope 閉鎖（`StoreDependencyScope.close`）と tracker の終了で阻止され、テスト終了後にクロージャが呼ばれる経路はないため実害なし。参照は strong にできない（解放を妨げるため）現行の形状で、実測（両版 10/10 反復・TSan 合格、予期しない runtime issue 0）とも整合する。将来この fixture を寿命の長い Store と再利用する場合のみ注意。

### 軽微 2 — `waitUntilReady` の期限ガードだけが実時間に依存する

- 根拠　`nl -ba Tests/StateCheckTCATests/StoreTrialProbe.swift` 176–191 行。`ContinuousClock().sleep(until: deadline)` は待機失敗時の打ち切り用で、進行順の作成には使っていない（ゲートと通知で同期、`.seconds(15)` は観測予算と同値）。カード §4.2「ゲート、キャンセル通知、または期限で解放」に適合するが、期限到達時は `false` を返すだけで、どの条件（timerStarted か requests か）が欠けていたかの記録はない。失敗時に切り分けにくい程度の指摘。
- 補足　待機失敗時に Task が残らない点は確認済み。group の子タスクは `group.cancelAll()` 後に `withTaskGroup` が回収し（183–188 行）、呼び出し側の失敗経路も `catch` で `task.cancel()` と `openGate()` の後に `task.result` を回収する（`StoreSendCancellationTests.swift` 152–159、`StoreParallelTrialTests.swift` 51–59 行）。

### 軽微 3 — artifact 保存条件が一見「成功時のみ」に読める

- 根拠　`nl -ba .github/workflows/stability.yml` 175–184 行: `if: ${{ always() && steps.cell.outcome == 'success' }}`。
- 影響　`cell` は「Prepare isolated paths」ステップの id なので、テスト実行ステップが失敗した場合も条件は真となり、途中ログ・lockfile は保存される。§6.3「失敗時にもその時点までのログ・構成・取得済みの lockfile を保存する」と挙動は一致するが、`cell` が実行ステップを指すのか paths ステップを指すのかは読み取りにくく、コメントかステップ id の命名で意図を明示すると誤読を防げる（動作の修正は不要）。

### 軽微 4 — T12 の B 試行の readiness 通知が「本体開始」までを含む形で毎回 assert されているが、観測タイマーと本体開始の順序そのものは pin していない

- 根拠　`nl -ba Tests/StateCheckTCATests/StoreTrialProbe.swift` 193–197 行: `signalIfReady` は `timerStarted`（観測者のタイマー開始＝待機登録後）と `!requests.isEmpty`（依存本体が `.respond` に入った）の両方で発火。`nl -ba Tests/StateCheckTCATests/StoreParallelTrialTests.swift` 74–92 行の `checkPending` が両試行で `registeredCount == 1`・`startedCount == 1`・`pendingIDs == [1]` を確かめるため、「両方の本体が開始し、両方の観測タイマーが待機登録後に始まった」ことは毎回証明される。カード §4.2 の要件は満たす。タイマー開始と依存本体開始の相対順序（どちらが先でもよい）に依存した assertion はなく、決定性の観点で問題ない。記録用の指摘。

## 項目別の確認結果

### 1. T09・T12 の受け入れと対照（偽合格なし）

- **T09 同期取消**。テスト専用の同期キーが 2 回目の reducer 到達で探索 Task ハンドルを同期 `cancel()` し（`StoreSendCancellationTests.swift` 212–215 行、reducer 側 218–227 行）、probe の `send` catch が型・取消フラグ・snapshot・StoreTask 数を記録して同じエラーを再送出する（`StoreTrialProbe.swift` 40–52 行）。U2 (b) の順序（`StoreSystem.send` が `tasks.append` の直後に `Task.checkCancellation()`）と突き合わせると、`sendFailures == [.init(type: "CancellationError", cancelled: true, state: .init(count: 2), taskCount: 2)]`（`StoreSendCancellationTests.swift` 240–247 行）は Core 側 C2 の分岐（`TrialRunner.swift` 350–356 行: `error is CancellationError && Task.isCancelled` → `.interrupted(.cancelled, .send(stepIndex:))`）と一致する。探索 `runs: 3` でも Core が非 `.passed` でループを抜けるため（`Exploration.swift` 158–180 行）`runsExecuted == 1`・factory 1 回が成立し、カード「残りの試行枠があっても初回の取消で止まる」の検査は有効。
- **別型エラー対照**。probe の `mapSendError` が catch 後に `WrappedSendCancellation` で包み直し（`StoreSendCancellationTests.swift` 232–236 行）、Core は `error is CancellationError` に一致しないため `.systemError`／`.send`／index 1 に分類される。カード §4.1「TCA の `Store.send` は非 throwing なのでテスト専用の委譲で包む」という DESIGN との差の注記と実装が一致し、`TrialEnd` の理由 `.systemError` も `mode.end` で検査される。
- **事前取消対照**。C1 は factory 0・送信 0・tearDown 0（`probes.isEmpty` と `observed.isEmpty`、104 行）を別途、作成済み Store への取消済み Task からの直接 `send`（106–119 行）が「同じエラー型・reducer 0・`count == 0`・`tasks.isEmpty`・手動 tearDown 1 回」を補う。直接送信は `StoreSystem.send` 冒頭の `Task.checkCancellation()` で落ちるため、C1 では観測できない Store 入口自体の事前取消を検査していて、対照として意味がある。
- **観測中取消と無取消対照**。両者とも同じ構成から `cancel` フラグだけを変える（`StoreSendCancellationTests.swift` 122–160 行）ので、違いが「取消したか」だけに寄せられている。取消側は `incomplete(cancelled)`・`TrialEnd(.cancelled, .awaitBoundary(stepCount: 1), 0)`・配送許可 0・到達 0・本体終了 1、対照側は配送・到達 1 と応答後の観測で、カード §4.1 の値と一致。`boundaryHints` に `observationBudgetExceeded` がないことも検査（147–151 行）。
- **T12**。A/B が独立した Store・scope・ゲート・時計・記録を持つ（カード §4.2 row 1、2a の逐次専用 `Run` 申し送りを回避）。`checkPending` が両試行の保留と無配送・無終了を並行に確かめ、A 完了後／A 取消後のどちらでも B が保留のまま（`StoreParallelTrialTests.swift` 46–47、70 行）、B の解放後 22 のみを観測して正常終了。依存コピーの閉鎖は A 終了後の `aCopy` が `trialClosed`、B 稼働中の `bCopy == 22`、B 終了後の `bCopy` も `trialClosed` で試行境界が正しい（48–51 行）。取消側は `trialClosed` を本体で 1 回捕捉して配送前に戻る経路（`StoreTrialProbe.swift` 152–163 行）と `cancellationRequestedIDs == [1]` を検査。カード §4.2 の全受け入れ値が assertion として存在する。

### 2. 決定性

- 実時間 sleep は `waitUntilReady` の期限ガード（軽微 2）だけで、進行順は全てゲートと通知で作る。suite は `.timeLimit(.minutes(1))` 付きで `.serialized` を使わない。
- 「2 本の本体と観測待機が重なる」の証明は通知ベースで真。`EffectTracker.awaitBoundary` は timer Task を作った直後、同じ MainActor 同期区間内で `observers[id]` を登録してから（`EffectTracker.swift` 141–157 行）制御を手放すため、テスト側の sleep ラッパーが走るとき（`StoreTrialProbe.swift` 123–130 行）には観測者が登録済みで、`timerStarted` は「待機登録後のタイマー開始」を意味する。これに依存本体の `requests` 記録（`StoreTrialProbe.swift` 137–141 行）を AND した `signalIfReady` で、カード §4.1「依存本体と観測タイマーの開始通知を両方受けてから」を実装できている。観測者が解決済みの timer には sleep が呼ばれないので誤発火もない。
- T09 の同期取消は MainActor 同期区間で Task を作り、`await` の前にハンドルを設定する（`StoreSendCancellationTests.swift` 198–205 行）ため、初回 suspend 前のハンドル設定が成立する。

### 3. `StoreTrialProbe` の記録の混在

- probe・Store・scope・時計・ゲート・`ready`/`release` ストリーム・`requests`/`responses`/`observations` は全て `StoreResponseTrial` インスタンスごとで、T12 は `a`/`b` の別インスタンスを使う。仕様の `Invariant` クロージャは `@MainActor @Sendable`（`Specification.swift` 27–41 行）なので MainActor 外からの記録競合はない。tracker カウンターも Store ごと。2a の `Run`（`trials.last` 逐次専用）には依存していない。test file 間の共有状態は `DependencyValues` キーの liveValue が `preconditionFailure` のみで、試行ごとに `configureDependencies` で上書きされる（`StoreTrialProbe.swift` 64–75 行）。

### 4. stability.yml

- **両版 matrix**。`tca-repeat`・`tca-thread-sanitizer` とも `tca: ["1.26.0", "1.26.2"]`・`fail-fast: false`（78–92、186–193 行）。
- **pin 検証**。resolve → pin resolve → lockfile 保存 → `python3` で TCA pin の版と revision を検査（137–152 行）。テスト後に `cmp` で lockfile 不変を確かめ、checkout の `rev-parse HEAD` を保存した revision と照合（173–174 行）。
- **失敗の伝播**。`set -euo pipefail` + `tee` のパイプラインでテスト失敗・`grep` 不一致・pin 不一致がそのまま失敗になる。TSan は終了 0 でも `WARNING|SUMMARY|FATAL: ThreadSanitizer` を検出して `exit 1` にする（169–171 行）。
- **artifact**。失敗時も paths ステップ成功後なら保存される（軽微 3）。名前は `tca-stability-<mode>-<tca>` で版別。
- **時間枠**。ジョブ 30 分・実行ステップ 25 分（78・176 行参照の anchor 適用）。X73/X74 実測（直列 TSan 約 64 秒、反復 10 回合計約 3.5 分）に対して十分で、§5.2 に根拠付きで記録済み。
- **既存ジョブ**。diff は 73 行目以降の追加のみで、Phase 1 の `repeat`・`thread-sanitizer` は無変更。YAML anchor は新規 job 内で定義。
- **`--no-parallel` は TSan ジョブのみ**。166 行のみで、反復（159–161 行）は既定並列。X74 の報告どおり。

### 5. 所有範囲

- `git status` は workflow・カードの変更と 3 件の新規テストファイルのみ。Core・Testing・StateCheckTCA の Sources、`ci.yml`、既存テスト、`Package.swift` は無変更。新規ファイルの import と宣言は `#if TCA` で囲まれ、内部参照は `@testable import StateCheckTCA` に留まる。カード §2 の割当に一致。

### 6. カード §5.2 の記録と申し送り

- §5.2 の T09・T12 の実測値は、上記の assertion と 1 対 1 で対応し（`StoreSendCancellationTests.swift` 62–76・240–247 行、`StoreParallelTrialTests.swift` 29–72 行）、言い過ぎは見つかっていない。「2b は 5 関数／11 ケース」も 4+1 関数・9+2 ケースで一致。「X73 時点の Swift と workflow は計 727 行」は 600（Swift）+127（X74 追加 2 行前の workflow）で整合する。
- 見積もり超過（460–620 → 727 行）は理由付きで記録され、Phase 1 §9 の M（約 800 行）内であり、2a → 2b の分割規律は守られている。追加要因（対照の個別検査、失敗経路の回収、pin と途中ログ保存）は実コードにも対応するので妥当な説明。今後の目安値の更新は後続カード側の判断。
- PR-TCA3 の申し送りは妥当。基点 `836d6ea`（旧 `6ef87ac`）でも観測予算切れが再現しているため「2b fixture 固有」ではなく利用者側環境の問題として README／移行ガイドへの記載（直列実行と観測予算の指定方法）は適切。TSan 着手保留の解除も、直列 TSan 両版合格（X74 実測）と §4.3 判断 (a) の確認（素の `CancellationError`・フラグ一致）を根拠にしている。
- 唯一の文書不整合が中程度 1（§6.3 の未更新）。

## コミット前に必要な修正

1. **必須**　`docs/phase2/cards/PR-TCA2.md` 379 行の `--parallel` / `--no-parallel` 禁止文を §5.2・workflow と整合する文に更新する（中程度 1）。カードの文章修正のみで、コード・workflow の変更は不要。
2. 推奨（任意）　artifact 条件の意図を 1 行コメントで明示（軽微 3）。`waitUntilReady` の false時に欠けた条件を `Issue.record` してもよい（軽微 2）。

## Codex の対応

- **中程度 1**　カード §6.3 の規範文とコマンド例を修正した。反復は既定の Swift Testing 並列で実行し、TSan のテストコマンドに限り `--no-parallel` を指定する。直列化の理由は §5.2 の観測予算切れを参照する。
- **軽微 2**　`waitUntilReady` が期限切れで `false` を返す経路で、試行の `token`、`timerStarted`、`requests` を `Issue.record` に記録する。呼び出し側の `#require` が失敗する経路に診断を追加し、通知と期限の競合や戻り値の判定は従来どおりとした。
- **軽微 3**　Stability の artifact 保存条件に、`steps.cell.outcome` が `Prepare isolated paths` の結果を指し、テストが失敗しても保存できることをコメントで明記した。
- **軽微 1（変更不要）**　scope の閉鎖と tracker の終了によって試行終了後の呼び出しが防がれ、現行 fixture の寿命では `[unowned self]` で実害がないとレビューで確認されたため。
- **軽微 4（変更不要）**　両試行で観測タイマーと依存本体の開始を確認しており、両者の開始順に依存せずカード §4.2 を満たすことがレビューで確認されたため。

`x73/verify.sh` の `product` と `test` は TCA 1.26.0・1.26.2 ともに通過し、実行した全テストが合格した。両版とも警告 0 件、既存の既知 issue 6 件、skip 5 件。`x73/check-workflow.rb` のローカル模擬検証も通過した。

## G80 再確認

- 再確認　Pi（GLM、Task G80、2026-12-07）。X76 の対応を `nl -ba` の行番号で静的に照合した（ビルド・テストは実行せず、X76 報告の実測を前提）。

### 中程度 1 — 解消

- `nl -ba docs/phase2/cards/PR-TCA2.md` 379 行: 規範文が「trait 有効の全テストを既定の Swift Testing 並列で 10 回、別 scratch の TCA suite を TSan で各版 1 回動かす。§5.2 に記録した観測予算切れを避けるため、TSan のテストコマンドに限り `--no-parallel` を指定する」に更新され、「executor の上書き、リトライでの失敗隠しは用いない」の禁止は保持されている。§6.3 のコマンド例 372 行にも `--no-parallel` が入った。
- §5.2 の 178 行（直列再試行の経緯）・185 行（`tca-repeat` は既定並列、`tca-thread-sanitizer` は直列、`--no-parallel` はテストコマンドに限る）と workflow（`nl -ba .github/workflows/stability.yml` 159–161 行は反復に並列フラグなし、164–166 行は TSan のみ `--no-parallel`）の三者が一致し、矛盾は消えた。

### 軽微 2 — 解消（合否・決定性は不変）

- `nl -ba Tests/StateCheckTCATests/StoreTrialProbe.swift` 189–191 行: 期限切れで `signalled == false` のとき `Issue.record("Trial \(token) readiness timed out (timerStarted: …, requests: …)")` が欠けた条件付きで記録される。追加の待機や判定変更はなく、176–193 行の待機構造自体は従来どおり。
- 合否への影響なし。両呼び出し側（`StoreParallelTrialTests.swift` 18–19 行、`StoreSendCancellationTests.swift` 134 行）は `try #require(await …)` で false を失敗扱いしており、期限切れは以前から不合格だった。追加されたのは失敗経路の診断だけで、成功経路では記録されない。`Issue.record` は `!Task.isCancelled` の守り付きで `StoreResponseTrial`（`@MainActor`、78–79 行）の MainActor 文脈から 1 回だけ呼ばれ、決定性を損なう要素はない。X76 の verify（両版とも T09・T12 を含む 604 ケース全合格）とも整合する。

### 軽微 3 — 解消

- `nl -ba .github/workflows/stability.yml` 177 行: 「The cell id belongs to Prepare isolated paths, so test failures still allow uploads.」のコメントが追加され、178 行の `steps.cell.outcome` が paths ステップの結果を指しテスト失敗時にも保存される意図が明示された。条件式自体は変更されていない。

### 軽微 1 — 不対応（妥当）

- `StoreTrialProbe.swift` 133–134・147 行の `[unowned self]` は変更されていない。G75 の評価（scope の閉鎖と tracker の終了で試行終了後の呼び出し経路がなく実害なし、strong 参照は解放を妨げるため不可）と Codex の不対応理由は同一であり、妥当。

### 軽微 4 — 不対応（妥当）

- `signalIfReady`（193–197 行）と T12 の assertion（`StoreParallelTrialTests.swift` 74 行以降）は変更されていない。開始順に依存しない設計で §4.2 を満たすことが G75 で確認済みの記録用指摘であり、コード変更が不要だった点は妥当。

### 新規問題

- なし。§5.2（178・185 行）、§6.3（372・379 行）、stability.yml（164–166・177–178 行）は相互に矛盾しない。時間枠も §5.2 の「各ジョブは 30 分、テストの実行ステップは 25 分」と stability.yml の 78・103・190 行（`timeout-minutes: 30`・25 分の step anchor）で一致する。軽微 2 の診断追加についても X76 の実測（両版 604 ケース合格、警告 0、既知 issue 6、skip 5）で支障は見えない。

### 総評

指摘 4 件のうち中程度 1・軽微 2・軽微 3 が解消し、軽微 1・4 の不対応理由は G75 の評価と一致して妥当。新規の問題は見つかっていない。コミット前の必須修正（中程度 1 のカード文章更新）は完了しており、本レビューの観点ではコミット可能な状態。
