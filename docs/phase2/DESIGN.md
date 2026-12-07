# Phase 2 — TCA アダプター設計

日付 2026-12-06。Task X32・X34・X35、基点 `main` の `c269a73`（旧 `488c38a`）。同日付のユーザー決定（§7.1）、D31 レビューと再確認を反映した。API は設計案。traits のルートビルドの実測は §2.1.1 に記録する。

## 1. スコープ

既存の TCA Feature の State・Action と遷移の実装を再利用する。検査する遷移を `StoreEffect` を返す契約に移し、Phase 1 と同じ `Specification`、`ActionGenerator`、`explore`、`replay` で検査する。試行ごとに通常の `Store` を作り、対応する非同期 Effect が完了した境界で観測する。最初の利用例は、内部応答を持つ小さな TCA Feature のバグ版と修正版。 [CONCEPT §5・§7・§10–12](../../CONCEPT.md) · [Phase 1 の接続条件](../phase1/DESIGN.md#111-phase-2tca-アダプターの受け入れ条件)

### 1.1 受け入れ基準

| 出典・シナリオ | Phase 2 の合格条件 | 確かめ方 |
| --- | --- | --- |
| CONCEPT §11 公開 API での統合 / Phase 1 §11.1 Store と状態観測 | `@ObservableState` の State を `Store.state` で同期に読み、`Store.send` で入力を適用する `TestSystem` が動く。Effect のある送信も本体完了を待たずに戻る | T01、T04 |
| CONCEPT §11 状態依存の外部 Action / §12 内部応答を直接生成しない / Phase 1 §11.1 実例 | State で有効になる `ActionKind` が異なる。内部応答は Effect からだけ届き、探索・再生の外部 Action 列には入らない。正常版で偽陽性が出ない | T03、T10 |
| CONCEPT §11・§12 Plain Swift / TCA で同じ Core API | 共通の仕様と生成器を両アダプターに渡せる。TCA の Effect 応答に入れたバグを検出し、同じ仕様 ID で短縮し、保存した具体トレースを seed なしで再生できる。固定した依存と seed で判定と外部操作列が一致する | T10 |
| Phase 1 §11.1 Effect の対応範囲、開始・終了・キャンセル | §4 の対応表と実挙動が一致する。生成時に個別登録し、本体の終了を確認する。アダプター経由のキャンセル要求を記録する。境界判定の根拠は各 Effect の状態とする | T04、T05、T08、T12 |
| Phase 1 §11.1 購読解除・中継順序・観測不能 / CONCEPT §12 制御外待機 | 購読解除で本体が残り得る経路、順序を変える中継、未対応、帰属不明、長寿命、完了未確認のキャンセルを `notQuiescent` として確認する。最後の観測済み状態を保持し、未観測の状態で仕様を評価しない | T05–T08 |
| Phase 1 §11.1 子 Task の限界と Phase 3 接続 | 生成時登録と本体の入口・出口に計測点がある。子 Task の開始前には見えない経路を文書化し、複数の待機があっても本体実行中に境界を出さない | T04、T07 |
| CONCEPT §12 Core のみ / Phase 1 §11.1 外部の利用側 | trait を指定しない独立パッケージから `StateCheckCore` だけを宣言し、解決・ビルド・実行できる。依存グラフ・pin・チェックアウト・ビルド成果物に TCA が現れない。解決と非依存性はルートでも検査する | T02、T15 |
| Phase 1 §11.1 PR-P2 の結果を事前に読む | 最初の PR の説明に、同期接続の再利用点、I4 の見落とし、キャンセル実測と U2 の扱いを記す | T00 |
| CONCEPT §11 README / §12 並列実行 | 既存 TCA プロジェクトのテストターゲットに導入する例を README からたどれ、同じコードを利用側で実行できる。`body` から契約への移設、`Scope` / `ifLet` / `forEach` / `.merge` / `.cancellable` の扱い、Effect が送る外部 Action と MainActor 隔離の変更を説明し、T11 の移行差分を記録する。既定の並列実行を繰り返し、試行の状態と依存が混ざらない | T11、T12 |

§12 の Phase 1 で完了した一般の Core 条件は既存テストで回帰を確認する。Phase 2 の追加検証は表の TCA 経路に絞る。

### 1.2 範囲外

| 項目 | 送り先 |
| --- | --- |
| 制御 Dependency の保留・再開、仮想時間、成功・失敗・完了順序の選択、`parkedOnControlledWaits` | Phase 3 |
| 非同期イベントを選ぶ探索、イベント付きトレースの照合・再生・縮小、stale response のデモ | Phase 3 |
| 待機元 Task の照合、複数の制御待機・子 Task の追跡、拒否した待機の停止と解放 | Phase 3。Phase 2 は Effect 本体の生成時計測を引き渡す |
| 任意の既存 Store・合成 reducer の無改修計測、長寿命購読を残したままの観測、参照型 State、TestStore テストの自動生成 | 後続の個別検討。既存 reducer の取り込み方式は U2.5 |

## 2. パッケージ・モジュール構成

### 2.1 ルートの manifest

`swift-statecheck` のルート `Package.swift` に SE-0450 の trait `TCA` を追加し、既定の有効 trait は空にする。アダプターの product と module は `StateCheckTCA` とし、Core と同じバージョンで配布する。TCA のパッケージ URL 宣言は常に置き、TCA の product を参照する箇所をすべて `.when(traits: ["TCA"])` で条件付きにする。Core の targets、products、テストの依存方向は Phase 1 のまま。

```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "swift-statecheck",
    // platforms は既存の宣言を使う。
    products: [
        .library(name: "StateCheckCore", targets: ["StateCheckCore"]),
        .library(name: "StateCheckTesting", targets: ["StateCheckTesting"]),
        .library(name: "StateCheckTCA", targets: ["StateCheckTCA"]),
    ],
    traits: [.trait(name: "TCA")],
    dependencies: [
        .package(
            url: "https://github.com/pointfreeco/swift-composable-architecture",
            from: "1.26.0"
        ),
    ],
    targets: [
        // 既存の Core、Testing、fixture、テストなどの宣言は省略。
        .target(name: "StateCheckTCA", dependencies: [
            .target(name: "StateCheckCore", condition: .when(traits: ["TCA"])),
            .product(
                name: "ComposableArchitecture",
                package: "swift-composable-architecture",
                condition: .when(traits: ["TCA"])
            ),
        ]),
        .testTarget(name: "StateCheckTCATests", dependencies: [
            .target(name: "StateCheckTCA", condition: .when(traits: ["TCA"])),
            .target(name: "StateCheckCore", condition: .when(traits: ["TCA"])),
            .target(name: "StateCheckTesting", condition: .when(traits: ["TCA"])),
            .product(
                name: "ComposableArchitecture",
                package: "swift-composable-architecture",
                condition: .when(traits: ["TCA"])
            ),
        ]),
    ],
    swiftLanguageModes: [.v6]
)
```

SwiftPM の product と target は常に manifest に載る。アダプターの全実装と TCA テストの宣言・import を `#if TCA` で囲う。Swift 6.4.2 では trait 無効の `swift build --build-tests` で空のアダプター・テストモジュールが生成され、`swift test` の TCA テストは 0 件になる（§2.1.1、T15）。trait 有効時はアダプターの実装をビルドし、TCA テストを検出・実行する。外部の Core 専用利用側とルートの `swift build --target StateCheckCore` ではアダプター成果物の不在も検査する。

Phase 0 は `file://` の Git fixture で、無効時の fetch・pin・チェックアウト・ビルドの省略（F1、F2、F5）、有効時の解決・ビルド（F3）、無条件依存の解決（F4）、解決不能な URL に対する無効・有効の差（F6、F7）を実測した。実 TCA の HTTPS URL と利用側の枝刈りは T02 で確かめる。 [Phase 0 package traits の F1–F7 と未検証事項](../phase0/package-traits.md)

#### 2.1.1 ルートでの実測（X34）

Xcode 27.2（27B52）、Apple Swift 6.4.2（arm64 macOS）、tools-version 6.2。`/private/tmp/claude-501/s/737580278225/scratchpad/x34` に用意した `off` と `on` は同一内容の独立したルートパッケージ。ルートの `CoreStub`、`AdapterStub`、`AdapterStubTests` と、`../TCAStub` を指す `.package(path:)` だけを使った。既定は空で、Core・TCA 相当の依存辺とテストからアダプターへの依存辺を `.when(traits: ["TCA"])` で囲った。ネットワークは使用していない。

```swift
// Sources/AdapterStub/AdapterStub.swift
#if TCA
import CoreStub
import TCAStub
public let combined = core + "+" + tca
#endif

// Tests/AdapterStubTests/AdapterStubTests.swift
#if TCA
import AdapterStub
import Testing
@Test func traitEnablesAdapter() {
    #expect(combined == "core+tca")
}
#endif
```

以下のコマンドは各ルートで実行した。全コマンドに `--disable-sandbox --scratch-path .build --cache-path .cache --config-path .config --security-path .security` を付けた（Core 単体ビルドは新規の `.build-core-only`）。`TMPDIR` と `CLANG_MODULE_CACHE_PATH` は検証用ディレクトリ内を使った。全て終了コード 0。

| 構成 | コマンド | 実測 |
| --- | --- | --- |
| 無効 | `xcrun swift build --build-tests` | `AdapterStub.swiftmodule` と `AdapterStubTests.swiftmodule` を生成。`TCAStub` の成果物は 0 件 |
| 無効 | `xcrun swift test` | Swift Testing の `Test run with 0 tests in 0 suites passed` |
| 無効 | `xcrun swift package show-dependencies` | `No external dependencies found`。`--disable-default-traits` を付けても同じ。さらに `--format json` を付けると `"traits": []`、`"dependencies": []`（空白を正規化） |
| 無効 | `xcrun swift build --target CoreStub` | 新規 scratch に `CoreStub` のみをビルド。`AdapterStub.swiftmodule` と `TCAStub` の成果物は 0 件 |
| 有効 | `xcrun swift build --build-tests --traits TCA` | `TCAStub.o` と `TCAStub.swiftmodule` を生成 |
| 有効 | `xcrun swift test --traits TCA` | `traitEnablesAdapter()` が通り、Swift Testing の `Test run with 1 test in 0 suites passed` |
| 有効 | `xcrun swift package --traits TCA show-dependencies` | 下記の 1 枝。`--format json` ではルートが `"traits": ["TCA"]`、依存の identity は `tcastub` |

```text
.
└── tcastub</private/tmp/claude-501/s/737580278225/scratchpad/x34/TCAStub@unspecified>(traits: default)
```

版を指定する resolve は別のルート `pin` で、Phase 0 の `Heavy.git`（タグ `1.0.0`）のコピーを `file://` で参照して確認した。同じ共通オプションで、クリーンな状態からの `xcrun swift package --traits TCA resolve heavy --version 1.0.0` は `error: dependency 'heavy' was not found`。`xcrun swift package --traits TCA resolve` で先に全体を解決すると、続く版指定は成功し、`Package.resolved` に `heavy` の `1.0.0` が入った。その lockfile を残して各パスを新規にした `xcrun swift package show-dependencies --format json` を trait 指定なしで実行すると、グラフの `dependencies` は空でも `Heavy.git` の fetch・チェックアウトが発生し、pin は残った。T15 では実 TCA の構成を分けて解決と pin を検査する。

別コピー `skip` に `CoreDependencyTests` と同名のダミースイートを追加し、同じ共通オプションで `xcrun swift test --traits TCA --skip 'CoreDependencyTests.*packageHasNoExternalDependencies'` を実行した。グラフ検査と同名のダミーテストが除外され、import 検査と同名のテストと `traitEnablesAdapter()` の計 2 件が通った。

### 2.2 ツールチェーン、CI、ロックファイル

- **Swift、OS、TCA の対応範囲。** tools-version 6.2 と Swift 6 言語モードを採用する。CI は macOS の Xcode 27.2 / Apple Swift 6.4.2 と Linux の Swift 6.4.2 を基準にする。TCA の配布時の版制約は 1.26.0 以上、2.0.0 未満（U2.3）。動作確認済みは PR-P2 の 1.26.2 のみで、下限の 1.26.0 は PR-TCA0 で確認する。ルートの最低 OS は macOS 14 / iOS 17 / tvOS 17 / watchOS 10 / visionOS 1 とし、アダプターの初回検証対象は macOS 14 / iOS 17 の deployment target。TCA の manifest と両立するかは T01・T11 で確認する。 [Phase 0 の環境](../phase0/SUMMARY.md#環境) · [PR-P2 の解決結果](../phase1/connection-probes.md#解決した版)
- **CI の trait・TCA 版行列。** macOS と Linux のそれぞれで trait 無効（TCA pin なし）、trait 有効・TCA 1.26.0、trait 有効・TCA 1.26.2 の構成を試す。無効ジョブは trait 指定なしで Core ビルド・既存テストを実行する。有効ジョブは各版で `swift build --traits TCA --product StateCheckTCA` と `swift test --traits TCA --skip 'CoreDependencyTests.*packageHasNoExternalDependencies'` を実行する（macOS は `xcrun swift`）。除外するのは次項のグラフ検査 1 件。macOS の有効ジョブは両版とも必須。Linux で実 TCA のコンパイルとテスト検出まで通る構成は有効ジョブを継続する。TCA の Apple プラットフォーム依存などで Linux の有効ビルドが成立しない構成は、版と失敗箇所を記録し、Linux ではダミー依存による trait 有効・無効の回帰と実パッケージの trait 無効ジョブを CI に残す。Xcode 27.2 の `xcrun swift build --help` と `xcrun swift test --help` で `--traits <traits>` を確認済み。将来既定 trait も併用する場合は `--traits defaults,TCA`。
- **Core の検査。** 既存の `CoreDependencyTests.packageHasNoExternalDependencies` は一時領域に scratch・cache・config・security を分けるが、`currentDirectoryURL` は実ルートで、`swift package --disable-sandbox show-dependencies --format json` に trait オプションは渡していない。有効ジョブから起動すると、別の scratch でも実ルートの `Package.resolved` を参照し、異なる trait 構成で解決状態を更新し得る。§2.1.1 のダミーでは有効時の pin を維持したまま fetch が起きた。PR-TCA0 では `CoreDependencyTests.packageHasNoExternalDependencies` 自身が `packageRoot` から manifest と対象ファイルを一時ディレクトリに複製する。作業コピーには `Package.resolved` と既存のビルド状態を持ち込まない。テストは作業コピーのルートを `currentDirectoryURL` に設定し、隔離した各パスの指定と `--disable-sandbox` を維持して、`swift package --disable-sandbox --disable-default-traits show-dependencies --format json`（macOS は `xcrun swift`）の空グラフを検査する。CI では trait 無効ジョブでこの検査の実行を確認する。有効ジョブでも既存のソース import 検査は実行し、禁止対象を `Testing`、`ComposableArchitecture`、`StateCheckTCA` とする。manifest にも Core から TCA への依存辺がないことを検査する。T02 は独立した利用側から確認する。 [現行の CoreDependencyTests](../../Tests/StateCheckCoreTests/CoreDependencyTests.swift)
- **`Package.resolved`。** CI は OS・trait・TCA 版の組み合わせごとに別の作業コピーと scratch/cache を使い、他の構成の lockfile を持ち込まずに解決する。無効ジョブの新規解決では TCA の pin がないことを確認する。有効ジョブはまず `swift package --traits TCA resolve` でグラフを解決し、続けて `swift package --traits TCA resolve swift-composable-architecture --version "$TCA_VERSION"` で行列の版（1.26.0 または 1.26.2）を指定する。`Package.resolved` の TCA pin が指定版と一致することを確かめ、ビルド・テストは `--only-use-versions-from-resolved-file` を付けて実行する（macOS は `xcrun swift`）。生成された lockfile は構成ごとの CI 成果物として trait 指定・TCA 版・ツールチェーンと一緒に保存し、推移依存まで揃えて再現する。T15 で再解決、lockfile を使った再ビルド、manifest 由来の `originHash` が変わる場合と trait 切替時の pin の増減を検査する。

#### 2.2.1 TCA 1.26.0 と 1.26.2 のローカル比較（X35）

`/private/tmp/claude-501/s/737580278225/scratchpad/build-p2/checkouts/swift-composable-architecture` のローカルタグ 1.26.0（`e2fa1df6cd9eec6fa6314aa20513e47da576f24e`）と 1.26.2（`377da4061db10d26337a71bb279c506bb951f50f`）をネットワークなしで比較した。X37 で同じチェックアウトから以下を実行し、比較結果を再確認した。

```sh
cd /private/tmp/claude-501/s/737580278225/scratchpad/build-p2/checkouts/swift-composable-architecture
export GIT_NO_LAZY_FETCH=1
git rev-parse '1.26.0^{commit}' '1.26.2^{commit}'
git --no-pager diff --no-ext-diff --no-textconv --exit-code 1.26.0 1.26.2 -- \
  Sources/ComposableArchitecture/Effect.swift \
  Sources/ComposableArchitecture/Effects/ \
  Sources/ComposableArchitecture/Store.swift \
  Sources/ComposableArchitecture/Reducer/Reducers/Reduce.swift \
  Sources/ComposableArchitecture/Observation/
git --no-pager diff --no-ext-diff --no-textconv 1.26.0 1.26.2 -- \
  Package.swift Package@swift-6.1.swift
git grep -n -A 6 'platforms:' 1.26.0 1.26.2 -- Package.swift Package@swift-6.1.swift
git show 1.26.2:Sources/ComposableArchitecture/Effects/Cancellation.swift | sed -n '100,121p'
git show 1.26.2:Sources/ComposableArchitecture/Effects/Publisher.swift | sed -n '1,25p'
```

- **Effect と Store。** `Effect.swift`、`Effects/`、`Store.swift`、`Reducer/Reducers/Reduce.swift`、`Observation/` の実装に差分はなかった。両版の `Effects/Cancellation.swift:106` の `.cancel(id:)` は `.publisher { … }` 内で ID を取り消し、`Effects/Publisher.swift:8` の `.publisher` はそのクロージャを同期評価するため、取消は Effect の生成時に起きる。`.cancellable(id:)` と `cancelInFlight` の実装も同一。1.26.0 での実行時の取消・配送・本体終了と、推移依存を含む挙動の同等性は未検証。
- **manifest と issue 報告。** 1.26.0 の `Package.swift` は tools-version 6.1 で `IssueReporting` を `xctest-dynamic-overlay`（1.3.0 以上）から参照する。1.26.2 の `Package.swift` は tools-version 6.4 で `swift-issue-reporting`（2.1.0 以上）を参照し、追加された `Package@swift-6.1.swift` は `xctest-dynamic-overlay`（1.13.0 以上）を参照する。3 つの manifest が明示する最低 OS はいずれも iOS 16 / macOS 13 / tvOS 16 / watchOS 9。T01 で実際に選ばれる manifest、T15 でルートの pin、T14 で reporter による issue 捕捉を確認する。

### 2.3 利用側の宣言と Xcode

既存の SwiftPM 利用側で `StateCheckTCA` を使う依存宣言の例。`stateCheckVersion` はアダプターを含む `swift-statecheck` 自体の公開バージョンを指す。`traits:` を記述する利用側 manifest は tools-version 6.1 以上、依存先のルート manifest を読むツールチェーンは Swift 6.2 以上が必要。対応を検証するツールチェーンは §2.2 に記す。

```swift
.package(
    url: "https://github.com/yuta24/swift-statecheck.git",
    from: stateCheckVersion,
    traits: [.defaults, "TCA"]
)
```

利用側のテストターゲットで `.product(name: "StateCheckTCA", package: "swift-statecheck")` を宣言し、`StateCheckCore` や `StateCheckTesting` も直接 import する場合は各 product を宣言する。`traits:` は指定した集合を使うため、`.defaults` も含めて将来追加される既定 trait を維持する。Core 専用利用側は `traits:` を省略し、`StateCheckCore` だけを選ぶ。TCA trait の有効化は依存宣言で行う。README に tools-version の前提と opt-in 手順を載せ、指定忘れで API を参照したときの診断を T02 で記録する。TCA の URL と要求する版を利用可能に保つ運用は配布側が持つ。Core 専用でも、将来 Core が追加する依存は通常どおり解決される。 [Phase 0 の traits 方式の固有コスト](../phase0/package-traits.md#設計上の推奨)

Xcode GUI からの直接追加で trait を設定する方法と、同じプロジェクトを `xcodebuild` で解決・ビルド・テストしたときの継承は未検証。Xcode 27.2 の `xcodebuild -help` に trait 専用オプションの記載は見当たらない。PR-TCA3 の T13 は利用側で直接追加と `Package.swift` による宣言を検証し、成功した手順と制約を README に載せる。ルートパッケージの検証手順は macOS の `xcrun swift`（§2.2）を README に載せる。ルートを Xcode で直接開いた場合の既定動作と `xcodebuild test` は未検証。

## 3. 公開 API 案

### 3.1 Store と入力

`StoreSystem<State, Action>` は `TestSystem` に適合する `@MainActor` の公開 `final class`。型制約は `State: ObservableState` と `Action: Sendable`。利用側は State に `@ObservableState` を付け、スナップショットと可変参照を共有しない値セマンティクスを保つ。State の `Sendable` は要求しない。同期の `.send` が保持する Action と、actor をまたぐ閉包の捕捉値には Swift の送信可能性の規則が適用される。 [PR-TCA1 §3.3・§4](cards/PR-TCA1.md#33-両版でコンパイルする-isolation-の形)

`StoreSystem` の初期化子は `initialState`、`isExternalAction: @MainActor (Action) -> Bool`、`configureDependencies: @MainActor (inout DependencyValues, StoreDependencyScope) -> Void`、非隔離の `reduce: (inout State, Action) -> StoreEffect<Action>` を受け取る。内部で TCA の `Reduce` と `Store(initialState:reducer:withDependencies:)` を使い、ルート Store を所有する。試行の reducer は同期に呼び出される実 Store の経路で、入口の配送ゲートと生成時登録を内部の `MainActor.assumeIsolated` で扱う。共有遷移は橋の外で評価し、変換の橋には `Sendable` な `StoreEffect` を渡す。Dependency 設定は各キーに試行専用ラッパーを注入し、Store 生成時に `withDependencies:` に渡す。試行内で作った実体とゲートだけを捕捉する。 [PR-TCA1 §3.3](cards/PR-TCA1.md#33-両版でコンパイルする-isolation-の形) · [Phase 0 の Dependency 注入実測](../phase0/tca.md#23-6-つの調査項目実行時の実測)

既存 Feature は U2.5 (c) に従い、まず公開 API の型付き契約へ移行する。State と Action を再利用し、`body` にある検査対象の遷移と非同期処理を製品・テストで共有できる実装に移す。試行ではアダプターが組み立てた reducer が `reduce:` を呼ぶ。テストターゲットだけに product を導入する例では、Feature 自身のコマンド型を製品側で `Effect`、テスト側で `StoreEffect` に変換する。Feature のターゲットにも `StateCheckTCA` を導入できる場合は、非隔離の共有遷移が直接 `StoreEffect` を返し、製品側を `Reduce { state, action in transition(&state, action).asEffect() }` と書ける。合成を使う Feature は対象の分岐を移行し、未対応の形は §4 に従う。

ルート README には §4 の未対応形（`Scope` / `ifLet` / `forEach` / `.merge` / `.cancellable`）と移行時の扱いを載せる。README から案内する `docs/phase2/` の移行ガイド（U2.4）では、`asEffect()` を使うと製品側でも本体の同期区間が MainActor を占有すること、重い同期処理は別 actor などで実行する async 依存へ移すことを説明する。Effect が外部 Action を送る既存 Feature では、内部応答用の Action に分けて遷移を共有する。試行中に Effect が外部 Action を送ると配送を拒否し、観測不能になる（§3.2）。T11 で両方の変更箇所を記録する。

- **外部入力**。利用側は `ActionKind` を固定順で列挙し、`isEnabled` と `generate` で観測済み State に依存させる。例えば在庫があるときだけ `.addTapped` を生成し、`.saveResponse` は列挙から外す。具体トレース再生は生成器を通らないため、`StoreSystem.send` でも外部 Action 述語を検査し、外部として宣言されていない入力は Store への配送前に型付きエラーを投げる。現行 Core の `invalidTrace` には該当コードがないため、`systemError(phase: .send)` として `notQuiescent` より優先して報告される。再生ではエラー型名で外部 Action に関する契約違反と分かるようにする。エラー自体は「外部 Action として宣言されていない Action が入力に含まれる」という説明を持ち、`includeErrorDescriptions` を有効にした探索では報告にも含める。TCA 内の応答はネイティブの Effect 経由で reducer に届く。 [Core の理由コード](../../Sources/StateCheckCore/Replay/InvalidTraceReason.swift) · [判定の優先順位](../../Sources/StateCheckCore/Exploration/Results.swift)
- **送信**。ルートへの入力を同期適用して `StoreTask` を試行内に保持する。非同期本体を待つのは境界の処理に委ねる。試行側の Store を外へ公開せず、外部からの送信・破棄・キャンセルの入口を閉じる。
- **観測**。`snapshot()` は `Store.state` を同期に読み、`currentBoundary()` はその時点の追跡状態から計算する。どちらも MainActor 上の同期メソッドで、Core は再判定からスナップショット、仕様評価までを `await` を挟まずに行う。これにより同じ境界を評価する（Phase 1 D7）。

同期送信・読み取り・Dependency の上書きはスパイクで確認した。型付きの戻り値と製品側との共用は T11 で両版を検証した。 [PR-P2 の結果と申し送り](../phase1/connection-probes.md#phase-2-への申し送り) · [T11 の移行試作](../../Spikes/Phase2T11Migration/README.md) · [Phase 1 の API と境界](../phase1/DESIGN.md#31-testsystem)

### 3.2 Effect の生成時計測と観測不能

`StoreEffect<Action: Sendable>` は生成方法を保持する非隔離の `Sendable` な値型。生成口は `.none`、`.send(action)`、`.run(operation:)`、`.unobserved(_:makeEffect:)`。`.run` の本体は PR-P2 と同様に `@MainActor @Sendable` の非 throwing な async クロージャとし、失敗を状態に反映する場合は本体で処理して内部 Action を送る。操作には、ルート Store へ同期配送する制限付きの送信口を渡す。`.unobserved` は未対応の形を宣言する。非隔離の `@Sendable () -> Effect<Action>` である `makeEffect` は製品側の `asEffect()` でだけ評価する。探索では理由を同期記録し、TCA へは `.none` を返す。型付きの戻り値で I4 の plain `.run` の登録漏れを防ぎ、明示的な未対応形は観測予算切れで観測不能として報告する。

試行は生成時登録と配送ゲートの検査を MainActor の同期区間で行い、送信も本体と同じ MainActor 上で扱う。製品側の `nonisolated` な `asEffect()` は、TCA ネイティブの `@Sendable` な async operation から同じ `@MainActor @Sendable` の本体を `await` する形に変換する。製品側でも本体の各同期区間が MainActor を占有するため、負荷の大きい処理は別 actor などで実行する async 依存へ切り出す。既存の `.run` が別の実行隔離や actor 間の順序を前提とする場合、移行時に動作を確認する。本体の隔離を独立に選ぶ経路は §3.1 のコマンドからの個別変換で、製品と試行の実行順・隔離の同等性を確認するコストが加わる。T04 で TCA のシグネチャと共有本体の隔離、T11 で移行差分を確認し、複数 Effect の交差は Phase 3 で扱う。 [PR-P2 の EffectTracker](../../Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/EffectTracker.swift#L90)

| 時点 | アダプターの動作 |
| --- | --- |
| reducer が `.run` を返す | ネイティブ `.run` を作るときに試行内で一意の ID を同期登録する。TCA の Task が起動する前も未完了として扱う |
| 本体が起動して Action を送る | 本体の入口を記録し、試行と Effect ID に結び付いた送信口を渡す。MainActor 上で試行の配送が開いており、送信元 ID が有効・実行中でキャンセル要求前であり、`isExternalAction(action)` が偽の場合にだけ、中継バッファなしで TCA の `Send` に渡す。閉鎖・取消後の配送は破棄する。配送が開いている間に型付き `.run` や同期 `.send(action)` が外部 Action を出そうとした場合は拒否し、`externalActionFromEffect` を記録して観測不能にする。ルート reducer の入口では全体の配送ゲートを再検査し、通過した応答が起動する Effect に新しい ID を付ける |
| 本体が戻る | 本体全体を囲む `defer` で終了を一度だけ記録し、送信口を無効化する。終了までに送った応答とその後続 Effect は TCA の reducer 経路で適用・登録される |
| 帰属・観測に失敗する | `.unobserved` の宣言、`externalActionFromEffect`、配送が開いている間の無効な所有者・終了済み送信口の使用などを検出したら、最初の診断を試行に保持し、追加の配送を閉じる。終了済み送信口からの外部 Action では、送信元の検査が優先され、この送信の診断は `invalidEffectSender` になる。後から完了件数がそろっても観測可能へ遷移させない |
| 配送を閉じる | 閉鎖には明示の理由を渡し、最初の理由を試行内の診断に保持する。診断が入ると配送ゲートは閉じる |
| 境界を待つ | 予算切れが未確定で、配送ゲートが開き、未完了 ID がない場合に `.quiescent`。予算切れを確定済みなら同じ理由を返す。それ以外は登録・終了等のイベントかキャンセル・時間予算の通知を待つ。待機登録と状態検査を直列化し、各待機を一度だけ解放する。予算は `ContinuousClock` で測り、途中の通知で期限を延ばさない |

**観測不能の結果。** 現行 Core の `TrialRunner.observe` は `awaitBoundary` から戻ると `currentBoundary()` を再確認する。再判定でも `.notQuiescent` なら、まず現在値、次に待機から返った通知のうち、`isTimingDependent` が真（コード `observationBudgetExceeded`）または `observerCancelled` の理由を採って即時終端する。探索 Task の取消と `observerCancelled` が重なった場合は探索の中断になる。独自コードは現行の終端判定に採用されず、予算切れまでに該当する通知がなければ、Core 自身が `detail` なしの `observationBudgetExceeded` を作る。 [Core の境界判定](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L365) · [実時間依存の定義](../../Sources/StateCheckCore/System/TestSystem.swift#L141)

U2.6 (a) ではアダプターが実際の予算終了時（予算ゼロならその場）に、`NotQuiescentReason(code: .observationBudgetExceeded, detail: …)` を `awaitBoundary` の通知として返し、続く `currentBoundary()` の再判定でも同じ理由を返す。`detail` に `unsupportedEffect`、`unattributedEffect`、`externalActionFromEffect`、`longLivedEffect`、`cancellationUnconfirmed` などの該当理由と未終了 ID を記録する。確定前に探索 Task の取消を受けた場合は Core の中断判定に委ねる。結果は実時間依存と分類され、メモリ上の `detail` で理由を区別できる。`includeFreeText` を上書きしない場合、`.full` の保存結果には `detail` が入り、`.redacted` の保存結果では `detail` が省かれて理由コードは `observationBudgetExceeded` のみになる。 [保存時の理由整形](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L24) · [出力ポリシー](../../Sources/StateCheckCore/Output/OutputPolicy.swift#L41)

現行 `explore` が次の試行に進むのは `.passed` の場合。最初の `.notQuiescent` で探索を終了し、その判定が最終 `verdict` に残る。選択列がある場合は `inconclusive` に最後の観測済み状態と試行情報も残る。U2.6 (a) で失敗した境界が待つ観測予算は既定で 2 秒。終了時の隔離確認は別に暫定最大 2 秒で、それ以前の正常な境界もそれぞれ観測予算を使い得る。導入時は既知の未対応 Effect を短い予算またはゼロで切り分け、通常検査では対応する非同期本体に必要な時間を確保する。 [探索の集約](../../Sources/StateCheckCore/Exploration/Exploration.swift#L126)

PR-P2 から生成時の登録、本体の終了通知、イベントで起こす待機、Store の同期読み取り、`StoreTask` の保持を引き継ぐ。Phase 2 のアダプターは、ID ごとの状態、型付きの生成口、送信口での一律の遮断、隔離手順を持つ。アダプターは各本体からの終了通知を完了の証拠に使う。終了マーカー、制御待機件数、yield、固定 sleep による近似は使わない。Core が観測境界を再判定するための `Task.yield()` は現行どおり。

**Phase 3 への接続。** ID を発行する生成点と、本体の入口・出口、配送の計測点を残す。対応本体は直接 await する逐次処理に限り、状態や依存に影響する別 Task・購読・コールバックを本体の外へ逃がさない契約とする。実行開始前の子 Task は計測できず、TaskLocal は継承されるため Task 同一性の証明には使えない。Phase 3 が制御待機を追加する際は、Effect ID と実 Task の照合、待機トークン、再開前の走行中への遷移を別途実装・検証する。現案は既存の公開 Core API と v1 ワイヤで接続できる。 [PR-P2 の EffectTracker](../../Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/EffectTracker.swift) · [Phase 0 の TaskLocal 実測](../phase0/tca-tasklocal.md) · [観測境界の検証](../phase0/quiescence.md) · [現行 Core の再判定](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L362)

### 3.3 試行の終了とキャンセル

1. `makeSystem` の呼び出しごとに Store、追跡状態、依存の実体と試行専用の配送・依存ゲートを作る。`StoreDependencyScope.wrap` と `wrapAsync` は入口でゲートを検査し、`wrapAsync` は結果を返す前にも検査する。閉鎖後は `StoreDependencyError.trialClosed` を投げる。既に始まった操作は、`await` から復帰して書き込みやコールバックを行う前に `checkOpen()` を呼ぶ。依存のコピーは同じ閉鎖状態を共有する。隔離の宣言には `declareNoDependencies()`、`declareAllDependenciesWrapped()`、`markIsolationUnconfirmed(reason:)` を使う。隔離判定は利用者の宣言を根拠とするため、包み忘れは自動検出できない。
2. `tearDown` は Core から各試行・縮小候補につき一度。MainActor の同期区間で入力と Effect の配送を閉じ、依存を切り離し、その後、未完了 ID にキャンセル要求を記録してから保持した `StoreTask.cancel()` を呼ぶ。Store の破棄もこの順序の後に行う。PR-P2 I3 は起動前のキャンセル後も本体が起動し、利用者のゲートに到達して終了する `start/arrival/end: 1/1/1` を 3 回観測した。アダプターの送信口とルート reducer のゲートで応答を破棄し、本体の終了は記録する。本体から試行外へ副作用が出るかは手順 1 の依存遮断と利用側の協力契約に依存する。 [PR-P2 I3](../phase1/connection-probes.md#調査i1i6)
3. 遮断・キャンセル後は、探索 Task の取消と独立した上限付きの確認（暫定 2 秒）で終了通知を受け取る。全登録の本体終了と依存の隔離を確認でき、隔離判定までに本体の寿命を超えた送信口の使用が記録されていなければ `.isolated`。隔離を確認できなければ `.notConfirmed` を返し、該当する理由を本体の未終了（`effectBodiesUnfinished`）、送信口の使用（`effectSenderOutlivedBody`）、依存（`dependencyOutsideGate` または `dependenciesUndeclared`）の順に記録する。本体の寿命を超えた送信口の使用は配送が閉じた後も記録し、最初の境界診断は保持する。`StoreTask.cancel()`、`finish()` の復帰、購読解除を本体終了の証拠に使わない。配送を閉じた後の `send` は `.deliveryClosed`、Store 解放後の `snapshot()` は `.tornDown` を投げる。手と手の間の診断で配送が閉じた場合も `.deliveryClosed` を投げる。通常の `explore { StoreSystem(...) }` では、観測から次の `send` まで中断点がないため、この区間に診断は入らない。
4. Effect の取消完了を証明できない経路（例として購読解除で本体が見えなくなるもの）は、探索の入口で `.unobserved` に分類し、観測不能の理由を記録する。追跡済みの本体が観測予算を超えて残る場合、Core はまず `notQuiescent` を確定し、その後 `tearDown` を呼ぶ。取り消しても本体が戻らなければ、確認失敗を `IsolationReport.notConfirmed` に残す。Core は次の試行・候補を開始しない。`notQuiescent` や既に得た違反は維持され、`passed` / `incomplete` は Core の規則で `incomplete(isolationNotConfirmed)` になる。取消要求の記録だけでは未完了 ID を除去できない。

**U2 (b) の送信経路。** TCA の `Store.send` は非 throwing。アダプターの `send` は同期適用の前と、適用後に `StoreTask` を保存した直後に `Task.checkCancellation()` を呼ぶ。探索タスクの取消は素の `CancellationError` として伝え、実行済みの減算・応答等を巻き戻さない。Core は Action の `send` がこの例外を投げ、catch 時点で `Task.isCancelled` が真なら、`TrialEnd(.cancelled, interruptedOperation: .send(stepIndex: …), …)` とし、隔離確認済みなら `incomplete(cancelled)` を返す。送信として記録された手と最後に観測した境界の手数は区別する。Effect 自身の Dependency が返すキャンセルは本体内で扱う。包んだエラー、取消フラグのない `CancellationError`、SPI イベントのエラーには既存の Core 規則が適用される。 [Phase 1 §3.4・§10.1](../phase1/DESIGN.md) · [U2 レビュー](../phase1/U2-review.md) · [PR-P2 の StoreSystem](../../Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/StoreSystem.swift)

## 4. 対応する Effect

初回の非同期サポートは生成時に追跡できる有限の `.run` に限る（U2.2）。「観測不能として報告」の行は §3.2 の生成口・観測・終了手順を通る。「未対応」の形を扱う分岐は `.unobserved` で明示する。

| 形 | Phase 2 | 境界・制約 |
| --- | --- | --- |
| `.none`、型付きの `.send(action)` | 対応 | 同期のネイティブ経路。内部応答の reducer まで処理された値を確認する。直後の外部 Action との順序もネイティブと比較する |
| 生成時に登録した単一の有限な `.run`、直接 await、応答が次の対応 Effect を起動する場合 | 対応 | ID ごとの本体終了まで観測を待つ。試行終了時はアダプターが `StoreTask` を通じて取り消す |
| 追跡付き `.run` の制御外待機、明示された長寿命の購読・タイマー | 観測不能として報告 | 前者は予算切れまで未完了。後者は `.unobserved(.longLivedEffect, …)` で起動前に診断する。購読中の静止判定は Phase 3 の検討事項 |
| plain `.run` / Combine publisher、`_EffectPublisher` による再購読、`AsyncStream` による Action 中継、既知の帰属不明 | 観測不能として報告 | `.unobserved` で拒否するか、協力経路で判明した帰属不明を記録する。Phase 0 では購読解除後に両ラップの `finish()` が本体より先に戻り、購読スコープ外の Publisher コールバックでは後続 Effect に ID が届かなかった。同期送信二つと直後の外部送信はネイティブで `1 → 2 → 外部`、`AsyncStream` 中継で `外部 → 1 → 2` |
| 終了の証拠を欠くキャンセル（購読解除、起動未確認、協力しない本体） | 観測不能として報告 | キャンセル要求と本体終了は別イベント。観測予算切れで `notQuiescent`、終了時に隔離の証拠もなければ `.notConfirmed` |
| `.merge` / `.concatenate` の自動取り込み、TCA ネイティブの `.cancellable(id:)` / `.cancel(id:)` / `cancelInFlight`、外部キャンセル | 未対応 | 逐次の作業は 1 つの協力的な本体で直接 await できる。複数枝と ID キャンセルには登録・起動・join、スコープと取消通知の対応付けが要る。TCA 1.26.0 と 1.26.2 の `.cancel(id:)` はソース上、Effect を生成した時点で取消を実行する（§2.2.1）。`.unobserved` の raw Effect は Action 処理中に製品側の `makeEffect` で生成する。キャッシュ済み Effect は生成時の取消を前倒しするため対象外 |
| `Task.detached`、逃げたコールバック、未登録の子 Task、未移行の `Scope` / `ifLet` / `forEach` | 未対応 | すべてを実行時に検出できる保証はない。協力契約に反する形が分かる分岐は明示的に観測不能とする。Phase 3 では Task の照合と計測点を別途検証する |

Phase 0 で TaskLocal 伝播が成立した経路（単一 `.run`、後続 Effect、合成、ID キャンセル）は、所有者や完了の証明とは区別する。 [Phase 0 の TaskLocal 実測](../phase0/tca-tasklocal.md#公開-api-での実行帰属意味の保存) · [PR-P2 I3・I4・I6](../phase1/connection-probes.md#調査i1i6)

## 5. テスト計画

| ID | 内容・合格条件 | 担当 PR |
| --- | --- | --- |
| T00 | レビューで PR-P2 の先行実証、I4、U2 の差を照合する。PR の説明に根拠と再利用点がそろう | PR-TCA0 |
| T01 | trait 有効時のテスト内部に仮の `TestSystem` を置く。`@testable` で参照する内部型かテスト専用型を使い、副作用なしの Feature を `Store` / `Reduce` で同期送信・読み取りし、Core の探索で一手の違反と修正版の通過を観測する。下限の 1.26.0 と確認済みの 1.26.2 の両方で同期 smoke を実行し、pin・revision、実際に選ばれた TCA manifest と tools-version、配置先、`Reduce` の公開・非推奨状況のソース位置を版ごとに記録する | PR-TCA0 |
| T02 | tools-version 6.1 以上で二つの独立した利用側を用意する。既定側は trait 指定を省略し `StateCheckCore` のみを import、有効側は `traits: [.defaults, "TCA"]` で `StateCheckTCA` の API を使う。作業ツリーの同じスナップショットを一時領域の bare Git fixture と、検証用の一時 GitHub リポジトリに置き、それぞれの検証用タグを `file://` と HTTPS で参照する。両方でクリーンな状態から解決ログ・依存グラフ・pin・チェックアウト・ビルド成果物を比較し、Core 側は解決・実行に成功して TCA とアダプターの成果物がなく、有効側は TCA を解決・ビルドしてアダプターを呼べることを確認する。trait を省略したまま TCA API を呼ぶ負例の診断も記録する | PR-TCA3 |
| T03 | State で有効な外部 Action と payload 候補が変わる fixture。外部送信と reducer 到達を比較し、内部応答は Effect から到達し、生成された種類や具体トレースに現れないことを確認する。内部応答を唯一の手として入れた具体トレースは `systemError`、`phase == .send`、`stepIndex == 0`、`sentStepCount == 1`、`observedStepCount == 0`、Store への実配送 0 件。外部 Action の契約違反を示すエラー型名を確認し、別途、外部扱いでない Action を生成した探索で `includeErrorDescriptions` を有効にして説明文を検査する | PR-TCA2 |
| T04 | ゲート付き `.run` で送信直後の登録、完了前の `notQuiescent`、内部応答からの新規登録、全終了後のスナップショットを検査する。通知後の再判定で観測不能なら仕様評価を行わない。同期 `.send` と直後の外部入力の順をネイティブ Store と比較する。配送を閉じて Store を保持した検査区間で遅延応答を解放し、`snapshot()` が閉鎖前の値から進まないことを確認する。`Effect.run` の型と `asEffect()` の共有本体の actor 隔離も確認する | PR-TCA1 |
| T05 | PR-P2 I4 を回帰化する。raw Effect を戻り値に混ぜる負例はコンパイルに失敗する。明示 `.unobserved` の plain `.run`、実行を継続し得る Publisher、`AsyncStream` 中継は起動しない。U2.6 (a) ではメモリ上と `OutputPolicy(mode: .full)` の保存結果で `code == .observationBudgetExceeded` と `detail` 内の診断を確認する。未終了 ID を用意した対照では `detail` にその ID が残る。`OutputPolicy(mode: .redacted)` では `detail` を省き、理由コードは `observationBudgetExceeded` のみ。Phase 0 の対照で購読解除が本体終了に先行し、中継が順序を変えることを確認する | PR-TCA1 |
| T06 | 宣言済みの長寿命購読と、追跡済み本体が制御外ゲートに残るケースを検査する。予算ゼロで `notQuiescent` になり、仕様の呼び出しと最後の観測済み手数は境界の手前で止まる。観測タイマーの内部テストでは予算が残る間の通知と予算切れを区別する | PR-TCA1 |
| T07 | 帰属不明の宣言と、協力経路での無効な送信口を、別の診断として検査する。同期 `.send` と `.run` から外部 Action を送る負例はそれぞれ reducer に届かず、観測不能の `detail` に `externalActionFromEffect` が残る（U2.6 (a)）。複数待機の件数が実行中の ID 数と一致しても観測できないことを確認し、計測点と開始前の子 Task の限界をレビューする | PR-TCA1 |
| T08 | TCA 1.26.0 と 1.26.2 でゲートにより起動前・起動後のキャンセルを同期し、配送停止 → 依存切断 → 取消記録 → 取消要求の順序を検査する。I3 の対照では、取消後に本体が利用者の処理へ入って依存ラッパーを 1 回呼ぶ経路を確認する。依存の実体は呼ばれず、応答は破棄され、本体終了は一度記録される。版による起動の差があれば記録する。終了保留の対照は `notQuiescent` と `.notConfirmed` を確認する。依存がゲート外に残り得る負例も置き、違反の境界で隔離未確認なら縮小が始まらないことを検査する。保留は後始末で解放する。使用するラッパーの型と遮断・隔離の判定方法を PR 説明で確定する | PR-TCA1 |
| T09 | 実 Store の同期 reducer が呼ぶテスト依存で探索 Task のハンドルを `cancel()` し、送信後のチェックから素の `CancellationError` を返す。探索・具体トレース再生で取消と最後の観測済み手数、`TrialEnd`、一度の tearDown を確認する。事前取消、別のエラー、待機中の取消も対照とする。既存の Core `SendCancellationTests` を回帰実行する | PR-TCA2 |
| T10 | 同一の値型・仕様・生成器の Plain Swift と Store で、正常版の通過と意図した違反を検査する。TCA 版で Effect 応答の契約違反を検出し、同じ ID で短縮、保存した具体トレースを seed なしで再生する。固定の依存・seed で選択列と判定を比較する | PR-TCA2 |
| T11 | 公開 API の確定前に、小さな既存 Feature を公開 API の型付き契約へ移行する試作を作り、移行差分と製品側の MainActor 隔離への影響から既存 reducer を包む経路（U2.5 (b)）を再評価する。移行ガイドの例と同じコードを既存 TCA プロジェクト相当のテストターゲットでコンパイルし、修正版は `expectNoViolations`、バグ版は `expectViolation` を実行する。`body` から移した箇所、合成・ID 取消の扱い、Effect の外部 Action を内部応答に移した差分、製品側の本体の実行隔離の変更と別 actor に移した処理があればその内容を記録する。macOS 14 / iOS 17 の配置先でビルドし、実行したホスト・シミュレータ OS、TCA の版、ほかの platform の検証範囲を記録する | PR-TCA1 で移行試作、PR-TCA3 で受け入れ |
| T12 | 同じプロセスで別の試行・テストが並行し異なる依存を使っても混ざらない。既定並列で 10 回実行し、待機通知・配送・tearDown の回帰を見る。利用可能な環境では TSan も実行する。プロセス共通 executor 設定は変更しない | PR-TCA2 |
| T13 | Xcode 27.2 の最小 `.xcodeproj` / scheme で、GUI から URL 依存を直接追加し trait を指定できるか、Core 専用と opt-in を比較する。同じ設定で `xcodebuild -resolvePackageDependencies` と `xcodebuild test` を構成ごとに `-clonedSourcePackagesDirPath` と DerivedData を分けて実行し、TCA pin とアダプターのビルド・テストを確認する。直接指定ができない場合は、依存宣言に `traits:` を持つ SwiftPM 利用側を Xcode で開く経路も試す。成功した手順と再現できた制約を記録する | PR-TCA3 |
| T14 | §7 D2.5 に従い、TCA テストターゲットの trait 条件付き `IssueReporting` 依存を宣言し、TCA 1.26.0 と 1.26.2 の構成で `withIssueReporters` が Store の使う報告経路を捕捉できることを確認する。通常の `Store` で本体が残ったままのキャンセルと deinit を T08 より先に試し、issue が出る場合は発生した操作を記録して D2.5 に従う | PR-TCA1 |
| T15 | macOS・Linux のルートで §2.2 の trait・TCA 版行列を実行する。無効側では Core のグラフ検査が自身で作った `Package.resolved` のない一時コピーをルートにして実行され、依存グラフが空で TCA pin がなく、Core 単体ビルドにアダプター成果物がなく、全体ビルドで空のアダプター・テストモジュールを生成し、TCA テストは 0 件であることを確認する。有効側はグラフ検査 1 件だけを除外し、全体解決に続く版指定の解決後と、ビルド・テスト後に TCA pin が行列の 1.26.0 または 1.26.2 と一致し、対象環境で TCA テストを検出・実行できることを確認する。各構成を再解決し、有効構成ごとの lockfile と同じ設定で `--only-use-versions-from-resolved-file` のビルドを試す。別のコピーで trait の有効→無効→有効の切替と、同じ pin を許容する依存要件の変更を試し、各段階の `originHash`・pin の増減・再解決の要否を記録する | PR-TCA0 |

T05・T06 の探索は `runs: 1, seed: 0, maxSteps: 1`、問題の Effect を起動する Action を唯一の選択肢とする。U2.6 (a) に従い、最終 `verdict == .notQuiescent` の理由コード `observationBudgetExceeded`、`isTimingDependent == true`、`inconclusive` の最後の観測済み状態と選択列を確認する。

テストの順序はゲートとイベント通知で固定する。時間は観測・隔離予算の検査に使い、通常の進行に固定 sleep を挟まない。T05 の旧方式対照はテストターゲット内に置ける。製品ターゲットのアンダースコア付き API への依存判断は U2.5 を適用する。

## 6. PR 分割

| PR | 範囲 | 依存 | 成果物と受け入れ | 規模 |
| --- | --- | --- | --- | --- |
| PR-TCA0 | ルート manifest、trait CI、同期 smoke | — | `TCA` の条件付き依存とテスト配置、`CoreDependencyTests` 自身が `Package.resolved` を含まない一時コピーを作成し、そのルートで `show-dependencies` を実行する変更と CI の実行対象の変更、Core の import・manifest 検査。TCA 1.26.0 と 1.26.2 の CI、構成ごとの lockfile 検査、両版での同期 Store 接続。T00、T01、T15 | M |
| PR-TCA1 | 型付き Effect、境界と終了契約 | PR-TCA0 | T14 の runtime issue 検証と T11 の移行差分・製品側の MainActor 隔離への影響を先に記録し、U2.5 (b) を再評価する。U2.2・U2.5・U2.6 の決定に沿って `StoreSystem`、`StoreEffect`、ラッパー契約と境界・配送・隔離を確定する。T04–T08 | M |
| PR-TCA2 | 外部入力と Core 統合の受け入れ | PR-TCA1 | 状態依存の fixture、外部述語と U2 の対照、同じ探索・縮小・具体トレース再生と既定並列の回帰。T03、T09、T10、T12 | M |
| PR-TCA3 | README と利用側の導入 | PR-TCA2 | ルート README に §4 の未対応形と移行時の扱いを載せ、同じリポジトリの導入ガイドと実行例へ案内する。外部利用側の local Git / HTTPS、Xcode GUI・`xcodebuild`、移行差分、対応版・OS、診断の読み方を記録する。T02、T11、T13 | M |

PR-TCA0 は manifest・CI と同期接続の実現性を下限の 1.26.0 でも確認する。§2.2 の必須構成で 1.26.0 が解決・ビルド・テストに失敗した場合は、失敗箇所と 1.26.2 での結果を記録し、下限を上げるかユーザーに判断を求める。仮の `TestSystem` は internal またはテスト専用とし、公開 API と非同期の保証は PR-TCA1 で固定する。各 PR は Swift 6 モードの所有コードに警告がなく、対象テストと §2.2 で定めた構成のパッケージ全テストが既定並列で通ること。検証環境と API 案からの差分を PR 説明に残す。 [Phase 1 §9.2](../phase1/DESIGN.md#92-pr-の一覧)

## 7. 決定事項

| # | 設計で採用すること | 根拠 | 検証 |
| --- | --- | --- | --- |
| D2.1 | Store、`@ObservableState`、MainActor の sync 再判定を採用する。Core API・v1 ワイヤは Phase 1 の契約を使う（U2.6） | PR-P2、Phase 1 D2・D7 | T01、T04、T10 |
| D2.2 | 同じパッケージで package traits を使う。ルートの `TCA` trait は既定無効 | 2026-12-06 のユーザー決定。Phase 0 の F1–F7 を踏まえ、Core とアダプターを同じバージョンで配布する | T02、T13、T15 |
| D2.3 | 各試行の Effect を生成時に追跡し、完了を個別に確認する | PR-P2 I4 と Phase 0 の誤判定・順序の実測 | T04–T08 |
| D2.4 | MainActor 上で配送停止・依存切断・取消記録を先に行う。探索 Task の送信中の取消は U2 (b) で伝える | Phase 1 D8・U2、PR-P2 の取り消し後の隔離試験 | T08–T09 |
| D2.5 | ホストの executor 設定で実行し、仕様違反は Core の最終結果として Swift Testing に渡す。T14 で通常の `Store` の runtime issue を調べる。意図した負例でのみ再現する既知の issue は、条件と理由を記録し T08 の該当ケースだけ `withKnownIssue` で扱う。有効な利用経路でも出る issue は原因を調べ、終了手順または診断の扱いを確定してから T08 を受け入れる | Phase 0 の `TestStore` の in-flight 報告と task-local な reporter。T14 の依存宣言は下記 | T08、T11、T12、T14 |

T14 のテスト用依存は、T01 で選ばれた両版の TCA manifest と版制約を照合して確定する。1.26.2 の tools-version 6.4 の経路では、PR-P2 の pin を候補にルートへ `.package(url: "https://github.com/pointfreeco/swift-issue-reporting", from: "2.1.2")` を直接宣言し、`StateCheckTCATests` に `.product(name: "IssueReporting", package: "swift-issue-reporting", condition: .when(traits: ["TCA"]))` を置く案。同じ identity の推移依存と pin を共有できる。1.26.0 と 1.26.2 の tools-version 6.1 の manifest は `xctest-dynamic-overlay` を参照する（§2.2.1）。両版の有効構成で product の重複や解決の競合を調べ、テストと Store が同じ issue 報告経路を使うことを確認する。trait 条件は product の依存辺に付け、無効時は解決グラフから外れることを確認する。 [PR-P2 の解決結果](../phase1/connection-probes.md#解決した版) · [Phase 0 の未宣言 import の記録](../phase0/tca.md#47-issuereporting-は未宣言の推移的依存)

### 7.1 ユーザーの判断事項

U2.2〜U2.6 は 2026-12-06 にすべて決定済み。

| # | 事項 | 選択肢 | 決定と理由 | 適用する PR |
| --- | --- | --- | --- | --- |
| U2.2 | 初回に対応する Effect の範囲 | (a) 初回の非同期サポートを生成時に追跡できる有限の `.run` に限定。`.merge`、`.concatenate` の自動取り込み、`.cancellable(id:)`、`.cancel(id:)`、`cancelInFlight`、raw Publisher・長寿命購読は対象外。(b) 合成と ID キャンセルの型付き API を追加。(c) raw Effect を透過的に扱う公開フックを待つ | **決定 (a)（2026-12-06）**。生成時の登録と本体終了を初回から検査できる。Phase 0 では開始済みの `.cancellable(id:)` へ ID 取消が届き、遅い応答が配送されなかった。対象 Feature で合成や ID 取消が必須と判明し、枝ごとの join、ID のスコープ、取消通知と本体終了を個別に検証できる場合は (b) を検討する | PR-TCA1 |
| U2.3 | TCA の版制約 | (a) `from: "1.26.2"` とし、常設の有効 CI は 1.26.2 のみ。(b) 配布も 1.26.2 に exact 固定。(c) 下限を下げて対象版を再検証。(d) 検証した minor に上限を置く（`"1.26.2"..<"1.27.0"`） | **決定 (c)（2026-12-06）**。`from: "1.26.0"` とし、1.26.0 以上 2.0.0 未満を解決範囲にする。既に TCA 1.x に版制約を持つアプリと依存を解決しやすくする。動作確認済みは 1.26.2 のみ。有効 CI は下限の 1.26.0 と確認済みの 1.26.2 の 2 版でテストする。PR-TCA0 の必須構成で 1.26.0 が動かなければ、下限を上げるかユーザーに判断を求める。上位 1.x の動作は個別に検証・記録する | PR-TCA0 |
| U2.4 | 同じリポジトリ内での README 導入例の配置 | (a) ルート README に trait の opt-in と入口を載せ、`docs/phase2/` の導入ガイドから移行例と実行可能な利用側 fixture を参照する。(b) ルート README に完全な Feature とテストを掲載する | **決定 (a)（2026-12-06）**。Core の入口に短い導入手順を置き、版・対応表・移行差分を実行例の近くで更新できる | PR-TCA3 |

#### U2.5 既存 Feature の書き直しの要否（旧 U2.1 を統合）

| 選択肢 | 既存 Feature の書き直し | アンダースコア付き API | Effect の完了 |
| --- | --- | --- | --- |
| (a) 公開 API で型付き契約へ移行 | `body` の対象遷移を共通実装へ移し、Effect が送る外部 Action は内部応答に分ける。`asEffect()` で共有する本体は製品側も MainActor 隔離になり、負荷の大きい同期処理や別 actor 前提の処理は依存の切り出しや実行順の確認を要する | TCA の公開 `Reduce` を使う案 | 協力的な `.run` は生成時登録と本体の終了通知で個別に追える。未対応の形は §4 |
| (b) 既存 reducer を包む経路も用意 | 包める Feature の `body` は無改修。追跡の保証には Effect と依存の監査または変更が要る | `Reducer._reduce` を内部の委譲点に隔離。`_EffectPublisher` を使う場合も内部に限る。`_reduce` は TCA 2 系で消える可能性があり、採用すると追従コストが生じる | 限定的。Phase 0 では `_reduce` のラップで合成 `body` の Effect をルートで観測し、検索例は単一の逐次本体として監査できた。終了マーカーは ID 取消を `.completed` と記録することがあり、`_EffectPublisher` 経由の `finish()` は購読解除後に本体より先に返った。任意の本体の完了を保証するには別の証拠が必要 |
| (c) 今は (a)、移行差分を見て (b) を再評価 | 初回は (a) と同じ。T11 で必要な分岐・変更箇所と製品側の実行隔離への影響を記録する | 初回は公開 `Reduce` | 初回は (a) と同じ。(b) の採用条件に対象本体の完了を証明できることを含める |

**決定 (c)（2026-12-06）**。まず公開 API の型付き契約へ移行する。PR-TCA1 で T11 の移行差分と製品側の MainActor 隔離への影響を見て (b) を再評価する。製品と試行の遷移の二重実装、実行隔離の変更量、必須の合成・ID 取消を契約で表せるかを確認する。Phase 0 では `_EffectPublisher` が購読スコープ外の後続 Effect へ ID を伝えられず、`AsyncStream` 中継では同期 Action と外部入力の順が変わった。`Scope` / `ifLet` / `forEach` を含む実 Feature の入れ子は未検証。 [Phase 0 の reducer ラップと終了マーカー](../phase0/tca.md#23-6-つの調査項目実行時の実測) · [Phase 0 の TaskLocal と Effect ごとの境界](../phase0/tca-tasklocal.md#effect-ごとの境界)

#### U2.6 確定した観測不能をいつ終端にするか

| 選択肢 | 既知の未対応 Effect | 結果の意味と変更範囲 |
| --- | --- | --- |
| (a) 現行の観測予算を維持 | 実際の予算切れで終端。追加の待ちは既定で約 2 秒。導入時は短い予算やゼロで切り分けられる | アダプターで `observationBudgetExceeded` と `detail` を返す。コードは実際の予算切れを表し、結果は実時間依存。Core の変更は不要 |
| (b) Core に確定済みの終端契約を追加 | 専用コードで即時に終端。終了を待っている本体には観測予算を適用する | 診断をタイミング非依存の専用コードとして機械的に区別できる。Core の判定契約を変更し、探索・再生・縮小の分類と出力互換性を検証する |
| (c) 既存コードでアダプターが即時に終端 | 既知の未対応 Effect を検出した時点で `awaitBoundary` を解放し、以後の待機も即座に返す。Core の再判定に `currentBoundary()` が `observationBudgetExceeded` と `detail` を返す。実際の予算切れを待つ時間はゼロ | Core の変更は不要。コードの意味は「予算切れ、または既知の未対応で打ち切り」に広がり、結果は実時間依存に分類される。コードで両者を機械判定できず、区別は `detail` に依存する |

**決定 (a)（2026-12-06）**。PR-TCA1 では現行の観測予算を使い、予算切れで `observationBudgetExceeded` と `detail` を返す。コードの意味を保ち、観測に要する上限は最初に失敗した境界の予算で見積もれる（§3.2）。

## 8. リスクと未検証事項

| 項目 | 現状と確認方法 |
| --- | --- |
| 既存 Feature の移行量 | ネストした TCA の組み合わせや CancelID の衝突、追跡できる有限の `.run` で検査できる Feature の範囲は未検証。T11 の移行差分と製品側の MainActor 隔離への影響を見て、既存 reducer を包む経路（U2.5 (b)）を再評価する |
| 取消と本体の開始・終了 | `.cancel(id:)` の生成時取消は 1.26.0 と 1.26.2 でソース上同じ（§2.2.1）。TCA 1.26.2 の PR-P2 では起動前取消後も本体が利用者の処理に入り、終了を記録できた。1.26.0 の実行時挙動は未検証。T08 は両版で本体の起動・終了、配送停止と隔離未確認の扱いを検証し、版を追加する際にも再実行する |
| 本体の実行隔離 | `asEffect()` の共有本体の同期区間は製品と試行の両方で MainActor 上を占有する。T04 で契約を確認し、T11 で移行前のネイティブ `.run` や製品側の独自変換からの変更と負荷の高い処理の移設を評価する。複数 Effect の交差は Phase 3 で検証する |
| 通常の `Store` の runtime issue | Phase 0 は `TestStore` の in-flight 報告を実測した。TCA の版と選択された manifest により `IssueReporting` の依存元が異なる。両版で reporter が通常の `Store` の報告経路を捕捉できることと、キャンセル・deinit 時に issue が出るかを T14 で確認する |
| 再生時の入力分類 | 内部応答を含む具体トレースは `systemError(phase: .send)` になる。専用の `invalidTrace` 理由を追加する場合は、判定の優先順位と再生時の手数の意味も検討する |
| 子 Task・依存・スナップショットの契約 | 任意の副作用や逃げた可変参照を動的に列挙できない。計測前の子 Task や共有の依存を見落とすと偽の観測・隔離が起こる。公開 API の型で防げる部分とコード監査が必要な部分を導入例に明記する |
| 本体から逃げた非構造化 Task | 通常の探索で観測不能として検出されるのは、観測待ちの最中に送信口を使った場合に限る。隔離確認中に検出した使用は隔離報告に残る。`tearDown` が返った後の使用は報告に反映できない |
| 時間と再現性 | 観測予算を使う経路はタイミング依存。同期 reducer が MainActor を占有し続ける場合は中断点がない。実環境の Effect 応答で反例が再現しない場合は、Phase 1 の縮小前再現の診断 U1 を確認し、実例を得てから結果 API の変更を検討する |
| 対応環境と配布 | 1.26.2 の macOS 上のプローブは実測済み。下限 1.26.0 の解決・ビルド・同期 smoke は PR-TCA0 の T01・T15 で確認する。必須構成で動かなければ下限を上げるかユーザーに判断を求める。両版の manifest 選択と Swift 6.2 ツールチェーンとの互換性、macOS 14 / iOS 17 の配置先との両立、最小 OS 上での実行、新しい 1.x と Linux のアダプター対応は未検証。実リモートの枝刈りは T02、Xcode は T13、pin の再現性は T15 で確認する。Phase 1 の公開前の名称確認を引き継ぐ。 [Phase 1 再監査](../phase1/phase1-audit.md#残る事項) |

Phase 0 の実測環境と未検証事項は [SUMMARY](../phase0/SUMMARY.md)、TCA 固有の実行順と取消は [tca-tasklocal.md](../phase0/tca-tasklocal.md)、Phase 1 接続範囲は [connection-probes.md](../phase1/connection-probes.md) に記録されている。
