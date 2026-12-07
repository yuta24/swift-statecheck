# PR-TCA3 カード レビュー（D81）

- 対象　`docs/phase2/cards/PR-TCA3.md`（未コミット、C79 の下書き、323 行）
- 基点　`main` の `836d6ea`（旧 `6ef87ac`）
- 方法　静的レビューのみ。ビルド・テスト・ネットワーク・Xcode 操作は実行していない。カードの主張を DESIGN、PR-TCA0/1/2、`README.md`、`Package.swift`、`Tests/AcceptanceTests/ExampleTests.swift`、`.github/workflows/ci.yml`、`Sources/`（公開 API と行番号）、`Spikes/Phase2T11Migration/`、`docs/phase0/package-traits.md`、`docs/phase1/phase1-audit.md` と突き合わせた。行番号はすべて `nl -ba` の値。
- 制約　`docs/phase2/cards/TCA-adapter-deep-review.md` と `docs/phase2/observation-budget-investigation.md` は別作業中なので読んでいない。

## 総評

DESIGN の PR-TCA3（§5 の T02・T11・T13）と U2.4 (a) をほぼ漏れなく扱っている。T02 の枝刈り検査（pin・グラフ・checkout・成果物・解決ログ）、T11 の両版＋2 配置先、T13 の GUI と `xcodebuild` の 3 構成は、DESIGN の要求項目と 1 対 1 で対応する。PR-TCA1 の T11 結論表・FINDINGS（未走行経路、`reportIssue` の差、`IdentifiedAction` 制約）と PR-TCA2 §5.2 の申し送り（観測予算・直列実行）も、言い過ぎずに取り込んでいる。引用した API 名・パス・行番号・版・pin revision は、下記の 1 件（TCA pin の件数）を除いて実リポジトリと一致した。製品ソース・ルート manifest・公開 API を変えない範囲設定も妥当で、停止条件は PR-TCA1/2 の水準を保っている。

重大な欠陥はない。ただし、受け入れの実行可能性に関わる中程度が 5 件ある。うち 3 件（T17 のガイド照合、T02 の pin 件数、HTTPS 未実施時の扱い）はそのまま実装すると「合格条件が成立しない」か「未達を未検証として通過させる」経路になる。残り 2 件（iOS Simulator 実行の 3a への前借り、DESIGN:176 のルート検証手順の未割当）は担当分割と DESIGN 対応の抜けである。これらを直せば実装に進められる。

## 重大

なし。

## 中程度

### M1. T17 の照合を移行ガイドへ広げる手順が未定義（実装不能な記述）

- カード:33 は「T17 のスニペット照合（ExampleTests.swift:54–98）の引数に、README とガイドの TCA スニペットを加える」、カード:88 は「README とガイドに載せる部分は `// snippet:begin` / `// snippet:end` で囲み、T17 で照合する（ExampleTests.swift:65–98）」、カード:100 は「両版と trait 無効のルートで、T17 の新しい引数が合格する」とする。
- しかし現行ハーネスは README 固定である。`Tests/AcceptanceTests/ExampleTests.swift:76–82` の `readmeSnippet` は `README.md` を読む前提で、:92 も `Self.read("README.md")` を直書きしている。引数の組は `(name, sourcePath)` の 2 要素（:84–90）で、文書側のパスを受け取る余地がない。
- さらにマーカー規約が 2 種類ある。ソース側は `// snippet:begin <name>`（:66–72）、文書側は `<!-- snippet: <name> -->`（:75–81）。ガイド `docs/phase2/MIGRATION.md` は Markdown なので後者を使うが、カードは `// snippet:begin` だけを書いている。
- 影響　「引数を加える」だけでは `docs/phase2/MIGRATION.md` のスニペットを照合できず、ガイドだけが無検査のまま残る（偽合格）。逆にハーネスを直すなら、`ExampleTests` の変更はカード:33 の「引数に加える」より広い（`readmeMatchesSource` の引数を `(name, docPath, sourcePath)` にし、文書マーカーを読む分岐を足す）。
- 提案　§2 の `Tests/AcceptanceTests/ExampleTests.swift` の行と §3.3 のスニペット段落に、(a) 文書パスを引数化する、(b) 文書側は `<!-- snippet: name -->`、ソース側は `// snippet:begin/end`、(c) README 既存 5 件の呼び出しは `README.md` を渡す形に置き換える、の 3 点を明記する。`AcceptanceTests` が Core だけで読めるというカード:88 の判断自体は正しい（テキスト照合に TCA は不要）。

### M2. T02 の `TCAConsumer` の pin 件数が 1 件ずれる

- カード:112 は「件数と revision が PR-TCA2 の版別 pin（1.26.0 は 15、1.26.2 は 14。PR-TCA2.md:150–151）と一致する」、カード:284 は「pin の一覧を正規化して PR-TCA2 の版別 lockfile と比べる」とする。
- PR-TCA2.md:150–151 の 15 / 14 は**ルート**（`swift-statecheck` 自身）の pin 数で、自分自身は pin に含まれない。`TCAConsumer` はスナップショットの `swift-statecheck` への Git 依存を 1 件持つので、期待値は 16 / 15 になる（TCA と推移依存は同じ revision）。カード:112 は「TCA を直接依存に持つ」ので、その差は `swift-statecheck` の 1 件だけである。
- 影響　このままでは合格条件が構造的に成立せず、実装者は「差があれば記録する」（カード:112）で流すか、不要な調査に入る。どちらも受け入れの意味を弱める。
- 提案　「PR-TCA2 の版別 pin に `swift-statecheck` を加えた 16 / 15」と明記し、比較は `identity == "swift-statecheck"` を除いた部分集合で行う。`Examples/TCAAdoption` 側（path 依存なので自分は pin に入らない）が 15 / 14 であることと区別して書く。

### M3. HTTPS 未実施のまま「未検証として記録」で 3b を閉じられる（T02 の未達を合格にしうる）

- カード:116 は「同じ利用側を `file://` と `https://…` の 2 つの URL で…比べる」を T02 の手順とし、カード:320 も「`file://` と HTTPS の両方で示しているか」をレビュー条件にする。
- 一方カード:263 は `HTTPS_URL="${T02_HTTPS_URL:-}"` とし、「未承認なら空のまま `file://` だけを実行し、HTTPS は未検証と記録する」と逃げ道を用意する。カード:170 の停止条件（J1 の承認がないまま外部公開が必要なら止める）とも整合しない。DESIGN:252 は HTTPS を T02 の合格条件に含めている。
- 影響　J1 が (c)（HTTPS 見送り）になった場合、T02 は未達なのに 3b が「記録して完了」になりうる。
- 提案　どちらかに寄せる。(a) J1 の決定を 3b の**着手条件**に上げ、決まるまで 3b を開始しない（カード:4 の着手条件と同じ扱い）。(b) J1 が (c) なら「T02 は未達。PR-TCA3 の受け入れは T02 を除いて成立」と明記し、§6.4 と PR 説明に残す。少なくともスクリプト内の「未検証として記録する」は、合否を曖昧にしない文言に変える。

### M4. 3a の受け入れが 3b の T13 に依存している（分割の順序と矛盾）

- カード:98 は iOS 17 の行で「Simulator での実行は T13 の `xcodebuild test` で試す」とし、3a の受け入れ表に入れている。カード:159 は 3a → 3b の順で、3a を先に受け入れる。カード:121 以降の T13 は 3b の作業である。
- DESIGN:261 が T11 に求めるのは「macOS 14 / iOS 17 の配置先でビルドし、実行したホスト・シミュレータ OS…を記録する」で、iOS はビルドまでである（PR-TCA0.md:316 と同じ扱い）。Simulator 実行は DESIGN:263 の T13 側。
- 影響　3a の受け入れが、開始前には存在しない 3b の成果物を待つ。3a の完了判定が「未確認」で止まるか、確認せずに合格扱いになる。
- 提案　カード:98 を「両版のビルドと triple の確認まで。Simulator 実行は 3b の T13（§4.3）で行い、その成否を §6.4 に記録する」に変える。CoreSimulatorService の制約（PR-TCA1.md:307、phase1-audit.md:268）は §4.3 と §3.2 の 9 に寄せる。

### M5. DESIGN:176 の「ルートの検証手順を README に載せる」が未割当

- DESIGN:176 は「PR-TCA3 の T13 は…成功した手順と制約を README に載せる。**ルートパッケージの検証手順は macOS の `xcrun swift`（§2.2）を README に載せる**。ルートを Xcode で直接開いた場合の既定動作と `xcodebuild test` は未検証。」と、README への 2 つの追記を求めている。
- カード:51 の Installation 行は Xcode の手順と `branch: "main"` だけを扱い、カード:133 はルートの Xcode 検証を「受け入れには含めない」としている（これは DESIGN と一致）。しかし「ルートの検証は macOS の `xcrun swift` を使う」という 1 文は、§3.1 のどの行にも、§2 の所有ファイルにも現れない。現行 README には開発者向けのビルド・テスト手順の節がない（README.md の見出しは Status / Requirements / Installation / Quick start / Reading a failure / Replaying a saved trace / Keeping secrets / Rules / License のみ）。
- 影響　DESIGN の PR-TCA3 の項目が 1 つ落ちる。Xcode 節を足すときに「ルートは Xcode で開かず `xcrun swift` で検証する」と併記しないと、README 読者が未検証経路に誘導される。
- 提案　§3.1 に 1 行（例 `Development`／`Building this repository`）を足し、`xcrun swift build --build-tests` / `test` と「ルートの `xcodebuild test` は未検証」を書く。入れない判断をするなら §6.4 に理由付きで差として記録する。

## 軽微

1. **`.package(path:traits:)` は「要確認」ではなく API 確認済み**（カード:84）。Xcode 27.2 の `PackageDescription` 6.1 インターフェース（`.../usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/arm64-apple-macos.swiftinterface:233`）に `package(path:traits:)` があり、`_PackageDescription 6.1` 以上で使える。未確定なのは「path 依存でも条件付き依存が枝刈りされるか」の実行時挙動だけなので、「宣言は可能（6.1 の API）。枝刈りは T11/T02 の実行で確認」と書き分ける。
2. **`Variant` の型名**（カード:86）。実在するのは `CartVariant`（`Sources/Examples/CartExample/CartExample.swift:33`）で、README.md:56 は `allowsZeroQuantity` variant に触れるだけで型名を出さない。例の型名を書くなら `CartVariant` に合わせる。
3. **症状の文言が実出力と違う**（カード:141「`detail` に未対応形の理由がなく、未終了 ID だけが出る」）。アダプターは `EffectTracker.boundaryDetail`（`Sources/StateCheckTCA/EffectTracker.swift:204–208`）で `"\(diagnostic ?? "effectBodiesPending"), unfinishedEffectIDs=[…]"` を返すので、理由の位置には `effectBodiesPending` が必ず入り「ID だけ」にはならない。逆に Core 自身が作る場合は `detail` が `nil`（`Sources/StateCheckCore/Exploration/TrialRunner.swift:381`）。README に書く文面は「`detail` は `effectBodiesPending, unfinishedEffectIDs=[…]` の形。未対応形なら `effectBodiesPending` の代わりにその理由（`unsupportedEffect` など）が入る。`detail` が無いこともある」に直す。
4. **T17 の合格 grep が弱い**（カード:213–214）。`grep -F 'ExampleSnippetTests'` は失敗時の `✘ Suite ... failed` 行にも一致する。PR-TCA2 §6.3（PR-TCA2.md:356、:374）と同じく `Suite ExampleSnippetTests passed` にする。
5. **負例の合否が終了コードだけ**（カード:285）。`build` の非 0 だけでは、ネットワーク断やスペルミスでも合格になる。`negative-A.txt` に期待する診断の部分文字列（例 `cannot find 'StoreSystem'`）を照合する条件を足す。カード:113 が「推測」と断っている以上、実測文字列での照合が必要。
6. **検証用タグ**（カード:253）。`0.0.1-t02` は semver の prerelease で、SwiftPM の `exact:` で通るかは版解決の実装依存なので、`0.0.1` のような通常の番号にするか、「prerelease タグが `exact:` で解決できることを最初に確かめる」を手順に入れる。タグの `rev-parse` は既に記録対象（カード:261）なので、そこへ解決可否も足せる。
7. **識別子の導出は推測ではなく仕様**（カード:84）。identity は URL 末尾要素から導出される（`docs/phase0/package-traits.md:192`）。path 依存では末尾ディレクトリ名なので、「推測」を外し、J1 の別名リポジトリ（カード:177）と同じ制約として 1 か所にまとめる。
8. **HTTPS 側の `TCAConsumer` の実行**（カード:116、:284）。DESIGN:252 は有効側で「アダプターを呼べる」ことを求めるので、`test` を両転送方式で実行する（少なくとも 1 回は HTTPS 側で実行し、もう一方はビルドまでとする理由を書く）と明示した方がよい。現状は「ビルド成果物を比べる」までしか読めない。
9. **J5 は現状で決められる**（カード:181）。`git tag` は空（確認済み）なので、公開版が無い間は `branch: "main"` を残す、で確定できる。要判断として残すより、§6.4 の記録項目に落とす方が軽い。J2・J4・J7 も実装者とオーケストレーターで決められる（カード自身が推奨を持つ）ので、ユーザー判断は J1・J3・J6 に絞れる。
10. **3a の見積もりと分割条件の順序**（カード:155、:159）。3a は 640–960 行で M の上限 800 行を跨ぐ。分割の判断を「着手前の見積もり」に置くなら、初回の全体 resolve で選ばれる版（カード:96）と J4 の可否を先に決めてから見積もる、と手順を明示すると迷わない。

## 引用の照合結果（問題なし）

- DESIGN の出典:19・:21・:30・:84・:133・:159・:160・:164・:166–171・:174・:176・:186・:188・:200・:211–213・:215・:219・:223・:225・:234–242・:238・:252・:261・:263・:287・:301・:302 は、いずれもカードの主張と一致（DESIGN:30 = stale response は Phase 3、:84 = trait 無効でも空モジュールを生成、:211 = Core は `detail` なしの `observationBudgetExceeded` を作りうる、:213 = `.redacted` は `detail` を省く）。
- PR-TCA1:282–294（T11 結論表）、:286（外部 Action の対照）、:296–298（MainActor 隔離）、:300–305（アーカイブ +3.06 MB／+2.8〜3.1 秒、+21% も計算一致）、:307（iOS Simulator 未確認）、:309（停止条件）は一致。
- PR-TCA2:150–151（15 / 14 pins、revision）、:155（`Observation` 衝突）、:176–183（並列 TSan で予算切れ、直列で合格）、:178・:372（`--no-parallel`）、:189（本 PR への申し送り）、:197–260（`spm`・`tca_pin`・`seed_cache`）、:281–283（成果物の `find`）、:385–389（ルート lockfile の前後照合）、:51（`NonExternalActionError`）、:113・:187（見積もりと実績）は一致。
- PR-TCA0:28（外部 fixture は一時領域）、:37（`Observation` 衝突の回避）、:316–325（iOS triple）は一致。アンカー `#61-無効外部利用側公開-apiネットワーク不要` は PR-TCA0.md:189 の見出しと一致。
- `phase0/package-traits.md:181`（リモート URL の枝刈り未検証）、:183（trait 無効で import したときの診断は未確認）、:192（identity の導出）は一致。
- `phase1-audit.md:268`（CoreSimulatorService 接続拒否で Simulator 再実行できず）は一致。
- README.md:11–16・:18–37・:25・:39–50・:44・:50・:56・:204、Package.swift:6–12・:20、ci.yml:37・:127・:150（30 分上限）・:183、`ExampleTests.swift:54–98`・:65–98・:84–98 は一致。
- 公開 API 名は実在: `StoreSystem(initialState:isExternalAction:configureDependencies:reduce:)`（`Sources/StateCheckTCA/StoreSystem.swift:29–37`）、`StoreDependencyScope.wrap`/`wrapAsync`/`checkOpen`/`declareNoDependencies`/`declareAllDependenciesWrapped`（`StoreDependencyScope.swift:15–54`）、`StoreEffect.UnobservedReason` の `unsupportedEffect`/`longLivedEffect`（`StoreEffect.swift:14–19`）、`ObservationBudget(wallClock:)`（`Sources/StateCheckCore/System/TestSystem.swift:111–121`）、`isTimingDependent`（同:152）、`expectNoViolations(configuration:)`（`Sources/StateCheckTesting/StateCheckTesting.swift:21–28`）、`expectViolation(of:…configuration:)`（同:50–58）、`ExplorationConfiguration(observationBudget:)`（`Exploration.swift:20–32`）、`replay(…observationBudget:)`（`Replay.swift:9`・`:33`・`:57`）、`ReducerSystem`（`TestSystem.swift:175`）、`SpecificationID: ExpressibleByStringLiteral`（`Specification.swift:4–10`）。
- 診断文字列 `invalidEffectSender`・`externalActionFromEffect`（`EffectTracker.swift:92`・:96）、`synchronousEffectOffMainQueue`（`StoreSystem.swift:129`）、`effectBodiesUnfinished`（同:97）、`dependencyOutsideGate`/`dependenciesUndeclared`（`StoreDependencyScope.swift:62–63`）、`NonExternalActionError`（`StoreSystem.swift:13–15`）は一致。
- `Spikes/Phase2T11Migration/Sources/MigrationFeature/SearchFeature.swift:5`（`.buggyStaleResponse`）・:70（stale response の適用条件）、`FINDINGS-untested-forms.md:16–23`（結果表）・:21（`IdentifiedAction`）・:22（`.merge` の状態不一致）・:33（`reportIssue` の差）は一致。
- PR-TCA1 の結論表と FINDINGS の「`register 0 → …`」は件数ではなく Effect ID の表記（`Spikes/Phase2T11Migration/Tests/MigrationTests/ComposedFormTests.swift:43`）なので、「各 1 回」と矛盾しない。

## ユーザー判断が要る点

1. **J1（T02/T13 の HTTPS 用リポジトリ）**。検証用リポジトリの作成・push は外部公開を伴う。加えて、(a) 別名リポジトリだと package identity が変わり `.product(package:)` の値も変わる、(b) 本来の `origin` に検証タグを残す、(c) HTTPS を見送り T02 を未達として残す、のどれを選ぶか。public/private と認証方法もここで決まる。**M3 のとおり、この決定を 3b の着手条件にするかどうかも併せて決めたい。**
2. **J3（移行ガイドの言語）**。英語（README に合わせる）か日本語（`docs/phase2/` に合わせる）か。利用者向け文書を `docs/phase2/` に置くこと自体の是非も含む。
3. **J6（T13 の GUI 操作）**。GUI をユーザーが行うか、computer use に任せるか。`.xcodeproj` をコミットしない推奨は妥当（`pbxproj` の保守負担）。
4. **M5（ルートの検証手順を README に載せるか）**。DESIGN:176 の 1 文を今回の README に入れるか、差として記録して見送るか。

J2（`Examples/` のパスと導入方式）、J4（CI への追加範囲）、J7（バグ版の形）は、カードの推奨どおり実装者とオーケストレーターで決められる。J5 はタグが無い現状で `branch: "main"` 維持が確定できる。

## Codex の対応

| 指摘 | 判定 | 対応と理由 |
| --- | --- | --- |
| M1 | 対応 | §2・§3.3・§4.1 に文書パスを含む 3 引数、既存 README 5 件の移行、README とガイドの新規照合を明記した。両 Markdown 文書が同じマーカーで照合できるため、既存の抽出処理を共用する。Swift ソースは既存の開始・終了マーカーを使う。 |
| M2 | 対応 | PR-TCA2 §5.2 と X73 の検証成果物で、ルートの pin が 1.26.0 で 15 件、1.26.2 で 14 件であり、`swift-statecheck` を含まないと確認した。T02 の期待値は Git pin を加えた 16 件／15 件。スナップショットの revision を単独で確認し、残りを版別の基準と照合する。T11 の path 依存は 15 件／14 件が期待値。新しい利用側の実測値はいずれも要確認。 |
| M3 | 対応 | J1 で HTTPS の実施方法と承認が確定してから 3b を開始する。HTTPS の延期・未実施では T02 は未達。§7.3 は承認済み HTTPS URL を必須にし、両方式の結果がそろうまで 3b を受け入れない。 |
| M4 | 対応 | 3a の T11 は両版の iOS 17 向けビルドと target triple まで。Simulator 実行、接続制約、実行 OS は 3b の T13 で確認し、結果を記録してからガイドを更新する。 |
| M5 | 対応（掲載判断は保留） | §6.3 に掲載・見送りの影響と掲載の推奨を残した。掲載はユーザー判断とし、見送りなら §6.4 に DESIGN:176 との差と理由を記録する。 |
| 軽微 1 | 対応 | Xcode 27.2 のローカルインターフェースで `package(path:traits:)` が PackageDescription 6.1 の API であることを確認した。path からの trait 有効化は T11、Git URL の枝刈りは T02 の検証項目とした。 |
| 軽微 2 | 対応 | 実在する `CartVariant` を参照し、検索の例も列挙型で切り替えることを明記した。 |
| 軽微 3 | 対応 | `EffectTracker.boundaryDetail` と Core の `TrialRunner` に合わせ、`effectBodiesPending`、未対応形の理由、`detail` が省かれる場合を記載した。 |
| 軽微 4 | 対応 | trait 無効・有効 2 版のテストログで `Suite ExampleSnippetTests passed` を要求した。スイート名だけの照合では失敗行にも一致するため。 |
| 軽微 5 | 対応 | 負例 A は trait だけを外し、解決成功とテストターゲットのビルド失敗を確認する。実測の API 欠落診断を照合する。診断の正確な文言は要確認。 |
| 軽微 6 | 対応 | 両リポジトリで未使用の通常の semver を使い、例と既定値を `0.0.1` にそろえた。`exact:` の検証に prerelease の扱いを持ち込む必要がないため。 |
| 軽微 7 | 対応 | identity の導出を §3.3 にまとめ、J1 で別名を選んだ場合は manifest、pin 検査、方式間比較に反映する手順を記した。 |
| 軽微 8 | 対応 | `TCAConsumer` の両版を `file://` と HTTPS の両方でテスト実行し、合格行を保存する。 |
| 軽微 9 | 対応 | J2 は `Examples/TCAAdoption/` とテストターゲットだけへの導入、J4 は T17 と両版の strict CI、J5 はタグが空の間の `branch: "main"` 維持、J7 は内部応答による結果の追記を確定し、§6.4 の記録項目に移した。J1・J3・J6 と M5 は §6.3 に残した。 |
| 軽微 10 | 対応 | 3a の実装前に一時コピーで最初の全体 resolve の版を記録し、確定した J4 と T17 の範囲を含めて再見積もりしてから分割を判断する。行数と所要時間は暫定。 |

カードの基点を、ローカルの `main` で確認した PR-TCA2b の `ff47666`（旧 `2e7c69a`）に更新した。CI の成功は着手条件として維持し、結果は要確認とした。照合は文書と保存済みの検証成果物を対象とした。

## D86 再確認

- 対象　`docs/phase2/cards/PR-TCA3.md`（342 行、`ff47666`（旧 `2e7c69a`）上の未コミット、基点も `ff47666`（旧 `2e7c69a`）に更新済み）と本レビューの「Codex の対応」表
- 方法　静的のみ。カードを `nl -ba` の行番号で再確認し、`Tests/AcceptanceTests/ExampleTests.swift`、`README.md` のスニペットマーカー、`PR-TCA2.md:149–151`、`Spikes/Phase2T11Migration/` の追跡 lockfile、`EffectTracker.swift:204–208`、`TrialRunner.swift:381`、`ci.yml`・`stability.yml` の一次コピー箇所、`git tag --list`（空）と突き合わせた。ビルド・テスト・ネットワーク・Xcode 操作は実行していない。

### 指摘ごとの判定

| 指摘 | 判定 | 根拠（`nl -ba` の行番号） |
| --- | --- | --- |
| M1 T17 の文書パス | 解消 | カード:33 が `(name, docPath, sourcePath)` と `docPath` の読み込み、既存 5 件への `README.md` の指定を明記。:90 で文書側 `<!-- snippet: <name> -->`＋`swift` フェンス、ソース側 `// snippet:begin/end <name>`、:102 が合格条件、:212–217 の `copy_root` が `Examples/` と `docs/phase2/MIGRATION.md` を複製する。現行ハーネス（ExampleTests.swift:76–82 の `readmeSnippet` が README 固定、:84–90 が 2 引数、:92 が `README.md` 直書き）を直す範囲と一致する。 |
| M2 pin 件数 | 解消 | カード:98 が path 依存で加算なしの 15／14、:116 が 16／15（Git pin 1 件を加算）、:123 が両者の差、:303 が比較手順。根拠は下記のとおり算術的に成立する。 |
| M3 HTTPS 未実施の逃げ道 | 解消 | カード:108（J1 の確定が 3b の着手条件）、:169（未決・見送りなら 3b 保留・T02 未達、両方式がそろうまで受け入れ未達）、:269–270（`T02_HTTPS_URL` の `:?` 必須と `https://` 検査）、:204（記録項目）。旧カード:263 の「未検証として記録」の分岐は消えた。 |
| M4 3a の iOS Simulator 実行 | 解消 | カード:100 が「ビルド成功と triple の確認まで。Simulator での実行と成否の記録は 3b の T13」に変更。実行は :136（§4.3）と :204 に残る。3a の受け入れ表に 3b の成果物を待つ行はない。 |
| M5 DESIGN:176 の未割当 | 解消（掲載はユーザー判断として整理） | カード:53 が条件付きの README 行、:188 が (a)／(b) の選択肢・影響・推奨 (a)、:205 が結論と差の記録。DESIGN:176 が「載せる」と書くため (b) は差の記録が必須で、カードはそう書いている。担当の記載漏れは新規 3。 |
| 軽微 1 `package(path:traits:)` | 解消 | カード:86 が「PackageDescription 6.1 の API（確認済み）」と「path の trait 有効化は T11、Git URL の枝刈りは T02」に書き分け。 |
| 軽微 2 `CartVariant` | 解消 | カード:88 が `CartVariant`（CartExample.swift:33）を参照。 |
| 軽微 3 `detail` の文言 | 解消 | カード:147 が `effectBodiesPending, unfinishedEffectIDs=[…]`、未対応形の理由の差し替え、Core が理由を作る場合と `.redacted` で `detail` が省かれることを記載。`EffectTracker.swift:204–208` と `TrialRunner.swift:381` に一致。 |
| 軽微 4 T17 の合格行 | 解消 | カード:227–229 が `Suite ExampleSnippetTests passed`。スイート名は ExampleTests.swift:53 と一致。ログのパスも PR-TCA2.md:276・:317 と一致。 |
| 軽微 5 負例 A の診断照合 | 解消 | カード:304 が最初の診断を `negative-A.txt` に保存し、実測の部分文字列を `grep -F` で照合、解決エラーや別のコンパイルエラーは不合格とする。 |
| 軽微 6 検証用タグ | 解消 | カード:110 が通常の semver（例 `0.0.1`）、:273 が既定値 `0.0.1`。`git tag --list` は空で、prerelease の懸念は消えた。 |
| 軽微 7 identity の導出 | 解消 | カード:86 が path 末尾ディレクトリ名・URL 末尾要素（`.git` を除く）と仕様として書き、:185 の別名案と :305 の正規化に接続。 |
| 軽微 8 HTTPS 側の `TCAConsumer` 実行 | 解消 | カード:120 が両方式で Core 専用の実行と TCA 有効側の両版の `test`、:303 が両方式での合格行の保存。 |
| 軽微 9 J5 の確定 | 解消 | カード:198（`git tag --list` 空、`branch: "main"` 維持）、:52、:121。ローカルで `git tag --list` が空であることを再確認した。 |
| 軽微 10 3a の見積もり順序 | 解消 | カード:165 が、着手前の初回全体 resolve で版を記録し、確定済みの J4 と T17 の変更を含めて再見積もりしてから分割を判断する、と明記。 |

#### M2 の根拠（16／15 は根拠から言える）

- `PR-TCA2.md:149–151` の 15／14 はルート（`swift-statecheck` 自身）の pin で、各版の TCA revision は `e2fa1df6…`／`377da406…`。ルートは自分自身を pin に含めない。
- 追跡済みの `Spikes/Phase2T11Migration/Pins/1.26.0/Package.resolved` は 15 件、`Spikes/Phase2T11Migration/Package.resolved`（1.26.2）は 14 件で、どちらも `swift-statecheck` の pin は 0 件。path 依存が加算されないというカード:98・:123 の記述と一致し、T11 の期待値の裏付けになる。
- したがって `TCAConsumer`（Git 依存）の期待値は 15＋1／14＋1 の 16／15 で、TCA の依存集合が同じである限り成立する。カード:116 と :303 は「実測は要確認」と留保しており、断定していない。比較元の X73 の同版 lockfile は scratchpad にあり残らない可能性があるが、:303 が同版スパイクの lockfile へ退避するので比較基盤はリポジトリ内にある。

#### 新規

1. **（中程度）`stability.yml` の `tca-repeat` のコピーにガイドと `Examples/` が入らない。** カード:34 は `ci.yml` の 3 か所（:37、:127、:183）だけを挙げ、§2 の所有ファイルに `.github/workflows/stability.yml` がない。J4（カード:197）の CI 範囲も `macos-tca` に限っている。しかし `stability.yml:132–135` も `Package.swift`・`Sources`・`Tests`・`README.md`・`docs/schemas` を一時領域へ複製し、:157–161 で `--skip` 1 件を除く全スイートを 10 回実行する。M1 で T17 が `docs/phase2/MIGRATION.md` と `Examples/` 配下のソースを読むようになるため、このジョブはガイド不在で T17 が失敗する。`repeat`（`stability.yml:19–52`）と `thread-sanitizer`（同:54–73）は実チェックアウト上で実行するので影響しない。`tca-thread-sanitizer` は `--filter StateCheckTCATests`（同:166）なので影響しない。
   - 提案　§2 に `stability.yml`（3a、`tca-repeat` の複製対象に `Examples/` と `docs/phase2/MIGRATION.md` を追加）を足し、J4 の範囲を「一時コピーを行う全ジョブ」に広げる。あるいは T17 のスニペット元を `Tests/` 配下に置き、複製要件を `README.md` とガイドだけに抑える（`Examples/` を CI へ持ち込まない）。どちらでもよいが、現状の記述のままだと夜間ジョブが落ちる。
2. **（軽微）文書マーカーの閉じ側とフェンス位置が未規定。** 既存 README は `<!-- snippet: name -->` と `<!-- /snippet: name -->` の対（README.md:64・121、:127・141 など）だが、カード:90 は開始側とフェンスだけを書き、閉じマーカーに触れていない。抽出（ExampleTests.swift:76–82）は開始マーカー以降の最初の ` ```swift ` を無条件に拾うため、ガイドでフェンスを置き忘れると次のスニペットに一致して偽合格になりうる。文書が 2 つに増える分だけ危険が増す。
   - 提案　§3.3 に「ガイドも同じ対のマーカーを使い、フェンスはマーカーの直後に置く」と書き、T17 は閉じマーカー（またはフェンス位置）まで検査する、と明記する。
3. **（軽微）M5 の README 行に担当がない。** カード:53 は「掲載する場合」の内容だけを書き、§2 の README 行（:32 は 3a、:35 は 3b）にも §6.4（:205 は「3a・3b」）にも担当が割られていない。決定後に書き手が曖昧になる。
   - 提案　§2 の 3a か 3b の README 行に「M5 が掲載なら、ルートの検証手順も」と併記する。
4. **（軽微）15／14 の出典がない。** カード:98・:123 は「この例の実測は要確認」のままで、追跡済みのスパイク lockfile を根拠に挙げていない。上記のとおり件数は一致するので、出典（`Spikes/Phase2T11Migration/Pins/1.26.0/Package.resolved` と `Spikes/Phase2T11Migration/Package.resolved`）を足せる。例のパッケージ固有の差は実測で確かめる、という留保は残してよい。
5. **（軽微）リモートタグの未確認。** カード:110 の「両リポジトリで未使用の…タグ」は、ローカルの `git tag --list` が空（:198）という確認だけに支えられている。J1 (a) は新規リポジトリなので足りるが、J1 (b) を選ぶ場合は `origin` のリモートタグを `git ls-remote --tags` で確かめる手順が要る。
6. **（軽微）§3.2 の 9 の文言が M4 と揺れる。** カード:82 は 3a が「各配置先でのビルドと実行結果…実際に実行した OS」を書くとしているが、M4 の変更で iOS はビルドと triple までで、Simulator の実行は 3b である。「3a は macOS の実行結果と両版の iOS ビルドの triple、3b で Simulator の実行結果」と書き分けると読み違えがない。

### ユーザー判断の整理

- J1（カード:185）、J3（:186）、J6（:187）、M5（:188）は、いずれも選択肢・影響・推奨を備え、決定を先取りしていない。J1 は (a) を推奨しつつ、公開範囲・認証・作成・push・タグ操作の承認をユーザーの条件として残している（:169）。
- 「確定」に移した 4 件はユーザー判断の先取りではない。J5（:198）はローカルの `git tag --list` が空であることをこちらでも確認した。J2（:196）はテストターゲットだけの導入を確定しつつ、製品側 `asEffect()` の経路もガイドの差分として残し、DESIGN:186 の 2 案を消していない。J7（:199）はバグ版の形を確定し、DESIGN:261 の「既存 Feature」との差は :104 に記録済み。J4（:197）は CI の範囲が `macos-tca` に限られており、新規 1 の `stability.yml` を足して初めて「一時コピーの全ジョブ」になる。

### 総評

M1–M5 と軽微 10 件は、いずれも行番号で追える形で解消した。M2 の 16／15 は、ルートの 15／14（`PR-TCA2.md:149–151`）と path 依存の 15／14（追跡済みのスパイク lockfile、`swift-statecheck` の pin 0 件）から導けて、カードも実測を要確認として残している。M3・M4 は合格条件と担当の食い違いを解消し、M5 はユーザー判断として中立に整理された。

新たに生じた問題は 1 件で、`stability.yml` の `tca-repeat` が M1 の変更で T17 を落とす点（新規 1）。カードへ 1 行（§2 と J4 の範囲）足せば済み、他の手順は実行不能になっていない。残り 5 件は文言と出典の軽微で、実装を止めるものではない。カードは、新規 1 を直した上で実装に進められる。

## Codex の対応（D86）

| 指摘 | 対応と根拠 |
| --- | --- |
| 新規 1 | `tca-repeat` のコピーにガイドと `Examples/` がなく、10 回の実行で除外されるのは Core の検査 1 件だけと確認した（stability.yml:132–135、:154–162）。実際にビルド・実行する利用側のソースを T17 でも照合するため、スニペット元は `Examples/TCAAdoption/` に置く。§2 で `stability.yml` を 3a の所有に加え、J4 のコピー変更を T17 を一時コピーで実行する全ジョブに広げた。利用側の strict テストは `macos-tca` の両版で行う。 |
| 新規 2 | README の既存 5 件が同名の開始・終了マーカー対を使い、フェンスがそれぞれの内側に隣接することを確認した。現行の抽出（ExampleTests.swift:75–82）は開始マーカーから文書末尾まで最初の `swift` フェンスを探す。カード §3.3 で、抽出を同名マーカー対の内側に限り、両フェンスの位置とマーカーを確認するよう規定した。 |
| 新規 3 | M5 で掲載が決まった場合の README 追記を 3b の担当として §2・§3.1 に明記した。 |
| 新規 4 | 追跡済みの T11 スパイクの lockfile を読み、1.26.0 は 15 件、1.26.2 は 14 件で、どちらも `swift-statecheck` の pin は 0 件と確認した。§4.1・§4.2 で根拠を参照できるようにし、今回の利用側での実測は要確認とした。 |
| 新規 5 | §4.2・§7.3 に、J1 (b) の着手承認後に `git ls-remote --tags origin` で候補タグを照会し、成功かつ出力が空の候補を使う手順を加えた。リモートタグの照会は実装時に行う。 |
| 新規 6 | §3.2 の 9 に、3a は両版の macOS 実行結果と iOS 17 向けビルドの target triple を記録し、3b は iOS Simulator 実行の成否と実行 OS を記録すると明記した。 |

J1・J3・J6・M5 の判断は §6.3 のまま保留とした。今回は文書とリポジトリ内の実物を照合した。

## D89 再確認

- 対象　`docs/phase2/cards/PR-TCA3.md`（348 行、`ff47666`（旧 `2e7c69a`）上の未コミット）と本レビューの「Codex の対応（D86）」
- 方法　静的のみ。D86 の新規 1〜6 を `nl -ba` の行番号で再確認し、`.github/workflows/stability.yml`（:75–173、:187–203）、`.github/workflows/ci.yml`（:32–38、:122–128、:180–185）、`Tests/AcceptanceTests/ExampleTests.swift`（:54–98）、`README.md` のマーカー対（:64–121 など）、`Spikes/Phase2T11Migration/` の追跡 lockfile と突き合わせた。ビルド・テスト・ネットワーク・Xcode 操作は実行していない。

### 指摘ごとの判定

| D86 の指摘 | 判定 | 根拠（現在の `nl -ba`） |
| --- | --- | --- |
| 新規 1 `stability.yml` の `tca-repeat` | 解消 | カード:35 が `stability.yml` を 3a の所有に追加し、`tca-repeat` の両版の一時コピーに `Examples/` と `docs/phase2/MIGRATION.md` を加える。カード:200（J4）は T17 を一時コピーで実行する全ジョブ（`macos`・`linux-integration`・`macos-tca`・`tca-repeat`）に同じ 2 パスを含める。stability.yml:132–135 のコピーと :154–162 の 10 回実行（除外は `CoreDependencyTests.*packageHasNoExternalDependencies` の 1 件だけ）で、T17 が動く経路が塞がった。`repeat`・`thread-sanitizer` はチェックアウト上（同:19–73）、`tca-thread-sanitizer` は `--filter StateCheckTCATests`（:166、:187–203）で T17 の対象外。 |
| 新規 2 文書マーカーとフェンス | 解消 | カード:93 が README とガイドの `<!-- snippet: name -->` / `<!-- /snippet: name -->` の対、開始マーカー直後の `swift` フェンス、閉じフェンス直後の終了マーカーを規定し、T17 の抽出を同名の終了マーカーまでに限定して両マーカーとフェンス位置を検査するとした。カード:33・:105 も両文書の検査を合格条件に含める。README の既存 5 対（:64–121、:127–141、:147–164、:170–192、:208–230）はフェンスがマーカー対の内側に隣接する。現行 `readmeSnippet`（ExampleTests.swift:76–82）が開始マーカーから文書末尾まで探す弱点は、仕様上閉じた。 |
| 新規 3 M5 の README 行の担当 | 解消 | カード:36 が 3b の README 行に「M5 で掲載が決まった場合は、ルートの検証手順も追記する」と明記し、カード:56 も 3b の担当とする。M5 自体はカード:191 の選択肢のままで、掲載の決定を先取りしていない。 |
| 新規 4 15／14 の出典 | 解消 | カード:126 が `Spikes/Phase2T11Migration/Pins/1.26.0/Package.resolved`（1.26.0、15 件）と `Spikes/Phase2T11Migration/Package.resolved`（1.26.2、14 件）を挙げ、双方で `swift-statecheck` の pin が 0 件と記す。カード:101 も §4.2 の出典を参照する。追跡 lockfile の `pins` を数え、14／15 件・`swift-statecheck` 0 件を確認した。 |
| 新規 5 リモートタグ | 解消 | カード:113 が J1 (b) の着手承認後に `origin` のリモートタグを照会する条件を追加し、カード:271 が `git ls-remote --tags origin "refs/tags/<候補タグ>"` の終了コード 0 かつ出力が空の候補だけを使い、照会失敗時はタグ操作を保留するとする。 |
| 新規 6 §3.2 の 9 の文言 | 解消 | カード:85 が、3a は両版の macOS ビルドと実行結果、macOS ホストの OS、両版の iOS 17 向けビルド結果と target triple を書き、3b は T02・T13 の結果と iOS Simulator 実行の成否・実行 OS を書くと書き分けた。カード:103 の 3a の iOS 17 行（ビルドまで）と一致する。 |

### 新しい矛盾・ユーザー判断

- 新規 1 の追加で、`stability.yml` の `tca_*` のコピーは `tca-repeat` と `tca-thread-sanitizer` が共有する（同:101–173、:187–203）。後者は T17 を実行しないため、`Examples/` を余分に複製するだけで矛盾はない。
- カード:42 は `tca-repeat` の現行コピー対象を列挙した後に「必要な 2 パス」を加えると書いており、カード:35・:200 の追加と整合する。`ci.yml` の `macos`・`linux-integration`・`macos-tca` のコピー箇所（:32–38、:122–128、:180–185）と `stability.yml:132–135` の 4 箇所で、T17 が読む `README.md`・`Tests`・`Examples`・`docs/phase2/MIGRATION.md` がそろう。
- ユーザー判断 J1・J3・J6・M5 はカード:188–191 に選択肢・影響・推奨付きで残り、決定を先取りしていない。J4（カード:200）は CI のコピー範囲の実装判断で、ユーザー判断の先取りではない。J2・J5・J7 の「確定」も D86 の整理のままで、新しい矛盾はない。
- 基点 `ff47666`（旧 `2e7c69a`）の CI 成功（カード:4）は静的作業のため未確認。実装着手時に確認する。

### 総評

D86 の新規 1〜6 は、いずれもカードの現在の行で解消を確認した。新規 1 は夜間の `tca-repeat` が T17 で落ちる経路を、コピー対象と J4 の範囲の両方で塞いでいる。新規 2 は文書マーカーの閉じ側とフェンス位置を検査対象にし、偽合格の経路を仕様上閉じた。他の 4 件も担当・出典・手順・文言が補われ、実行不能な矛盾は見当たらない。

実装に進められる。3a は J3（ガイドの言語）の決定と、カード:168 の初回 resolve・再見積もりの後。3b は J1 の承認後、T13 の GUI は J6、ルートの検証手順の README 掲載は M5 の決定後。カードの受け入れ条件（T02 の HTTPS 必須、T11 の両版、T13 の Simulator 未確認の扱い）は維持されている。

補足: 本レビューの D86 節の「カード:98」などの行番号は X88 の加筆前の値で、現在のカードでは数行ずれている（例: pin 件数は :101、stability は :35、スニペットは :93）。本節は現在の `nl -ba` の値を使った。カードの内容の欠陥ではない。
