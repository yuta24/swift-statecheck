# PR-TCA0 — ルートの TCA trait と同期 Store 接続

- 作成　Codex（Task X38、2026-12-06）
- 基点　`main` の `2245a8f`（旧 `8635837`）。先行 PR なし。規模 M。
- 根拠　[Phase 2 DESIGN §2、§3.1、§5–8](../DESIGN.md)・[D31 の各対応節](../DESIGN-review.md)・[PR-P2 の実測](../../phase1/connection-probes.md#pr-p2phase-2-tca-store)

## 1. 目的と範囲

ルートの opt-in trait `TCA` で `StateCheckTCA` を配布できる足場を作る。既定構成では実 TCA を解決・取得・ビルドせず、opt-in では 1.26.0 と 1.26.2 の両版で通常の `Store` に同期送信し、`Store.state` を読んで Core の探索につなげる。既存の Core / Testing の公開 API、v1 ワイヤ、最低 OS と Core 単体の依存方向を保つ。

| 後続 | 担当範囲 |
| --- | --- |
| PR-TCA1 | 公開 `StoreSystem` / `StoreEffect`、有限の `.run` の生成時計測、境界・配送・キャンセル・試行専用 Dependency の隔離、通常の Store の runtime issue と `IssueReporting`（T14）、既存 Feature の移行試作と U2.5 (b) の再評価（T11） |
| PR-TCA2 | 外部入力述語と内部応答、送信中の探索キャンセル、Effect 付きの探索・縮小・再生、並列試行の回帰 |
| PR-TCA3 | README と移行ガイド、公開 API を使う外部 local Git / HTTPS の比較（T02）、T11 の利用側受け入れ、Xcode GUI / `xcodebuild`（T13） |

## 2. 所有ファイル

| ファイル | 変更 |
| --- | --- |
| `Package.swift` | 既存。trait、TCA のパッケージ宣言、アダプター product と 2 ターゲットを追加 |
| `Sources/StateCheckTCA/StateCheckTCA.swift` | 新規。ファイル全体を `#if TCA` で囲った、同期 smoke 専用の internal 型 |
| `Tests/StateCheckTCATests/SmokeFixture.swift` | 新規。Feature の State / Action と同期の更新。TCA のみ import し、ファイル全体を `#if TCA` で囲う |
| `Tests/StateCheckTCATests/StoreSmokeTests.swift` | 新規。Core の探索・仕様と smoke の検査。import・テスト宣言を含めファイル全体を `#if TCA` で囲う |
| `Tests/StateCheckCoreTests/CoreDependencyTests.swift` | 既存。グラフ検査を一時コピーに移し、Core の import と manifest の依存辺を検査 |
| `.github/workflows/ci.yml` | 既存。既定側の検査と、版別の有効ジョブ・成果物を追加。Linux のダミー対照はこのファイルのステップで生成 |

実装時の参照には、PR-P2 の実測を再現する独立パッケージ `Spikes/Phase2StoreProbe/`（既存の `Package.resolved` を含む）を使う。検証時のルート `Package.resolved` は一時作業コピーで生成して成果物に保存する。外部利用側 fixture、再現用スクリプト、比較ログも一時領域に置く。

## 3. 実装手順

### 3.1 manifest と同期 smoke

1. tools-version `6.2`、`swiftLanguageModes: [.v6]` と既存の platforms を維持する。`traits: [.trait(name: "TCA")]` を追加し、既定の有効 trait を空にする。TCA の URL は `https://github.com/pointfreeco/swift-composable-architecture`、版要件は `from: "1.26.0"`（1.26.0 以上、2.0.0 未満）とする。
2. ライブラリ product と通常ターゲットを `StateCheckTCA`、テストターゲットを `StateCheckTCATests` とする。`StateCheckTCA` → `StateCheckCore` と `ComposableArchitecture`、`StateCheckTCATests` → `StateCheckTCA`、`StateCheckCore`、`StateCheckTesting`、`ComposableArchitecture` の各辺に `.when(traits: ["TCA"])` を付ける。product とターゲットは常に manifest に載る。ソース側の `#if TCA` には import と宣言をすべて含める。trait 無効時の Core 単体ビルドはアダプターの成果物 0 件、全体ビルドは空のアダプター／テストモジュールを生成する（§2.1.1 のダミー実測を実 TCA で再確認）。
3. `@MainActor` の internal `final class` を `SynchronousTestSystem` に適合させ、`State: ObservableState` と `Action` を受ける。試行専用の `Store<State, Action>` を保持する。仮の `reduce:` は `@escaping @MainActor (inout State, Action) -> Void` とし、`Reduce` 内で同期に呼んで TCA の `.none` を返す。`Store.send` を呼んで戻り、`snapshot()` は `store.state` を同期に読む。`SynchronousTestSystem` の既定の境界と終了報告は、この副作用なしの経路に限って使う。
4. `SmokeFixture.swift` に `import ComposableArchitecture`、`@ObservableState` の State、唯一の入力 `.decrement` を持つ Action、同期の更新を置く。Core の `Observation` とマクロ展開中の `Observation` モジュール名の衝突を避けるため、Core を import せず、Core を使うテストとファイルを分ける。反例の入力列を比較するため、アダプターの型制約とは別に fixture の Action を `Equatable` にする。 [PR-P2 §3](../../phase1/cards/PR-P2.md#3-コード)・[ProbeFeature.swift](../../../Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/ProbeFeature.swift)
5. `StoreSmokeTests.swift` で `StateCheckCore`、`StateCheckTesting`、`Testing` と `@testable import StateCheckTCA` を使い、`count >= 0` の仕様を置く。PR-P2 の `effectFreeActionExercisesCore` と同様に初期値 0 から入力 1 手でバグ版は負値、修正版は 0。`runs: 1, seed: 0, maxSteps: 1` と縮小無効で探索し、各試行で新規 Store を作る。同期送信直後の状態、違反の仕様 ID と反例の入力列、修正版の `.passed` と `.decrement` 1 回の適用を確認する。`TestStore` やプロセス共通 executor の切替は使わない。

#### `Reduce` に渡すクロージャの前提

ローカルタグ `1.26.0`（`e2fa1df6cd9eec6fa6314aa20513e47da576f24e`）と `1.26.2`（`377da4061db10d26337a71bb279c506bb951f50f`）の該当ソースを X38 で比較した。以下の宣言と行番号は両版で同じ。

- `Sources/ComposableArchitecture/Reducer/Reducers/Reduce.swift:5–22` の `Reduce<State, Action>` と `public init(_ reduce: @escaping (_ state: inout State, _ action: Action) -> Effect<Action>)` は、どちらも宣言に非推奨属性なし。クロージャを同期に格納・呼び出し、型に `@Sendable` と `@MainActor` の指定はない（同ファイル `:33–35`）。`Reducer.swift:20–36` の非推奨属性は `Reducer.reduce(into:action:)` に付く。アダプターで使う入口は `Reduce` のクロージャ初期化子と `Store.send`。
- `Sources/ComposableArchitecture/Store.swift:116–117,145–159,187–190` の `Store` は `@preconcurrency @MainActor`。初期化子は同期の `@ReducerBuilder` クロージャを取り、`send(_:)` は同期に `StoreTask` を返す。`Sources/ComposableArchitecture/Observation/Store+Observation.swift:22–31` に `ObservableState` 用の公開 `state` がある。`Sources/ComposableArchitecture/Effect.swift:5` の TCA `Effect<Action>` 自体は `Sendable`。
- §3.1 の案は `@MainActor (inout State, Action) -> StoreEffect<Action>`。TCA の戻り値に変換する同期クロージャを `Reduce` に渡す形を確認する。PR-TCA0 では `Reduce` の本体で `MainActor.assumeIsolated { reduce(&state, action) }` を呼んでから `.none` を返す。Swift 6.4.2 で同形の簡易シグネチャを型検査すると、同じ戻り値型での直接渡しと、この `Void` の橋渡しはともに通った。実 TCA を介したコンパイル・実行は T01 で確かめる。`assumeIsolated` の結果を `Void` にし、`State` / `Action` に `Sendable` や `Equatable` の制約を加えず、実際の capture 診断と実行時の隔離チェックを記録する。正式な `StoreEffect` への変換は PR-TCA1 で確認する。

### 3.2 Core の依存検査

`packageHasNoExternalDependencies` の名前を保つ。テスト自身が UUID 付き一時領域を作り、`packageRoot` から `Package.swift` と各ターゲットが参照する `Sources/`・`Tests/` を子の作業ルートへ複製する。そのルートを `Process.currentDirectoryURL` にし、隔離パスとキャッシュ環境を設定して `swift package --disable-sandbox --disable-default-traits show-dependencies --format json` を実行する（macOS は `xcrun swift`、Linux は `/usr/bin/env swift`）。`Package.resolved`、`.build`、`.swiftpm`、既存のキャッシュは複製対象外。空の依存配列と空の traits を確認し、終了時に一時領域を削除する。§2.1.1 では、元のルートに lockfile があると scratch/cache を分けても、空グラフを返す途中で fetch と checkout が起きた。

既存の Core ソース走査で `Testing`、`ComposableArchitecture`、`StateCheckTCA` の import を禁止する。属性・アクセス修飾・選択 import・バッククォートを拾う既存の扱いを保つ。manifest を検査する別のテストでもグラフ検査と同じ方法で一時コピーを作り、`--disable-sandbox` と隔離パスを指定して `swift package dump-package` を実行する。`StateCheckCore` の存在と空の依存配列を確認し、既存ターゲット全体の依存辺に `StateCheckTCA` や実 TCA の product・パッケージへの参照がないことを確認する。import と manifest の検査は有効ジョブでも実行する。

### 3.3 CI と lockfile

| ジョブ ID | 構成と実行内容 |
| --- | --- |
| `macos` | 既定無効。既存 macOS ジョブに Core 単体ビルドと無効側の依存検査を追加し、全ビルド・全テスト・T4 b を実行 |
| `linux-core` / `linux-integration` | 既定無効。Core 単体と Core テスト、全ビルドと全テストを既存どおり分け、無効側の依存検査を実行。Linux は既存の native build system を使う |
| `macos-tca` | `TCA_VERSION: ["1.26.0", "1.26.2"]` の 2 セル。両方必須。既存と同じ `xcode-27`、Xcode 27.2 / Apple Swift 6.4.2、`xcrun swift` を使う |
| `linux-tca` | `swift:6.4.2-noble` で両版を試し、実 TCA をコンパイルできテストを検出するセルを採用する。上流の Apple プラットフォーム依存等で成立しないセルは、版・失敗箇所・診断を PR 説明に記録する |
| `linux-traits` | 成立しない Linux の有効セルがあれば、同じコンテナでローカルダミーの無効・有効を回帰検査する。実パッケージの Linux 無効ジョブも実行する |

有効セルは fresh checkout から一時コピーを作り、版・OS ごとに新規の scratch/cache を使う。無効側の各 CI ジョブも §6 の `spm` と同じ隔離オプションを付け、Core 単体と全体ビルドで別の scratch を使う。クリーンな無効側の解決は TCA pin なしとする（lockfile 自体がなければ合格）。現在の既定 trait は空。将来、既定 trait と TCA を併用する CLI 構成は `--traits defaults,TCA`、利用側 manifest の opt-in は `traits: [.defaults, "TCA"]` とする。 [DESIGN §2.2](../DESIGN.md#22-ツールチェーンciロックファイル)

有効セルは §6.2 の全体 resolve → 版指定 resolve → pin 検証 → strict ビルド・テスト → 保存した lockfile での再ビルド・テスト検出を使う。テストから除外するのは Core のグラフ検査 1 件。各セルの成果物に `Package.resolved`、trait、要求版、ツールチェーン、OS、診断ログを保存する。途中で失敗した場合も、その時点までに作成したファイルを保存する。

```yaml
jobs:
  macos-tca:
    name: TCA macOS ${{ matrix.tca }}
    runs-on: xcode-27
    timeout-minutes: 30
    strategy:
      fail-fast: false
      matrix:
        tca: ["1.26.0", "1.26.2"]
    env:
      DEVELOPER_DIR: /Applications/Xcode_27.2.app/Contents/Developer
      TCA_VERSION: ${{ matrix.tca }}
    steps:
      - uses: actions/checkout@v6
        with:
          persist-credentials: false
      - name: Prepare isolated paths
        id: cell
        shell: bash
        run: |
          set -euo pipefail
          dir="$(mktemp -d "$RUNNER_TEMP/statecheck-tca-$TCA_VERSION.XXXXXX")"
          mkdir -p "$dir/artifact"
          printf 'dir=%s\n' "$dir" >> "$GITHUB_OUTPUT"
      - name: Resolve, build and test the requested version
        shell: bash
        env:
          CHECK: ${{ steps.cell.outputs.dir }}
        run: |
          set -euo pipefail
          ROOT="$GITHUB_WORKSPACE"
          SWIFT=(xcrun swift)
          spm() {
            local area="$1" root="$2" command="$3"
            shift 3
            mkdir -p "$area"
            CLANG_MODULE_CACHE_PATH="$area/clang" SWIFTPM_MODULECACHE_OVERRIDE="$area/swift" \
              "${SWIFT[@]}" "$command" --package-path "$root" --disable-sandbox \
              --scratch-path "$area/build" --cache-path "$area/cache" \
              --config-path "$area/config" --security-path "$area/security" "$@"
          }
          # §6 の copy_root と §6.2 の解決・pin 検証・strict 実行をここに置く
          test -s "$CHECK/artifact/Package.resolved"
      - name: Save lockfile and logs
        if: ${{ always() && steps.cell.outcome == 'success' }}
        uses: actions/upload-artifact@v4
        with:
          name: tca-lock-macos-${{ matrix.tca }}
          path: ${{ steps.cell.outputs.dir }}/artifact/
          if-no-files-found: warn
```

有効側の必須チェックは `TCA macOS 1.26.0` と `TCA macOS 1.26.2`。両セルに `continue-on-error` を設定しない。Linux は実装時に両版を試し、成立した版だけを `linux-tca` の `strategy.matrix.include` に `{tca: "1.26.x"}` の形で列挙する。ジョブ名は `TCA Linux ${{ matrix.tca }}`、runner は `ubuntu-24.04`、container は `swift:6.4.2-noble`。上の共通手順を `SWIFT=(swift)` と Linux 用の成果物名 `tca-lock-linux-${{ matrix.tca }}` で使う。pin 検査用の `python3` がなければ、コンテナ内で `apt-get update && apt-get install -y --no-install-recommends python3` を先に実行する。採用した Linux セルだけを継続 CI の必須チェックに追加し、採用セルが 0 件なら `linux-tca` ジョブを置かない。 [成果物アップロードの入力仕様](https://github.com/actions/upload-artifact/tree/v4#inputs)

`linux-traits` では `ci.yml` の Bash ステップの heredoc で、`$RUNNER_TEMP` 配下の新規ディレクトリに `TCAStub/` と同一内容の独立ルート `off/`・`on/` を作る。各ルートに manifest、`CoreStub`・`AdapterStub` のソース、`AdapterStubTests` を置き、`../TCAStub` を条件付きのローカル依存にする。各ルートと Core 単体に別々の scratch/cache を使う。無効側は依存グラフが空、Core 単体にアダプターはなく、全体では空のアダプター／テストモジュールとテスト 0 件。有効側は `--traits TCA` で `tcastub` の依存辺、ビルド成果物、テスト 1 件の合格を確認する。fixture 一式は CI 実行時に生成する。 [DESIGN §2.1.1 のダミー構成](../DESIGN.md#211-ルートでの実測x34)

## 4. テストと受け入れ

| 設計 ID | 合格条件 |
| --- | --- |
| T00 | PR 説明に PR-P2 の同期送信・観測の再利用点、I4 の未追跡 `.run` に対する誤った `.quiescent`、I3 の取消後の開始／到達／終了 `1/1/1` と終了確認の可否を記す。PR-P2 では送信から `CancellationError` が出なかった。Phase 1 U2 (b) は `send` がそのエラーを投げ、かつ探索 Task が取消済みの場合の契約。実 Store 経由の U2 の対照は T09。 |
| T01 | macOS の 1.26.0 / 1.26.2 各セルで smoke を検出・実行し、同期送信直後の値、バグ版の 1 手と仕様 ID、修正版の `.passed` を確認。`Reduce` の公開性・非推奨状況・隔離、pin/revision、実際に選ばれた TCA manifest と tools-version、配置先を版別に記録。成立する Linux 有効セルでも smoke が通る。 |
| T15（無効） | 依存グラフが空で、TCA の fetch・pin・checkout・ビルド成果物がない。Core 単体 scratch にアダプター成果物なし。全体ビルドでは空の `StateCheckTCA` / `StateCheckTCATests` モジュールを生成し、TCA テスト 0 件、Core のグラフ・import・manifest 検査を実行。 |
| T15（有効） | グラフ検査 1 件を除いた全テストが既定並列で合格。指定版の pin が版固定直後・ビルド後・テスト後に一致し、保存した lockfile と同設定で再ビルドして `StoreSmokeTests` を検出できる。再解決と trait 切替・版要件変更の `originHash` と pin の観測を記録する。 |
| Core 専用利用側（T02 の前段確認） | 独立した実行パッケージから作業候補をローカル path で参照し、trait 指定を省略して `StateCheckCore` だけを宣言・import・実行する。クリーンなログ、依存グラフ、pin、checkout、成果物に TCA が現れず、アダプター成果物もない。T02 本体の local Git / HTTPS と opt-in／負例は PR-TCA3。 |

Core 専用利用側のローカル path 確認は、アダプター成果物の不在を利用側からも検査する DESIGN §2.1 に従って PR-TCA0 で行う。 [DESIGN §2.1](../DESIGN.md#21-ルートの-manifest)

macOS と Linux の既定側で既存の全テストが合格し、有効側は上表の対象テストが合格する。Swift 6 の所有コードの警告 0（依存とツールチェーンの警告は件数・内容を記録）、同期 smoke の Observation / Perception の実行時警告 0。Core と Testing の通常の公開シンボル・宣言・可用性・関係の差分 0。新しい product の同期プローブに `public` / `open` の宣言や拡張がないことはソースレビューで確認する。

検証の前後に実作業ツリーのルートで `git status --porcelain -- Package.resolved` を確認する。今回の作業で生成したルートの lockfile があれば、その由来を確認してから取り除く。

## 5. 実装者の調査と記録

結果は PR 説明の「T00」「環境と実行コマンド」「T01」「T15」「Core 専用利用側と API 差分」に記載する。コマンドの終了コードと CI ログ・lockfile 成果物を対応付ける。キャッシュやサンドボックス回避を使った再試行は、最初の診断と設定も残す。
Linux の 3 ステップは初回の CI で確かめる。

| ID | 測って残す内容 |
| --- | --- |
| I1（T01） | OS、CPU、Xcode / Swift / SDK、TCA の版・revision・manifest の実パスと tools-version、各 manifest の IssueReporting の依存元、macOS 14 / iOS 17 の実コンパイル triple。X38 ではタグの manifest だけを一時コピーして `xcrun swift package -v dump-package` を行い、Swift 6.4.2 が 1.26.0 の `Package.swift`（6.1）と 1.26.2 の `Package.swift`（6.4）を選んだ。両版の宣言は macOS 13 / iOS 16 / tvOS 16 / watchOS 9。実際の依存解決後にも確認し、1.26.2 の `Package@swift-6.1.swift` を含む Swift 6.2 経路は利用できる環境で確認して結果または未検証を記す。ホスト／シミュレータ OS と deployment target を併記し、最小 OS 実行の有無が分かるようにする。 |
| I2（T01） | 実際に解決されたソースの `Reduce` / `Store` の位置、Swift 6 で採用した同期クロージャの型、`@MainActor` / `@Sendable` と `inout` capture の診断、通った橋渡しと同期 smoke の結果。§3.1 案との違いと T14 への申し送りを残す。 |
| I3（T15） | OS・trait・版ごとのグラフ、fetch/checkout/成果物、検出・実行件数、無効側でグラフ検査が通った証跡、pin/revision と `originHash`、strict ビルド・再解決の結果。最初の全体 resolve が 1.26.2 より新しい版を選んだ場合に、版指定 resolve で各要求版へ下げられるかを確認する。初回と版指定後の版・revision、失敗時は診断と代替手順の結果を残す。別コピーで有効→無効→有効と、両 pin を許す manifest の版要件の変更（例 `"1.26.0"..<"1.27.0"`）を試し、各段階の pin の残留・増減、hash、fetch、再解決の要否を記録する。Linux の実 TCA が成立しないセルは依存・コンパイル・検出のどこで止まったか記す。 |
| I4（利用側・API） | 利用側のグラフ・pin・実行結果と成果物、比較基点 SHA、Core / Testing のシンボル・関係件数と差分、警告件数。 |

**停止条件（U2.3）**　必須構成は macOS の TCA 1.26.0 と 1.26.2 の 2 セル。いずれかの解決・ビルド・同期 smoke が失敗したら PR-TCA0 を止め、両版の結果、最初の失敗箇所、再現コマンド、診断を添えてユーザーに判断を求める。1.26.0 の失敗では下限を上げるかを、1.26.2 の失敗では同版での不成立をどう扱うかを相談する。Linux の上流制約は版別の記録とダミー対照で扱う。Core 側の API や挙動の変更が必要と判明したら、Core を編集せずに作業を止め、必要な変更と理由を報告する。

## 6. 検証コマンド

以下は実装後の Bash 手順。実作業ツリーのルートから始める。`--disable-sandbox` とキャッシュ分離は Phase 1 と同じ。マクロの子プロセスで `sandbox_apply: Operation not permitted` が出た場合は該当の `build` / `test` に `-Xswiftc -disable-sandbox` も足す。SwiftPM は macOS で `xcrun swift` を使う。 [Phase 1 の検証環境](../../phase1/phase1-audit.md#検証の結果)・[PR-P2 の回避方法](../../phase1/cards/PR-P2.md#6-完了条件と検証コマンド)

```bash
set -euo pipefail
ROOT="$PWD"
CHECK="$(mktemp -d "${TMPDIR:-/tmp}/statecheck-tca0.XXXXXX")"
BASE=2245a8f  # 旧 8635837。着手時点の main が進んでいれば、比較する着手時 SHA を明記する
SWIFT=(swift)
if [[ $(uname -s) == Darwin ]]; then
  SWIFT=(xcrun swift)
  xcodebuild -version
  sw_vers
fi
"${SWIFT[@]}" --version
uname -m

copy_root() {
  mkdir -p "$1"
  cp -R "$ROOT/Package.swift" "$ROOT/Sources" "$ROOT/Tests" "$1/"
}

spm() {
  local area="$1" root="$2" command="$3"
  shift 3
  mkdir -p "$area"
  CLANG_MODULE_CACHE_PATH="$area/clang" SWIFTPM_MODULECACHE_OVERRIDE="$area/swift" \
    "${SWIFT[@]}" "$command" --package-path "$root" --disable-sandbox \
    --scratch-path "$area/build" --cache-path "$area/cache" \
    --config-path "$area/config" --security-path "$area/security" "$@"
}
```

### 6.1 無効・外部利用側・公開 API（ネットワーク不要）

```bash
OFF="$CHECK/off"
copy_root "$OFF"
spm "$CHECK/core-only" "$OFF" build --target StateCheckCore -v 2>&1 | tee "$CHECK/core.log"
spm "$CHECK/off-all" "$OFF" package resolve 2>&1 | tee "$CHECK/off-resolve.log"
spm "$CHECK/off-all" "$OFF" package show-dependencies --format json > "$CHECK/off-graph.json"
spm "$CHECK/off-all" "$OFF" build --build-tests 2>&1 | tee "$CHECK/off-build.log"
spm "$CHECK/off-all" "$OFF" test list > "$CHECK/off-tests.txt"
spm "$CHECK/off-all" "$OFF" test 2>&1 | tee "$CHECK/off-test.log"
spm "$CHECK/off-all" "$OFF" package dump-package > "$CHECK/off-manifest.json"
find "$CHECK/core-only" \( -iname '*composablearchitecture*' \
  -o -iname '*swift-composable-architecture*' -o -iname 'StateCheckTCA*' \)
find "$CHECK/off-all" \( -iname '*composablearchitecture*' -o -iname '*swift-composable-architecture*' \)
find "$CHECK/off-all/build" \( -name 'StateCheckTCA.swiftmodule' -o -name 'StateCheckTCATests.swiftmodule' \)
```

確認する対象は `off-graph.json` の空の `dependencies`、`off-tests.txt` の TCA テスト 0 件、全テストログ中の Core グラフ検査の合格、`off-manifest.json` の §3.2 の依存辺、`$OFF/Package.resolved` の TCA pin 不在。最初の 2 つの `find` は出力 0 件、最後の `find` は 2 種のモジュールを表示する。空モジュールにもオブジェクトファイルが出る場合があるため、生成されたオブジェクトは `nm` でアダプター実装・TCA テストの定義シンボルがないことを確認する。マクロや TCA 自体のビルド出力、TCA checkout、fetch ログがあれば失敗。

外部利用側は同じ一時領域の `$CHECK/consumer` に下記の manifest を置き、ルートと別の scratch/cache で確認する。参照先は `copy_root "$CHECK/consumer-dependency/swift-statecheck"` で作る。実行時に既存の公開 Core API を一つ使う。

```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CoreOnlyConsumer",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../consumer-dependency/swift-statecheck")],
    targets: [.executableTarget(name: "CoreOnlyConsumer", dependencies: [
        .product(name: "StateCheckCore", package: "swift-statecheck"),
    ])]
)
```

`Sources/CoreOnlyConsumer/main.swift` は `import StateCheckCore` と `print(ObservationBudget.default.wallClock)`。出力と終了コード、`$CHECK/consumer/Package.resolved` の TCA pin 不在、checkout と成果物を確認する。グラフにはローカルの `swift-statecheck` が現れ、その子に TCA の枝がないこと。

```bash
CONSUMER="$CHECK/consumer"
spm "$CHECK/consumer-run" "$CONSUMER" package resolve 2>&1 | tee "$CHECK/consumer-resolve.log"
spm "$CHECK/consumer-run" "$CONSUMER" package show-dependencies --format json > "$CHECK/consumer-graph.json"
spm "$CHECK/consumer-run" "$CONSUMER" run CoreOnlyConsumer 2>&1 | tee "$CHECK/consumer-run.log"
find "$CHECK/consumer-run" \( -iname '*composablearchitecture*' \
  -o -iname '*swift-composable-architecture*' -o -iname 'StateCheckTCA*' \)

mkdir "$CHECK/base"
git archive "$BASE" | tar -x -C "$CHECK/base"
spm "$CHECK/api-before" "$CHECK/base" package dump-symbol-graph --minimum-access-level public
spm "$CHECK/api-after" "$OFF" package dump-symbol-graph --minimum-access-level public
```

同じツールチェーンと配置先で出力した Core / Testing の通常グラフを、PR-P3 §6.2 の `read_graphs` による比較で検査する。拡張グラフも含め、宣言・可用性・制約・識別子・関係の差分 0。比較から除くのは文書コメント・ソース位置・JSON のキー順と最上位配列の順。両側の各 primary グラフが存在し非空であること。 [PR-P3 §6.2](../../phase1/cards/PR-P3.md#62-通常の公開-api-差分-0)

### 6.2 有効 2 版と lockfile（クリーンな取得にはネットワークが必要）

OS・`TCA_VERSION` ごとに新しい Bash を用意し、同じシェルで §6 冒頭の前置きに続けて実行する。§6.1 の実行は不要。CI は §3.3 の `CHECK` と `TCA_VERSION` を使う。GitHub からの TCA・推移依存の取得、必要に応じた SwiftSyntax のアーティファクト取得にはネットワークが要る。保存済み lockfile を使う strict ビルドも checkout やバイナリが未取得ならネットワークを使う。

同じ `--traits TCA` で全体を resolve してから版を指定する。クリーンな状態からの版指定だけでは X34 のダミーで依存が見つからなかった。X40 では Apple Swift 6.4.2（arm64 macOS）で、`file://` の小さな Git 依存 `dep` に別コミットのタグ 1.26.0・1.26.2・1.26.3 を付けた。tools-version 6.2、`from: "1.26.0"`、既定無効の `TCA` trait と条件付き依存を使う独立ルートを 2 つ作り、それぞれ全体 resolve が 1.26.3 を選んだ後、`swift package --traits TCA resolve dep --version <版>` が終了コード 0 で 1.26.0 / 1.26.2 の各タグの revision へ pin を下げた。Git の通信プロトコルは `file` に限定した。証跡は `/private/tmp/claude-501/s/737580278225/scratchpad/x40/probe.log`。実 TCA・推移依存と Linux は I3 で確認する。

```bash
TCA_VERSION="${TCA_VERSION:-1.26.0}"  # 別セルでは実行前に 1.26.2 を設定
ON="$CHECK/on-$TCA_VERSION"
AREA="$CHECK/run-$TCA_VERSION"
ARTIFACT="$CHECK/artifact"
LOCK="$ON/Package.resolved"
copy_root "$ON"
mkdir -p "$ARTIFACT"
{
  printf 'trait=TCA\nTCA_VERSION=%s\n' "$TCA_VERSION"
  uname -sm
  "${SWIFT[@]}" --version
  if [[ $(uname -s) == Darwin ]]; then
    xcodebuild -version
    sw_vers
  else
    cat /etc/os-release
  fi
} 2>&1 | tee "$ARTIFACT/environment.txt"
spm "$AREA" "$ON" package --traits TCA resolve 2>&1 | tee "$ARTIFACT/resolve.log"
cp "$LOCK" "$ARTIFACT/initial-Package.resolved"
spm "$AREA" "$ON" package --traits TCA resolve swift-composable-architecture \
  --version "$TCA_VERSION" 2>&1 | tee "$ARTIFACT/pin-resolve.log"

pin() {
  python3 - "$1" "$TCA_VERSION" <<'PY'
import json
from pathlib import Path
import sys

pins = json.loads(Path(sys.argv[1]).read_text())["pins"]
matched = [pin["state"] for pin in pins if pin["identity"] == "swift-composable-architecture"]
if len(matched) != 1 or matched[0].get("version") != sys.argv[2] or not matched[0].get("revision"):
    raise SystemExit(f"unexpected TCA pin: {matched}")
print(json.dumps(sorted(pins, key=lambda pin: pin["identity"]), indent=2, sort_keys=True))
PY
}

pin "$LOCK" | tee "$ARTIFACT/pins.json"
cp "$LOCK" "$ARTIFACT/Package.resolved"
LOCKED=(--only-use-versions-from-resolved-file --traits TCA)
spm "$AREA" "$ON" build "${LOCKED[@]}" --product StateCheckTCA -v 2>&1 | tee "$ARTIFACT/build.log"
pin "$LOCK" | diff - "$ARTIFACT/pins.json"
spm "$AREA" "$ON" test "${LOCKED[@]}" list > "$ARTIFACT/tests.txt"
spm "$AREA" "$ON" test "${LOCKED[@]}" --skip 'CoreDependencyTests.*packageHasNoExternalDependencies' \
  2>&1 | tee "$ARTIFACT/test.log"
pin "$LOCK" | diff - "$ARTIFACT/pins.json"

REPLAY="$CHECK/replay-$TCA_VERSION"
REPLAY_AREA="$CHECK/replay-run-$TCA_VERSION"
copy_root "$REPLAY"
cp "$ARTIFACT/Package.resolved" "$REPLAY/Package.resolved"
spm "$REPLAY_AREA" "$REPLAY" build "${LOCKED[@]}" --product StateCheckTCA \
  2>&1 | tee "$ARTIFACT/replay.log"
pin "$REPLAY/Package.resolved" | diff - "$ARTIFACT/pins.json"
spm "$REPLAY_AREA" "$REPLAY" test "${LOCKED[@]}" list \
  > "$ARTIFACT/replay-tests.txt" 2> "$ARTIFACT/replay-list.log"
grep -F 'StateCheckTCATests.StoreSmokeTests' "$ARTIFACT/replay-tests.txt"
pin "$REPLAY/Package.resolved" | diff - "$ARTIFACT/pins.json"
```

版指定 resolve が失敗するか指定版の pin が得られない場合は、最初の診断・lockfile を残し、次の代替手順を試す。一時コピー `$EXACT` の `Package.swift` で TCA の版要件だけを `exact:` と `TCA_VERSION` の値に変え、`spm "$CHECK/exact-run-$TCA_VERSION" "$EXACT" package --traits TCA resolve` で lockfile を作る。それを元の `from: "1.26.0"` を持つ新規コピーの `Package.resolved` に移し、上の `pin` 検証以降を別 scratch/cache で実行する。成功条件は配布用 manifest と同じ要件での strict ビルド・テスト・再現。X40 のダミーでは `exact: "1.26.0"` 由来の lockfile を `from:` の新規コピーに移した strict ビルドが終了コード 0 になり、pin と exact 側の `originHash` を保持した。

`pin` は TCA の指定版と revision の存在を検査し、推移依存を含む全 pin を正規化して比較する。`originHash` とバイト差分は診断用に記録する。

同じ設定で再度 `package --traits TCA resolve` と版指定 resolve を実行し、解決ログと全 pin、`originHash` を比較する。無効側も再解決する。別の作業コピーに有効側の lockfile を置き、`package --disable-default-traits resolve` → 全体の `package --traits TCA resolve` → 版指定 resolve を試す。版要件だけを変えた一時コピーでは、旧 lockfile での strict ビルドを先に試し、続けて 2 段階の解決を行う。各段階の lockfile を退避して I3 を記録する。切替実験で pin が残る場合の観測値は、クリーンな無効セルの合格条件とは別に扱う。

macOS の両版で `-v` ログの `*-apple-macosx14.0` を確認する。iOS は同じ版の lockfile を置いた別コピーと scratch で、Xcode 27.2 の Simulator SDK に対して下記を行い、実際の `*-apple-ios17.0-simulator` を記録する（arm64 の例）。これは配置先のビルド確認。最小 OS 上の実行と利用側の Xcode 手順は後続の検証に譲る。

```bash
IOS="$CHECK/ios-$TCA_VERSION"
copy_root "$IOS"
cp "$ARTIFACT/Package.resolved" "$IOS/Package.resolved"
spm "$CHECK/ios-run-$TCA_VERSION" "$IOS" build "${LOCKED[@]}" --product StateCheckTCA \
  --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" --triple arm64-apple-ios17.0-simulator -v \
  2>&1 | tee "$ARTIFACT/ios.log"
```

I1 の manifest は、実際の TCA checkout に `spm <別の領域> <TCA checkout> package -v dump-package` を使い、verbose ログの入力ファイル名と JSON の `toolsVersion` を採取する。`StoreSmokeTests` の検出と合格、除外対象 1 件、import／manifest 検査の合格を各セルのテスト出力から照合する。

## 7. レビューで見ること

- D2.2 / U2.3 と manifest が一致しているか。全 TCA 依存辺と全 import・宣言が trait の内側にあり、Core の外向き依存と既存 product の定義が維持されているか。
- 実ルートに lockfile がある場合も、Core のグラフテスト自身が lockfile なしの作業ルートを作るか。既定ジョブで実行され、有効ジョブでも import と manifest の検査が残るか。
- OS・版ごとに作業コピーとキャッシュが独立しているか。全体解決 → 版固定 → pin 検査 → strict ビルド・テスト → 成果物の流れを追えるか。成立しない Linux セルの具体的な診断とダミー対照があるか。
- `@ObservableState` の fixture と Core の利用が別ファイルにあり、両方に `#if TCA` があるか。同期 smoke は通常の Store と公開 `Reduce` を通り、MainActor 上で送信・再判定・状態読み取りが行われるか。実 TCA の両版の根拠、バグ版と修正版の判定、所有コードの警告 0 をログで確認できるか。
- T00 が PR-P2 の I4 と U2 の差を記録し、後続の Effect や隔離の保証を先取りしていないか。Core 専用利用側の証跡と、Core / Testing の公開 API 差分 0 がそろうか。README と PR-P2 のスパイクの所有境界が守られているか。
