# PR-TCA3a 実装レビュー（D94）

- レビュー対象: HEAD `a304367`（旧 `1481a72`）の作業ツリーにある未コミットの 3a 実装（X92）。`README.md`、`docs/phase2/MIGRATION.md`（新規）、`Examples/TCAAdoption/`（新規）、`Tests/AcceptanceTests/ExampleTests.swift`、`.github/workflows/ci.yml`、`.github/workflows/stability.yml`、`docs/phase2/cards/PR-TCA3.md` §6.4。
- 方法: 静的のみ。`git status --porcelain`、`git diff`、`nl -ba`、各公開 API の宣言の読み合わせ、リポジトリ内の lockfile とスパイクの lockfile の JSON 比較。ビルドとテストは実行していない（`xcrun swift test --help` で既定値だけ確認）。
- 対象外: `Sources/`、`Tests/StateCheckTCATests/`、`docs/phase2/DESIGN.md`、`docs/phase2/cards/TCA-adapter-deep-review*.md`（X93）。T02・T13（3b）。

## 総評

受け入れの数値はリポジトリ内の成果物と一致した。pin 件数 15／14、TCA の revision 2 件、`Spikes/Phase2T11Migration/` の同版 lockfile との `{identity, state}` 集合の一致、path 依存の pin 0 件は、いずれも `Examples/TCAAdoption/Package.resolved`・`Pins/1.26.0/Package.resolved` から再確認できた。検出数 2 件、縮小後の 2 手 `[swift, mac]`、表示結果 `["swift-result", "mac-result"]` はカード §6.4:215・:219–220 と報告で一致し、テストの期待値（`SearchFeatureStateCheckTests.swift:70–84`）とも一致する。3a は製品ソース・ルート manifest・公開 API を変更しておらず、`git status` の対象もカード §2 の 3a の範囲に収まっている。

文書の記述は公開 API と事実で一致した。`StoreSystem` の初期化引数（`StoreSystem.swift:29–37`）、`StoreEffect` の生成口（`StoreEffect.swift:34–63`）、`wrap`／`wrapAsync`／`checkOpen`／`declareNoDependencies`／`declareAllDependenciesWrapped`（`StoreDependencyScope.swift:15–54`）、`ObservationBudget(wallClock:)` の既定 2 秒（`TestSystem.swift:111–121`）、`ExplorationConfiguration.observationBudget`（`Exploration.swift:12,24`）、`replay(..., observationBudget:)`（`Replay.swift:5–57`）、`expectNoViolations`／`expectViolation(of:_:actions:configuration:)`（`StateCheckTesting.swift:21–57`）、`detail` の `effectBodiesPending, unfinishedEffectIDs=[…]` 形式（`EffectTracker.swift:206–210`）、`isTimingDependent`（`TestSystem.swift:152`）を確認し、存在しない API や誤った引数名はなかった。`Observation` 型（`Results.swift:79`）と Apple の `Observation` の衝突注意も根拠がある。

修正は 3 点（iOS 17 受け入れの扱い、T17 の網羅性、`macos-tca` の版検査）をコミット前、残りを任意の改善とする。いずれも「偽の合格」や「未検証を検証済みと書く」種類の欠陥ではない。

## 1. 重大

なし。受け入れ値を偽って合格させている箇所、製品ソース・公開 API への越境、存在しない API の記載は見つからなかった。

## 2. 中程度

### M1. iOS 17 受け入れの扱いが §4.1 と §6.4 で食い違ったまま

- カード §4.1:103 は今も `--triple arm64-apple-ios17.0-simulator` でのビルド成功を合格条件にしている。一方、§6.4:223 は「§7.2 の版付き iOS triple は両版で `PerceptionCore/SwiftUI/Bindable.swift` の可用性エラー」と記録し、版なし `arm64-apple-ios-simulator` で再実行したと書いている。§6.4:219–220 の表のセルは「成功」のままで、但し書きがない。
- 記録とガイドの記述自体は正直で、`docs/phase2/MIGRATION.md:189` も「The build uses `--triple arm64-apple-ios-simulator` so each dependency retains its own deployment target.」と、使った triple を明示している。問題は、§4.1 だけを読むと版付き triple が通ったと読めること、そして版付き triple を試す利用者・3b の担当が同じ依存エラーに当たるのに、ガイドにその落とし穴がないこと。
- 推奨: (a) §4.1:103 の iOS 行に「版付き triple は推移依存の可用性エラーで失敗するため版なしで確認した（§6.4）」を 1 文足す、(b) §6.4:219–220 のセルを「成功（版なし triple。版付きは依存側で失敗）」にする、(c) `MIGRATION.md:189` に版付き triple の失敗と回避を 1 文足す。あわせて失敗時の診断文字列を 1 行引用すると、次に同じ問題を踏む人が照合できる。

### M2. T17 は引数に載せた名前しか検査しない（マーカーの網羅性）

- `ExampleTests.swift:76–85` の `markdownSnippet` は、開始マーカー直後が `swift` フェンス、閉じフェンス直後が終了マーカー、という厳密な形を要求しており、位置ずれ・欠落の検出力は高い（終了マーカーの先頭一致で `begin + 2 < end` を検査しているので、順序の入れ替えも落ちる）。8 組すべてがこの条件を満たすことも静的に確認した。
- 一方で、検査対象は `:87–96` の引数リストに載った名前だけである。文書に新しいマーカーを足して引数を足し忘れると、そのスニペットは無検査のまま残る（既存の 5 件も、README 側のマーカーを別名にすると引数側が落ちるので検出できるが、追加側は検出できない）。さらに `sourceSnippet`（`:68–74`）は本文が空でも `begin < end` だけで合格するため、原文と文書の両方が空になると一致で通る。同名マーカーが 1 文書に 2 組ある場合も最初の組だけを見る。
- 推奨: (a) `README.md` と `docs/phase2/MIGRATION.md` の `<!-- snippet: … -->` を走査して、引数の `(name, docPath)` 集合と一致することを検査するテストを 1 件足す、(b) `markdownSnippet` に抽出結果が空でないことの検査を足す、(c) 開始・終了マーカーが各 1 回だけであることを要求する。いずれも数行で、偽合格の余地が減る。

### M3. `macos-tca` の adoption ステップが、解決された TCA の版と revision を検査していない

- `ci.yml:249–272` は、matrix の版に応じて `Pins/1.26.0/Package.resolved` か既定の lockfile を選び（`:257–261`）、`--only-use-versions-from-resolved-file` でテストし（`:269`）、最後に `cmp "$lock" "$example/Package.resolved"`（`:272`）で前後の一致を見る。ただし `cmp` の比較元は自分がコピーしたファイルなので、**別版の lockfile をコピーしてしまっても `cmp` は通り、その版を「1.26.0 で検証した」と記録できてしまう**。ルート側の同じジョブは `pin()`（`:198–210`）で版・revision を検査しており、非対称である。
- 推奨: adoption ステップにも `pin()` 相当（`swift-composable-architecture` の `version == $TCA_VERSION` と revision 非空）と、`git -C "$area/build/checkouts/swift-composable-architecture" rev-parse HEAD` の一致を足す。カード J4 の「両版で strict にテストする」の実効性はここで担保される。

## 3. 軽微

1. **計測値の証跡がリポジトリ外だけにある。** カード §6.4:213–226 は 295／331 件、9 手→2 手、所要 120.827／113.824 秒などを記録するが、ログの場所は書いていない（報告は `/private/tmp/claude-501/s/737580278225/scratchpad/x92/` と一部ファイル名だけを示す）。PR-TCA1・PR-TCA2 の記録は scratchpad のパスとファイル名を残している。カードに `x92/` のパスと `t11-<版>/{ios.log,warnings.txt}`、`trace.sh` の出力名を足すと 3b と再レビューが照合できる。
2. **`swift test --no-parallel` の案内。** `README.md:109` と `MIGRATION.md:183` は TSan・高負荷時に `--no-parallel` を案内する。検証済みツールチェーンの `xcrun swift test --help` は `--parallel/--no-parallel … (default: --no-parallel)` と表示するため、この環境では既定で直列であり、案内は「明示的な並列実行を避ける」という意味になる。既定が直列であること（または並列で落ちた実測は明示的な並列実行だったこと）を 1 文添えると誤解が減る。カード §5 の指示自体は満たしている。
3. **観測予算の説明が調査文書の推奨より薄い。** `docs/phase2/observation-budget-investigation.md:100` の案 A は、①予算が MainActor の待ち行列を含む壁時計であること、②`.serialized` は suite 内だけなので別プロセス・別ターゲットも選択肢、③予算の指定、④`Timing dependent: yes`、⑤隔離期限 2 秒固定、を挙げる。README `:107–109` とガイド `:179–185` は③④⑤を満たすが、①と②（`:94`、`:93`）がない。矛盾ではないが、利用者が切り分ける助けになる。
4. **診断一覧に 2 つの理由がない。** `StoreEffect.UnobservedReason`（`StoreEffect.swift:14–19`）は `unattributedEffect` と `cancellationUnconfirmed` も持つが、ガイド `MIGRATION.md:172` の列挙にない（カード §3.2 の表も同じ）。`.redacted` で `detail` が消えたとき、利用者はコードからしか理由を知れない。列挙に足すか「代表例」と断る。
5. **例のパッケージは展開先ディレクトリ名に依存する。** `Examples/TCAAdoption/Package.swift:20–22` は `.product(package: "swift-statecheck")`、`:13` は `.package(path: "../..")` なので、identity が clone 先ディレクトリ名になる。ガイド `:197` は 1.26.0 の手順でだけ「root directory is named `swift-statecheck`」と言及するが、既定の `:194` のコマンドにも同じ前提がある。1 文を共通化する。
6. **README の `from:` 案内が日本語の内部設計文書へのリンクのみ。** `README.md:49` は英語の利用者を `docs/phase2/DESIGN.md#23-利用側の宣言と-xcode` へ送る。J5 の範囲内だが、`from:` の 3 行例を README に置くほうが読み手に優しい（公開版が決まるまでの暫定でもよい）。
7. **カード §6.4 に §4.1:104 の記録項目が 2 つ足りない。** 移行差分の記録が求める「ほかの platform の検証範囲」と「製品側で本体の実行隔離が変わった点」が明示されていない（`:214` は試行側の隔離と別 actor への委譲だけを書く）。README `:15` とガイド `:189` から読み取れるが、§6.4 に 1 行ずつあると 3b の記録と揃う。
8. **共有ワークツリーで X93 が同時に書き込んでいる。** レビュー開始時の `git status` は 3a の 5 ファイルと `Examples/`・`MIGRATION.md` だけだったが、レビュー中に `Sources/StateCheckTCA/EffectTracker.swift`、`Sources/StateCheckTCA/StoreSystem.swift`、`Tests/StateCheckTCATests/StoreIsolationTests.swift`、`Tests/StateCheckTCATests/StoreTrialProbe.swift`、`docs/phase2/DESIGN.md` が変更された（X93 の範囲）。3a の差分には含まれないので本レビューの対象外だが、コミット時は 3a のファイルだけを対象にすること。なお X93 は隔離理由に `effectSenderOutlivedBody` を加えるため、`MIGRATION.md:174` の一覧はそのコミット後に古くなる（3a の欠陥ではないが、続けて直すのが安い）。
9. **仕様が固定結果の書式を前提にしている。** `SearchFeatureStateCheckTests.swift:13` の `["\($0)-result"]` は `SearchIndex.results(for:)` の固定出力を仕様側で再現している。提示用の例としては妥当だが、ガイド `:46` で「固定の検索結果を使う例なので、期待値も固定」と 1 句あると、実サービスに写すときの誤解が減る。

## 4. 確認した整合（根拠）

| 検査 | 結果と根拠 |
| --- | --- |
| pin 件数・版・revision | 1.26.0 は 15 件・`e2fa1df…`、1.26.2 は 14 件・`377da40…`。`Examples/TCAAdoption/Package.resolved`（14 件）と `Pins/1.26.0/Package.resolved`（15 件）から確認。カード §6.4:219–220 と一致 |
| スパイクとの pin 集合 | 両 lockfile の `{identity, state}` は `Spikes/Phase2T11Migration/Package.resolved`・`Pins/1.26.0/Package.resolved` と完全一致（差分 0）。path 依存 `swift-statecheck` の pin は 0 件 |
| 検出数・縮小結果 | テスト 2 件（`SearchFeatureStateCheckTests.swift:57,70`）、`steps.count == 2` と `[swift, mac]`（`:79–83`）。カード §6.4:215 と一致 |
| バグ版の作り | `SearchFeature.swift:74–84` が内部応答で `appliedQuery` を更新し、`appendsResults` だけ追記する。外部入力は `.searchQueryChanged` のみ（`:18–26`）、Effect の送信は内部 `.searchResponse` |
| 依存の隔離 | 試行ごとに `SearchFeature` と `SearchIndex` を生成（`SearchFeatureStateCheckTests.swift:30,35`）、`wrapAsync` で包み（`:36–40`）、`declareAllDependenciesWrapped()`（`:41`）、停止後に `checkOpen()`（`:38`）。API は `StoreDependencyScope.swift:26–54` と一致 |
| Effect の扱い | 製品は native `.run` と `await send`（`SearchFeature.swift:56–58`）、試行は `StoreEffect.run` と `send`（`:48–50`）。`StoreEffect.run` の本体は `@MainActor @Sendable`（`StoreEffect.swift:41`）、`Send.callAsFunction` は `@MainActor`（`:9`） |
| T17 のマーカーとフェンス | README 6 組・ガイド 2 組すべてで、開始マーカー直後が `swift` フェンス、閉じフェンスが終了マーカーの直前。README とガイドの `tca-trial-factory` はソースの抜粋と完全一致（静的に抽出して比較） |
| 文書のコードとソースの一致 | `SearchFeature` のコマンド変換、`Specification`／`ActionKind`（`ActionGenerator.swift` の `init(_:weight:isEnabled:action:)`）、`Invariant(_:_:)` と一致 |
| 参照リンク | `MIGRATION.md` の `../../Examples/…`、`../../Spikes/…`、`../../Sources/…`、`cards/PR-TCA1.md#52-…`、`cards/PR-TCA2.md#52-…`、`DESIGN.md#33-…`、README の `docs/phase2/DESIGN.md#23-…` はすべて到達できる |
| CI のコピー範囲 | T17 を実行する 4 ジョブ（`ci.yml:35–39`、`:126–130`、`:182–187`、`stability.yml:132–136`）すべてに `Examples` と `docs/phase2/MIGRATION.md` が入る。`linux-core`（`ci.yml:90–92`）は `StateCheckCoreTests` だけなので変更不要 |
| `macos-tca` のディレクトリ名 | 例の path 依存 identity を `swift-statecheck` に揃えるため、作業コピーを `on-<版>/swift-statecheck` に変えている（`ci.yml:178`）。`copy_root` の `mkdir -p` が親を作るので順序も問題ない |
| 既存ジョブへの影響 | `macos` の「TCA 成果物なし」検査は `$check/core`・`$check/all` の scratch だけを走査し、コピーした `Examples` は含めない（`ci.yml:57–61`）。`linux-integration` の `find "$check"` はファイル名一致のみで、例のファイル名は一致しない（`:144`） |
| 所有範囲 | レビュー開始時の `git status` で 3a のファイル以外の変更はなく、`Sources/`・ルート `Package.swift`・`Tests/StateCheckTCATests/` に 3a の差分はない |

## 5. コミット前に必要な修正

1. **M1**: カード §4.1:103 と §6.4:219–220 に版付き triple の但し書きを入れ、`MIGRATION.md:189` に落とし穴と回避を 1 文足す。
2. **M2**: T17 に「文書の全 `snippet` マーカーが引数に載っているか」の検査を足し、抽出結果が空でないこととマーカーが 1 組だけであることを要求する。
3. **M3**: `ci.yml` の adoption ステップで、解決された TCA の版と revision（checkout の HEAD を含む）を検査する。

任意（安価な順）: 軽微 1（`x92/` のログパスをカードに追記）、8（`effectSenderOutlivedBody` を `MIGRATION.md:172–174` に追記）、3・4（観測予算の説明と診断一覧の補完）。

## 6. 付記

- 3b（T02・T13）と `DESIGN.md` の改訂は範囲外。`docs/phase2/cards/TCA-adapter-deep-review*.md` は X93 の成果物で、本レビューでは触れていない。
- カード §6.4:213 の「実差分は 600 行」は、3a の新規 5 ファイル（425 行。lockfile を除く）と、追跡ファイルの増減のうち X93 の分を除いた 175 行（`ci.yml` 41、`stability.yml` 5、`README.md` 63、`ExampleTests.swift` 46、カード 20）の合計と一致する。
- 本レビューは静的検査のみで、X92 の実行ログ（scratchpad）は参照していない。したがって「テストが通った」ことの裏付けは、リポジトリ内の lockfile・スニペット・テスト期待値との整合までである。

## Codex の対応

- M1（対応）カードの受け入れ条件・実測表・再現コマンドを、版なし triple でビルドし、例のテストの実 triple が iOS 17 であることを検査する手順に揃えた。版付き指定で起きる PerceptionCore の可用性エラーと回避手順をガイドにも記載した。
- M2（対応）T17 は README とガイドの開始・終了マーカーを全走査し、照合引数から生成した一覧と比較する。ソースと文書の抽出は各マーカーが一度だけ現れ、抜粋に本文がある場合に通る。
- M3（対応）adoption ステップはコピーした lockfile から TCA pin が 1 件で指定版と一致し、revision を持つことを検査する。strict テスト後に、その revision を TCA checkout の HEAD と照合する。
- 軽微 1（対応）カード §6.4 に X92 の iOS ビルド・警告集計・反例・ルートテスト・CI 計時ログの場所を記載した。
- 軽微 2（対応）Swift 6.4.2 のヘルプと両フレームワークの実測を照合した。フラグなしでは Swift Testing が並列、XCTest が直列。明示 `--parallel` では両方が並列、明示 `--no-parallel` では両方が直列になる。README とガイドに反映し、X73 の失敗がフラグなしで起きたことをガイドに明記した。
- 軽微 3（対応）観測予算に MainActor の待ち時間が入ること、`@Suite(.serialized)` の範囲、別プロセスで実行する手段、隔離確認の固定上限を README とガイドに追記した。
- 軽微 4（対応）ガイドの診断一覧に `unattributedEffect` と `cancellationUnconfirmed` を追加した。
- 軽微 5（対応）両版の実行に共通するチェックアウト名 `swift-statecheck` の前提と、その理由を記載した。
- 軽微 6（対応）README に公開版用の `from:` の宣言例を掲載した。版は変数で示し、公開前の導入例には `branch: "main"` を使う。
- 軽微 7（対応）カード §6.4 に、製品側のネイティブ Effect 本体の実行隔離と、例を検証したプラットフォームの範囲を記載した。
- 軽微 8（対応）隔離理由に `effectSenderOutlivedBody` を追加した。2c の後に 3a をコミットする前提で、各 PR のファイル所有を維持した。
- 軽微 9（対応）検索依存がクエリごとに固定結果を返すため、例の仕様が期待値を直接記述できることをガイドに補足した。

## D99 再確認

- 対象: X97 が D94 の指摘に対して行った未コミット修正（HEAD `a304367`（旧 `1481a72`）の作業ツリー）。`README.md`、`docs/phase2/MIGRATION.md`、`Tests/AcceptanceTests/ExampleTests.swift`、`.github/workflows/ci.yml`、`docs/phase2/cards/PR-TCA3.md` と、照合に必要な `Sources/` の宣言だけを静的に確認した。ビルド・テストは実行していない。以下の行番号は X97 後（再確認時点）のもので、D94 本文の行番号は修正前のためずれている（例: D94 の `ExampleTests.swift:76–85` は現在 `:93–102`）。

### 指摘ごとの判定

| 指摘 | 判定 | 根拠（現行行）と補足 |
| --- | --- | --- |
| M1 iOS 17 の受け入れ | 解消 | `PR-TCA3.md:103` は版なし `--triple arm64-apple-ios-simulator` とし、版付き直接指定の可用性エラーを明記。`§6.4:220–221` のセルは「版なし triple で成功。版付き指定は可用性エラー」、`:224` に失敗の記録、`§7.2:277–280` の再現コマンドも版なし triple と実 triple の grep に揃っている。`MIGRATION.md:193` に落とし穴と回避がある。D94 M1 の最後の「失敗時の診断文字列を 1 行引用」だけは未対応（ファイルとエラー種別のみ）だが、これは任意の補足。 |
| M2 T17 のマーカー網羅性 | 解消 | `ExampleTests.swift:77–80` の `uniqueIndex` が各マーカーの一意性を要求し、`:83–90` の `sourceSnippet` は空白のみを nil、`:93–102` の `markdownSnippet` は開始直後の `swift` フェンスと閉じフェンス位置を厳密化。`:104–114` が README とガイドの実マーカー集合を引数由来の期待集合と双方向比較する。README 6 組・ガイド 2 組は `:58–67` の引数と一致し、テストは 10 ケース（8＋2）になる。未登録・重複（文書／ソース）・終了欠落・フェンス位置ずれ・空白のみ（文書／両方）の負例は X97 報告にある。残る限界は、走査対象文書が `:104` に 2 つ固定されているため将来 3 つ目の文書を足すとその未登録マーカーが検査外になることと、`<!-- snippet : x -->` のような誤記は `contains` に拾われないこと。現行 2 文書では偽合格の経路は見つからない。 |
| M3 adoption の版・revision | 解消 | `ci.yml:263–273` がコピーした lockfile の TCA pin を 1 件・`version == $TCA_VERSION`・revision 非空で検査し、`:284–285` で前後の `cmp` と checkout HEAD の一致を見る。D94 の偽合格（別版 lockfile をコピーしても `cmp` が通る）はテスト前に落ちる。ジョブ上限 30 分（`:152`）に対し adoption は X97 実測で約 56 秒／版、X92 記録で約 114–121 秒／版なので余裕がある。ルートの `pin()` との非対称も解消した。 |
| 軽微 1 証跡パス | 解消 | `PR-TCA3.md:228` に `x92/` のパスと `t11-<版>/{ios.log,ios-unversioned.log,ios-{target,deployment}.txt,trace.log,warnings.txt}` などのファイル名がある。実在はリポジトリ外のため静的には確認できない。 |
| 軽微 2 `--no-parallel` | 解消 | `README.md:115` と `MIGRATION.md:183–185` が、フラグなしでは Swift Testing が並列・XCTest が直列、明示 `--no-parallel` で両方が直列、という実測に合わせて書き直されている。D94 の前提（ヘルプの既定表示）も `MIGRATION.md:183` で補足された。実測ログは `x97/parallel-run/` でリポジトリ外のため、数値そのものは静的には再現していない。 |
| 軽微 3 観測予算の説明 | 解消 | MainActor の待ち時間が予算に入ること（`README.md:113`、`MIGRATION.md:179`）、`.serialized` の適用範囲と別プロセス実行（`README.md:115`、`MIGRATION.md:187`）、隔離確認の固定 2 秒（`README.md:117`、`MIGRATION.md:181`）が両方にある。 |
| 軽微 4 診断一覧 | 解消 | `MIGRATION.md:172` に `unattributedEffect` と `cancellationUnconfirmed`、`:174` に `effectSenderOutlivedBody` が入り、`StoreEffect.swift:14–19`、`StoreSystem.swift:97–98`、`StoreDependencyScope.swift:62–63` の名称と一致する。カード `§3.2:79`・`:81` の計画表は更新されていないが、「主な原因」の列挙なので矛盾ではない。 |
| 軽微 5 チェックアウト名 | 解消 | `MIGRATION.md:195` に両版共通の前提と理由があり、カード `§3.3:89` と `§7:232` も同じ前提を示す。 |
| 軽微 6 `from:` の例 | 解消 | `README.md:49–55` に公開版向けの宣言例がある。`stateCheckVersion` は `DESIGN.md:164–169` と同じ変数前提で、README 単体では定義が見えない。必須ではないが、`let stateCheckVersion: Version = "…"` の 1 行があるとコピーしやすい。 |
| 軽微 7 記録項目 | 解消 | `PR-TCA3.md:215` に製品側のネイティブ `.run` 本体の実行隔離、`:224` に例を検証したプラットフォームの範囲（macOS のみ、Simulator・他 OS は範囲外）がある。 |
| 軽微 8 隔離理由 | 解消 | `MIGRATION.md:174` に `effectSenderOutlivedBody` が入る。実体は `Sources/StateCheckTCA/EffectTracker.swift:51,90–94` にあり、これは 2c 側のコミットに含まれる。3a を単独で先にコミットすると、ガイドが未実装の診断名を先に載せるため、コミット順は 2c → 3a を守る必要がある。 |
| 軽微 9 固定結果の仕様 | 解消 | `MIGRATION.md:46` に、検索インデックスがクエリごとに固定結果を返す例なので期待値を直接書ける、と補足された。 |

### 新規（いずれも軽微・任意）

1. **`MIGRATION.md:193` の語順。** 最初に「Both versions also build the tests for `arm64-apple-ios17.0-simulator`」と書いてから、その triple を直接渡すと失敗すると警告し、実際に使う版なし triple は 3 文目に出る。事実は正しいが、最初の 1 文だけを読むと版付き triple を使ったように読める。版なし triple を先に示し、その結果としてテストターゲットが iOS 17 になる、と並べ替えると読み違いが減る。
2. **`README.md:52–54` の `from: stateCheckVersion`。** 変数の型と定義が README にないため、そのままコピーすると未定義識別子になる。`DESIGN.md` と同じ変数前提なので誤りではないが、`Version` の 1 行を添えると自己完結する。
3. **カード `§3.3:93` の古い引用（X97 由来ではない）。** 「既存の抽出は開始マーカーより後の最初の `swift` フェンスを文書の末尾まで探す（ExampleTests.swift:75–82）」は、3a 後は該当行が `uniqueIndex`／`sourceSnippet` になり、旧 `readmeSnippet` は存在しない。計画時点の「変更前」の記述としては読めるが、引用行は現行コードと一致しない。コミット前に直すなら「変更前の抽出」と明記するか、行番号の引用を外す。

### 総評

M1–M3 の必須 3 件は、仕様（カード・ガイド）と実装（T17・CI）の両方で解消している。M2 の coverage テストは双方向の集合比較で、M3 は版・revision・checkout HEAD を追加しており、D94 が指摘した偽合格の型（未登録マーカー、別版 lockfile）は現行の内容では再現しない。X97 の 3a に関する変更は 3a のファイルに収まり、製品ソース・ルート manifest・公開 API への越境もない（`Sources/` の差分は 2c の範囲）。

残るのは文言と計画文の行番号だけで、API の矛盾・未検証の断定・新しい偽合格の経路は見つからない。軽微 1 のログ、軽微 2 の並列既定、T17 の 10 ケースと CI の実行結果は `x97/` の外部証跡に依存するため、この静的再確認では数値そのものを再現していない。

**コミット可（必須修正なし）。** 条件は、2c を先にコミットしてから 3a のファイルだけを対象にすること（`effectSenderOutlivedBody` と `MIGRATION.md:174` の整合のため）。新規 1–3 は任意の仕上げで、コミットを止めるものではない。本再確認では git の add・commit などは行っていない。
