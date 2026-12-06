# PR-TCA0 実装レビュー（G42）

- 対象: Codex の Task X41 による PR-TCA0 実装（main、未コミット）。カード: `PR-TCA0.md`、カードレビュー: `PR-TCA0-review.md`（D39）、実装報告: `.build/agent-reports/X41-report.md`。
- 見たもの: `git diff`（`Package.swift`、`Tests/StateCheckCoreTests/CoreDependencyTests.swift`、`.github/workflows/ci.yml`）と新規ファイル `Sources/StateCheckTCA/StateCheckTCA.swift`、`Tests/StateCheckTCATests/{SmokeFixture,StoreSmokeTests}.swift`。
- 検証実行（trait 無効・ネットワーク不使用、scratch は `.build/agent-g42`）:
  - `xcrun swift build --build-tests --disable-sandbox --scratch-path .build/agent-g42` → 終了 0、警告 0。
  - `xcrun swift test --disable-sandbox --scratch-path .build/agent-g42 --filter CoreDependencyTests` → 3 テスト全合格（`packageHasNoExternalDependencies`、`existingTargetsDoNotDependOnTCA`、`coreSourcesDoNotImportTestingOrTCA`）。
  - 検証後の `git status --porcelain -- Package.resolved` → 出力なし（ルート lockfile は生成されず）。
  - 無効ビルドの成果物確認: `.build/agent-g42` 配下に TCA の checkout は 0、`Package.resolved` は 0。空の `StateCheckTCA` モジュール（`Products/Debug/StateCheckTCA.swiftmodule` と `libStateCheckTCA.a`）は生成された（カード §3.1 の「空モジュール生成」とおり）。
  - CI YAML: Psych で読み込み（ジョブは `macos`、`linux-core`、`linux-integration`、`macos-tca`、`linux-traits`）、全 Bash ステップを抽出して `bash -n` が全て終了 0。
- 未実行（環境の制約）: trait 有効のビルド・テスト（ネットワークが必要）、Linux、GitHub Actions。以下の該当項目は報告の内容を確認しただけか、推測と明記する。

## 総評

カードの要求はほぼ全部実装に反映されている。trait の宣言と条件付き依存辺の書き方は Xcode 27.2 の API と一致し、2 ファイル分割は D39 重大 1 の指摘どおり `SmokeFixture.swift` が Core を import しない構成になっている。`CoreDependencyTests` の一時コピー化はカード §3.2 通りで、lockfile・`.build`・キャッシュを複製対象から外している。CI は既存 3 ジョブの ID・ランナーを壊さずに隔離を足し、`macos-tca` の必須 2 セル（`fail-fast: false`、`continue-on-error` なし）と成果物保存を備える。`linux-tca` を置かず `linux-traits` のダミー対照にしたのは、カード §3.3 の「採用セル 0 件なら `linux-tca` ジョブを置かない」に従った妥当な判断。重大な指摘は見つからなかった。

## 重大

見つからなかった。

## 中程度

1. **Linux 側 3 ステップの前提が実環境で未確認のまま CI に載っている**（`.github/workflows/ci.yml` の `linux-core`・`linux-integration`・`linux-traits`）。
   - 根拠: 報告は Linux 実機・コンテナ実行が未実施と明記している。無効側ジョブの `test -n "$(find … -name StateCheckTCATests.swiftmodule)"`（空テストモジュールの生成を要求）や、`linux-traits` の `grep -F 'Test run with 0 tests in 0 suites passed'` は、Linux の既定ビルドシステムと swift-testing 出力に依存する。macOS の native バックエンドでの再現（報告 `linux-*-native-macos-*.log`）はあるが、Linux コンテナでの成立は推測に近い。また Linux 実 TCA（1.26.0/1.26.2 の `Store.swift` が Apple の `Combine`/`SwiftUI` を無条件 import）の不成立もソース確認のみ。
   - 影響: 最初の GitHub Actions 実行で無効側・ダミー側ジョブが落ちる可能性が残る。落ちた場合の修正は YAML 内の期待値調整で済む見込みだが、PR-TCA0 の完了判定は CI 実行後まで確定しない。
   - 修正案: 実行前に Linux 環境で 3 ステップを 1 回通すか、PR 説明に「GitHub Actions 初回実行で検証する」ことを明記して統合（U2.3 の macOS 2 セルは実測済みなので停止条件には当たらない）。
2. **`macos-tca` の "Prepare isolated paths" に `set -euo pipefail` が無い**（ci.yml の同ステップ）。
   - 根拠: 他の全ステップには付いている。`mktemp` が失敗すると空の `dir=` が `$GITHUB_OUTPUT` に書かれ、後続ステップは `CHECK=` 空で不可解に失敗する（成果物保存の `steps.cell.outputs.dir != ''` も空文字と '' の比較で true になる）。
   - 修正案: 冒頭に `set -euo pipefail` を足す。影響は軽いが、他ステップとの不整合。
3. **`macos-tca` の strict 再ビルド（REPLAY）がビルドのみ**（ci.yml の `replay.log` の箇所）。
   - 根拠: カード §6.2 は「strict ビルド・テスト・再ビルド」。REPLAY では `build --only-use-versions-from-resolved-file --product StateCheckTCA` だけ走らせ、lockfile からのテスト再実行は無い。テスト自体は $ON 側で lockfile 付き実行済みなので実質要件は満たすが、保存 lockfile でテストも再現できることまでは確かめていない。
   - 修正案: REPLAY に `test --only-use-versions-from-resolved-file --traits TCA list`（検出確認のみで軽い）を足すか、意図的にビルドだけと PR 説明に記す。

## 軽微

1. **`macos` ジョブのステップ統合**（ci.yml）: 従来の「Check toolchain」「Build all targets and tests」「Run all tests」「Determinism probe」が 1 ステップになった。ログの全体性は保たれるが、失敗ステップの即時特定は下がる。機能上の問題なし。
2. **`find` の冗長な 2 つ目のパターン**（`macos`・`linux-core`・`linux-integration`）: `-iname '*swift-composable-architecture*'` は `*composablearchitecture*` に包含される。無害。
3. **`if grep -F StateCheckTCATests "$check/tests.txt"; then exit 1; fi` はマッチ行を stdout に出す**: 判定としては正しいが、意図しない出力に見える。`grep -q` で静かにできる。
4. **`StoreSmokeTests` の `applied` / `repaired` が「最後に生成された system」に依存**: `runs: 1, maxSteps: 1, shrinking 無効` では成立するが、explorer が余分な system を生成する将来変更で壊れ得る。TCA2 以降の探索拡張時に要再確認。
5. **`linux-traits` の JSON 検査が `tr -d '[:space:]'` + `grep -F '"dependencies":[]'`**: `show-dependencies` のキー順・整形に依存する。値は空配列なのでキー順変更でも個別 grep は通るが、配列に余白以外の変化があれば誤検知/取りこぼしがあり得る。Python が使えるなら structured 比較が堅い。
6. **`pin()` の Python heredoc が `python3` 前提**（`macos` 無効ジョブの graph 検査も同様）: GitHub ホスト macOS ランナーにはあるが、`xcode-27` が自己ホストの場合は要確認（D39 中程度 2 の `~/.cache` 残留の指摘と同趣向の不確実性）。推測を含む。
7. **YAML の `on:` キーが YAML 1.1 パーサでは `true` に読める**: 既存由来で今回の変更ではない。GitHub Actions のパーサでは問題なし。
8. **`upload-artifact` の `if` が `always() && steps.cell.outputs.dir != ''`**: 空文字判定は `!=` で機能するが、`steps.cell.outcome == 'success'` の方が意図が明示的。好みの問題。

## 確認できたこと

1. **所有ファイルの範囲**: 変更はカード §2 の 5 ファイル（実 diff は `Package.swift`、`CoreDependencyTests.swift`、`ci.yml` と新規 3 ファイル）だけ。カード外ファイルの変更は無い。
2. **カード外逸脱の妥当性**: 報告にあった逸脱は (a) 一時コピーに `README.md` と `docs/schemas` を足す（`TraceWireTests` が `docs/schemas` を、`ExampleTests` が README を参照するため。私は `grep` で参照箇所を確認した。`linux-core` が schemas のみをコピーするのも `--filter StateCheckCoreTests` の対象に README が不要なため正しい）、(b) iOS triple の修正、(c) Linux 未実施。いずれも妥当で、(a)(b) は裏付けが取れている。
3. **`Package.swift` の traits**: `traits: [.trait(name: "TCA")]` で既定有効 trait は空。TCA 依存は `from: "1.26.0"`。`StateCheckTCA` product・ターゲットは常に manifest に載り、依存辺（`StateCheckCore`、`ComposableArchitecture`）と `StateCheckTCATests` の 4 辺すべてに `.when(traits: ["TCA"])` が付く。Core と Testing の宣言・依存は無変更。tools-version 6.2・platforms・`swiftLanguageModes: [.v6]` は維持。
4. **trait 無効時の実測（私の検証）**: 全体 `build --build-tests` が警告 0 で合格、TCA の checkout/pin なし、ルート lockfile なし、空のアダプター module/lib 生成、`CoreDependencyTests` 3 件合格。
5. **`#if TCA` と 2 ファイル分割**: 3 ファイルとも import 込みで全体を `#if TCA` で囲う。`SmokeFixture.swift` は `import ComposableArchitecture` のみで Core を import しない（D39 重大 1 の衝突回避）。`StoreSmokeTests.swift` が Core/Testing/Testing と `@testable import StateCheckTCA` を担う。両版での実測合格は報告 T01（1.26.0/1.26.2 とも検出 1・合格 1）による。
6. **アダプター**: `SynchronousStoreSystem` は internal `final class` で `SynchronousTestSystem` に適合し、既定境界/tearDown（Core の `TestSystem.swift:53-58` の既定実装）に任せる構成は Core の既存 API と一致。`public`/`open` の宣言・拡張は 0（ソース確認）。`Reduce` のクロージャ初期化子 + `MainActor.assumeIsolated` の橋渡しは、両版の実 TCA ソース位置（報告 I2）と実測合格（Swift 6 診断 0）による。`State` に `Sendable`/`Equatable` を追加していない。
7. **smoke テストと受け入れの対応（T01）**: 同期送信直後の −1、バグ版 1 手で `smoke.count-non-negative` 違反と反例 `[.decrement]`、修正版の `.passed` と `.decrement` 1 回適用・状態 0 を `#expect` で直接検査している。`seed: 0, runs: 1, maxSteps: 1, 縮小無効`、`TestStore` 不使用もカード §3.1 どおり。T00 は PR 説明の内容要件なので CI では検証できないが、報告に記載がある。
8. **`CoreDependencyTests` の変更**: UUID 付き一時領域に `Package.swift`/`Sources`/`Tests` のみ複製（`Package.resolved`・`.build`・`.swiftpm` を持ち込まない）、`--disable-sandbox` と scratch/cache/config/security を分離、macOS は `xcrun`・Linux は `env`。`packageHasNoExternalDependencies` は `--disable-default-traits` を明示するので trait 有効構成で実行しても fetch が起きない。`dump-package` は解決を伴わない（私の検証で 1 秒台で合格し、ネットワーク不使用で通った）。名前 `packageHasNoExternalDependencies` は維持。破れやすい点は見当たらない。
9. **CI（YAML としての正しさと既存ジョブ）**: Psych でパース可、全 Bash ステップの `bash -n` 合格。既存 3 ジョブの ID・ランナー・Linux native build system の注記を維持し、隔離（`--scratch-path` 以下 4 指定 + `CLANG_MODULE_CACHE_PATH`/`SWIFTPM_MODULECACHE_OVERRIDE`）を追加。無効側は Core 単体と全体で別 scratch、空グラフ・TCA 成果物不在・`test list` に `StateCheckTCATests` が出ないこと・lockfile に TCA pin がないことを検査する。
10. **`macos-tca` の構造**: 必須 2 セル（`tca: ["1.26.0", "1.26.2"]`、`fail-fast: false`、`continue-on-error` なし）、`xcode-27` + Xcode 27.2 + `xcrun swift`、版固定は `package --traits TCA resolve swift-composable-architecture --version` + `--only-use-versions-from-resolved-file`、pin 検査はビルド後・テスト後・再ビルド後に全 pin の正規化比較、成果物（`environment.txt`、初期/最終 lockfile、`pins.json`、各ログ）を `if: always()` で `tca-lock-macos-<版>` として保存。報告どおりローカル再現で両セル合格。カード §3.3 の YAML 骨格と一致する。
11. **Linux の扱い**: `linux-tca` を置かず `linux-traits`（カード内 heredoc で `TCAStub`/`CoreStub`/`AdapterStub` を `$RUNNER_TEMP` 配下に生成、無効/有効のグラフ・モジュール・テスト件数を対照）はカード §3.3 の「採用セル 0 件なら置かない」どおり。ダミー対照の fixture 生成も ci.yml 内という D39 中程度 3 の決定に従う。実パッケージの Linux 無効ジョブ（`linux-core`/`linux-integration`）も併存。
12. **報告の信頼性**: 報告は検証コマンド・ログ保存場所・終了コードを具体的に示し、未確認（Linux 実機、GitHub Actions、シミュレータ実行）を明示している。iOS の `arm64-apple-ios-simulator` triple 修正の経緯も診断付きで記録済み。U2.3 の停止条件には該当していない（macOS 2 セル実測合格）。

## 推測（根拠が限られるもの）

- `linux-traits` の swift-testing メッセージ（`Test run with 0 tests in 0 suites passed` 等）が Linux コンテナでも同一であること。macOS での抽出実行実測はあるが、Linux 実行は無い。
- `xcode-27` ランナーに `python3` と `mktemp` 前提の `$RUNNER_TEMP` があること。既存ジョブも同一ランナーなので実害の可能性は低い。
- 無効側の `test -n … StateCheckTCATests.swiftmodule`（空テストモジュール生成）が Linux 既定ビルドシステムで成立すること。macOS native バックエンドでの再現実測のみ。

## 対応（Codex）

| 指摘 | 対応・判断理由 |
| --- | --- |
| 中程度 1 | カードの結果記録に「Linux の 3 ステップは初回の CI で確かめる」と追記した。 |
| 中程度 2 | `Prepare isolated paths` の冒頭に `set -euo pipefail` を追加した。 |
| 中程度 3 | 保存した lockfile での再ビルドに続けて strict な `test list` を実行し、`StoreSmokeTests` の検出と全 pin の一致を検査する。検出一覧と診断ログを成果物に保存する。カードの T15 と再現手順にも反映した。 |
| 軽微 1 | 同じ一時コピーと分離した scratch/cache を 1 ステップで管理でき、失敗したコマンドはログで確認できる。 |
| 軽微 2 | ハイフン付きの `swift-composable-architecture` とハイフンなしの `ComposableArchitecture` の両方を検出するには 2 パターンが必要。 |
| 軽微 3 | macOS と Linux の trait 無効ジョブのテスト一覧判定を `grep -Fq` に変更した。 |
| 軽微 4 | 現在の smoke は初期値からの 1 試行・1 手で縮小も無効。探索で system の生成条件を広げる際に再確認する。 |
| 軽微 5 | ダミーは固定構成で、ビルド成果物と実行件数も対照している。構造化検査には Linux コンテナで利用できる JSON パーサーの確認が要る。 |
| 軽微 6 | pin と依存グラフの構造を検査するために `python3` を使う。ローカルの macOS で利用でき、`xcode-27` ランナーでの確認は初回の CI で行う。 |
| 軽微 7 | 既存の `on:` は GitHub Actions のワークフローとして有効。 |
| 軽微 8 | 成果物の保存条件を `always() && steps.cell.outcome == 'success'` に変更した。作業パスの準備が成功すれば、ビルドやテストが失敗した場合もログを保存する。 |
| 検証（Bash） | CI の全 6 ステップとカードの §6.2 を `bash -n` で確認した。存在しない `RUNNER_TEMP` を指定すると、パス準備は `GITHUB_OUTPUT` に書く前に終了した。 |
| 検証（trait 無効） | `xcrun swift build --build-tests` と `xcrun swift test` はともに終了 0。scratch は `/private/tmp/claude-501/s/737580278225/scratchpad/x43/build`。同じ親ディレクトリに `default-build.log` と `default-test.log` を保存した。 |
| 検証（macOS・TCA 1.26.2） | YAML から抽出した 2 ステップを実行して終了 0。ローカルの `DEVELOPER_DIR` には `xcode-select --print-path` の値を使った。同期 smoke は合格し、保存 lockfile からの再ビルド後にも `StoreSmokeTests` を検出した。保存時と再検出後の lockfile はバイト一致。ログと成果物は `/private/tmp/claude-501/s/737580278225/scratchpad/x43` に保存した。 |
