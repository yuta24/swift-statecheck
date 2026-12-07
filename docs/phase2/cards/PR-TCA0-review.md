# PR-TCA0 カードのレビュー（D39）

- 対象: `docs/phase2/cards/PR-TCA0.md`（新規・未コミット、全 246 行）。実装は未着手。
- 方法: `docs/phase2/DESIGN.md` §2・§2.1.1・§2.2・§2.2.1・§3.1・§5・§6・§7.1、`docs/phase2/DESIGN-review.md` の対応表、`docs/phase0/package-traits.md`（F1–F7）、`docs/phase1/cards/PR-P2.md` §3・§5・§6・§7、`docs/phase1/connection-probes.md` の PR-P2、現行の `Package.swift`、`.github/workflows/ci.yml`、`Tests/StateCheckCoreTests/CoreDependencyTests.swift`、`Sources/StateCheckCore/System/TestSystem.swift`、`Sources/StateCheckCore/Exploration/Exploration.swift` を照合した。
- TCA のソースは `$TMPDIR/statecheck-x27-spike.jAGVgJ/cached/checkouts/swift-composable-architecture`（`git describe` = 1.26.2、`377da4061db10d26337a71bb279c506bb951f50f`）を読み、1.26.0 は同チェックアウトの `git show 1.26.0:…` で比較した。
- 制約: ビルド・テストは実行していない（カードの指示どおり）。`swift build --help` / `swift test --help` / `swift package --help` / `swift package resolve --help` と Xcode 27.2 の `PackageDescription.swiftinterface` は読んだ。実 TCA を介した型検査・実行、実 HTTPS の解決、Linux コンテナでの実行は未実施。推測は「推測」と書く。

## 総評

PR-TCA0 の範囲（manifest、trait CI、同期 smoke、`CoreDependencyTests` の隔離）は DESIGN §6 と一致し、T00・T01・T15 の割り当て、U2.3 の「`from: "1.26.0"` と 1.26.0／1.26.2 の 2 版 CI」、D2.2 の「既定無効の `TCA` trait」は漏れなく手順に入っている。PR-TCA1 以降の `StoreEffect`・境界・隔離・公開 API は実装対象にしておらず、「正式な `StoreEffect` への変換は PR-TCA1」と明記してある。manifest の traits の書き方と検証コマンドのオプションは、Xcode 27.2 の API／ヘルプと一致した。

重大が 1 件ある。テストファイル 1 本に `@ObservableState` の型と `import StateCheckCore` を同居させる計画で、PR-P2 が記録した `Observation` の名前衝突を踏む。中程度は CI の具体形、Linux ダミーの生成方法、版指定 resolve のダウングレード依存、停止条件の範囲の 4 件。

## 重大

### 1. `StoreSmokeTests.swift` 1 本に `@ObservableState` と `import StateCheckCore` を置くと、`Observation` の名前衝突で T01 がコンパイルできない見込み

- 箇所: `docs/phase2/cards/PR-TCA0.md:23`（新規は `Tests/StateCheckTCATests/StoreSmokeTests.swift` の 1 本だけ）、`:38`（そのテストに `@ObservableState` の値型と、Core の探索・仕様を置く）。
- 根拠: Core は `public struct Observation<State>` を持つ（`Sources/StateCheckCore/Exploration/Results.swift:79`）。TCA の `@ObservableState` の展開は `Observation.Observable` のように `Observation` をモジュール名として修飾する（TCA 1.26.2 `Sources/ComposableArchitectureMacros/ObservableStateMacro.swift:616`）。同じファイルで `import StateCheckCore` をすると `Observation` が型名として見え、モジュール修飾が壊れ得る。PR-P2 はこの衝突を実際に避けており、「`ProbeFeature.swift` で Core を import すると…衝突することがある」とカードに記録している（`docs/phase1/cards/PR-P2.md:45`）。PR-P2 はマクロを使う型を Core を import しない `ProbeFeature.swift` に分け、Core を使うテスト側とファイルを分けた。
- 影響: カードの所有ファイルは 1 本だけなので、実装者が衝突を避けるには所有外のファイルを足すか、回避できないまま T01 が失敗する。§4 の T01 合格条件（smoke の検出・実行）に到達できない。
- 修正案: テストターゲットを 2 ファイルに分ける。例えば `Tests/StateCheckTCATests/SmokeFixture.swift`（`import ComposableArchitecture` と `Testing` だけ。`@ObservableState` の State／Action と、必要なら reducer の組み立て）と、`StoreSmokeTests.swift`（`StateCheckCore`／`StateCheckTesting` と `@testable import StateCheckTCA`、探索と仕様）。§2 の所有ファイル表に 2 本目を追加し、`#if TCA` を両方に付ける。あるいは、実 TCA の両版で同一ファイルが通ることを X38 の型検査で確かめた根拠を PR 説明に残す（通らない場合の代替として上の分割をカードに書く）。実 TCA での再確認は T01 でよいが、失敗したときの選択肢を先に決めておくべき。

## 中程度

### 2. CI の具体形（矩阵・必須判定・成果物・キャッシュ分離）が文章だけで、実装者が決める事項が多い

- 箇所: `:25`（`.github/workflows/ci.yml` に追加）、`:56-65`（ジョブ表と手順）。
- 根拠: 現行 CI は `macos`・`linux-core`・`linux-integration` の 3 ジョブで、matrix も成果物保存も無い（`.github/workflows/ci.yml:12-75`）。カードは `macos-tca` の `TCA_VERSION: ["1.26.0", "1.26.2"]`、`fail-fast: false`、`linux-tca`／`linux-traits` の採否、`tca-lock-<os>-<version>` の保存を文章で求めるが、YAML の骨格、`actions/upload-artifact` のパス、`strategy.matrix.include` と `continue-on-error` の使い分け、有効セルの必須チェックの作り方、`--scratch-path`／`--cache-path` を CI でも明示する方法は書いていない。`xcode-27` は自己ホストの可能性があり、`~/.cache/org.swift.swiftpm` が残ると「fresh checkout と別キャッシュ」が保証されない（推測。ランナーの実体は不明）。
- 修正案: §3.3 に短い YAML 骨格（matrix、`env` の `TCA_VERSION`、共通 `SWIFTPM_FLAGS`、成功した Linux セルだけ required にする方法、`if: always()` の成果物保存）を追加する。少なくとも CI でも `--scratch-path "$RUNNER_TEMP/build-${{ matrix.tca }}" --cache-path "$RUNNER_TEMP/cache-${{ matrix.tca }}"` を明示する。§6 の `spm` 関数をそのまま CI のステップに移す形が一番ぶれない。

### 3. `linux-traits` のローカルダミーをどこに作り、何を所有ファイルとするかが決まっていない

- 箇所: `:25`（「Linux のダミー対照が必要な場合もこのファイルで定義」）、`:61`（「`linux-traits` で §2.1.1 相当のローカルダミーを生成し」）。
- 根拠: §2.1.1 のダミーは 独立ルート `$SCRATCH/x34/off`／`$SCRATCH/x34/on` と `../TCAStub` で、リポジトリのファイルではない。CI で「生成する」には、manifest と Swift ソース（Core 相当・アダプター相当・テスト）をどこかに置く必要がある。`:19-27` の所有ファイルにその置き場が無く、`ci.yml` 内の heredoc で毎回生成するのか、`.github/` や `Spikes/` にコミットするのかが読めない。ダミーをコミットするなら所有ファイル表の追加が要る。
- 修正案: `linux-traits` の手順を具体化する。例: `$RUNNER_TEMP/traits-fixture/` に `ci.yml` のステップで manifest と 2 つのソースを書き、`..` に TCA 相当のローカルパッケージを作り、`--traits TCA` の有無で `show-dependencies`・モジュール生成・`swift test` 件数を比較する。コミットする場合は `.github/traits-fixture/` を所有ファイルに加える。どちらにするかを 1 文で決める。

### 4. 版指定 resolve が既存 pin を「下げられる」ことに依存しているが、その確認と代替手段が無い

- 箇所: `:63`（`resolve` → `resolve swift-composable-architecture --version "$TCA_VERSION"`）、`:65`、`:183-215`（§6.2）。
- 根拠: 各セルは新しいコピーで最初に `package --traits TCA resolve` を行う。`from: "1.26.0"` は 2.0.0 未満なので、実装時点で 1.26.2 より新しい 1.x が出ていれば最初の解決はその版を pin する。続く `resolve <name> --version 1.26.0` が既存 pin を下げられるかは X34 では確かめていない（X34 の `file://` の `Heavy` はタグが 1.0.0 だけで、下げる操作ではなかった。`docs/phase2/DESIGN.md` §2.1.1）。SwiftPM が版指定 resolve を「制約の追加」として扱い、既存より低い版を拒否する可能性は排除できない（推測。ソースを追っていない）。
- 修正案: 最初の全体 resolve を省き、クリーンな状態から版指定 resolve だけを試す、は §2.1.1 のとおり失敗する。代替として (a) 版指定 resolve が pin を変えない場合は `--revision` でタグの commit を指定する、(b) 一時 manifest の TCA 依存を `exact: "$TCA_VERSION"` にしたコピーで解決して lockfile を作り、配布用 manifest の要件は変えない、のどちらかをカードに書く。I3 に「最初の解決が 1.26.2 より新しい版を選んだ場合のダウングレード結果」を追加する。

### 5. 停止条件が 1.26.0 だけで、「§2.2 の必須構成」がどのセルか不明

- 箇所: `:90`。
- 根拠: DESIGN §6 と U2.3 は「1.26.0 が失敗したら下限を上げるかユーザーに判断を求める」と定める。一方、1.26.2 は PR-P2 で実測済みとはいえ、ルート manifest・`from:` 制約・`Reduce` の橋渡し・deployment target の組み合わせは初めてで、1.26.2 側が失敗する可能性は残る（DESIGN §8 の「対応環境と配布」も未検証としている）。また Linux は「成立するセルを採用」なので、どの構成が「必須」かは macOS の 2 セルだけと読めるが、カードは明記していない。
- 修正案: 「必須は macOS の 1.26.0／1.26.2 の 2 セル。Linux は成立したセルのみ採用し、成立しないセルは記録とダミー対照で代替する」と明記する。1.26.2 が失敗した場合も、同じ診断を添えて PR-TCA0 を完了扱いにせず、ユーザーに判断を求める（1.26.0 の下限とは別の判断として）。`Store.systemError` など Core に変更が必要になった場合は Core を変えずに報告する、も 1 行足す。

## 軽微

1. **ルートの実ツリーに `Package.resolved` を残さない確認が無い**（`:29`）。§6 はコピー内だけでビルドするが、§4 の「macOS と Linux の既定側で既存の全テストが合格」を実ルートで確かめると `swift build`／`swift test` がルートに `Package.resolved` を作り得る（特に無効側は空 pin でもファイルができる）。`git status --porcelain -- Package.resolved` を完了条件に加え、生成されていたら作業で作ったものか確かめて削除する（PR-P2 §6 の手順と同じ）。
2. **fixture の型制約の書き分けが曖昧**（`:38` と `:46`）。`:46` は「アダプターの型引数に `Sendable`／`Equatable` を付けない」で正しいが、テスト側で反例の Action を `==` で比べるなら `Action: Equatable` が要る。PR-P2 の fixture は `State: Equatable, Sendable`・`Action: Equatable, Sendable, Codable`。アダプターの要件とテスト fixture の要件を分けて 1 文で書く。
3. **§6.2 が単独で実行できない**（`:92-183`）。`CHECK`・`SWIFT`・`copy_root()`・`spm()` は §6 の前置きでしか定義されておらず、`:178` は「OS ごとに各 `TCA_VERSION` で独立に実行する」と書く。別シェル／別 CI ジョブなら関数が無い。各ブロックの冒頭で前置きを再掲するか、「同じシェルで続けて実行する」と明記する。
4. **`dump-package` 検査の実行場所・隔離が未指定**（`:52`）。実ルートで起動すると、有効ジョブでは TCA の lockfile がある実ルート、無効ジョブでは空 pin の lockfile がある実ルートを子プロセスが見る。`dump-package` は解決を伴わないはず（推測）だが、DESIGN §2.2 の「一時コピーで隔離する」方針に合わせ、グラフ検査と同じコピーで `--disable-sandbox --scratch-path …` を付けて実行する。対象は `StateCheckCore` だけでなく、依存辺を持つ Core のターゲット全部にする。
5. **「新しい product の公開宣言 0」に検証コマンドが無い**（`:77`）。`:126-` のシンボルグラフ比較は無効側だけ。有効側 `$ON` で `package dump-symbol-graph --minimum-access-level public` を取り、`StateCheckTCA` の公開シンボルが 0 であることを確認する（あるいはソースの `public` 0 をレビューで確認すると明記する）。
6. **Core 専用利用側の確認は DESIGN §6 の PR-TCA0 の成果物には無い**（`:75`）。DESIGN §2.1 に「外部の Core 専用利用側でもアダプター成果物の不在を検査する」とあるので根拠はあるが、T02 の前段を PR-TCA0 に置くと成果物と CI 時間が増える。§2.1 を根拠に「PR-TCA0 で行う」と 1 文足すか、PR-TCA3 に寄せる。
7. **`--traits` の `defaults` の注意が無い**（`:63`、`:65`）。`swift build --help` は「特定 trait を指定するときは `defaults` も明示」と表示する。現在の既定 trait は空なので `--traits TCA` で正しいが、将来 `Trait.default(enabledTraits:)` を足すと CLI も利用側も既定集合を落とす。DESIGN §2.2 の 1 文をカードにも入れる。
8. **`python3` が Linux の `swift:6.4.2-noble` にある保証が無い**（`:192`）。macOS ランナーにはあるが、公式 Swift イメージは `python3` 実行ファイルを入れていない可能性がある（推測。Dockerfile を確認していない）。Linux の有効セルを採用する場合に備え、`apt-get install -y python3` を入れるか、`grep`／`swift` だけで pin を検査する。
9. **`find` の期待値の読み方が紛らわしい**（`:150-152`）。`off-all` では空の `StateCheckTCA`／`StateCheckTCATests` モジュールが **出るのが正しい** ので、`StateCheckTCA*` の一致を「成果物 0 件」と同一視しない。`core-only` は 0 件、`off-all` は空モジュールの存在（`*.swiftmodule` があって `*.o` や実装シンボルが無い）を別々に確認すると読みやすい。`find` は `-o` の優先順位に注意し、`\( … \)` で括る。
10. **`cmp "$LOCK" "$AREA/Package.resolved"` はバイト一致**（`:215`）。`--only-use-versions-from-resolved-file` でビルド・テストが lockfile を書き換えない前提だが、SwiftPM が整形や `originHash` を書き直すと落ちる。pin の意味比較（`pin` の出力）を主にし、バイト一致は補助にする。
11. **所有ファイル表の `README.md` 行**（`:26`）は変更しないファイルを表に混ぜている。PR-TCA3 の予告は §1 の後続表にあるので、`README.md` 行は削除するか「変更しない」と明示する。
12. **`spm` の `--package-path` と `package` サブコマンドの順序**（`:115-125`）は現行テストと同じで問題ない（`/usr/bin/xcrun swift package --package-path …`）。ただし `swift test … list` のように `--only-use-versions-from-resolved-file` を付けた `list` はビルドを伴わないので、検出件数の確認は `list` ではなくテスト実行ログでも二重に取る（`:206-208` は両方あるので可）。

## 確認できたこと

- 基点 `2245a8f`（旧 `8635837`）は現行 `HEAD` と一致し、`docs/phase2/cards/` だけが未追跡。DESIGN はコミット済み。
- 範囲は DESIGN §6 の PR-TCA0（manifest、trait CI、`CoreDependencyTests` の一時コピー、T00・T01・T15）と一致し、PR-TCA1 以降の実装（`StoreEffect`、公開 `StoreSystem`、Effect 追跡、隔離、T14、T11）を含んでいない。`:13-15` の後続範囲も DESIGN §6 と一致。
- U2.3／D2.2 との一致: `from: "1.26.0"`（1.26.0 以上 2.0.0 未満）、既定無効の `TCA` trait、macOS の 1.26.0／1.26.2 両版必須、Linux は成立セル＋ダミー対照。`:35`・`:60-61`・`:90`。
- manifest API（Xcode 27.2 `PackageDescription.swiftinterface`）: `Package(traits:)` の既定 `[]`、`Trait.trait(name:description:enabledTraits:)`、`Trait.default(enabledTraits:)`、`Target.Dependency.target(name:condition:)`、`product(name:package:…condition:)`、`TargetDependencyCondition.when(traits:)` が存在する。カードの `traits: [.trait(name: "TCA")]`・`.when(traits: ["TCA"])` はこの API に一致し、既定有効 trait は空になる。
- CLI: `swift build/test --help` と `swift package --help` に `--traits`、`--only-use-versions-from-resolved-file`、`--skip`、`--sdk`、`--triple`、`--disable-default-traits`、`--disable-sandbox`、`list`、`show-dependencies`、`dump-package`、`dump-symbol-graph` がある。`swift package resolve` は `resolve <package-name> --version <version>` を受け、`--traits` は親オプションとして `package` に付く（X34 の `xcrun swift package --traits TCA resolve heavy --version 1.0.0` の実測とも一致）。
- TCA 1.26.2 のソース（1.26.0 と `git diff` が空のファイル）で、カード `:44-46` の位置と宣言を確認した:
  - `Reduce.swift:5-22` の `Reduce<State, Action>` と `public init(_ reduce: @escaping (inout State, Action) -> Effect<Action>)` は非推奨属性なし。`:33-35` の `_reduce` が同期に呼ぶ。
  - `Store.swift:116` は `@preconcurrency @MainActor`。`public convenience init(initialState:@ReducerBuilder…)` は `:145-159`、`public func send(_ action: Action) -> StoreTask` は `:188`。
  - `Observation/Store+Observation.swift:22-31` に `extension Store where State: ObservableState` と `public var state`（`:29`）。
  - `Effect.swift:5` は `public struct Effect<Action>: Sendable`。
  - `Reducer.reduce(into:action:)` の非推奨属性は `Reducer.swift:20-36` と、その公開実装側にも付く。`Reduce` のクロージャ初期化子を使う判断は妥当。
- Core の `SynchronousTestSystem` は `TestSystem` の marker で、`awaitBoundary`・`currentBoundary`・`tearDown` の既定実装（`.quiescent`／`.isolated`）を持つ（`Sources/StateCheckCore/System/TestSystem.swift:49-61`）。`:37` の「internal class を `SynchronousTestSystem` に適合させ、既定の境界と終了報告を副作用なしの経路に限って使う」は Core の既存 API で成立する。`TestSystem` の必須要件は `send`・`snapshot` だけ。
- 現行 `CoreDependencyTests.packageHasNoExternalDependencies` は実ルートを `currentDirectoryURL` にして `show-dependencies` を実行している（`Tests/StateCheckCoreTests/CoreDependencyTests.swift:8-51`）。カードの「テスト自身が一時コピーを作り、そのルートで実行する」は DESIGN §2.2 の要求と一致し、`--skip 'CoreDependencyTests.*packageHasNoExternalDependencies'` の名前を保つ方針も DESIGN と一致する。X34 は同名ダミーで skip の一致を実測している。
- 現行 CI のジョブ ID・runner（`xcode-27`、`ubuntu-24.04`＋`swift:6.4.2-noble`）・Linux の native build system の扱いはカードの記述と一致する。既存の macOS ジョブに Core 単体ビルドを足すのも競合しない。
- `copy_root`／`spm` のフラグ（`--scratch-path`、`--cache-path`、`--config-path`、`--security-path`、`CLANG_MODULE_CACHE_PATH`、`SWIFTPM_MODULECACHE_OVERRIDE`）は現行テストと Phase 1 の実測で使われたもので、`swift build/test/package` のヘルプにも存在する。macOS の `xcrun swift`、Linux の `swift` の切替も妥当。
- `CoreDependencyTests` のコピー対象（`Package.swift`、`Sources/`、`Tests/`）にシンボリックリンクは無く、サイズも小さい（約 320K＋356K）。`Package.resolved`・`.build`・`.swiftpm` をコピーしない方針は §2.1.1 の「lockfile があると空グラフでも fetch が起きる」の回避として正しい。

## 未確認・推測

- 実 HTTPS の TCA を trait 無効で解決したときに fetch が起きないこと（T15 の初回確認）。Phase 0 の F1–F7 は `file://` のみ。
- `@ObservableState` の衝突が 1.26.0／1.26.2 の両方で必ず起きるか（PR-P2 の実測は 1.26.2）。ただし `Observation.Observable` の修飾と Core の型名から、同一ファイルでは起きる可能性が高い。T01 で確認する。
- `swift package resolve --version` が既存 pin を下げられるか（上記 中 4）。SwiftPM のソースを追っていない。
- `swift package dump-package` が依存解決を行わないこと（上記 軽微 4）。ヘルプと実装の記憶からの推測。
- `swift:6.4.2-noble` に `python3` 実行ファイルがあるか（上記 軽微 8）。
- 実 TCA を介した `MainActor.assumeIsolated { reduce(&state, action) }` の型検査・実行時の隔離チェック（カードは簡易シグネチャの型検査だけを記録し、T01 に送っている）。カードの hedge は妥当。
- Xcode 27.2 の `xcodebuild`／シミュレータでの iOS 17 配置先ビルド（§6.2 の iOS ブロック）は未実行。`--sdk`／`--triple` オプションの存在だけ確認した。

## 対応（Codex）

| 指摘 | 対応 | 内容 |
| --- | --- | --- |
| 重大 1 | 反映 | §2・§3.1 で、Core を import しない `SmokeFixture.swift` と Core の探索・仕様を使う `StoreSmokeTests.swift` に分割。両方を `#if TCA` で囲い、所有ファイル表に掲載した。 |
| 中程度 2 | 反映 | §3.3 に版別 matrix、`TCA_VERSION`、必須チェック名、`fail-fast: false`、CI の `--scratch-path`・`--cache-path`、失敗時も成果物を保存する YAML 骨組みを記載。Linux では成立した版だけを `matrix.include` に追加する。 |
| 中程度 3 | 反映 | §2・§3.3 で、ダミー対照の manifest とソースを `ci.yml` の heredoc で `$RUNNER_TEMP` に生成すると決定。無効・有効のグラフ、モジュール、テスト件数の期待値を記載した。 |
| 中程度 4 | 反映・ローカル検証 | §5 I3 に初回解決が 1.26.2 より新しい場合の試験を追加。§6.2 に、一時 `exact:` manifest で作った lockfile を配布時と同じ `from:` のコピーで検証する代替手順を記載。Swift 6.4.2 の `file://` 実験では 1.26.3 から 1.26.0 と 1.26.2 への版指定 resolve が各終了コード 0 で、pin は各タグの revision に一致。1.26.0 の `exact:` 由来 lockfile を移した strict ビルドも終了コード 0。実 TCA と Linux は I3 で確認する。 |
| 中程度 5 | 反映 | §5 に macOS の 1.26.0／1.26.2 の 2 セルを必須と明記。どちらの失敗でも止めて診断とともにユーザー判断を求め、Core の変更が必要な場合は編集せずに止めて報告する。 |
| 軽微 1 | 反映 | §4 に実作業ツリーでの `git status --porcelain -- Package.resolved` の前後確認と、今回生成分の扱いを追加。 |
| 軽微 2 | 反映 | §3.1 で、反例比較に必要な fixture の `Action: Equatable` と、アダプターの型引数に追加の制約を設けない方針を明記。 |
| 軽微 3 | 反映 | §6.2 はセルごとに新しい Bash を起動し、§6 の前置きと同じシェルで続けると明記。 |
| 軽微 4 | 反映 | §3.2 で `dump-package` も隔離コピーで実行し、`StateCheckCore` の空の依存配列と既存ターゲット全体の TCA 向き依存辺を検査する。 |
| 軽微 5 | 反映 | §4 に同期プローブの公開宣言 0 をソースレビューで確認する方法を追加。 |
| 軽微 6 | 反映 | §4 に DESIGN §2.1 を根拠として記載し、ローカル path の Core 専用利用側確認を PR-TCA0 に位置付けた。 |
| 軽微 7 | 反映 | §3.3 に将来既定 trait を併用する `--traits defaults,TCA` と利用側 manifest の `.defaults` を追記。 |
| 軽微 8 | 反映 | §3.3 に、採用した Linux 有効セルのコンテナで必要に応じて `python3` をインストールする手順を追加。 |
| 軽微 9 | 一部反映 | §6.1 で Core 単体と無効全体の `find` と期待値を分け、式を括った。`*.o` 不在は条件にしていない。X34 の無効側では空モジュールにもオブジェクトがあり、`nm` で見える定義はツールチェーン由来だったため、確認対象をアダプター実装・TCA テストの定義シンボルにした。 |
| 軽微 10 | 反映 | §6.2 で正規化した全 pin をビルド・テスト・再ビルド後に比較し、`originHash` とバイト差分は診断用にした。 |
| 軽微 11 | 反映 | §2 の所有ファイル表から `README.md` と参照用の `Spikes/Phase2StoreProbe/` を外した。README の担当は §1、スパイクの用途は §2 に記載。 |
| 軽微 12 | 変更なし | 既存の `spm` の引数順はレビューで確認済み。テスト一覧と実行ログの両方で照合する既存手順を維持した。 |
