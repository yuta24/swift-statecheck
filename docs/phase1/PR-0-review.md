# PR-0（パッケージの骨組み）のレビュー

- 対象: 未コミットのルート `Package.swift`、`Sources/`、`Tests/`、`.github/workflows/ci.yml`（実装は Codex）
- 根拠: `docs/phase1/DESIGN.md` の §2、§3、§4.3、§3.4、§8、§9、§9.1、および `Spikes/Phase1APISketch/`
- レビュー担当: Claude Opus 5.5（2026-12-05）

## 総評

PR-0 の完了条件（§9.2 の PR-0 の行）は満たしている。

- ビルドは警告 0・エラー 0 で通る。
- T8 は合格し、外部依存と Core の `import Testing` を実際に検出できる。
- 公開 API は、スケッチと公開シンボルグラフが完全に一致する（1467 件。宣言、ジェネリック制約、条件付き準拠、可用性まで同じ）。
- 既定引数もソースで一致する。
- ターゲット・product・依存方向・最低 OS は §2 どおりで、Core に外部依存はない。

マージを止める重大な問題はない。

ただし §9.1 の内部境界には 2 か所の不足がある。

- **時計と期限の注入点がない**。
- **`TrialOutcome` に試行の停止理由がない**。

どちらも、このままだと PR-6 と PR-7 が PR-0 所有の `Internal/Boundaries.swift` と、互いの呼び出し箇所を変えることになる。PR-0 のうちに埋めることを勧める（中程度 1、2）。

CI は、macOS のラベルと Xcode のパスを公開ドキュメントで確認できた。一方、Linux のコンテナのタグ `swift:6.4.2-noble` は確認できていない（中程度 3）。

## 重大な問題

なし。

## 中程度の問題

### 中1. 時計・期限・キャンセルの注入点が内部境界にない

- **場所**: `Sources/StateCheckCore/Internal/Boundaries.swift:18`（`let deadline: ContinuousClock.Instant?`）、`Sources/StateCheckCore/Shrinking/Shrink.swift:2-6`（`shrink` の引数）
- **根拠**:
  - §3.4 は「テストでは内部の注入点から制御時計に差し替える」と定めている。チェック点 C4（縮小の各候補の前）では、キャンセルと探索・縮小の期限を調べる。
  - T7、T23 は制御時計を使い、実時間の sleep に頼らない。
  - ところが `TrialPlan.deadline` は `ContinuousClock.Instant` に固定されていて、制御時計の時刻を表せない。
  - `shrink(original:runCandidate:configuration:)` は、時計も、探索全体の期限も、縮小を始めた時刻も受け取らない。`ShrinkConfiguration.timeLimit`（`Duration`）だけでは、C4 も `stoppedBy: .timeLimit` / `.cancelled` も実装できない。
- **影響**:
  - PR-6 は `Boundaries.swift`（PR-0 の所有）を変えることになる。
  - PR-7 は `shrink` に引数を足すことになり、その呼び出し箇所である PR-6 の `explore` も変える。これは §9.1 の「自分の所有するファイルだけを置き換える」に反する。
  - 観測予算（同じ境界での再判定と待ち直しの合計）の計測にも、同じ時計が要る。
- **修正案**: `Boundaries.swift` に内部の時計の抽象を置き、`TrialPlan.deadline` をその時刻型にし、`shrink` に期限とチェック点を渡す引数を足す。時計の抽象は、たとえば `struct TrialClock { now: () -> Duration; sleep... }` のような、単調時刻を `Duration` のオフセットで返すものにする。`shrink` に足す引数は、たとえば `checkpoint: @MainActor () -> ShrinkStatistics.StopReason?`。

### 中2. `TrialOutcome` に試行の停止理由がなく、縮小の棄却理由を区別できない

- **場所**: `Sources/StateCheckCore/Internal/Boundaries.swift:21-36`、`Sources/StateCheckCore/System/TestSystem.swift:80-93`（`TrialEnd.Reason`）
- **根拠**:
  - §9.1 は、`TrialOutcome` に「終了理由」を持たせると定めている。
  - §4.3 の棄却理由には `generationRejected` と `exhausted`（途中で尽きて違反しなかった）があり、どちらも `passed` とは別に数える。§4.1 の寛容な読み取りでは、ステップの途中で尽きたら、そのステップを実行せずに試行を終える。
  - 現在の `TrialOutcome` で終了を表すのは、`verdict` と `end: TrialEnd?` だけ。
  - `TrialEnd.Reason` はアダプター向けの公開型で、`completed` / `violation` / `notQuiescent` / `systemError` / `cancelled` / `timeLimit` しかない。このため「選択列が尽きて終わった」と「全ステップ完了の `passed`」を区別できない。
  - 寛容な読み取りでの棄却（無効な種類）をどの `Verdict` で表すかも決まっていない。`invalidTrace(choiceRejected)` を使うのか（推測）が未定。
  - dead end と `maxSteps` 到達の区別も、`selectionBoundaries` の集計（PR-2 と PR-6）に要る。
- **修正案**: `Boundaries.swift` に内部の `enum TrialStop { case maxSteps, deadEnd, choicesExhausted(stepIndex:), generationRejected(stepIndex:, reason:), violation, notQuiescent, systemError, cancelled, timeLimit, isolationNotConfirmed }` を足し、`TrialOutcome.stop` として持たせる。公開の `TrialEnd.Reason` は変えない。

### 中3. Linux のコンテナのタグ `swift:6.4.2-noble` を確認できない

- **場所**: `.github/workflows/ci.yml:32`、`.github/workflows/ci.yml:46`
- **根拠**:
  - Docker Hub の `swift` の「Supported tags」（2026-12-05 に取得）には、6.4 系として `6.4.3`、`6.4.3-noble`、`6.4-noble` だけが載っていて、`6.4.2-noble` はない。
  - サポート外になった点リリースのタグも通常は pull できる（推測。全タグの一覧は見ていない）。
  - タグがなければ、2 つの Linux ジョブはコンテナの取得で失敗する。
  - §8.3 は「版を明記する」としか求めておらず、macOS の 6.4.2 と同じにすることまでは要求していない。
- **修正案**: 最初の CI 実行で pull できることを確かめる。できなければ `swift:6.4.3-noble` に変え、版を DESIGN §8.3 に書き足す。

## 軽微な問題

1. **Linux の Core ジョブが `--build-system swiftbuild` に頼っている**（`.github/workflows/ci.yml:41`）。
   - macOS では、このコマンドが Core・Fixtures・Core テストだけをビルドすることを確認した（StateCheckTesting は作られない）。
   - Linux の Swift Build で同じ動きをするかは未確認（推測）。
   - 修正案: 最初の実行で失敗したら、`swift build --target StateCheckCoreTests` の後に `swift test --skip-build --filter StateCheckCoreTests` を実行する形にする。または native ビルドシステムに戻す。

2. **縮小のスタブが `stoppedBy: .disabled` を返す**（`Sources/StateCheckCore/Shrinking/Shrink.swift:15`）。
   - `configuration.isEnabled == true` のときにも `.disabled` になる。
   - PR-6 がこの値を前提にしたテストを書くと、PR-7 で壊れる。
   - 修正案: スタブのコメントに「PR-6 のテストは `shrink.stoppedBy` を検査しない」と書く。または `isEnabled` に応じて `.disabled` と `.fixpoint` を返し分ける。

3. **`AcceptanceTests` が実行ターゲット `DeterminismProbe` に依存している**（`Package.swift:27`）。
   - 依存で保証されるのはビルドの順序だけで、子プロセスとして起動する実行ファイルのパスはわからない。
   - Linux で、実行ターゲットをテストバンドルにリンクする動作は未確認（推測。SwiftPM 5.5 以降は対応している）。
   - SwiftPM はルートで、`DeterminismProbe` を暗黙の実行 product として作る。依存側からは見えないことを Codex が確認しており、§2.1 の「product にしない」には反しない。
   - 修正案: 実行ファイルの見つけ方は PR-8 で決め、不要ならこの依存を外す（所有は PR-0 なので、PR-8 の説明に書く）。

4. **T8 の正規表現の範囲が狭い**（`Tests/StateCheckCoreTests/CoreDependencyTests.swift:53-61`）。
   - `Testing` 本体は確実に検出する（後述の 22 ケースで確認）。
   - 一方で、`_TestingInternals` などの Swift Testing の内部モジュールや、`XCTest` の import は検出しない。
   - `linkerSettings` による Testing のリンクも検出しない。
   - §8 の T8 の定義（`import Testing` がない）は満たしている。
   - 修正案: 必要なら `(?: _?Testing\w* | XCTest )` まで広げる。

5. **CI の起動条件が重い**（`.github/workflows/ci.yml:3-5`）。
   - `push` と `pull_request` の両方で起動するので、PR のブランチでは同じジョブが 2 回走る。
   - `concurrency` も `timeout-minutes` もない（T8 は子プロセスの `swift package` を待つ）。
   - 修正案: `push: branches: [main]` に絞り、`concurrency` と `timeout-minutes: 30` を足す。

6. **Specification の result builder の本体まで `fatalError("PR-2")` にしている**（`Sources/StateCheckCore/Specification/Specification.swift:114-122`）。
   - スケッチでは自明な本体（`components.flatMap { $0 }`）だった。
   - PR-2 より前に仕様を組み立てる PR はないので、実害はない。
   - 修正案: このままでよい。PR-2 の担当に、最初に戻すよう申し送る。

## 設計・スケッチとの差分の一覧

| 項目 | スケッチ／設計 | PR-0 | 判断 |
| --- | --- | --- | --- |
| 公開シンボル（Core、Testing、Testing@Core） | スケッチ | 1467 件すべて一致（宣言、`swiftGenerics`、`swiftExtension`、可用性、関係） | 一致 |
| 既定引数を含む `public` 行 | スケッチ | 53 行。違いは計算プロパティの本体だけ（`isInterrupted`、`isTimingDependent` を `fatalError("PR-3")` にした） | 一致（本体のみ差分） |
| `SynchronousTestSystem` の既定実装 | `.quiescent` / `.isolated` を返す | `fatalError("PR-3")` | §9.1 の方針どおり。ただし PR-3 より前に同期システムを動かすことはできない |
| `ReducerSystem.send` / `snapshot` | 本体あり | `fatalError("PR-3")` | 同上 |
| `StateCheckTesting.recordIssue` | `Issue.record` / `Attachment.record` を呼ぶ | `fatalError("PR-9")` | 方針どおり。`Testing` の API を使う経路は PR-9 まで検査されない |
| ファイル分割 | スケッチは 6 ファイル | §9.1 の表どおりのディレクトリ（Choices、Generation、Specification、Coverage、System、Exploration、Shrinking、Trace、Replay、Output、Internal） | 一致 |
| 内部境界 `runTrial` | `runTrial(plan: TrialPlan, ...) async -> TrialOutcome` | `runTrial(plan:specification:makeSystem:)`（`Exploration/TrialRunner.swift`） | 一致。ただし時計の注入点がない（中1） |
| 内部境界 `shrink` | `shrink(original:runCandidate:configuration:) async -> ShrinkOutcome` | 同じ | 一致。期限・チェック点がない（中1） |
| `TrialOutcome` の内容 | 終了理由・ステップ・選択列の正規形・観測した状態・coverage の増分・`IsolationReport` | 終了理由が `verdict` と `end: TrialEnd?` だけ | 不足（中2） |
| `TrialPlan` | 選択の読み方（seed／寛容／厳密）と予算 | 加えて `.trace(Trace)` の入力 | 拡張。再生（PR-8）に必要で妥当 |
| 結果の組み立て | 内部の初期化子 | `ExplorationResult.init` / `ReplayResult.init` が internal | 一致 |
| 文書化 | 内部の `DocumentWriter` | `Output/DocumentWriter.swift` | 一致 |
| `ChoiceSequence` の Codable | 10 進文字列（§5.3） | 合成 `Codable`（PR-1 で置き換え） | Codex の報告どおり。PR-1 までは v1 の保存形式ではない |
| ターゲット・product | §2.1 | 一致。product は 2 つ。`DeterminismProbe` は暗黙の実行 product になる（ルートのみ） | 一致 |
| OS | macOS 14 / iOS 17 / tvOS 17 / watchOS 10 / visionOS 1 | 一致 | 一致 |
| tools-version・言語モード | 6.2、`.v6` | 一致 | 一致 |

## 後続 PR への申し送り

- **全 PR**
  - テストは `Tests/StateCheckCoreTests/<Suite名>.swift` の新しいファイルに置く。スイート名は §9.2 の `--filter` の名前（`ChoicesTests`、`SpecificationTests`、`SystemTests`、`GenerationTests`、`FixtureTests`、`ExplorationTests`、`ShrinkTests`、`TraceTests`）に合わせる。
  - テストのファイルは §9.1 の所有表に載っていない。既存のファイル（`CoreDependencyTests.swift` など）は変えない。
  - 内部の memberwise 初期化子（`Violation`、`Coverage`、`ShrinkStatistics`、`TrialOutcome` など）は、`@testable import StateCheckCore` から使える。
- **PR-1**
  - `ChoiceSequence` の 10 進文字列の Codable を、同じファイルの独自実装で置き換える。
  - `ChoiceSource` には現在、格納プロパティも init もない。seed・寛容・厳密の 3 つの init と、ステップ境界を記録する API は PR-1 が定める。PR-4 と PR-6 がそれを使う。
- **PR-2**: `Specification` の builder の本体（`buildBlock` など）と、`SpecificationCounts.applied` を最初に戻す。
- **PR-3**
  - `SynchronousTestSystem` の既定実装、`BoundaryResult.isObservable`、`NotQuiescentReason.isTimingDependent`、`TrialEnd.isInterrupted`、`ReducerSystem` を実装する。
  - PR-5a、PR-6 はこれが入るまで同期システムを動かせない。
- **PR-6**
  - 中1・中2 が PR-0 で直らなかった場合、`Boundaries.swift` を変える理由を PR の説明に書く。
  - 縮小のスタブの `stoppedBy` をテストで検査しない（軽微 2）。
- **PR-7**: `shrink` に期限やチェック点の引数を足す必要が出たら、PR-6 の呼び出し箇所の変更を PR の説明に書く（中1）。
- **PR-8**
  - JSON には `#if canImport(FoundationEssentials)` で `FoundationEssentials` を優先して使う（§2.2）。Core は現在、Foundation を import していない。
  - `DeterminismProbe` の実行ファイルの見つけ方を決める（軽微 3）。
- **PR-9**
  - `Attachment.record` の `[UInt8]` が Linux でも動くかを、linux-integration ジョブで確かめる。
  - Testing の添付の部分は、Core のジョブとは別に合否が出る（§8.3）。
- **CI の最初の実行**: Linux のタグ（中3）と、Linux の Swift Build の動き（軽微 1）を確かめる。

## 確認できたこと（実行したコマンドと結果つき）

環境: `xcrun swift --version` → `Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1)`、Target `arm64-apple-macosx27.2.0`。PATH の swiftly は使っていない。スクラッチ・キャッシュ・設定・セキュリティのパスと `CLANG_MODULE_CACHE_PATH` は、レビュー用の scratchpad に分離した（下ではそのオプションを省略している）。

| # | コマンド | 結果 |
| --- | --- | --- |
| 1 | `xcrun swift build --build-tests --disable-sandbox`（新しいスクラッチ） | exit 0。ログ中の `warning` / `error` は 0 行 |
| 2 | `xcrun swift test --disable-sandbox` | exit 0。`✔ Test run with 2 tests in 1 suite passed`（T8 の `coreSourcesDoNotImportTesting`、`packageHasNoExternalDependencies`）。他の 2 つのテストバンドルは 0 件 |
| 3 | ルートとスケッチの両方で `xcrun swift package dump-symbol-graph --minimum-access-level public` を実行し、Python のスクリプトで比較した（識別子ごとに、パス・種類・宣言断片・アクセス・可用性・`swiftGenerics`・`swiftExtension` と、すべての関係） | 両方とも 1467 件で、差分 0。スケッチのパッケージも、このビルドで問題なくビルドできた（ルートの `Package.swift` の影響はない） |
| 4 | ルートとスケッチの Core・Testing で、`public` を含み `= ` を含む行を抽出し、並べ替えて比較した（既定引数の確認） | 差分は計算プロパティの本体 2 行だけ |
| 5 | ファイルごとの `diff`（TestSystem、Specification、StateCheckTesting） | 差分は本体を `fatalError("PR-n")` に置き換えた部分だけ。シグネチャ・isolation・`@Sendable` は同じ |
| 6 | T8 の正規表現を `swiftc -swift-version 6` で 22 ケースに当てた | 検出したもの: `import Testing`、`@testable`、`private`、`@_exported public`、`import struct Testing.Issue`、`import func Testing.withKnownIssue`、`import Testing.Foo`、`#if canImport` の中、`;` の後、`@_spi(...)` や `@available(...)` を複数付けたもの、改行を挟んだもの。検出しなかったもの: コメント、`TestingSupport`、`_TestingInternals`、`XCTest`。複数行の文字列リテラルの中は誤検出する（実害は小さい） |
| 7 | 一時コピーで、ローカルの path 依存 `dep` と、`Shrinking/Shrink.swift` への `@_spi(Experimental) private import Testing` を加え、`swift test --filter CoreDependencyTests` を実行した | exit 1。2 件とも失敗した（`graph.dependencies.isEmpty` と、`range(of:) == nil`）。T8 は両方を検出できる。なお Core は `import Testing` を加えてもビルドできてしまうので、T8 による検査が必要 |
| 8 | `xcrun swift test --build-system swiftbuild --test-product StateCheckCoreTests --disable-sandbox`（新しいスクラッチ） | exit 0、T8 の 2 件が合格。生成された module は `StateCheckCore`、`StateCheckFixtures`、`StateCheckCoreTests`（と `Testing`）だけで、`StateCheckTesting` はビルドされない |
| 9 | GitHub `actions/runner-images` の README と `xcode-27-arm64-Readme.md`（2026-12-05 取得） | `runs-on: xcode-27` は記載されているラベル。Xcode 27.2 のパスは `/Applications/Xcode_27.2.app`（既定は 27.1 なので、`DEVELOPER_DIR` の指定が必要で、ci.yml はそうしている）。ci.yml の `grep -F 'Apple Swift version 6.4.2 '` で版を確認する手順も妥当 |
| 10 | Docker Hub `swift` の Supported tags（2026-12-05 取得） | 6.4 系は `6.4.3-noble` などだけで、`6.4.2-noble` は一覧にない（中3） |
| 11 | ソースの `import` の一覧 | Core は何も import していない（Foundation も import していない）。`import Testing` は `StateCheckTesting` とテストターゲットだけ |

確認していないこと:

- Linux の 2 つのジョブの実行。
- `Spikes/VerticalSlice` などほかのスパイクの再ビルド。Codex は VerticalSlice と Phase1APISketch のビルド成功を報告しており、Phase1APISketch は上の #3 で確認した。
- macOS 14 の実機・iOS 17 での実行。
