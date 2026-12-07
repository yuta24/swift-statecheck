# Phase 0 Spike: SwiftPM package traits によるオプショナル依存の「解決」抑制の検証

Task C / Spikes/PackageTraits/

## 問い

CONCEPT.md §4/§11/§12 の受け入れ基準「Core のみの利用者は TCA パッケージを解決・ビルドする必要がない」に対し、
TCA アダプターを**別パッケージ**にする方式（明らかに基準を満たす）ではなく、**単一パッケージ内で package traits（SE-0450）**を使い、
TCA 相当の重い依存 `Heavy` を trait `TCA` で条件付きにした場合:

1. trait を有効にしない利用者側でその依存が**ビルドされない**か
2. その依存が**解決（fetch/clone、`Package.resolved` への記録）されない**か

を実験で確かめる。

## 環境

- `xcrun swift --version` → **Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1), swift-driver 1.168.6, Target: arm64-apple-macosx27.2.0**（Xcode 27.2）
- 実験結果は Swift / SwiftPM のバージョンに依存しうる。
- 依存先はすべてローカルの git bare リポジトリ（`file://` URL）。ネットワーク不使用。
- ビルド警告: すべてのビルドで警告なし（`Building for debugging...` 以外に warning は出力されなかった）。
- 前回のサンドボックス実行（shim 経由）のログは `logs-shim-era/` に退避し、本レポートの根拠には使っていない。本実験はすべて通常の `git` と `xcrun swift` でやり直したもの。

## 実験セットアップ

作業ディレクトリ `Spikes/PackageTraits/`。いずれも `// swift-tools-version:6.2`。

| パッケージ | 役割 | 要点 |
| --- | --- | --- |
| `Heavy` | TCA の代わりになるダミー依存（public struct 1個） | bare リポジトリ `Heavy.git`、タグ `1.0.0` |
| `Lib` | traits 方式のライブラリ | trait `TCA` を定義（デフォルト無効）。`dependencies` に `Heavy` を宣言、ターゲット `LibTCA` のみ `.product(name: "Heavy", condition: .when(traits: ["TCA"]))`。bare リポジトリ `Lib.git`、タグ `1.0.0` |
| `LibCtl` | 対照実験用 | traits 不使用。ターゲット `LibCtlTCA` が `Heavy` に**無条件**依存。bare リポジトリ `LibCtl.git`、タグ `1.0.0` |
| `ConsumerCoreOnly` | 利用者 A | `Lib` に url 依存（traits 指定なし）。`AppCore` は `LibCore` プロダクトのみ使用 |
| `ConsumerWithTCA` | 利用者 B | `Lib` に `.package(url:…, traits: ["TCA"])` で依存。`AppTCA` は `LibTCA` プロダクトを使用 |
| `ConsumerCtl` | 対照の利用者 | `LibCtlCore` プロダクトのみ使用（`LibCtlTCA` は使わない） |

`Lib` の manifest の要部:

```swift
traits: [ .trait(name: "TCA") ],            // デフォルトでは無効
dependencies: [ .package(url: heavyURL, from: "1.0.0") ],
targets: [
    .target(name: "LibCore"),
    .target(name: "LibTCA", dependencies: [
        .target(name: "LibCore"),
        .product(name: "Heavy", package: "Heavy", condition: .when(traits: ["TCA"])),
    ])
]
```

`Lib` には負の検証用タグ `1.1.0` も存在する（後述 F6/F7）。identity は URL の末尾要素から導出されるため、
負の検証では URL を `…/Spikes/PackageTraits/Missing/Heavy.git`（存在しないパス、末尾は `Heavy.git` のまま）に変更して
identity `"heavy"` を維持した。

## 検証できた事実（実行したコマンドと結果つき）

### F1. trait 無効の利用者は Heavy を fetch しない（resolve されない）

`ConsumerCoreOnly` で `xcrun swift package resolve`:

```
Fetching /…/Spikes/PackageTraits/Lib.git
Computed /…/Spikes/PackageTraits/Lib.git at 1.0.0
Working copy of /…/Spikes/PackageTraits/Lib.git resolved at 1.0.0
```

- fetch のログに **Heavy は一切現れない**。
- `Package.resolved` の `pins` は `lib` のみ。`heavy` は記録されない。
- `ls .build/checkouts/` → `Lib` のみ。

### F2. trait 無効の利用者は Heavy をビルドしない

`ConsumerCoreOnly` で `xcrun swift build`:

```
[29 / 45] LibCore
[44 / 48] LibCore
Build complete! (1.27 sec)
```

- ビルドログに Heavy が現れない。`find .build -iname '*heavy*'`（checkouts を除く）→ **成果物ゼロ**。
- `xcrun swift test` → `✔ Test coreOnlyUsesLibCore() passed`（1 test, 0 failures）。

### F3. trait 有効の利用者は Heavy を resolve・ビルドする

`ConsumerWithTCA`（`.package(url:…, traits: ["TCA"])`）で `xcrun swift package resolve`:

```
Fetching /…/Spikes/PackageTraits/Lib.git
Fetching /…/Spikes/PackageTraits/Heavy.git
Working copy of /…/Spikes/PackageTraits/Lib.git resolved at 1.0.0
Working copy of /…/Spikes/PackageTraits/Heavy.git resolved at 1.0.0
```

- `Package.resolved` に `lib` と `heavy` の両方が記録される。`.build/checkouts/` は `Heavy` `Lib`。
- `xcrun swift package show-dependencies`:

```
.
└── lib</…/Lib.git@1.0.0>(traits: TCA)
    └── heavy</…/Heavy.git@1.0.0>(traits: default)
```

- `xcrun swift build` → `[79 / 82] LibTCA`、`.build/…/Heavy.build/Objects-normal/arm64/Heavy.o` が生成される
  （**Heavy が実際にコンパイルされている**）。
- `xcrun swift test` → `✔ Test traitEnabledBringsHeavyIn() passed`（`canImport(Heavy)` が true になる）。

### F4. 対照（traits 不使用・無条件ターゲット依存）では Core だけ使っても Heavy が「解決」される

`ConsumerCtl`（`LibCtl` の `LibCtlCore` プロダクトのみ使用、`LibCtlTCA` は不使用）で `xcrun swift package resolve`:

```
Fetching /…/Spikes/PackageTraits/LibCtl.git
Fetching /…/Spikes/PackageTraits/Heavy.git      ← Core のみの利用でも Heavy が fetch される
```

- `Package.resolved` に `heavy` が**記録される**。`.build/checkouts/` に `Heavy` が**配置される**。
- `xcrun swift package show-dependencies`:

```
.
└── libctl</…/LibCtl.git@1.0.0>(traits: default)
    └── heavy</…/Heavy.git@1.0.0>(traits: default)
```

- 一方 `xcrun swift build` のコンパイル対象は `LibCtlCore` のみで、Heavy はビルドされなかった
  （`swift build` は未使用ターゲットをビルドしない）。
- つまり無条件依存では「**resolve（fetch + resolved 記録）は必ず発生する**。ビルドはプロダクトを使うターゲットがある場合のみ」。

### F5. ライブラリ開発者自身（Lib 内）でも trait 無効なら Heavy は依存グラフに現れない

`Lib` ディレクトリで `xcrun swift package resolve` → `No external dependencies found`。
`xcrun swift package show-dependencies` → 空グラフ。trait 無効では開発者側でも Heavy は解決・表示されない。

### F6. （決定的）Heavy が解決不能でも trait 無効利用者の resolve は成功する

`Lib` のタグ `1.1.0` を作成し、`Heavy` の URL を存在しないパスに変更した
（`file:///…/Spikes/PackageTraits/Missing/Heavy.git`。identity `"heavy"` は末尾要素 `Heavy.git` により維持）。
コンシューマは `from: "1.0.0"` のため自動的に 1.1.0 を採用する。

`ConsumerCoreOnly`（`.build`・`Package.resolved` を削除してから）で `xcrun swift package resolve`:

```
Fetching /…/Spikes/PackageTraits/Lib.git
Computed /…/Spikes/PackageTraits/Lib.git at 1.1.0
Working copy of /…/Spikes/PackageTraits/Lib.git resolved at 1.1.0
```

- **成功**する。`Missing/Heavy.git` への fetch を**一切試みない**。
- `Package.resolved` は `lib@1.1.0` のみ、`heavy` は記録されない。
- `xcrun swift build` / `xcrun swift test` も成功（1 test, 0 failures）。

### F7. 同じ Lib 1.1.0 でも trait 有効利用者は resolve が失敗する

`ConsumerWithTCA`（`.build`・`Package.resolved` を削除）で `xcrun swift package resolve`:

```
Fetching /…/Spikes/PackageTraits/Lib.git
Computed /…/Spikes/PackageTraits/Lib.git at 1.1.0
Fetching /…/Spikes/PackageTraits/Missing/Heavy.git
error: Failed to clone repository /…/Missing/Heavy.git:
    fatal: repository '…/Missing/Heavy.git' does not exist
```

- F6 と対称的: **trait を有効にしたときだけ**宣言済みの依存が解決対象に入り、URL が不正なら失敗する。
- これは「trait 無効時に条件付き依存が解決（fetch/clone）されない」ことの決定的な証拠である。

### 事実のまとめ

| 観測 | ConsumerCoreOnly（traits） | ConsumerWithTCA（traits 有効） | ConsumerCtl（無条件依存の対照） |
| --- | --- | --- | --- |
| Heavy の fetch（resolve ログ） | なし | あり | **あり** |
| `Package.resolved` に heavy 記録 | **されない** | される | **される** |
| `.build/checkouts` に Heavy | **配置されない** | 配置される | **配置される** |
| 依存グラフに heavy | なし | あり（`lib(traits: TCA)` 下） | **あり** |
| Heavy のビルド（.o 生成） | されない | される | されない（使用ターゲットがないためのみ） |
| Heavy URL が存在しない場合の resolve | **成功**（F6） | **失敗**（F7） | （未実施。無条件依存なので fetch が発生し失敗するはず＝F4 からの推測） |

## 未検証・推測

- **リモート URL（GitHub 等）での挙動は未検証。** 本実験はローカル `file://` URL のみ。ネットワーク越しの解決も同じ依存枝刈りが働くと推測するが、確かめていない。
- Heavy URL が解決不能な場合の**無条件依存**（ConsumerCtl 相当）の resolve 失敗は、F4 から fetch が発生することからの推測（実施していない）。対照としての核心（resolve が発生する）は F4 で確認済み。
- trait 無効の状態で `LibTCA` プロダクトを import しようとした場合のエラーメッセージ（利用者体験）は確認していない。
- trait 有効時に Heavy の**ビルド時間・解決コストがどれだけ削減されるか**の定量評価は未実施（Heavy はダミーで軽く、実 TCA（swift-syntax 等を含む）のコストとは桁が違うと推測される）。
- Xcode の GUI（Interface / scheme）から traits を有効化する方法、xcodebuild 経由の挙動は未検証。
- `swift package resolve` の再実行で `Package.resolved` に heavy が復活しないことは F6 の 1 回のみで確認（複数回・originHash 変化時の挙動は未検証）。
- trait を有効にする方法は現状、依存宣言側の `traits:` パラメータ（SE-0450 の PackageDependency trait 条件）のみを確認。環境変数等の別経路（`--enable-all-traits` 系の CLI 挙動）は未検証。

## 制約・既知の問題

- **ツールチェーン要件**: traits と `condition: .when(traits:)` は SE-0450。本実験は tools-version **6.2** + Swift **6.4.2**（Xcode 27.2）で動作確認。古いツールチェーン（6.0 未満）では trait 構文自体が使えない可能性が高い。
- **identity は URL 末尾要素から導出される**: 負の検証では「存在しないパスだが末尾が `Heavy.git`」という URL 構成が必須だった。identity を変えるとマニフェスト検証（`unknown package …`）で別の失敗になる。
- **実験中に踏んだ落とし穴**: リポジトリを作り直した後、利用者側の古い `Package.resolved` / `.build/repositories/` が旧リビジョン（`04ba58…`, `4f3686…`）を固定したままになり、`Couldn't check out revision …: unable to read tree` で resolve が失敗した。`Package.resolved` と `.build` を削除してから resolve し直すことで解消。**依存リポジトリを作り直したら利用者側の `Package.resolved` を消す**のが実務上の注意点。
- `Lib` は trait 無効でも `dependencies` に Heavy の `.package(url:)` 宣言を**保持し続ける必要がある**。宣言された URL は trait 有効の利用者に対して常に解決可能（実在・タグ存在）でなければならない。
- 本レポート執筆時点で `Lib.git` には負の検証用タグ `1.1.0`（Heavy URL が不正）が残っている。コンシューマは `from: "1.0.0"` で最新タグ（1.1.0）を取るため、trait 有効の再現実験には 1.1.0 タグの除去または URL の修復が必要。
- 前回実行のログ（サンドボックス＋shim 経由）は `Spikes/PackageTraits/logs-shim-era/` に退避済みで、根拠には使用していない。

## 設計上の推奨

**観測事実**: 単一パッケージ + package traits（SE-0450）は、Swift 6.4.2 / tools-version 6.2 において問いの (1)(2) の**両方**を完全に満たす。
trait 無効の利用者からは、条件付き依存が fetch・`Package.resolved` 記録・checkouts 配置・ビルドのいずれの段階にも現れない
（F1/F2/F6: 依存 URL が存在すらしなくても resolve・build・test が成功）。対照の無条件依存では、
Core だけを使う利用者でも Heavy の解決（fetch + resolved 記録）は必ず発生する（F4）。

**推奨**: CONCEPT.md §4 のパッケージ境界どおり **`StateCheckTCA` を別パッケージにする方式を第一候補とする**。
traits 方式は技術的に成立しており有力な代替（同一リポジトリで Core とアダプターを同一バージョン供給できる利点がある）だが、
現時点で別パッケージを優先する理由は次のとおり:

1. **確実性と伝統性**: 別パッケージは既存 SwiftPM 機能のみで基準を満たし、ツールチェーンのバージョン差・GUI 対応の成熟度に依存しない。traits は SE-0450 が新しく（本検証では 6.4.2 のみで確認）、将来の SwiftPM での扱いの変化リスクが残る。
2. **traits 方式の固有コスト**: 依存宣言の `traits:` を利用者に書いてもらう必要がある（F3）。trait を付け忘れて `LibTCA` 相当のプロダクトを使うとエラーになる UX や、ドキュメントでの説明コストが別パッケージより大きい。またライブラリ側は `.package(url:)` 宣言を trait とは独立に保持し続ける必要がある（制約節）。
3. **解決コストの削減幅は別パッケージがより大きい**: trait 無効でも resolve は「依存グラフの枝刈り」によるものであり、同一パッケージの残りの依存や、将来 Core 側が増やす依存の解決は同じ resolve 呼び出しの中で起きる。別パッケージなら TCA を持つパッケージ自体がグラフから消える。

Core-only の受け入れ基準（§12「Coreのみの利用 → TCAパッケージを解決・ビルドする必要がない」）は、traits 方式でも**満たせる**こと自体は本実験で確定した。
将来、単一リポジトリ運用の動機が強まった時点で traits への移行を再評価してよい（manifest の書き換えは `Heavy` 依存を traits で括るだけで、
利用者側の_traits:_ 指定の追加のみで済む規模）。

## 実行したテスト一覧と結果

Swift Testing（`import Testing`）、`xcrun swift test`（tools-version 6.2 / Swift 6 language mode）:

| テスト | パッケージ | 内容 | 結果 |
| --- | --- | --- | --- |
| `coreOnlyUsesLibCore()` | ConsumerCoreOnly | trait 無効で `LibCore` が使用可能（`AppInfo.core == "lib-core"`）。Lib 1.0.0 時と 1.1.0（Heavy 不在）時の両方で実行 | ✔ passed ×2 回 |
| `traitEnabledBringsHeavyIn()` | ConsumerWithTCA | trait `TCA` 有効で `canImport(Heavy)` が true になる | ✔ passed（Lib 1.0.0 時） |
| `ctlCoreUsesLibCtlCore()` | ConsumerCtl | 対照: 無条件依存パッケージの Core プロダクトが使用可能 | ✔ passed |

- 失敗したテスト: なし。ただし**失敗が期待値の確認**として、F7 の `ConsumerWithTCA` に対する `xcrun swift package resolve`（Lib 1.1.0）は `error: Failed to clone repository … does not exist` で**失敗することを確認した**（resolve コマンドの失敗であり、テストの失敗ではない）。
- ビルド警告: すべての `swift build` / `swift test` で警告ゼロ。

## 実行コマンド一覧（要約）

- リポジトリ構築: `git init --bare Heavy.git` → `git --git-dir=… --work-tree=… add -A / commit / tag 1.0.0`（`Lib.git`, `LibCtl.git` も同様）
- 各コンシューマで: `xcrun swift package resolve`, `xcrun swift build`, `xcrun swift test`, `xcrun swift package show-dependencies`, `cat Package.resolved`, `ls .build/checkouts`
- 負の検証: `LibStage/` に URL を書き換えた manifest を用意し `Lib.git` に tag `1.1.0` としてコミット後、`ConsumerCoreOnly` / `ConsumerWithTCA` をクリーンにして resolve

### 現在のマニフェストで再現する場合

1. リポジトリ外の新しい作業ディレクトリに、`Spikes/PackageTraits/` の 6 パッケージを同じ階層でコピーする。各パッケージから `Package.swift`、`Sources/`、該当する `Tests/` をコピーする。既存の bare リポジトリや解決・ビルドの状態はコピーしない。
2. コピーした `Heavy`、`Lib`、`LibCtl` のソースとマニフェストから、上記と同様に `Heavy.git`、`Lib.git`、`LibCtl.git` を同じ階層に bare リポジトリとして作り、各スナップショットに `1.0.0` を付ける。F1–F5 はこのタグ構成で実行する。F6–F7 用の新しいコピーでは、`Lib/Package.swift` の `Heavy.git` を組み立てる 2 か所を `Missing/Heavy.git` に変えたスナップショットを `Lib.git` に追加し、`1.1.0` を付ける。`Missing/Heavy.git` は作らない。
3. 現在のマニフェストは依存をファイルの絶対パスで組み立て、`.package(url:from:)` でタグ付き Git 依存として宣言する。consumer は自身のディレクトリの隣の bare リポジトリを使う。`Lib` と `LibCtl` はマニフェストのディレクトリの隣を探し、そこに `Heavy.git` がなければ SwiftPM の作業ディレクトリの隣を使う。別のディレクトリから起動するときは `--package-path` に consumer（F5 では `Lib`）のパスを指定する。
4. 実行ごとに新しいコピーか未使用の作業領域を使う。`--scratch-path`、`--cache-path`、`--config-path`、`--security-path` は隔離先を指定する。マニフェストのサンドボックスは既定で有効。無効の場合は同じ手順を `--disable-sandbox` 付きで実行する。F1–F7 は Swift 6.4.2 で、サンドボックスの有効・無効の両方について、パッケージ内からの起動と別ディレクトリからの `--package-path` 指定の両方で再確認した。
