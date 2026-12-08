# PR-TCA3 — README と利用側の導入

- 作成　Claude（Task C79、2026-12-07）
- 基点　`main` の `ff47666`（旧 `2e7c69a`）（PR-TCA2b、T09・T12、Stability）。このコミットの CI 成功を着手条件とする（CI 結果は要確認）。着手時の SHA と CI 結果を §6.4 に記録する。
- 根拠　[Phase 2 DESIGN §1.1、§2.3、§3、§4、§5 の T02・T11・T13、§6、U2.4](../DESIGN.md#23-利用側の宣言と-xcode)・[PR-TCA1 §5.2 の T11 結論表](PR-TCA1.md#52-実装時の記録欄)・[PR-TCA2 §5.2](PR-TCA2.md#52-実装時の記録欄)・[PR-TCA0 の外部利用側](PR-TCA0.md#61-無効外部利用側公開-apiネットワーク不要)・[T11 移行試作](../../../Spikes/Phase2T11Migration/README.md)

## 1. 目的と範囲

既存の TCA プロジェクトに `StateCheckTCA` をテスト用に導入する手順を、ルート README からたどれるようにする。README には trait の opt-in、対応版と OS、§4 の未対応形と移行時の扱いを載せる。詳しい移行手順は `docs/phase2/` の移行ガイドに書き、ガイドと同じコードを実行可能な利用側パッケージとして同梱する（U2.4 (a)、DESIGN:302）。受け入れは次の 3 つ。

| ID | 受け入れの要点 | 出典 |
| --- | --- | --- |
| T02 | 独立した 2 つの利用側パッケージ（Core 専用と TCA opt-in）が、作業ツリーのスナップショットを local Git（`file://`）と HTTPS の両方で解決・ビルド・実行できる。Core 側の pin・取得物・成果物には TCA もアダプターも現れない。trait を指定し忘れたときの診断を記録する | DESIGN:19、:252 |
| T11 | 移行ガイドの例と同じコードを、既存 TCA プロジェクト相当のテストターゲットで両版（1.26.0・1.26.2）コンパイルする。修正版は `expectNoViolations`、バグ版は `expectViolation` で検査する。macOS 14 / iOS 17 の配置先でビルドし、移行差分を記録する | DESIGN:21、:261 |
| T13 | Xcode 27.2 の最小 `.xcodeproj` で、GUI から trait を指定して直接追加できるかを調べる。同じ設定で `xcodebuild` の解決とテストを実行する。直接指定できない場合は、`traits:` を宣言した SwiftPM 利用側を経由する経路を試す | DESIGN:176、:263 |

PR-TCA1 の T11 結論表（PR-TCA1.md:282–294）と追補の 4 形の結果（`Spikes/Phase2T11Migration/FINDINGS-untested-forms.md:16–23`）は、移行ガイドの材料としてそのまま引き継ぐ。PR-TCA2 §5.2 の申し送り（PR-TCA2.md:189）に従い、観測予算と直列実行の案内を README とガイドに載せる（§5）。

**範囲外。** アダプター・Core・Testing の製品ソース、ルート `Package.swift`、公開 API、v1 ワイヤは変更しない。合成や ID 取消を試行で追跡すること（U2.2 (b)・U2.5 (b)）、stale response のような非同期イベントの順序を選ぶ探索は扱わない。後者は Phase 3（DESIGN:30）。DESIGN の改訂も範囲外とし、DESIGN との差はこのカードの §6.4 に記録する。

## 2. 所有ファイル

担当は §6.1 の分割（3a・3b）に従う。例のパスとテストターゲットへの導入方式は確定済み（J2、§6.4）。

| 担当 | ファイル | 変更 |
| --- | --- | --- |
| 3a | `Examples/TCAAdoption/Package.swift` | 新規。実行可能な利用側パッケージ（§3.3）。 |
| 3a | `Examples/TCAAdoption/Sources/SearchFeature/*.swift` | 新規。製品側の Feature は TCA に依存し、`StateCheckTCA` はテストターゲットだけに導入する（J2）。 |
| 3a | `Examples/TCAAdoption/Tests/SearchFeatureStateCheckTests/*.swift` | 新規。T11 の仕様、生成器、試行ファクトリ、`expectNoViolations` / `expectViolation`。 |
| 3a | `Examples/TCAAdoption/Package.resolved`、`Examples/TCAAdoption/Pins/1.26.0/Package.resolved` | 新規。版ごとの lockfile。T11 スパイクと同じ置き方（Spikes/Phase2T11Migration/README.md:13）。生成物なのでレビュー行数には数えない。 |
| 3a | `docs/phase2/MIGRATION.md` | 新規。移行ガイド（§3.2）。 |
| 3a | `README.md` | 既存。TCA trait 節（README.md:39–50）と Requirements（:11–16）を改め、観測予算の案内を追加する（§3.1、§5）。 |
| 3a | `Tests/AcceptanceTests/ExampleTests.swift` | 既存。T17 の引数を `(name, docPath, sourcePath)` にし、`docPath` から Markdown を読む。既存 5 件には `README.md` を渡し、README とガイドの TCA スニペットを追加する。両文書で同じ Markdown マーカー対とフェンス位置を検査する（§3.3）。 |
| 3a | `.github/workflows/ci.yml` | 既存。T17 を実行する `macos`・`linux-integration`・`macos-tca` の一時コピーに `Examples/` と `docs/phase2/MIGRATION.md` を加える（ci.yml:32–38、:122–128、:180–185）。`macos-tca` の両版で利用側パッケージを strict にテストする（J4、§6.4）。 |
| 3a | `.github/workflows/stability.yml` | 既存。`tca-repeat` の両版の一時コピーに `Examples/` と `docs/phase2/MIGRATION.md` を加える（stability.yml:132–135、J4）。 |
| 3b | `README.md` | 既存。Installation（README.md:18–37）に、T02・T13 で確認できた手順と制約を追記する。Xcode での直列化は §5 に従って追記する。M5 で掲載が決まった場合は、ルートの検証手順も追記する（§6.3）。 |
| 3b | `docs/phase2/MIGRATION.md` | T02・T13 で確認できた導入手順、Xcode での直列化と検証範囲を追記する（§3.2 の 1・8・9）。 |
| 3a・3b | `docs/phase2/cards/PR-TCA3.md` | §6.4 に結果を記録する。 |

T02 の bare Git fixture と生成した利用側 manifest は、PR-TCA0 の外部利用側と同じく一時領域に置く（PR-TCA0.md:28）。T13 の `.xcodeproj` の扱いは J6、ルートの検証手順を README に載せるかは M5 で決める（§6.3）。`Sources/`、ルート `Package.swift`、既存の `Tests/StateCheckTCATests/`、`Spikes/`、`DESIGN.md` は所有範囲外。

`tca-repeat` は `Package.swift`・`Sources/`・`Tests/`・`README.md`・`docs/schemas/` を一時領域に複製し、`CoreDependencyTests.*packageHasNoExternalDependencies` だけを除外して 10 回テストするため、T17 もそのコピーを読む（stability.yml:132–135、:154–162、ExampleTests.swift:57–63）。ガイドと README の例を実際にビルド・実行する利用側ソースと照合できるよう、TCA スニペット元は `Examples/TCAAdoption/` に置き、必要な 2 パスを一時コピーに含める。Stability の `repeat` と `thread-sanitizer` はチェックアウト上で実行する（stability.yml:19–73）。`tca-thread-sanitizer` は同じコピーステップを共有するが、`--filter StateCheckTCATests` で実行するため T17 の検証対象には含まれない（同:166、:187–203）。

## 3. README・移行ガイド・利用側の例の構成案

### 3.1 ルート README（英語、既存の文体に合わせる）

| 節 | 内容 | 根拠 |
| --- | --- | --- |
| Status（:7–9） | 変更しない。必要なら移行ガイドへのリンクを 1 文足す。 | — |
| Requirements（:11–16） | TCA trait の行を足す。TCA は `1.26.0..<2.0.0` を許容し、検証済みは 1.26.0 と 1.26.2。依存宣言に `traits:` を書くので、利用側 manifest は tools-version 6.1 以上が必要。ルート manifest を読むツールチェーンは Swift 6.2 以上が必要。TCA 自身の宣言は iOS 16 / macOS 13 だが、このパッケージの下限は macOS 14 / iOS 17。 | DESIGN:133、:160、:164、:301、Package.swift:6–12、:20 |
| TCA trait（:39–50） | opt-in の宣言、Core 専用ならこの trait を省略すること、試行ファクトリの規則（既存の文面）を残す。§4 の対応表の要約（対応・観測不能・未対応）と、`Scope` / `ifLet` / `forEach` / `.merge` / `.cancellable` の扱いを 1 段落にまとめ、詳細を移行ガイドへ送る。`import StateCheckCore` と `@ObservableState` を同じファイルに置くと名前が衝突することを 1 文で注意する（§3.2 の 6）。 | DESIGN:188、:234–242、PR-TCA2.md:155 |
| TCA の短い例（新規） | `<!-- snippet: tca-trial-factory -->` と `<!-- /snippet: tca-trial-factory -->` の間に、試行ファクトリと `expectNoViolations` の 1 例を載せる。中身は §3.3 のテストソースと T17 で照合する。完全な Feature は載せない（U2.4 (a)）。 | DESIGN:302、ExampleTests.swift:84–98 |
| Observation budget（新規。TCA 節の小見出し） | §5 の案内。 | PR-TCA2.md:189 |
| Installation（:18–37） | 3b で T02・T13 の結果を反映する。Xcode の手順は T13 で成功したものを書き、確認した制約を添える。現行の `branch: "main"`（:25、:44）は維持する（J5、§6.4）。 | DESIGN:176 |
| ルートの検証手順（掲載は M5 で判断） | 掲載が決まった場合に、3b が macOS の `xcrun swift` を使うビルド・テスト手順を載せる（§6.3）。 | DESIGN:176 |

### 3.2 移行ガイド `docs/phase2/MIGRATION.md`（言語は J3 で決める）

1. **前提と導入。** 依存宣言（`traits: [.defaults, "TCA"]`）を書き、テストターゲットに `StateCheckTCA`、`StateCheckCore`、`StateCheckTesting`、`ComposableArchitecture` を宣言する。tools-version と OS の下限を書く。Xcode と `xcodebuild` の手順は 3b で T13 の結果を追記する（DESIGN:174、:176）。
2. **移行の基本形。** State と Action はそのまま使う。`body` のうち検査したい遷移を非隔離の共有遷移に移す。テストターゲットだけに導入する場合は、Feature 自身のコマンド型を製品側で `Effect` に、テスト側で `StoreEffect` に変換する。Feature ターゲットにも `StateCheckTCA` を導入する場合は、共有遷移が直接 `StoreEffect` を返し、製品側で `Reduce { state, action in transition(&state, action).asEffect() }` と書ける（DESIGN:186）。2 案を比べるときの材料として、型付き製品はアーカイブが約 3 MB（約 21%）大きくなり、ビルドが約 3 秒長くなった実測を書く（PR-TCA1.md:300–305）。
3. **Effect と MainActor。** `.run` の本体は `@MainActor @Sendable` で、製品側でも本体の同期区間が MainActor を占有する。重い同期処理は別 actor の async 依存に移す（DESIGN:188、:200、PR-TCA1.md:296–298）。本体は直接 await する逐次処理に限る。子 Task、購読、コールバックを本体の外に逃がさない（DESIGN:219）。
4. **Effect が送る外部 Action。** 内部応答用の Action に分ける。試行中に Effect が外部 Action を送ると配送が拒否され、`externalActionFromEffect` の観測不能になる（DESIGN:188、EffectTracker.swift:96）。差分の例は T11 スパイクの対照から引用し、出典を書く（PR-TCA1.md:286）。
5. **形ごとの扱い。** 下表は T11 結論表（PR-TCA1.md:286–294）と FINDINGS（:16–23、:27–35）から作る。

   | 形 | 製品側 | 試行側 | 注意 |
   | --- | --- | --- | --- |
   | 有限の `.run`（直接 await） | `asEffect()` またはコマンド変換 | 生成時に登録し、本体の終了まで待つ | — |
   | `Scope` / `ifLet` / `forEach` | 内側の `Reduce` を共有遷移から組み立てる | ルート遷移で子の分岐を呼び、子 Effect を親 Action に写す | `forEach` は `IdentifiedAction` の case を要する（FINDINGS:21）。`ifLet` の dismiss と `forEach` の要素削除は未検証。子が nil のときに子アクションが来ると、TCA は `reportIssue` し、試行は親遷移だけを進める。この差は書き直しで生じる（FINDINGS:33） |
   | `.merge` / `.concatenate` | `.unobserved(.unsupportedEffect) { … }` の中で生成する | 観測不能（予算切れ） | 試行の状態は製品と一致しない（FINDINGS:22） |
   | `.cancellable(id:)` / `.cancel(id:)` / `cancelInFlight` | 同上。raw Effect を先に作ってクロージャに捕捉しない | 観測不能 | `.cancel(id:)` は生成した時点で取消を実行する（DESIGN:159、README.md:50） |
   | 長寿命の購読・タイマー | `.unobserved(.longLivedEffect) { … }` | 観測不能 | DESIGN:238 |

6. **依存の隔離。** `configureDependencies` で試行専用の実体を作る。`wrap` / `wrapAsync` で包み、suspend から戻ったら `checkOpen()` を呼ぶ。最後に `declareNoDependencies()` または `declareAllDependenciesWrapped()` を宣言する（StoreDependencyScope.swift:15–56）。包み忘れは検出できないことを書く（DESIGN:223）。マクロ展開で Core の `Observation` 型と `Observation` モジュールが衝突するので、`@ObservableState` を書くファイルでは Core を選択 import するかファイルを分ける（PR-TCA0.md:37、PR-TCA2.md:155）。
7. **診断の読み方。** 下表の結果と出所を載せる。`.redacted` の出力では `detail` が省かれる（DESIGN:213）ので、原因を調べるときは `.full` で出力する。

   | 結果 | 主な原因 | 出所 |
   | --- | --- | --- |
   | `notQuiescent(observationBudgetExceeded)` で `detail` あり | `unsupportedEffect`、`longLivedEffect`、`externalActionFromEffect`、`invalidEffectSender`、`synchronousEffectOffMainQueue`、未終了 ID | DESIGN:213、EffectTracker.swift:92–96、StoreSystem.swift:129 |
   | `systemError(phase: .send)`、`NonExternalActionError` | 外部と宣言していない Action を入力した | StoreSystem.swift:13–15、PR-TCA2.md:51 |
   | `incomplete(isolationNotConfirmed)` | `effectBodiesUnfinished`、`dependencyOutsideGate`、`dependenciesUndeclared` | StoreSystem.swift:97、StoreDependencyScope.swift:62–63 |
   | `StoreDependencyError.trialClosed`、`StoreSystemError.deliveryClosed` / `.tornDown` | 試行の終了後に依存・送信・観測を使った | DESIGN:225 |

8. **観測予算と並列実行。** §5 の内容。
9. **検証済みの範囲。** 3a は T11 の記録から、TCA の版、Xcode・Swift、両版の macOS ビルドと実行結果、macOS ホストの OS、両版の iOS 17 向けビルド結果と target triple を書く。3b は T02 と T13 の結果を追記し、iOS Simulator での実行の成否と実行 OS を書く。CoreSimulatorService に接続できなかった場合は制約と未確認の範囲を書く（§4.3、§6.4）。

### 3.3 実行可能な利用側パッケージ `Examples/TCAAdoption/`

- **manifest。** tools-version 6.1（利用側の下限を確かめるため。6.2 にする必要があれば理由を記録する）。platforms は `.macOS(.v14), .iOS(.v17)`。依存は TCA `from: "1.26.0"` と `.package(path: "../..", traits: [.defaults, "TCA"])`。`package(path:traits:)` は PackageDescription 6.1 の API（Xcode 27.2 の `PackageDescription.swiftinterface:233` で確認済み）。path での trait 有効化と依存解決は T11、Git URL での枝刈りは T02 で検証する。依存の package identity は path の末尾ディレクトリ名、Git URL の末尾要素（`.git` を除く）から決まる（package-traits.md:192）。`.product(package:)` はその identity に合わせる。§7 では作業コピーのルート名と local Git の identity を `swift-statecheck` にそろえる。HTTPS の名前は J1 の決定に従う。
- **Feature（製品側）。** T11 スパイクの `SearchFeature` の State・Action・共有遷移・`SearchClient` を出発点にする（Spikes/Phase2T11Migration/Sources/MigrationFeature/SearchFeature.swift）。ただし、スパイクのバグ版 `.buggyStaleResponse` は古い応答を適用するバグで（同ファイル:5、:70）、B → A の応答順が必要になる。Phase 2 は各手の本体が終わるまで待つので、この順序は探索で作れない。stale response のデモは Phase 3 の範囲（DESIGN:30）なので、`expectViolation` の例には使えない。
- **バグ版。** `SearchClient` はクエリから決まる固定の結果を返す。Effect が内部応答を送り、正常版は結果を置き換え、バグ版は前の結果に追記する（J7、§6.4）。仕様 `search.results-match-applied-query` は「`appliedQuery` に対応する結果だけが表示される」。検索を 1 手ずつ完了させ、異なるクエリの短い反例を検出する（縮小後の手数と入力列は要確認）。正常版とバグ版は `CartExample` の `CartVariant` と同様に列挙型で切り替える（CartExample.swift:33）。
- **テストターゲット。** 外部述語、`ActionGenerator`（状態ごとに有効な検索語）、`Specification`、毎回新しい `StoreSystem` を返すファクトリ（`wrapAsync` で包んだ検索依存と `declareAllDependenciesWrapped()`）、`expectNoViolations`（正常版）、`expectViolation(of:)`（バグ版。縮小後の手数を検査する）を置く。`configuration:` で観測予算を明示する例を 1 つ含め、§5 の案内をコンパイルで確かめる（StateCheckTesting.swift:24、:54）。
- **スニペット。** Swift ソースは `// snippet:begin <name>` / `// snippet:end <name>` で囲む。README とガイドは既存 README と同じ `<!-- snippet: <name> -->` / `<!-- /snippet: <name> -->` の対を使い、開始マーカーの直後の行から `swift` のコードフェンスを開き、閉じフェンスの直後の行に終了マーカーを置く（基点 `ff47666` の README.md:64–65、:120–121）。3a の変更前は、開始マーカーより後の最初の `swift` フェンスを文書の末尾まで探していた。T17 は `(name, docPath, sourcePath)` でリポジトリ相対の文書とソースを読み、同名の終了マーカーまでに抽出範囲を限定する。両マーカーとフェンスの位置を検査し、欠落や位置の誤りがあれば文書パスと名前付きで失敗させる。既存 5 件には `README.md` を渡す。`AcceptanceTests` はテキストを照合するため、trait 無効でも実行できる。ガイドの `.merge` や ID 取消は出典（スパイクのファイルと行）を添えた「抜粋」と明記し、T17 の対象外とする。

## 4. 受け入れ

### 4.1 T11 — 利用側での移行の受け入れ（3a）

| 経路 | 手順と検査値 |
| --- | --- |
| 両版の解決 | 版ごとの一時コピーで全体を resolve し、続けて `resolve swift-composable-architecture --version <版>` で版を固定する。TCA の pin が版と一致し revision があること。path 依存の `swift-statecheck` は pin に入らない。TCA 依存集合が T11 スパイクの同版 lockfile と同じなら、期待件数は 1.26.0 が 15 件、1.26.2 が 14 件（§4.2 の出典を参照。この例の実測は要確認）。コミットする lockfile と、strict 実行の前後で `cmp` 一致すること。最初の全体 resolve で選ばれた版も記録する（1.26.2 より新しい 1.x が選ばれたら、その版は未検証として扱う）。 |
| macOS | `build --build-tests -v` で `*-apple-macosx14.0` を確認する。`test` で正常版の `expectNoViolations` が issue 0、バグ版の `expectViolation(of: "search.results-match-applied-query")` が結果を返す。縮小後の手数と外部列を実測して記録する（例として 2 手 `[検索 X, 検索 Y]` を想定するが、値は要確認）。スイートの合格行、検出件数、警告 0。 |
| iOS 17 | 両版で iPhoneSimulator SDK、`--triple arm64-apple-ios-simulator --build-tests` を使い、ビルド成功と例のテストの実 triple `arm64-apple-ios17.0-simulator` を確認する。版付き triple の直接指定は推移依存 PerceptionCore の可用性エラーになる（§6.4）。Simulator での実行と成否の記録は 3b の T13（§4.3、§6.4）で行う。 |
| 移行差分の記録 | `body` から共有遷移に移した箇所。合成と ID 取消の扱い（§3.2 の 5 の表のどれに当たるか）。外部 Action を内部応答に分けた差分（例のコードにあればそれ、なければスパイクの対照）。製品側で本体の実行隔離が変わった点と、別 actor に移した処理。テストに導入するだけの経路と Feature にも導入する経路の差。macOS 14 / iOS 17 のビルド配置先、実行した macOS ホストの版、TCA の版、ほかの platform の検証範囲。 |
| スニペットの照合 | trait 無効と有効 2 版のルートで T17 が合格する。README とガイドにある全マーカーが T17 の引数と一致し、各掲載箇所は空でないソース抜粋と一致する。 |

**DESIGN との差（予定）。** DESIGN:261 は「小さな既存 Feature」を移すと書いているが、スパイクのバグ版（stale response）は Phase 2 の探索では検出できない。T11 の `expectViolation` は §3.3 のバグ版で受け入れる。この差を §6.4 に記録する。

### 4.2 T02 — local Git と HTTPS からの導入（3b）

当初案では、J1 で HTTPS の実施方法と利用の承認が確定してから 3b に着手し（§6.2、§6.3）、T02 合格に `file://`・HTTPS 両方の検証結果を求めていた。2026-12-08 のユーザー決定で HTTPS を省略し、現行の判定は `file://` の結果だけで行う（§6.3）。以下の手順のうち HTTPS に関する部分は当初案として残す。

1. **スナップショット。** 3a の検証対象コミットを `git archive` で展開し、一時領域の新しいリポジトリにコミットする。両リポジトリで未使用の通常の semver タグ（例 `0.0.1`）を付け、bare リポジトリに clone する。J1 (b) の場合は、着手承認後に `origin` のリモートタグを照会して候補が未使用であることを確かめる（§7.3）。コミットの作者には汎用の名前とアドレス（例 `statecheck-t02` / `t02@example.invalid`）を `-c` で渡す。J1 で承認された HTTPS 用のリポジトリにも同じスナップショットのコミットとタグを置く。元の SHA、スナップショットの tree hash、タグの revision を対応づけて記録する。
2. **利用側（一時領域にヒアドキュメントで生成）。**

   | 利用側 | manifest | ソース | 合格条件 |
   | --- | --- | --- | --- |
   | `CoreOnlyConsumer` | tools-version 6.1、`traits:` なし、product は `StateCheckCore` だけ | `import StateCheckCore` だけを使い、`ReducerSystem` で 1 手の `explore` を実行して判定を出力する | 解決・ビルド・実行が終了コード 0。`Package.resolved` の pin はスナップショットの 1 件だけで、タグの revision と一致する。`show-dependencies --format json` でその依存の子は空。`checkouts/` にも TCA・`swift-issue-reporting`・`xctest-dynamic-overlay` がない。ビルド成果物に `StateCheckTCA*` と `ComposableArchitecture*` がない。解決ログに TCA の fetch がない。 |
   | `TCAConsumer` | tools-version 6.1、`traits: [.defaults, "TCA"]`、TCA を直接依存に持つ | §3.3 の Feature とテストソースを複製する | 1.26.0・1.26.2 の各固定版で `test` が合格する。pin の期待件数はそれぞれ 16 件・15 件（スナップショットの Git pin 1 件を加算。実測は要確認）。その 1 件の revision をタグと照合し、残りの pin の identity・version・revision を PR-TCA2 の同版の pin 集合と照合する（§7.3）。 |
   | 負例 A | 合格した `TCAConsumer` から `traits:` だけを外す | 同上 | 解決が成功した上で `build --build-tests` が失敗し、`StoreSystem` など trait が公開する API の欠落を示すコンパイラー診断が出ること。trait 無効では空のアダプターモジュールが生成される（DESIGN:84）。実測の診断は `cannot find type 'StoreSystem' in scope`（§6.4）。直接依存の TCA の fetch は許容し、アダプター経由の推移依存が増えないことを pin で比べる。 |
   | 負例 B（任意） | trait はあるが `StateCheckTCA` の product を宣言しない | 同上 | `no such module 'StateCheckTCA'` 系の診断になるかを記録する（推測）。 |

3. **転送方式。** 同じ利用側を `file://<bare>` と `https://…`（J1）の両方で、それぞれ新しい scratch・cache・config・security を使って解決・ビルドする。両方式で Core 専用の実行と、TCA 有効側の両版の `test` を行う。解決ログ、グラフ、pin、checkout、成果物、実行結果を方式間で比較し、スナップショットの URL と J1 による identity の違いを記録した上で、合否が一致することを確認する。Phase 0 で未検証だったリモート URL での枝刈り（package-traits.md:181）と、trait 無効のときに import した場合の診断（同:183）に答える。
4. **版の指定。** 検証時の依存宣言は `exact: "<検証用タグ>"`。README の版指定は J5 の確定事項（§6.4）に従う。`traits:` を書く利用側 manifest が tools-version 6.0 以下で失敗することを確かめるかは任意。確かめる場合は診断を記録する。

pin の基準は PR-TCA2 §5.2 のルート検証の 15 件／14 件（1.26.0／1.26.2）。T11 スパイクで追跡済みの `Spikes/Phase2T11Migration/Pins/1.26.0/Package.resolved`（1.26.0、15 件）と `Spikes/Phase2T11Migration/Package.resolved`（1.26.2、14 件）も同じ件数で、いずれも path 依存の `swift-statecheck` の pin は 0 件。TCA 依存集合が同じなら T02 の Git 経由ではスナップショットの 1 件が加わり、T11 の path 依存では 15 件／14 件が期待値となる。今回の利用側パッケージの pin は実測で確認する。検証成果物の lockfile は一時作業コピーに置く。

### 4.3 T13 — Xcode GUI と `xcodebuild`（3b）

2026-12-08 のユーザー決定で GUI の操作を省略した（§6.3）。現行の判定は、X1・X3 を生成したプロジェクトの `xcodebuild` で行い、StateCheck は `file://` のスナップショットの URL で参照する。X2 は未確認として記録する。以下の GUI 手順は当初案として残す。

1. **プロジェクト。** Xcode 27.2 で最小の macOS アプリ（または framework）と、その Unit Test ターゲットを持つ `.xcodeproj` と共有スキームを作る。既存の TCA プロジェクトに相当させるため、TCA をプロジェクトの直接依存として exact 1.26.2 で追加する（1.26.0 の構成も作る）。iOS 17 の配置先も同じプロジェクトのターゲットか、別の構成で用意する（どちらにするかは実装時に決めて記録する）。
2. **構成。**

   | 構成 | 追加方法 | 合格条件 |
   | --- | --- | --- |
   | X1 Core 専用 | GUI の Add Package Dependencies で URL（T02 の HTTPS、J1）を追加し、テストターゲットに `StateCheckCore`・`StateCheckTesting` を選ぶ | `xcodebuild -resolvePackageDependencies` と `xcodebuild test` が合格する。プロジェクトの `Package.resolved` と `-clonedSourcePackagesDirPath` に、TCA 以外でアダプター由来の追加 pin がない（TCA 自体はプロジェクトの直接依存なので現れる）。X1 だけは TCA を直接依存から外した対照も作り、T02 の Core 専用と同じく TCA が現れないことを確認する。 |
   | X2 GUI で trait を指定 | Xcode 27.2 の GUI に trait を指定する UI があるかを確かめる。あれば `TCA` を有効にし、`StateCheckTCA` を選ぶ | `project.pbxproj` の `XCRemoteSwiftPackageReference` に trait が保存されるかを記録する（要確認）。`xcodebuild test` で T11 のテストソースが合格する。 |
   | X3 SwiftPM 利用側を経由 | X2 が成立しない場合（当初案。現行では X2 を省略して実施する）。プロジェクト内にローカルパッケージを置き、その `Package.swift` に `traits: [.defaults, "TCA"]` の依存を宣言する。テストターゲットはこのパッケージの product にリンクする | 同上。テストターゲットから `StateCheckTCA` を直接 import できるか、ローカルパッケージ側での再エクスポートが要るかを記録する（要確認）。 |

3. **`xcodebuild`。** 構成ごとに `-clonedSourcePackagesDirPath` と `-derivedDataPath` を分ける。`-resolvePackageDependencies` → `test -destination 'platform=macOS'` → iOS Simulator の destination の順に実行する。2 回目以降は `-disableAutomaticPackageResolution` を付ける（存在は `xcodebuild -help` で確かめ、なければ記録する）。`xcodebuild -help` に trait の専用オプションがないことを再確認する（DESIGN:176）。Simulator 実行の成否と OS を §6.4 に記録する。CoreSimulatorService に接続できない場合は診断を保存し、Simulator 実行を未確認と記録する（PR-TCA1.md:307、phase1-audit.md:268）。
4. **記録。** 成功した手順と、再現できた制約（GUI に trait の UI がない、`pbxproj` に保存されないなど）。スクリーンショットを撮るか、手順を文章で記録する。GUI 操作の担当は J6。

ルートを Xcode で直接開いたときの既定の動作と、ルートの `xcodebuild test` は DESIGN:176 で未検証のまま。ルートの macOS での検証手順の README 掲載は M5 で判断する（§6.3）。

## 5. 観測予算と並列実行の案内

PR-TCA2b の X73 では、並列実行の TSan で既存の T03・T10 が壁時計の観測予算（既定 2 秒）を超えた。基点でも再現し、競合の診断は 0 件だった。同じテストを `--no-parallel` で直列に実行すると両版とも合格した（PR-TCA2.md:176–183）。利用者の環境でも、負荷が高いと正常な Feature が `observationBudgetExceeded` になりうる。README の TCA 節とガイド §8 には次の内容を載せる。

| 項目 | 案内 | 根拠 |
| --- | --- | --- |
| 症状 | `notQuiescent` で理由コードが `observationBudgetExceeded`、`isTimingDependent == true`（JSON では `timingDependent`）。アダプターの `detail` は `effectBodiesPending, unfinishedEffectIDs=[…]` の形で、未対応形などの診断があれば `effectBodiesPending` の位置に `unsupportedEffect` などが入る。Core が理由を作る場合や `.redacted` の出力では `detail` が省かれる。 | EffectTracker.swift:204–208、TrialRunner.swift:381、TestSystem.swift:152、DESIGN:211–213 |
| 予算の指定 | `ExplorationConfiguration(observationBudget: ObservationBudget(wallClock: .seconds(10)))` を `expectNoViolations` / `expectViolation` / `explore` の `configuration:` に渡す。保存したトレースを再生するときは `replay(..., observationBudget:)` に同じ予算を渡す。 | TestSystem.swift:111–121、Exploration.swift:20–32、Replay.swift:9、:33、:57、README.md:204 |
| 直列実行 | 3a では TSan や負荷の高い CI 向けに `swift test --no-parallel` を案内する。3b の T13 で、Xcode のテストプランの並列実行設定または `xcodebuild test -parallel-testing-enabled NO` が Swift Testing にも効くかを確かめ、確認できた方法を追記する（要確認）。Swift Testing の `.serialized` の適用範囲は Apple の文書で確認してから書く（要確認）。 | PR-TCA2.md:178、:372 |
| 予算を延ばしても直らないもの | `detail` に `unsupportedEffect`・`longLivedEffect`・`externalActionFromEffect` などがあれば予算の問題ではない。これらは移行で直す（§3.2 の 5・7）。導入時は既知の未対応形を短い予算やゼロで切り分ける。 | DESIGN:215 |
| 予算を延ばすコスト | 観測できない境界はその予算いっぱい待つ。終了時の隔離確認にも別に最大 2 秒かかる。 | DESIGN:215、:225 |

§3.3 の例のテストに観測予算を明示する呼び出しを入れ、この案内のコードをコンパイルで確かめる。案内の文面をレビューで照合する対象は、PR-TCA2.md:189 の申し送りとこの表。

## 6. 実装の分割と記録

### 6.1 規模と分割

| 担当 | 範囲 | 差分行数の見積もり | レビューの目安 |
| --- | --- | --- | --- |
| 3a | 利用側パッケージと manifest、移行ガイド、README の TCA 節と観測予算、T17 の文書パス対応、両版の CI 検証、T11 の記録 | 640–960 行（暫定、lockfile を除く） | 60–85 分（暫定） |
| 3b | T02・T13 の検証、README とガイドへの結果の反映、検証記録 | 90–160 行（暫定。J6 で `.xcodeproj` をコミットする場合は再見積もり） | 30–45 分（暫定）。証跡の照合が中心 |
| 合計 | | 730–1,120 行 | 90–130 分 |

暫定値は PR-TCA2 の実績（見積もり 860–1,150 行に対し 2b だけで 727 行。PR-TCA2.md:113、:187）を参考にした。3a の実装着手前に、一時コピーの最小 manifest で初回の全体 resolve を行い、選ばれた TCA 版（要確認）を記録する。その結果と、確定済みの J4 の CI 範囲および T17 の変更を含めて差分を見積もり直す。Phase 1 §9 の M の目安（800 行）を超える場合は、例と T11（3a-1）、ガイドと README（3a-2）に分ける。3a は利用側の例と文書を path 依存で受け入れる。3b は 3a の受け入れ後、J1 の着手条件を満たしてから、そのコミットを外部の利用側と Xcode から検証し、README の Installation を確定する。

### 6.2 停止条件

3b の着手には、J1 で HTTPS を実施するリポジトリ、公開範囲、必要な認証、作成・push・タグ操作の承認が確定していることが必要。J1 が未決か HTTPS の見送りなら、3b は保留、T02 は未達と記録する。着手後に HTTPS 検証が成立しなければ、その時点の証跡を残して 3b を止める。両方式の結果がそろうまで T02 と 3b の受け入れは未達とし、PR の受け入れ記録に残す。ここまでは当初案の条件。2026-12-08 のユーザー決定で HTTPS を省略したため、現行では `file://` の結果がそろえば T02 と 3b の受け入れを判定できる（§6.3）。

次の場合は、該当する実装を止める。最小の再現、両版の結果、選択肢を §6.4 に残し、判断を求める。

- アダプター・Core・Testing のソース、公開 API、ルート `Package.swift`、v1 ワイヤを変える必要が出た。
- T11 の例を受け入れるのに U2.2 (b) または U2.5 (b) が要る。合成や ID 取消を試行で追跡することが必須になった場合も同じ（PR-TCA1.md:309）。
- macOS の必須 2 版のどちらかで、例の解決・ビルド・`expectNoViolations`・`expectViolation` が成立しない。または正常な経路で予期しない runtime issue が出る。
- T02 の Core 専用利用側で、TCA の fetch、pin、checkout、成果物のどれかが現れた。または `file://` と HTTPS で枝刈りの結果が違った（D2.2 の前提が崩れる。DESIGN:287）。
- T02 の TCA 有効側で、どちらかの方式・版の `test` が失敗したか、スナップショットまたは TCA の pin が §4.2 の基準と一致しない。差分を記録して調査する。
- Xcode でどの経路（X2・X3）でも trait を有効にできない。README に書ける Xcode の手順がなくなるので、制約として書くか別の配布方法を検討するかを判断に回す。
- 観測予算の案内に従っても例のテストが繰り返し失敗する（例そのものが予算に依存している疑い）。

### 6.3 要判断

| # | 事項 | 選択肢と影響 | 推奨 |
| --- | --- | --- | --- |
| J1 | T02・T13 の HTTPS 用リポジトリ | (a) 検証用の一時 GitHub リポジトリにスナップショットとタグを置き、検証後に削除する。別名なら manifest の `.product(package:)` と方式間の比較にその identity を反映する（§3.3、§7.3）。同名にそろえるには別 owner が必要。(b) 本来の `origin` に同じコミットの検証タグを置く。identity はそろうが `origin` にタグが残る。`origin` の公開範囲は要確認。(c) HTTPS を公開後へ延期する。3b は保留、T02 は未達。(a)・(b) は公開範囲、private の場合の Git・Xcode の認証、リポジトリ作成・push・検証後の扱いをユーザーが承認してから着手する（§6.2）。 | **(a)**。DESIGN:252 に沿い、`origin` に検証タグを残さずに済む。 |
| J3 | 移行ガイドの言語 | (a) 英語。利用者が README から同じ言語で読める。(b) 日本語。`docs/phase2/` の既存文書とそろう。選択はガイド本文とガイド内の案内に反映する。 | **(a)**。README から案内する利用者向けの文書なので。 |
| J6 | T13 の GUI 操作の担当と `.xcodeproj` の扱い | GUI は (a) ユーザーが操作して手順を記録する、(b) computer use で操作して結果を確認する。再現用 `.xcodeproj` は一時領域で生成するか `Examples/` にコミットする。後者ならプロジェクトを再利用でき、`pbxproj` の保守が増える。 | **GUI は (a)、`.xcodeproj` は一時領域**。操作手順と結果を §6.4 に残す。 |
| M5 | ルートの検証手順を README に載せるか | (a) macOS の `xcrun swift build --build-tests` / `xcrun swift test` を案内する。TCA 有効時の `--traits TCA` の扱い（DESIGN §2.2）と、ルートを直接開く Xcode の経路は未検証であることも記す。利用側向けの T13 手順と見分けられる。(b) 掲載を見送り、DESIGN:176 との差と理由を §6.4 に残す。 | **(a)**。DESIGN:176 の要件を満たし、ルートで検証済みの手順が README から分かる。 |

2026-12-07 のユーザー決定。J1 は (a) の一時 **private** GitHub リポジトリを作成し、検証後に削除する。J6 はユーザーが GUI を操作し、`.xcodeproj` は一時領域に生成する。M5 は (a) を採用し、ルートの macOS 検証手順を README に載せる。

2026-12-08 のユーザー決定。HTTPS の検証（J1）と GUI の操作（J6）を省略する。理由は次の 3 つ。

- 本体リポジトリを同日 public にしたので、private URL の認証を確かめる必要がなくなった。
- trait、製品、pin の挙動は `file://` で確認した結果を採用する。方式間の比較は行っていない。
- GitHub の HTTPS から SwiftPM で取り込む経路は、TCA の取得で毎回使われている。

T02 と T13 は `file://` のスナップショットで判定する。GUI に trait を指定する UI があるか（X2）は未確認のまま残す。

### 6.4 実装時の記録欄

確定事項と、実装時に記録する内容。

| # | 確定事項 | 実装時に記録する内容 |
| --- | --- | --- |
| J1 | 2026-12-08 のユーザー決定で HTTPS の検証を省略した（§6.3）。 | 一時 GitHub リポジトリの作成・push・削除は行っていない。 |
| J2 | 利用者向けの例を `Examples/TCAAdoption/` に置き、`StateCheckTCA` はテストターゲットだけに導入する。製品はコマンド型をネイティブ `Effect` に変換する。Feature でも `asEffect()` を使う導入方法はガイドで差分を示す。 | 実際のパッケージ・ターゲットの構成とコマンド変換の差分。 |
| J4 | T17 を一時コピーで実行する全ジョブ（CI の `macos`・`linux-integration`・`macos-tca`、Stability の `tca-repeat`）のコピーに `Examples/` とガイドを含める（§2）。利用側パッケージの strict テストは `macos-tca` の両版で実行し、30 分のジョブ上限（ci.yml:150）に収まらなければ別ジョブで実行する。 | 対象ジョブでの T17 の結果、利用側パッケージの両版の結果、所要時間の増分、strict テストを配置したジョブ。 |
| J5 | ローカルの `git tag --list` は空。公開版が決まるまで README の `branch: "main"` を維持し、アダプターを含む公開版向けの `from:` 宣言例も README に掲載する。 | README に記載した指定方法と例。 |
| J6 | `.xcodeproj` は一時領域に生成する。GUI の操作は 2026-12-08 のユーザー決定で省略した（§6.3）。 | X1 と X3 は生成したプロジェクトを `xcodebuild` で検証した。X2（GUI での trait 指定）は未確認。 |
| J7 | バグ版は Effect の内部応答で検索結果を前の結果に追記する（§3.3）。 | 仕様 ID、検出結果、反例の手数と外部列、縮小前後の差分。 |
| M5 | macOS のルート検証手順を README に載せる。 | 既定構成と `--traits TCA` のビルド・テストを掲載。ルートを Xcode で直接開く検証とルートの `xcodebuild test` は未実施。 |

| 担当 | 結果 | 記録項目 |
| --- | --- | --- |
| 3a | X92 で実装。J3 は英語（2026-12-07、ユーザー決定）。 | 下の 3a 実装記録を参照。 |
| 3b | X100 で部分実装し、SHA-1 移行後に再検証した。T02 と T13 は `file://` で合格。HTTPS と GUI は省略（§6.3）。 | 下の 3b 実装記録を参照。 |
| 3a・3b | M5 は掲載。 | DESIGN:176 に対応するルートの検証手順は README に掲載。バグ版と Phase 3 への申し送りは 3a 記録、Xcode の確認範囲は 3b 記録を参照。 |

#### 3a 実装記録（X92、2026-12-07）

- 着手時は `a304367a987c2f610c8a8fde7dc1e494bf75ded7`（旧 `1481a7240b41140a06d3525bc44489e6104fb47bed5778ea028c9bb1aeb53bbc`）。基点 `ff47666`（旧 `2e7c69a`）の [CI](https://github.com/yuta24/swift-statecheck-sha256/actions/runs/47739773241) と [Stability](https://github.com/yuta24/swift-statecheck-sha256/actions/runs/47744021267) は成功。着手時 SHA の [CI](https://github.com/yuta24/swift-statecheck-sha256/actions/runs/47745483676) は着手時点で実行中、その後成功。
- tools-version 6.1 の最小利用側 manifest で着手前に全体を resolve すると TCA 1.26.2 が選ばれた。例の lockfile を生成した両セルの初回 resolve も 1.26.2。J4 の全コピー範囲・両版 strict CI と、T17 の文書パス・マーカー検査を含め、更新見積もりは 528–785 行（lockfile を除く）、55–80 分。3a を一括実装し、実差分は 600 行だった。
- J2 の例は tools-version 6.1、Feature は TCA のみ。共有する非隔離の `transition` に検索入力・クリア・内部応答の状態更新を移し、製品の `body` はコマンドをネイティブ `Effect`、テストは `StoreEffect` に変換する。外部入力は `.searchQueryChanged`、Effect の送信は内部 `.searchResponse`。試行の `.run` は MainActor で本体を実行し、検索を別 actor に委譲する。試行ごとに新規の Store と検索 actor を作り、依存を `wrapAsync` で包んで隔離を宣言する。型付き製品の `asEffect()` 経路、合成と ID 取消はガイドでスパイクの結果と制約を示した。
- 製品側は TCA のネイティブ `.run` の本体を維持し、MainActor 上の `Send` を `await` で呼ぶ。共有遷移の抽出で製品側の本体の実行隔離は変わらない。試行側では `StoreEffect.run` が本体を MainActor に隔離しており、検索依存を通じて処理を別 actor に委譲する。
- J7 の `search.results-match-applied-query` は両版で検出。元の外部列 9 手（mac、クリア、mac、クリア、クリア、swift、クリア、swift、mac）から 2 手（swift、mac）に縮小し、バグ版は `["swift-result", "mac-result"]` を表示した。DESIGN:261 の移行例は T11 スパイクを出発点とし、反例を J7 の追記バグにした。古い応答の順序探索は Phase 3 に引き継ぐ。

| TCA | pin 件数と TCA revision | macOS strict テスト | iOS Simulator 向け strict ビルド |
| --- | --- | --- | --- |
| 1.26.0 | 15、`e2fa1df6cd9eec6fa6314aa20513e47da576f24e` | 2 件検出・合格。 `Suite SearchFeatureStateCheckTests passed` | 版なし triple で成功。版付き指定は可用性エラー |
| 1.26.2 | 14、`377da4061db10d26337a71bb279c506bb951f50f` | 2 件検出・合格。 `Suite SearchFeatureStateCheckTests passed` | 版なし triple で成功。版付き指定は可用性エラー |

- 両版の pin 集合は同版スパイクと一致。path 依存の pin は 0 件で、strict 実行前後の lockfile と checkout revision を照合した。ホストは macOS 27.2.1 (26B131, arm64)、Xcode 27.2 (27B52)、Swift 6.4.2、両 SDK は 27.2。例の実 triple は `arm64-apple-macosx14.0` と `arm64-apple-ios17.0-simulator`。Mach-O の最小 OS も 14.0 と 17.0。警告は各 0 件、正常版の issue は各 0 件。
- 版付き iOS triple の直接指定は両版で `PerceptionCore/SwiftUI/Bindable.swift` の可用性エラーになった。§7.2 の `--triple arm64-apple-ios-simulator` で再実行し、依存側の配置先を維持したうえで例のテストの実 triple を確認した。例の実行は macOS 27.2.1 のみ。Simulator と macOS 14 実機での実行、および tvOS・watchOS・visionOS・Linux での例のビルドと実行は 3a の検証範囲外。
- ルートのテスト検出数は trait 無効 295 件、有効は両版とも 331 件。有効は既定の依存グラフ検査 1 件を除外して 330 件を実行し、無効・両有効とも合格、コンパイル警告 0 件。TCA 回帰の指定 5 スイートと別実行の Core `SendCancellationTests` も両版で合格。公開シンボルグラフの差分は Core・Testing・TCA と TCA 両版間で 0。
- T17 は 3 構成すべてで `Suite ExampleSnippetTests passed`。README の `cart-model`、`cart-specification`、`cart-actions`、`cart-tests`、`cart-replay`、`tca-trial-factory`、ガイドの `tca-trial-factory`、`tca-search-specification` の各引数が合格。無効側の一時コピーで終了マーカー欠落とフェンス位置不正を再現し、各文書パスと名前を含む失敗を確認した。
- J4 の CI `macos`・`linux-integration`・`macos-tca` と Stability `tca-repeat` のコピーに例とガイドを追加。新しい strict ステップは `macos-tca` の両版に配置し、ステップ本体のローカル実行は 1.26.0 が 120.827 秒、1.26.2 が 113.824 秒で合格。基点 CI の各ジョブは 4 分 10 秒と 4 分 16 秒。変更後の GitHub Actions の実行・所要時間は未確認。
- X92 の証跡は `$SCRATCH/x92/` に保存した。版ごとの `t11-<版>/ios.log` に版付き指定の失敗、`t11-<版>/ios-unversioned.log` に版なし指定の成功、`t11-<版>/ios-{target,deployment}.txt` に実 triple と最小 OS がある。反例の計測は `trace.sh` が生成した `t11-<版>/trace.log`、警告集計は共通の `warnings.txt`、ルートの検出一覧と実行結果は `off-tests.txt`・`off-test.log` と `<版>/{tests.txt,test.log}`、CI ステップの計時は `workflow-<版>/artifact/adoption-test.log` を参照。

#### 3b 実装記録（X100 2026-12-07、再検証 2026-12-08）

- 検証元は 3a の `ee90edebf7d169f96f3f03a4d5a2afd570c8aa9e`（旧 `453d67b196d643b8357d45564250101be8fa3260bd0ab8ae2a5dabc8912c8171`）。X100 の隔離コピーで、既定構成と TCA 1.26.0・1.26.2 のルート build/test、T17 の 10 ケースは全構成で合格した。
- X100 時点のリポジトリは SHA-256 で、SwiftPM 6.4.2 が `malformedResponse("unexpected tree entry ...")` で Git 依存を解決できなかった（[SHA-1 移行の記録](../../sha1-migration.md)）。X100 の T13 は、Codex の sandbox が manifest の実行（`sandbox_apply: Operation not permitted`）とテストの起動（`testmanagerd` の `error 159`）を止めた。どちらも製品側の問題ではない。以下は SHA-1 への移行後に sandbox の外で再検証した結果。
- **スナップショット。** 検証元を `git archive` で展開し、親のない SHA-1 コミット `54df3685023633d1ea1a4e70c6ad333de5b8798a` に軽量タグ `0.0.1` を付けて一時 bare リポジトリに置いた。tree `c8375832650b9a8d8c065c8a9317ceec8b77a4f5` は検証元と一致する。
- **T02（`file://`）。** すべて合格。
  - Core 専用は pin 1 件（スナップショットのみ）で、`CoreOnlyConsumer verdict=passed`。取得物・成果物・解決ログに TCA もアダプターも現れない。
  - TCA 有効側は 1.26.0 が pin 16 件、1.26.2 が 15 件。例の 2 テストが両版で合格した。TCA 以下の pin は X73 の版別 lockfile と一致し、checkout の HEAD は pin と一致した。
  - 負例 A（1.26.2、trait なし）はビルドが終了コード 1。最初の診断は `SearchFeatureStateCheckTests.swift:29:6: error: cannot find type 'StoreSystem' in scope`。有効側と pin の差はない。
  - HTTPS は省略した（§6.3）。方式間の比較、任意の負例 B、tools-version 6.0 の対照は未実施。
- **T13（`xcodebuild`）。** macOS 27.2.1（26B131、arm64）、Xcode 27.2（27B52）、Swift 6.4.2。生成した `.xcodeproj`（framework と Unit Test、配置先 macOS 14 / iOS 17）から、スナップショットを `file://` の URL で参照した。
  - X1（Core 専用、対照と TCA 直接依存の 2 版）：resolve、macOS test、iOS Simulator test がすべて終了コード 0。1 テストが合格した。pin は対照が 1 件（スナップショットのみ）、1.26.2 が 15 件、1.26.0 が 16 件。スナップショットの 1 件を除いた 14 件／15 件は、X73 の版別 lockfile と identity・version・revision まで一致する。
  - X3（`traits: [.defaults, "TCA"]` を宣言したローカル SwiftPM パッケージ経由、2 版）：同じく全段階が終了コード 0 で、4 テストが合格した。テストファイルの `import StateCheckTCA` は再エクスポートなしで通る。pin は X1 と同じ件数で一致した。
  - iOS は iPhone 18 Pro（iOS 27.2）の Simulator で実行した。
  - X2（GUI での trait 指定）と、X1 の GUI 操作は省略した（§6.3）。
- **Xcode での直列化。** X3 1.26.2 の macOS で、2 テストが互いを最大 2 秒待つプローブを比べた。
  - 既定の実行では、同じ PID の 2 テストが `first arrivals=2`・`second arrivals=2` を出力し、0.000 秒と 0.032 秒で合格した。2 つの本体が重なっており、並行に実行された。出力は標準ログにはなく、`macos.xcresult` に残っていた。比較した構成は、X3・TCA 1.26.2・macOS の共有スキーム（`parallelizable="YES"`）。
  - `-parallel-testing-enabled NO` では、スイートが 2.019 秒かかった。出力は同じ PID で `first arrivals=1`、`second arrivals=2` で、直列に実行された。
  - この対照の iOS 側は、検証機のディスク満杯で失敗した（`No space left on device`）。判定には使っていない。
- **検証用スクリプトの修正。** 生成したプロジェクトに Debug の標準設定（`ONLY_ACTIVE_ARCH=YES` など）がなく、テストターゲットだけが全アーキテクチャを `-O` でビルドして、パッケージのモジュールを見つけられなかった。生成器を直して再実行した。T02 の負例 A の照合は、SwiftPM の色付き出力を除いてから行うように直した。
- 証跡と生成スクリプトは `$SCRATCH/x100/`（`t02/sha1/`、`t13/sha1-file2/`、`tools/`）。

## 7. 検証コマンド

リポジトリのルートから、macOS の Bash で実行する。前置きの `spm`・`tca_pin`・`seed_cache` と、ルートの `Package.resolved` の前後照合は PR-TCA2 §6 と同じものを使う（PR-TCA2.md:197–260、:385–389）。`copy_root` は §3.3 の例と T17 の照合に必要なファイルを含めるように、次の定義に置き換える。複製先のディレクトリ名は `swift-statecheck` に固定する（§3.3）。マクロで `sandbox_apply: Operation not permitted` が出たら `-Xswiftc -disable-sandbox` を足し、最初の診断を保存する。

```bash
copy_root() {  # $1 は .../swift-statecheck で終わるパス
  mkdir -p "$1/docs/phase2"
  cp -R "$ROOT/Package.swift" "$ROOT/Sources" "$ROOT/Tests" "$ROOT/README.md" "$ROOT/Examples" "$1/"
  cp -R "$ROOT/docs/schemas" "$1/docs/"
  cp "$ROOT/docs/phase2/MIGRATION.md" "$1/docs/phase2/"
}
BASE="${BASE:?PR-TCA3 の着手時 SHA}"
EXAMPLE_REL=Examples/TCAAdoption
```

### 7.1 ルートの回帰（3a・3b）

PR-TCA2 の §6.1（trait 無効と公開 API の基点）と §6.2（有効 2 版と公開 API の差分）を、上の `copy_root`、`BASE`、`SUITES=(StoreSmokeTests StoreInputTests StoreCoreIntegrationTests StoreSendCancellationTests StoreParallelTrialTests)` で実行する。加えて、無効側と有効 2 版のテストログで T17 の引数が合格していることを確かめる。

```bash
grep -F 'Suite ExampleSnippetTests passed' "$CHECK/off-test.log"
for version in 1.26.0 1.26.2; do
  grep -F 'Suite ExampleSnippetTests passed' "$CHECK/$version/test.log"
done
```

Core・Testing・StateCheckTCA の公開 API の差分は 0（このカードは製品ソースを変更しない）。

### 7.2 T11 — 例のパッケージを両版で（3a）

```bash
for version in 1.26.0 1.26.2; do
  CELL="$CHECK/t11-$version"
  REPO="$CELL/swift-statecheck"
  EX="$REPO/$EXAMPLE_REL"
  copy_root "$REPO"
  lock="$ROOT/$EXAMPLE_REL/Package.resolved"
  [[ "$version" == 1.26.0 ]] && lock="$ROOT/$EXAMPLE_REL/Pins/1.26.0/Package.resolved"
  # コミットした lockfile を検証する経路
  cp "$lock" "$EX/Package.resolved"
  tca_pin "$EX/Package.resolved" "$version" > "$CELL/tca-revision.txt"
  spm "$CELL/run" "$EX" build --only-use-versions-from-resolved-file --build-tests -v 2>&1 | tee "$CELL/build.log"
  grep -Eq 'apple-macosx14\.0' "$CELL/build.log"
  spm "$CELL/run" "$EX" test --only-use-versions-from-resolved-file 2>&1 | tee "$CELL/test.log"
  grep -F 'Suite SearchFeatureStateCheckTests passed' "$CELL/test.log"   # suite 名は実装に合わせる
  cmp "$lock" "$EX/Package.resolved"
  git -C "$CELL/run/build/checkouts/swift-composable-architecture" rev-parse HEAD | diff - "$CELL/tca-revision.txt"
  spm "$CELL/ios" "$EX" build --only-use-versions-from-resolved-file --build-tests \
    --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" --triple arm64-apple-ios-simulator -v \
    2>&1 | tee "$CELL/ios.log"
  grep -Eq -- '-module-name SearchFeatureStateCheckTests.*-target arm64-apple-ios17\.0-simulator' "$CELL/ios.log"
  cmp "$lock" "$EX/Package.resolved"
done
```

lockfile を作り直すとき（3a の初回と版の更新時）は、新しいコピーで `package resolve` → `package resolve swift-composable-architecture --version "$version"` → `tca_pin` の順に実行し、最初の resolve で選ばれた版をログから記録する。trait 無効のルートで例のパッケージを開いても、ルートのテストに影響しないことを §7.1 で確かめる。

### 7.3 T02 — local Git と HTTPS（3b）

2026-12-08 のユーザー決定で HTTPS を省略したため（§6.3）、現行の再現では `FILE_URL` の側だけを実行する。以下の本文のうち、`T02_HTTPS_URL` の設定、HTTPS 側の実行、方式間の比較は当初案で、現行では行わない。

§6.2 の着手条件を満たしてから実行する。J1 で承認された HTTPS URL を `T02_HTTPS_URL` に設定する。一時リポジトリの作成とタグの転送は承認範囲に従い、両方式で同じタグが同じコミットを指すことを確認してから利用側を解決する。

J1 (b) を選んだ場合は、タグを作る前に承認済みの `origin` を持つルートのチェックアウトで `git ls-remote --tags origin "refs/tags/<候補タグ>"` を実行し、候補タグの実名を入れて照会する。終了コード 0 かつ出力が空の候補を `T02_TAG` に指定する。同名タグがあれば別の候補を確認し、照会が失敗した場合は未使用を確認できるまでタグ操作を保留する。

```bash
HTTPS_URL="${T02_HTTPS_URL:-}"  # 2026-12-08 以降は空のまま（HTTPS を省略。§6.3）
[[ -z "$HTTPS_URL" || "$HTTPS_URL" == https://* ]] || { printf '%s\n' 'T02 requires an HTTPS URL' >&2; exit 1; }
T02="$CHECK/t02"
SNAP="$T02/snapshot"
TAG="${T02_TAG:-0.0.1}"
mkdir -p "$SNAP" "$T02/remote"
git archive "${PR_COMMIT:?3a のコミット}" | tar -x -C "$SNAP"
git -C "$SNAP" init -q
git -C "$SNAP" add -A
git -C "$SNAP" -c user.name=statecheck-t02 -c user.email=t02@example.invalid commit -qm "T02 snapshot"
git -C "$SNAP" tag "$TAG"
git clone -q --bare "$SNAP" "$T02/remote/swift-statecheck.git"
git -C "$SNAP" rev-parse HEAD^{tree} "$TAG^{commit}" > "$T02/snapshot-ids.txt"
FILE_URL="file://$T02/remote/swift-statecheck.git"
```

利用側の manifest は、方式ごとの `$URL`、`$TAG` と URL に対応するスナップショットの package identity（§3.3）を埋め込んだヒアドキュメントで生成する（§4.2 の表）。Feature とテストソースは同じ検証対象から複製する。`file://` と HTTPS のそれぞれで、Core 専用と TCA 有効の両版を新しい領域に分けて次を実行する。

```bash
run_consumer() {  # $1 領域 $2 利用側ディレクトリ $3 TCA の版（Core 専用は空）
  local area="$1" pkg="$2" version="$3"
  spm "$area" "$pkg" package resolve 2>&1 | tee "$area.resolve.log"
  if [[ -n "$version" ]]; then
    spm "$area" "$pkg" package resolve swift-composable-architecture --version "$version" 2>&1 | tee -a "$area.resolve.log"
    tca_pin "$pkg/Package.resolved" "$version"
  fi
  spm "$area" "$pkg" package show-dependencies --format json > "$area.graph.json"
  cp "$pkg/Package.resolved" "$area.Package.resolved"
  ls "$area/build/checkouts" > "$area.checkouts.txt"
  spm "$area" "$pkg" build --only-use-versions-from-resolved-file --build-tests 2>&1 | tee "$area.build.log"
}
```

- Core 専用。`run_consumer` の後に `spm … run --only-use-versions-from-resolved-file CoreOnlyConsumer`。pin と checkout は選んだ URL のスナップショット 1 件で、pin の revision はタグと一致し、グラフのスナップショットの子は `[]`。PR-TCA2.md:281–283 と同じ `find` で、TCA・reporter・`StateCheckTCA*` の成果物が 0 件。`resolve.log` に `swift-composable-architecture` の文字列がないこと。
- TCA opt-in。両方式のそれぞれで `run_consumer … <版>` に続き `spm … test --only-use-versions-from-resolved-file` を 1.26.0・1.26.2 の両方で実行し、合格行を残す。各 lockfile で総数 16 件／15 件と、スナップショットの identity に該当する pin が 1 件（version はタグ、revision はスナップショットのコミット）であることを確認する。比較から除くのはこの 1 件（通常は `identity == "swift-statecheck"`）。残った pin の `{identity, state}` を identity 順に並べ、PR-TCA2b の検証成果物 X73 の同版 lockfile と比較する。X73 の lockfile を参照できない場合は、同じ `{identity, state}` の集合を確認済みの T11 スパイクの同版 lockfile を比較元に使い、そのパスを記録する。差分があれば §6.2 に従う。
- 負例 A。合格した構成を対照に、trait 指定だけを外した新しい領域で解決を成功させてから `build --build-tests` の非 0 を確認する。最初のコンパイラー診断を `negative-A.txt` に保存し、対象 API の欠落を示す実測の部分文字列（実測は `cannot find type 'StoreSystem' in scope`。§6.4）を `grep -F` で照合する。解決エラーや別のコンパイルエラーは負例の合格条件を満たさない。B も実行する場合は別に `negative-B.txt` に診断を残す。
- 方式間の比較。`file://` と HTTPS の `graph.json`・`Package.resolved`（`location` と `originHash` を除く）・`checkouts.txt` を比較する。J1 で別名を使う場合は、スナップショットに対応する URL・identity・checkout 名の差を記録して正規化する。残りの差を記録し、解決ログ、グラフ、pin、checkout、成果物、実行結果から §4.2 の合否を確認する。

### 7.4 T13 — `xcodebuild`（3b）

```bash
xcodebuild -version
xcodebuild -help > "$CHECK/xcodebuild-help.txt" 2>&1   # Xcode 27.2 は標準エラーに出力する
grep -Ei 'trait' "$CHECK/xcodebuild-help.txt" || true
grep -E 'disableAutomaticPackageResolution|onlyUsePackageVersionsFromResolvedFile|parallel-testing-enabled' "$CHECK/xcodebuild-help.txt"
for config in ${T13_CONFIGS:-X1 X3}; do   # 現行は X1 と X3（X2 は省略。§6.3）
  X="$CHECK/t13-$config"
  P="${T13_PROJECT_DIR:?}/$config/HostApp.xcodeproj"
  xcodebuild -project "$P" -scheme HostApp -resolvePackageDependencies \
    -clonedSourcePackagesDirPath "$X/spm" -derivedDataPath "$X/dd" 2>&1 | tee "$X.resolve.log"
  cp "$P/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" "$X.Package.resolved"
  ls "$X/spm/checkouts" > "$X.checkouts.txt"
  grep -n -A8 'XCRemoteSwiftPackageReference' "$P/project.pbxproj" > "$X.package-refs.txt"
  xcodebuild test -project "$P" -scheme HostApp -destination 'platform=macOS' \
    -clonedSourcePackagesDirPath "$X/spm" -derivedDataPath "$X/dd" -disableAutomaticPackageResolution \
    -resultBundlePath "$X.macos.xcresult" 2>&1 | tee "$X.test-macos.log"
  xcodebuild test -project "$P" -scheme HostApp \
    -destination "platform=iOS Simulator,name=${SIM_NAME:?},OS=${SIM_OS:?}" \
    -clonedSourcePackagesDirPath "$X/spm" -derivedDataPath "$X/dd" -disableAutomaticPackageResolution \
    2>&1 | tee "$X.test-ios.log" || echo "ios-exit=$?" >> "$X.status"
done
# 直列化：X3 の既定の実行と -parallel-testing-enabled NO の実行で、プローブの出力を比べる
if [[ " ${T13_CONFIGS:-X1 X3} " == *" X3 "* ]]; then
X="$CHECK/t13-X3-serial"
P="${T13_PROJECT_DIR:?}/X3/HostApp.xcodeproj"
xcodebuild test -project "$P" -scheme HostApp -destination 'platform=macOS' \
  -clonedSourcePackagesDirPath "$CHECK/t13-X3/spm" -derivedDataPath "$X/dd" -disableAutomaticPackageResolution \
  -parallel-testing-enabled NO -resultBundlePath "$X.macos.xcresult" 2>&1 | tee "$X.test-macos.log"
for bundle in "$CHECK/t13-X3.macos.xcresult" "$X.macos.xcresult"; do
  xcrun xcresulttool get log --type action --path "$bundle" |
    grep -o 'T13_PARALLEL_PROBE [a-z]* arrivals=[0-9]* pid=[0-9]*' | sort -u
done
fi
```

`HostApp`、スキーム名、構成のディレクトリは実装に合わせる。iOS Simulator が使えない場合は最初の診断を保存し、T13 の Simulator 実行を未確認と記録する（§4.3、§6.4）。§5 の Xcode での直列化は、X3 で `-parallel-testing-enabled NO` を付けた実行と付けない実行を比べて確かめる。既定の実行ではプローブの出力が標準ログに出ないので、上のように結果バンドルから取り出す。並行なら両テストが `arrivals=2`、直列なら最初のテストが `arrivals=1` になる（3b 記録）。

## 8. レビューで見ること

- README からガイドと例に迷わずたどれるか。README の短い例とガイドのスニペットが T17 で例のソースと照合されているか。抜粋には出典があるか。
- §4 の対応表と合成・ID 取消の扱いが、T11 結論表と FINDINGS の記述（未走行の経路、`reportIssue` の差、`IdentifiedAction` の制約）を言い過ぎずに写しているか。
- 例が通常の公開 API だけを使い、試行ごとに新しい Store と依存を作り、依存の隔離を宣言しているか。バグ版が Phase 2 の 1 手ずつ完了する探索で検出され、縮小した反例の値が §6.4 と一致するか。
- T02 で、Core 専用利用側の pin・checkout・成果物・解決ログのどれにも TCA が現れず、TCA 有効側の両版の `test` と pin の比較が通ることを `file://` と HTTPS の両方で示しているか（2026-12-08 以降は `file://` のみ。§6.3）。負例 A が期待するコンパイラー診断で失敗しているか。外部操作が J1 の承認の範囲内か。
- T13 で、README の手順と制約が実測と一致しているか。iOS Simulator での実行結果と確認できた範囲が記録されているか。
- 観測予算の案内が PR-TCA2 の実測（並列 TSan で予算切れ、直列で合格）と一致し、予算で直らない観測不能との見分け方を示しているか。
- 製品ソース、ルート manifest、公開 API に差分がないか。両版と trait 無効側の回帰が合格しているか。
