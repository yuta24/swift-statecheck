# Phase 1 — Core MVP 設計

日付: 2026-12-05
対象: CONCEPT.md §11 Phase 1（Core MVP）
著者: Claude Opus 5.5（Task I で初版、Task K で改訂 1、Task T0r で改訂 2）
状態: **改訂版。§10 の判断事項はユーザーが決定済み。** 独立レビュー（`docs/phase1/DESIGN-review.md`）の指摘を反映した。どこにどう反映したかは末尾の「改訂履歴」に対応表で示す。改訂 2 では、T0（`docs/phase1/prior-art.md`）の変更提案 1〜6 を反映した。新しいユーザーの判断事項を §10.1 に挙げる。

この文書の API は、`Spikes/Phase1APISketch/` でコンパイルを確認した。本体の多くは `fatalError` のスタブで、`Gen` と `ActionKind` だけはクロージャの捕捉規則を型検査するために実際の本体を持つ。確認方法と結果は §3.0 に書く。根拠にした Phase 0 の資料はファイル名で示す。推測は「推測」と書く。

CONCEPT.md は、この改訂では変更していない（Task K の制約）。CONCEPT.md に反映すべき差分は付録 B にまとめた。

---

## 1. スコープ

### 1.1 Phase 1 で作るもの

| # | 項目 | 内容 |
| --- | --- | --- |
| S1 | 型付き Action generator | 外部 Action の種類（`ActionKind`）を固定の列挙で宣言する。状態に依存する有効条件と値の生成を持てる |
| S2 | seed 付き探索 | SplitMix64 の選択列に基づくランダム探索。試行ごとに factory で新しいシステムと依存を作る |
| S3 | Invariant / Transition contract | 3 値の評価、安定した ID、報告順の明文化 |
| S4 | 予算管理 | 試行数、試行あたりの手数、境界ごとの観測予算、縮小の候補数、探索・縮小の実時間上限（任意）。キャンセルと期限のチェック点と優先順位 |
| S5 | 構造化された結果 | `Verdict`（6 種）、反例、観測不能の記録、coverage、縮小の統計、実時間依存の印 |
| S6 | 選択列ベースの縮小 | 正規化した選択列に対する固定順のパス。同じ仕様 ID の違反だけを採用する |
| S7 | 具体的トレースによる再生 | seed も選択列も使わない再生。入力・送信・観測の手数、停止理由、期待値との一致を返す |
| S8 | 結果とトレースのスキーマ v1 | `statecheck.result` / `statecheck.trace` / `statecheck.choices` の 3 文書。codec、ワイヤ表現、出力方針（秘匿） |
| S9 | Specification coverage report | 探索と縮小を分けて集計し、警告を出す |
| S10 | Swift Testing 連携 | 最終結果だけを 1 件の issue にする。結果の JSON を添付する |
| S11 | Plain Swift のサンプルとテスト | `ReducerSystem` アダプター、意図的なバグを含む fixture と修正版、縮小品質の回帰（seed 9 型を含む） |
| S12 | 後続 Phase への接続 | 境界の再判定プロトコル、`TrialEnd` / `IsolationReport`、開いた理由コード、`Transition` / `TraceStep` の拡張余地。Phase 2・3 の接続プローブ（§9 の PR-P2、PR-P3）で確かめる |

### 1.2 Phase 1 で作らないもの

| 項目 | 送り先 | 理由 |
| --- | --- | --- |
| Simulation Runtime（制御 Dependency、保留イベント、仮想 Clock） | Phase 3 | CONCEPT §11。Phase 1 は接続点とプローブだけを用意する（§6、§11.2） |
| 外部イベント（完了順序・仮想時間）の選択と縮小 | Phase 3 | 同上。選択列の表現は、イベントを追加しても変わらないように決める（§4） |
| 完了イベントのステップ種別、入力の照合、ダイジェスト | Phase 3 | v1 には予約しない。v1 の読み手は未知のステップ種別を `unknownStepKind` で拒否することだけを保証する（§5.1、§11.2） |
| Phase 3 固有の理由コード（`unownedWait` など） | Phase 3 | 受け入れテストと同時に追加する。コードは開いた集合なので、後から足しても互換（§6.2） |
| TCA アダプター、`@ObservableState` 前提の文書化 | Phase 2 | 別パッケージ（§2）。接続条件は §11.1 |
| TestStore 回帰テストの生成 | Phase 2 以降 | tca.md §5.1 |
| Temporal / Effect contract、参照モデル | 後続 | CONCEPT §6 で MVP 外 |
| CLI、トレースの閲覧 | 後続 | CONCEPT §4 の StateCheckCLI（later） |
| `notQuiescent` / `systemError` の反例の縮小 | 後続 | Phase 1 は違反だけを縮小する。観測不能は、試行をその場で止めて報告する |
| BFS、カバレッジ誘導、状態抽象化 | 後続 | CONCEPT §7 |
| マクロや DSL | 対象外 | CONCEPT §13 |
| 環境変数で設定を上書きする補助 | 後続 | 明示の seed で代替できる（レビュー軽微 3） |
| 探索器の「ステップの供給元」の公開抽象 | 後続 | Phase 1 は内部実装に留め、PR-P3 のプローブで必要な境界を確かめてから公開する（レビュー軽微 3、中程度 10） |

### 1.3 受け入れ基準（CONCEPT §12）との対応

| §12 のシナリオ | Phase 1 | 確かめ方（§8 のテスト ID） |
| --- | --- | --- |
| カートの数量が 0 以下になるバグ | 満たす | T1: `Cart.allowsZeroQuantity` で `cart.positive-quantity` の違反 |
| 削除処理が誤った ID を削除するバグ | 満たす | T2: `Cart.removesFirstItem` で `cart.remove-deletes-only-target` の違反 |
| 初期状態が不正 | 満たす | T3: 0 手の反例。Action を 1 つも送らずに検出する |
| 同じ seed・同じ制御環境 | 満たす（前提つき） | T4: 決定性の前提（§3.4「決定性」）を満たす同期システムで、判定・選択列・ステップの直接比較と、別プロセスでの結果 JSON のバイト列の一致。実時間に依存した結果は `timingDependent` の印で機械的に除外する |
| 保存した具体的トレース | 満たす | T5: seed なしの JSON から再生し、期待値と一致する |
| 長い失敗操作列 | 満たす | T6: 同じ仕様 ID を保ったまま短くなる。T21: seed 9 型の局所最小から 4 手に縮む |
| 正常な実装 | 満たす | T1–T3 の修正版が予算内で `passed` |
| 探索予算切れ・ハング | 一部 | T7: 境界に到達しない擬似非同期システムで `notQuiescent(observationBudgetExceeded)`。同期 reducer の無限ループは中断できない（制約。§6.4） |
| Plain Swift / TCA が同じ Core API | 一部 | Plain Swift は T1–T3。TCA は Phase 2 で実証する。PR-P2 で Store を Core の `TestSystem` に適合できることを先に確かめる |
| Core のみの利用 | 満たす | T8: Core パッケージの依存がゼロ、Core のソースに `import Testing` がない。利用側パッケージからの解決・ビルドは Phase 2 の接続条件（§11.1） |
| 古い検索応答の上書き（Phase 3） | 対象外 | 縮小品質の測定には、同じ構造の同期版 fixture（`SyncSearch`）を使う（§4.6） |
| 非同期処理を含む正常な実装（Phase 3） | 対象外 | — |
| 内部応答 Action を持つ TCA Feature | 一部 | T9: Core は利用者が列挙した `ActionKind` の生成結果だけを送る（fixture の利用者定義に対する検査）。内部応答の除外の実例は Phase 2（§11.1） |
| 一度も適用されない契約・生成されない Action | 満たす | T10: coverage の警告 |
| 制御外の非同期待機 | 一部 | T7 と同じ。Phase 3 固有の理由コードは Phase 3 で追加する |
| 1 つの Effect が複数の制御待機（Phase 3） | 対象外 | Phase 3 の受け入れ条件（§11.2） |
| 複数 seed での縮小 | 満たす | T11: 200 seed での検出率と最短到達率を、fixture ごとに別々に回帰の指標にする |
| 実装変更後のトレース再生（Phase 3） | 一部 | Action の名前・ペイロードの不一致は Phase 1 で検出する（T12）。入力の照合は Phase 3 の受け入れ条件（§11.2） |
| 既定の並列実行で繰り返す | 満たす | T13: 並列実行 10 回連続と Thread Sanitizer |

---

## 2. パッケージ・モジュール構成

### 2.1 構成

リポジトリ直下に `Package.swift` を新設する（現在はスパイクのパッケージしかない）。

```
swift-statecheck/                 ← パッケージ "swift-statecheck"（外部依存なし）
  Package.swift
  Sources/
    StateCheckCore/               ← product "StateCheckCore"
    StateCheckTesting/            ← product "StateCheckTesting"（Core + Swift Testing）
    StateCheckFixtures/           ← product にしない内部ターゲット（テスト用 fixture）
    StateCheckSimulationProbe/    ← PR-P3 の接続プローブ。product にしない
    DeterminismProbe/             ← T4 の別プロセス比較用の実行ターゲット。product にしない
    Examples/CartExample/         ← サンプル（ライブラリターゲット、product にしない）
  Tests/
    StateCheckCoreTests/
    StateCheckTestingTests/
    AcceptanceTests/              ← §12 の対応テスト、縮小品質の回帰
swift-statecheck-tca/             ← Phase 2。別リポジトリ／別パッケージ
```

- 依存方向: `StateCheckTesting → StateCheckCore`、`StateCheckFixtures → StateCheckCore`、プローブ → Core、テスト → それぞれ。Core は何にも依存しない。
- Phase 3 の `StateCheckSimulation` は、このパッケージの別ターゲットとして追加する（`StateCheckSimulation → StateCheckCore`）。外部依存がないので、同じパッケージに置いても Core のみの利用者の解決を増やさない。Simulation が必要とする Core 側の能力・オーバーロード・イベント型は **Core が所有する**（§6.1、§11.2）。
- TCA は別パッケージ `swift-statecheck-tca` にする。CONCEPT §4 と package-traits.md「設計上の推奨」の決定に従う。traits は代替として残す（package-traits.md F1/F2/F6）。
- Core は `import Testing` しない。CLI など Swift Testing 以外からも使えるようにするため。

### 2.2 Swift と OS

| 項目 | 決定 | 根拠 |
| --- | --- | --- |
| tools-version | 6.2 | Phase 0 のすべてのスパイクと同じ（package-traits.md「環境」） |
| 言語モード | Swift 6（`swiftLanguageModes: [.v6]`） | CONCEPT §3-8 |
| 検証済みツールチェーン | Xcode 27.2 の Swift 6.4.2（`xcrun swift`） | SUMMARY.md「環境」。swiftly の 6.3.3 は TCA の依存でクラッシュする |
| 最低 OS（D1 = (b)） | **Core と Testing: macOS 14 / iOS 17 / tvOS 17 / watchOS 10 / visionOS 1。** Phase 3 の Simulation のうち、Task 照合（`UnsafeCurrentTask` の比較）を使う API だけに `@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)` を付ける | Task 照合は Simulation の厳密な境界に固有の要件（CONCEPT §9、quiescence.md）。スケッチを macOS 14 でビルドできた（§3.0。レビューでも確認）。macOS 14 の実機・iOS 17 での実行は未検証。確認の範囲は §10 D1 の受け入れ記録（2026-12-06）に従う |
| Linux | Core と Testing のビルドとテストを CI に入れる（ベストエフォート。D10） | Phase 0 では未検証（SUMMARY.md「未検証事項」）。Foundation は `JSONEncoder` / `JSONDecoder` のためだけに使い、`FoundationEssentials` があればそちらを使う |

### 2.3 スケッチで確かめたこと

- 非テストのライブラリターゲット（`StateCheckTesting`）から `import Testing` して `Issue.record` と `Attachment.record` を呼ぶコードが、macOS 14 を最低 OS にして警告なしでビルドでき、テストターゲットからリンク・実行できた（無効化したスイートのスキップまで）。
- Core に外部依存はない（スケッチの `Package.swift` の `dependencies` は空）。
- 非 `Sendable` な State と Action を持つ利用例（`Sources/SketchExamples/Notes.swift`）が型検査を通る（§3.3）。

---

## 3. 公開 API

### 3.0 スケッチの確認

`Spikes/Phase1APISketch/`（tools-version 6.2、Swift 6 言語モード、macOS 14）で、以下の公開 API と、それを使う 2 つの利用例がコンパイルできることを確認した。

- `Sources/SketchExamples/Cart.swift`: `Sendable` な State の Plain Swift カート。
- `Sources/SketchExamples/Notes.swift`: **非 `Sendable` な State と Action。** 生成器のクロージャが非 `Sendable` な `state` を捕捉し、`Gen.element(of:)` に非 `Sendable` な要素を渡し、`TraceCodec` が MainActor の UI オブジェクトのプロパティを読み、`StateCodec` が非 `Sendable` な State を読む。`explore` と結果文書の作成まで通す。
- `Tests/SketchExamplesTests/CartTests.swift`: 上の 2 つを Swift Testing から使う（`.disabled`）。

```sh
cd Spikes/Phase1APISketch
CLANG_MODULE_CACHE_PATH=<scratch>/sk-clang xcrun swift build --build-tests --disable-sandbox \
  --scratch-path <scratch>/sk-build2 --cache-path <scratch>/sk-cache \
  --config-path <scratch>/sk-config --security-path <scratch>/sk-security
# → exit 0。新しいスクラッチでのログに "warning" / "error" を含む行は 0 件
xcrun swift test ...（同じオプション）
# → "Test run with 4 tests in 1 suite passed"（スイートは .disabled なので 4 件ともスキップ）
```

`Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9)`。`--disable-sandbox` などのオプションは、Phase 0 と同じくサンドボックス内で SwiftPM を動かすために必要（SUMMARY.md「環境」）。

対照として、旧スケッチの形（`@Sendable` だが MainActor でないクロージャ）で非 `Sendable` な State を捕捉する縮約例を `swiftc -swift-version 6 -typecheck` にかけると、`capture of 'state' with non-Sendable type 'S' in a '@Sendable' closure` で失敗し、`@MainActor @Sendable` にした同じ例は通った（レビューの「確認できたこと」と同じ結果）。

| 型・関数 | スケッチの場所 |
| --- | --- |
| `TestSystem`、`SynchronousTestSystem`、`TrialEnd`、`InterruptedOperation`、`IsolationReport`、`ObservationBudget`、`BoundaryResult`、`NotQuiescentReason`、`ReducerSystem` | `Sources/StateCheckCore/TestSystem.swift` |
| `SpecificationID`、`Evaluation`、`Invariant`、`Contract`、`Transition`、`Specification` | `Sources/StateCheckCore/Specification.swift` |
| `ChoiceSequence`、`ChoiceMetadata`、`ChoiceSource`、`GenerationStop`、`GeneratorFailure`、`Gen`、`ActionKind`、`ActionGenerator` | `Sources/StateCheckCore/Generation.swift` |
| `ExplorationConfiguration`、`ShrinkConfiguration`、`ConfigurationError`、`explore`、`replay`（選択列・トレース・JSON） | `Sources/StateCheckCore/Exploration.swift` |
| `Verdict`、`Counterexample`、`InconclusiveTrial`、`CoverageReport`、`ShrinkStatistics`、`ExplorationResult`、`ReplayResult`、`ExpectationMatch` | `Sources/StateCheckCore/Results.swift` |
| `TraceStep`、`TraceStepKind`、`Trace`、`TraceExpectation`、`TraceValue`、`EncodedAction`、`TraceCodec`、`StateCodec`、`OutputPolicy`、文書型 | `Sources/StateCheckCore/Trace.swift` |
| `expectNoViolations`、`expectViolation`、`IssueReport`、`issueReport`、`recordIssue` | `Sources/StateCheckTesting/StateCheckTesting.swift` |

### 3.1 `TestSystem`

```swift
@MainActor
public protocol TestSystem<State, Action> {
    associatedtype State
    associatedtype Action

    func send(_ action: Action) async throws
    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult   // 既定実装なし
    func currentBoundary() -> BoundaryResult                                // 同期の再判定。既定実装なし
    func snapshot() throws -> State                                         // 同期（D7）
    func tearDown(_ end: TrialEnd) async -> IsolationReport                 // 既定実装なし
}

/// send が戻った時点で処理がすべて終わるシステムだけが採用する印。
@MainActor public protocol SynchronousTestSystem: TestSystem {}
extension SynchronousTestSystem {
    // awaitBoundary / currentBoundary は .quiescent、tearDown は .isolated
}
```

CONCEPT §5 の暫定 API からの変更点と理由:

1. **境界は「通知の待機」と「同期の再判定」に分けた（D7、レビュー重大 1）。** 探索器は境界ごとに次の手順をとる。
   1. `await awaitBoundary(budget:)` で、アダプターが境界に達したと考えるまで待つ。戻り値はヒントとして扱う。
   2. 戻った後、**中断点を挟まない 1 つの同期区間** で `currentBoundary()` を呼び、観測可能なら続けて `snapshot()` を呼び、仕様をすべて評価する。仕様のクロージャも同期の `@MainActor` 関数なので、区間は途中で中断しない。
   3. 再判定が観測不能なら、同じ境界の残りの予算で 1. に戻る。予算を使い切ったら `notQuiescent(observationBudgetExceeded)`。

   `snapshot()` を同期にするだけでは、「判定の後、アダプターの中で中断して状態が進み、その後に戻る」適合実装を防げない。レビューはこれを、同じ MainActor の上で `classifiedAt=0 snapshot=1` として再現した。上の手順では、判定と読み取りの両方を探索器の同期区間に置くので、`awaitBoundary` の内部で何が起きても、読み取る状態と判定は同じ時点のものになる。

   **アダプターの契約**: `currentBoundary()` と `snapshot()` は同じ時点を表す。同期区間の間（MainActor を手放さない間）に、アダプターが入力・Effect からの Action・キャンセルを適用することはない。`currentBoundary()` は、`awaitBoundary` が保持した古い判定ではなく、その時点の追跡状態から計算する。

   レビューが挙げたもう一つの案（アダプターが区間の中で状態のコピーを確保して返す）は採らない。判定と状態の対応をアダプターごとに実装させることになり、検査しにくいため。

2. **`.quiescent` を返す既定実装は `SynchronousTestSystem` だけに付ける。** 旧案では `TestSystem` 全体に既定実装があったため、Effect を持つアダプターが `awaitBoundary` を実装し忘れても、常に観測可能と判定された。今回の案では、Effect を持つアダプターはこれらのメソッドを自分で実装しない限りコンパイルできない。`ReducerSystem` は `SynchronousTestSystem` に適合する。

3. **`snapshot()` は同期 `throws`（D7）。** TCA の `Store.state` は同期で読める（tca.md §5.3）。同期にできないのは `TestStore` の drain だけで、TestStore は探索に使わない（CONCEPT §10）。

4. **`reset()` をやめ、試行ごとに factory を呼ぶ（D8、レビュー重大 2）。** 隔離の条件は次のとおり。
   - **factory の条件**: `makeSystem` は、呼ばれるたびに新しいシステムと、そのシステムだけが使う新しい依存（時計、乱数、記録先、ランタイム）を作る。キャッシュしたインスタンスや、試行をまたいで共有する可変の依存を返さない。探索器は、システムがクラスの場合、前のシステムを弱参照で保持し、同じインスタンスが返されたら `incomplete(isolationNotConfirmed)` で止める（値型のシステムでは検出できない。利用者向け文書に書く）。
   - **終了の通知**: 作ったシステムには、試行の終わり方にかかわらず `tearDown(_:)` を **ちょうど 1 回** 呼ぶ。失敗、観測不能、探索タスクのキャンセル、期限切れの場合も呼ぶ。`TrialEnd` には、終了の理由（`completed` / `violation` / `notQuiescent` / `systemError` / `cancelled` / `timeLimit`）、中断した操作（`send(stepIndex:)` / `awaitBoundary(stepCount:)` / `snapshot(stepCount:)`、境界で終わった場合は `nil`）、最後に観測できた境界の手数（初期境界も観測できなかった場合は `nil`）を入れる。これで、「初回の観測より前の失敗」と「`send` が一部を処理した後の失敗」を区別できる。旧案の `lastBoundaryWasObservable` だけでは区別できなかった。
   - **中断経路の順序**: `TrialEnd.isInterrupted` が真のとき、アダプターは (1) 新しい入力と、Effect が作る Action の配送を止め、(2) 試行の依存を切り離し、(3) その後で Effect をキャンセルする。完了は待たない。境界で終わった場合は、Effect の完了を待ってよい。
   - **隔離の報告**: `tearDown` は `IsolationReport` を返す。`.notConfirmed(reason:)`（例: キャンセルに協力しない Task が残る可能性がある。Phase 0 の vertical-slice.md「制約」、tca-tasklocal.md）なら、探索器は **次の試行も次の縮小候補も始めない**。探索中なら `incomplete(isolationNotConfirmed)` を返す。違反がすでに見つかっていれば判定は `violated` のままにし、縮小を `stoppedBy: isolationNotConfirmed` で打ち切る。
   - **縮小の開始**: 違反した元の試行の `tearDown` が `.isolated` を返してから、縮小を始める。縮小の各候補も、同じ規則で作って閉じる。
5. **`@MainActor` を維持する（D4）。** Phase 0 のすべてのスパイクが、Store・ランタイム・探索器を MainActor に置く構成で成立した（CONCEPT §5 の Phase 0 結果）。任意の actor への一般化は後回しにする。Phase 3 で入口を足すときも、既存のシグネチャを変えない（PR-P3 で確認する）。

State と Action の前提条件（文書化する。型では強制しない）:

- **値セマンティクス。** スナップショットは、システムと可変の参照を共有しない。不変の参照（例: `Notes.swift` の `TitleFormatter`）は共有してよい。
- `Equatable` は要求しない。
- **`Sendable` は要求しない（D2）。** 試行の全体は MainActor の上で動き、スナップショットを別のタスクへ渡さない。そのため、利用者が書くクロージャ（仕様、`isEnabled`、`generate`、`Gen` の本体と `map` / `flatMap`、`TraceCodec`、`StateCodec`）は、すべて `@MainActor @Sendable` にする（§3.3）。`ExplorationResult` などの結果型は、`State` と `Action` がともに `Sendable` のときだけ `Sendable` になる（条件付き準拠）。結果を actor の外へ渡したい利用者は、`Sendable` な型を使うか、先に `document(codec:)` で文書にする。
- TCA の場合の `@ObservableState` は、Phase 2 のアダプターの前提条件として書く（tca.md §4.1、§11.1）。

Plain Swift 用のアダプター `ReducerSystem<State, Action>` を Core に含める（CONCEPT §4 の図の Plain Swift Reducer Adapter）。`(inout State, Action) throws -> Void` を同期で実行する `SynchronousTestSystem`。

### 3.2 Specification

```swift
public struct SpecificationID: RawRepresentable, Hashable, Codable, CodingKeyRepresentable, ExpressibleByStringLiteral { ... }

public enum Evaluation: Sendable, Hashable {
    case notApplicable
    case satisfied
    case violated(message: String? = nil)
}

public struct Invariant<State>: Sendable {
    public init(_ id: SpecificationID, _ holds: @escaping @MainActor @Sendable (State) -> Bool)
    public init(_ id: SpecificationID, evaluate: @escaping @MainActor @Sendable (State) -> Evaluation)
}

public struct Transition<State, Action> {
    public let before: State
    public let after: State
    public let action: Action?      // Action 以外のステップ（Phase 3）では nil
    public let stepIndex: Int
}

public struct Contract<State, Action>: Sendable {
    public init(_ id: SpecificationID, transition: @escaping @MainActor @Sendable (Transition<State, Action>) -> Evaluation)
    public init(_ id: SpecificationID, _ evaluate: @escaping @MainActor @Sendable (State, Action, State) -> Evaluation)
    public init<Matched>(_ id: SpecificationID,
                         when match: @escaping @MainActor @Sendable (Action) -> Matched?,
                         _ holds: @escaping @MainActor @Sendable (State, Matched, State) -> Bool)
}

public struct Specification<State, Action>: Sendable {
    public init(@SpecificationBuilder<State, Action> _ build: () -> [SpecificationItem<State, Action>])
}
```

使用例（`Sources/SketchExamples/Cart.swift`）:

```swift
let cartSpecification = Specification<CartState, CartAction> {
    Invariant("cart.positive-quantity") { state in state.items.allSatisfy { $0.quantity > 0 } }
    Contract("cart.remove-deletes-only-target", when: { action -> String? in
        guard case let .remove(id) = action else { return nil }
        return id
    }) { before, id, after in
        after.items == before.items.filter { $0.id != id }
    }
}
```

決めたこと:

- **3 値の評価。** CONCEPT §6 と vertical-slice-review.md 提言 2 に従う。`Contract` には `Bool` を返す汎用形を用意しない。CONCEPT のイラストのように対象外を `true` で表すと、適用回数を数えられないから。代わりに、`when:` で対象のケースを取り出す形を用意した。`nil` は自動で `notApplicable` になる。
- **Invariant の評価時点。** 初期状態の境界と、以後の観測可能なすべての境界。Contract は各ステップの後の境界だけで評価する（初期境界では評価しない）。
- **ID。** 文字列。`Specification` の中で一意。重複は `explore` / `replay` の開始時に `ConfigurationError.duplicateSpecificationID` を投げる（試行を 1 つも実行しない）。命名規則は推奨にとどめる（`feature.property` 形式）。
- **報告順。** 同じ境界で、Invariant を宣言順、続けて Contract を宣言順に評価する。違反しても、その境界のすべての仕様を評価し、coverage に数える。最初の違反を *主違反* とし、`Counterexample.specificationID` と縮小の採用条件に使う。すべての違反は `violations` に報告順で入る。
- **仕様の評価中の例外。** クロージャは `throws` にしない。
- **仕様の中で `#expect` / `Issue.record` を呼ばない（利用者の制約。改訂 2）。** 違反は戻り値（`Evaluation` / `Bool`）だけで表す。理由と対象の範囲は §7.2。
- **`message` は自由文。** 秘密を含みうるので、共有用の出力に載せるかは `OutputPolicy` で決める（§5.3）。
- **Phase 3 の独立したオラクル。** Phase 3 では、`Transition` に Core が所有する型付きのイベント情報を足す（§6.1、§11.2）。`Transition` は struct なので、プロパティを足しても既存の契約は壊れない。`action` は最初から Optional にしてある。

### 3.3 Action generator

```swift
public struct ActionKind<State, Action>: Sendable {
    public init(_ name: String, weight: Int = 1,
                isEnabled: @escaping @MainActor @Sendable (State) -> Bool = { _ in true },
                generate: @escaping @MainActor @Sendable (State) -> Gen<Action>)
}
public struct ActionGenerator<State, Action>: Sendable {
    public init(version: String = "1", @ActionKindBuilder<State, Action> _ kinds: () -> [ActionKind<State, Action>])
    public var fingerprint: String { get }
}
public struct Gen<Value>: Sendable {   // 値の生成器。縮小器は持たない
    public init(_ run: @escaping @MainActor @Sendable (inout ChoiceSource) throws(GenerationStop) -> Value)
    @MainActor public func run(_ source: inout ChoiceSource) throws(GenerationStop) -> Value
    public func map<T>(_: @escaping @MainActor @Sendable (Value) -> T) -> Gen<T>
    public func flatMap<T>(_: @escaping @MainActor @Sendable (Value) -> Gen<T>) -> Gen<T>
    @MainActor static func element(of:)   // 非 Sendable な要素も可
    static func oneOf(_:) / array(of:count:) / int(in:) / bool / always(_:)
}
public struct ChoiceSource: Sendable {
    public mutating func draw(upTo maxValue: UInt64) throws(GenerationStop) -> UInt64   // 0...maxValue
}
```

使用例:

```swift
let cartActions = ActionGenerator<CartState, CartAction> {
    ActionKind("add") { _ in Gen.element(of: itemIDs).map { CartAction.add(id: $0) } }
    ActionKind("decrement", isEnabled: { !$0.items.isEmpty }) { state in
        Gen.element(of: state.items.map(\.id)).map { CartAction.decrement(id: $0) }
    }
}
// 非 Sendable な State を捕捉する例（Notes.swift）
ActionKind("rename", isEnabled: { !$0.notes.isEmpty }) { state in
    Gen { (source: inout ChoiceSource) throws(GenerationStop) -> NotesAction in
        let index = try source.draw(upTo: UInt64(state.notes.count - 1))
        return .rename(id: state.notes[Int(index)].id, title: "renamed")
    }
}
```

- **クロージャの隔離（D2、レビュー中程度 1）。** 生成と変換のクロージャは `@MainActor @Sendable`。MainActor の上で呼ばれるので、MainActor の領域にある非 `Sendable` な値（`generate` に渡された `state` など）を捕捉できる。`Gen.element(of:)` は `@MainActor` の関数にしたので、非 `Sendable` な要素の配列も渡せる。`Gen.always` だけは `Value: Sendable` を要求する（値を隔離のない文脈で捕捉するため）。
- **外部 Action だけを生成する。** 生成するのは、利用者が `ActionKind` として列挙し、`generate` で作った値だけ。ただし `Gen<Action>` は型の上では内部応答の Action も作れるので、「外部 Action だけを作る」ことは **`generate` を書く利用者の契約** である（レビュー軽微 6。TCA の公開 API からは Action の発生元を取得できない。tca.md §5.4）。T9 は、fixture の利用者定義に対して、列挙していない Action が `send` されないことを確かめる検査である。
- **状態依存の生成。** `isEnabled` は状態から有効かを決める述語、`generate` は状態から値の生成器を作る。
- **操作の種類は固定の列挙。** 種類の選択値は `kinds` の添字そのもので、状態によって意味が変わらない（§4.1）。

**入力の検証と失敗の分類（レビュー中程度 2）。** 次の 3 つを区別する。

| 分類 | 例 | 扱い |
| --- | --- | --- |
| 無効な構成 | 種類が空、種類名の重複、`weight` が `1...1_000_000` の外、`runs < 1`、`maxSteps < 0`、負の予算・候補数、仕様 ID の重複 | `explore` / `replay` の開始時に `ConfigurationError` を投げる。試行を 1 つも実行しない |
| 生成器の失敗 | `element(of: [])` / `oneOf([])`（`emptyDomain`）、`array(of:count:)` の下限が負（`invalidCount`）、seed からの生成中に `GenerationStop.rejected` が投げられた（`rejectedDuringGeneration`） | `systemError(phase: .generate)`。縮小しない |
| 正規の行き止まり | ある境界で有効な種類が 1 つもない | その試行を正常に終える（`deadEnds` に数える） |

- `runs == 0` は無効な構成として拒否する。`maxSteps == 0` は有効で、初期状態の Invariant だけを検査する（0 手の検査）。この 2 つを区別する。
- 重みの合計は、種類の数を 10,000 以下に制限するので、`UInt64` であふれない（`1_000_000 × 10_000 < 2^64`）。種類が 10,000 を超えたら `ConfigurationError.invalidBudget`。

**確率・描画・記録の整数写像。** 記録する値と、生成時に引く乱数を分けて定める。

- 生成（seed から）: SplitMix64 の出力 `x` から、`0...m` の値を `x.multipliedFullWidth(by: m + 1).high` で得る。`m == UInt64.max` のときは `x` そのもの。剰余は使わない。この写像を `ChoiceMetadata.drawMapping = "multiplyHigh/1"` として記録する。`UInt128` は macOS 15 以上でしか使えないので使わない（D1）。
- 種類の選択: 有効な種類の重みの合計 `W` に対して `0...W-1` を引き、累積の重みで種類を決める。記録するのは **その種類の固定の添字** で、重みの空間の値ではない。再生は記録された添字を直接読むので、重みは再生に影響しない。
- `Gen.int(in:)`: 範囲のうち 0 に最も近い値を `t` とし、`t, t+1, t-1, t+2, t-2, …`（範囲外は飛ばす）の順位 `k` を記録する。`a = upper − t`、`b = t − lower`、`m = min(a, b)` として、`k ≤ 2m` ならジグザグ、それより先は長い側へ一方向に進む。`k` の範囲は `0...(upper − lower)` で、`Int.min...Int.max`（幅 `2^64`）でも `UInt64` に収まる。縮小は `t` に向かう。
- `Gen.array(of:count:)`: 長さを `count.lowerBound` からのオフセットとして先に引き、続いて要素を引く。
- `Gen.bool`: `0...1`、`false` に向かって縮む。

**フィンガープリントと版（レビュー中程度 8）。**

- `fingerprint` は、ハッシュではなく、長さを前置した正規の文字列にする: `"gen/1;" + len(version) + ":" + version` に、種類ごとに `";" + len(name) + ":" + name` を宣言順に続ける（長さは UTF-8 のバイト数）。プロセスやプラットフォームによらず同じ文字列になり、そのまま `ChoiceMetadata` に記録する。
- フィンガープリントで検出できるのは、`version` と種類名の並びの変更だけ。**記録された選択値の意味を変える変更**（種類の追加・削除・並べ替え、カタログの内容や順序の変更、`Gen` の引き方の変更）をしたら、利用者が `version` を上げる。これは利用者の責任で、自動では検出できない。利用者向け文書に書く。

- coverage には、種類ごとの生成回数と有効だった選択境界の数を数える（§3.5）。
- **既存ライブラリとの関係。** pbt-survey.md の推奨どおり、生成・縮小は自前で実装する。T0 の結果: 縮小パスの P2〜P6 に相当するものは Premise にも SwiftQC にもない（P1 は両者より強い）。取り込む点・取り込まない点と、ソースの場所は [prior-art.md](prior-art.md) を参照。取り込んだ点は改訂 2 で §4.2、§4.7、§7.2、§8.2 に反映した（改訂履歴の改訂 2 の表）。コードは取り込んでいない。

### 3.4 `explore` の設定・予算・アルゴリズム

```swift
public struct ExplorationConfiguration: Sendable, Hashable {
    public var seed: UInt64              // 既定 0（D5）。master seed
    public var runs: Int                 // 既定 100（暫定。D11）、1 以上
    public var maxSteps: Int             // 既定 30（暫定）、0 以上。初期観測は数えない
    public var observationBudget: ObservationBudget   // 既定: 単調時計で 2 秒／境界（暫定）
    public var shrinking: ShrinkConfiguration         // 既定: 有効、候補 1,000（暫定）、時間上限なし
    public var timeLimit: Duration?      // 探索全体の実時間上限。既定 nil
    public var output: OutputPolicy      // 共有用出力の方針（§5.3）
}

@MainActor
public func explore<System: TestSystem>(
    _ specification: Specification<System.State, System.Action>,
    actions: ActionGenerator<System.State, System.Action>,
    configuration: ExplorationConfiguration = .init(),
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ExplorationResult<System.State, System.Action>
```

アルゴリズム（CONCEPT §7 の MVP アルゴリズムを具体化。vertical-slice の `Explorer.swift:95-125` を土台にする）:

1. 設定を検証する（§3.3 の「無効な構成」）。問題があれば `ConfigurationError` を投げる。
2. master seed で SplitMix64 を初期化し、試行 `r` の選択には `r` 回目の出力から作った生成器を使う。この値（run seed）は診断用に結果に記録するが、**master seed として渡しても同じ試行にはならない**（そこから再び導出されるため）。単一試行の再現は、結果に入っている選択列を `replay(choices:)` に渡して行う（§5.4）。master seed と `runs` を同じにして `explore` をもう一度呼んでも、同じ試行が同じ順で再現される。
3. チェック点 C1 の後、`makeSystem()` を呼ぶ。投げたら `systemError(phase: .makeSystem)` で終了する。
4. 初期境界を §3.1 の手順で観測する。観測不能なら `notQuiescent` で終える。観測できたら初期状態の Invariant を評価し、違反なら 0 手の反例とする（§12「初期状態が不正」）。
5. 各ステップ: 選択境界として有効な種類を数え、`ChoiceSource` から種類を選び、`generate(state)` で Action を作る（生成器の失敗は `systemError(phase: .generate)`）。チェック点 C2 の後に `send` し、境界を観測し（C3）、Invariant と Contract を評価する。
6. 有効な種類が 1 つもなければ、その試行を正常に終える（dead end）。手数が `maxSteps` に達しても正常に終える。
7. 違反したら、元の試行を閉じ（`tearDown` が `.isolated`）、縮小し（§4）、`violated` を返す。観測不能・システムエラーでは縮小せず、そこまでのトレースを `InconclusiveTrial` に入れて返す。
8. すべての試行が違反なしで終われば `passed`。
9. 作ったシステムには、どの経路でも `tearDown` を 1 回呼ぶ（§3.1）。

**時間とキャンセル（レビュー中程度 5）。**

- **時計**: 実時間はすべて単調時計（`ContinuousClock`）で測る。テストでは内部の注入点から制御時計に差し替える（公開 API にはしない）。
- **チェック点**: C1（`makeSystem` の前）、C2（各 `send` の前）、C3（各 `awaitBoundary` が戻った後、同期区間の前）、C4（縮小の各候補の前）。チェック点では、探索タスクのキャンセルと、探索・縮小の期限を調べる。`tearDown` はチェック点ではなく、キャンセル後も必ず呼んで待つ。
- **協力的な上限**: 探索器はチェック点で期限とキャンセルを調べ、`send` が `CancellationError` を投げた場合にもキャンセルを調べる。同期の `send` の途中や、`awaitBoundary` の中で予算を守らないアダプターは中断できない（§6.4）。観測予算は `awaitBoundary` の 1 回ではなく、同じ境界での再判定と待ち直しの合計に対して適用する。
- **同時に起きたときの優先順位**（`Verdict` のドキュメントにも書く）: `violated` > `systemError` > `notQuiescent` > `incomplete(isolationNotConfirmed)` > `incomplete(cancelled)` > `incomplete(explorationTimeLimit)` > `passed`。例外として、`TestSystem.send` が `CancellationError` を投げ、その時点で `Task.isCancelled` が真なら、探索タスクのキャンセルとして扱い、`TrialEnd` の理由を `cancelled`、中断した操作を `send(stepIndex:)` とする。違反が確定した後のキャンセルと期限切れは判定を変えず、縮小を `stoppedBy: cancelled` / `timeLimit` で打ち切って、その時点の最良の反例を返す。
- **`observerCancelled` と `incomplete(cancelled)`**: チェック点で探索タスク自体がキャンセルされていれば、アダプターが `observerCancelled` を返していても `incomplete(cancelled)` にする。`observerCancelled` は、探索タスクがキャンセルされていないのに、アダプター内部の観測がキャンセルされた場合だけに使う。
- **実時間依存の伝播**: 結果の `isTimingDependent`（JSON では `timingDependent`）は、次のどれかが起きたら真にする。探索中の `observationBudgetExceeded`、縮小の候補が `observationBudgetExceeded` で棄却された（`ShrinkStatistics.timingDependentRejections > 0`）、`incomplete(explorationTimeLimit)`、縮小の `stoppedBy: timeLimit`。旧案では、縮小中の予算切れが最終結果に伝わっていなかった。
- **同期システムの扱い**: `SynchronousTestSystem` で、探索と縮小に実時間の上限を設定しなければ、判定に実時間を一切使わない。実時間の上限を設定すると、同期システムでも結果が変わりうるので、上で述べた印を付ける。旧案の「同期システムでは判定を変えない」は、上限を設定しない場合に限って成り立つ。
- **検証**: 制御時計と、アダプターの中の明示的なゲート（continuation で止めて、テストが解放する）を使う。実時間の sleep には頼らない（T23）。

**決定性（レビュー中程度 6）。**

- **前提**: 利用者が渡す生成器・仕様・codec・アダプターが純粋で、安定した順序を持つこと。この前提のもとで、同じ master seed なら判定、選択列、反例のステップ、coverage が一致する。前提が崩れたときに一致しないのは、StateCheck の欠陥ではない。利用者向け文書に書く。
- **結果 JSON のバイト列の一致** には、さらに codec の出力が決定的であることが要る。`TraceCodec.codable` は `sortedKeys` で書くが、Action の `Codable` の符号化が `Set` などで順序を持たなければ一致しない（レビューは、`Set<String>` を含む Action で、20 プロセスの実行から 13 通りの出力を得た）。
- StateCheck 自身は、判定や出力の順序に `Dictionary` / `Set` の走査順を使わない。辞書は `sortedKeys` で書き、警告は宣言順で並べる。
- 実時間の計測値は `OutputPolicy.includeTimings` が有効なときだけ出す。
- T4 では、(a) 同じプロセスの中で、判定・選択列・ステップを直接比較する。(b) 可逆で安定な codec を使い、**別プロセス** で 2 回実行して結果 JSON のバイト列を比較する（`DeterminismProbe` 実行ターゲット）。

### 3.5 結果型

```swift
public enum Verdict: Sendable, Hashable {
    case passed
    case violated(SpecificationID)
    case notQuiescent(NotQuiescentReason)
    case incomplete(IncompleteReason)        // explorationTimeLimit / cancelled / isolationNotConfirmed
    case systemError(SystemErrorInfo)        // phase: makeSystem / generate / send / snapshot
    case invalidTrace(InvalidTraceReason)    // 再生のときだけ
}

public struct ExplorationResult<State, Action> {
    public var verdict: Verdict
    public var configuration: ExplorationConfiguration
    public var runsExecuted: Int
    public var counterexample: Counterexample<State, Action>?   // violated のとき
    public var inconclusive: InconclusiveTrial<State, Action>?  // notQuiescent / systemError のとき
    public var coverage: CoverageReport                         // 常に入る（必須出力）
    public var isTimingDependent: Bool
    public var timings: Timings?
}
```

- `Verdict` のケースはスキーマ v1 で固定する。細かい区別は、文字列を背後に持つ理由コード（`RawRepresentable` の構造体）で表す。後の Phase でコードを足しても、利用者の網羅的な `switch` は壊れない。
- §5 の「実行失敗、仕様違反、タイムアウト、再現不能を区別する」に対応: 実行失敗 = `systemError`、仕様違反 = `violated`、タイムアウト = `notQuiescent(observationBudgetExceeded)` と `incomplete(explorationTimeLimit)`、再現不能 = `invalidTrace`。
- `Counterexample` は、主違反の ID と種別、同じ境界のすべての違反、縮小後のステップ、元の手数、縮小後と元の選択列（それぞれ `replay(choices:)` で再現できる）、試行番号、run seed（診断用）、失敗したステップの前後の状態、縮小の統計を持つ。全試行の選択列を残すオプション（旧案の `keepAllTrialChoices`）は廃止した。公開結果のどこに入るのかが曖昧で、単一試行の再現には反例と観測不能の試行の選択列だけで足りるため。
- `CoverageReport` は `exploration` と `shrinking` を分けて持つ（vertical-slice-review.md 提言 3）。警告は `exploration` だけから計算する。
  - 仕様ごと: `evaluated` / `satisfied` / `violated` / `notApplicable`。**`applied = satisfied + violated`**、`evaluated = applied + notApplicable`（レビュー軽微 1）。
  - 種類ごと: `enabled`（その種類が有効だった **選択境界** の数）、`generated`（選ばれて送られた回数）。
  - **選択境界**（`selectionBoundaries`）: 探索器が次の操作を選ぼうとした境界。観測できた境界のうち、違反が出た境界と、`maxSteps` に達した後の境界を除く。dead end の境界は含む（レビュー軽微 2）。
  - 試行数、手数、dead end の数。
  - 警告コード: `specificationNeverApplied`、`actionKindNeverEnabled`（どの選択境界でも有効にならなかった）、`actionKindNeverGenerated`（有効になったことはあるが、一度も選ばれなかった）。

---

## 4. 選択列と縮小

### 4.1 表現

`ChoiceSequence`（`Generation.swift`）:

| フィールド | 内容 |
| --- | --- |
| `values: [UInt64]` | 正規化済みの選択値。各値は、実際に使った値（範囲内に丸めた後の値）。JSON では 10 進文字列（§5.3） |
| `stepEnds: [Int]` | 各ステップの選択値の終端（排他的）。ステップ単位の削除に使う |
| `metadata` | `format: "statecheck.choices"`、`version: 1`、`prng: "splitmix64/1"`、`drawMapping: "multiplyHigh/1"`、`outOfRangePolicy: "clampAndNormalize"`、`disabledKindPolicy: "reject"`、`generatorFingerprint` |

1 ステップの選択値は、先頭が種類の添字で、続いてその種類の `Gen` が引いた値が並ぶ。Phase 3 では、種類の列挙の後ろにイベントの種類を足す。

**操作の種類（固定の列挙）と、選べない種類の扱い — 決定: 棄却（D6）。**

- 生成時（seed から）: 有効な種類の中から重みに従って選び、**その種類の固定の添字** を記録する。vertical-slice では種類の添字の意味が保留の有無で変わっていた（`Choices.swift:43-45`）。
- 再生時（選択列から）: 記録された添字の種類がその状態で無効なら、`GenerationStop.rejected` で棄却する。

丸めではなく棄却を選んだ理由: 丸めると、削除の後に別の種類へ変わり、意味がずれる。棄却した回数は `ShrinkStatistics.rejections["generationRejected"]` に数える。

**範囲外の値 — 決定: 縮小の候補では丸めて記録する（正規化）。** 種類の添字以外の値の範囲は状態に依存しうる。縮小の候補では範囲外を上端に丸め、丸めた値を記録する。記録された選択列をもう一度実行すると同じ列が記録される（冪等性。T14）。

**読み取りの規則は 2 つに分ける（レビュー重大 3）。**

| 規則 | 使う場面 | 内容 |
| --- | --- | --- |
| 厳密な読み取り | 公開の `replay(choices:)`。利用者が保存した列、手で編集された列、壊れた列を受け取りうる | 実行の前に検査する: `format` / `version` / `prng` / `drawMapping` / 2 つのポリシーが既知（違えば `choiceMetadataMismatch`）、フィンガープリントが一致（`generatorMismatch`）、`stepEnds` が空でなければ狭義単調増加で、先頭が 1 以上、最後が `values.count`（`choiceBoundaryMismatch`）。実行中に検査する: 種類の添字が `kinds.count` 未満、各値が引いた範囲の内側（範囲外なら `choiceOutOfRange`。記録された列は正規化済みなので、範囲外は破損とみなす）、無効な種類（`choiceRejected`）、ステップの途中で尽きた（`choicesExhausted`）、各ステップが消費した値の数が `stepEnds` の区切りと一致する（`choiceBoundaryMismatch`）。どれも理由と `stepIndex` 付きの `invalidTrace` にする。**途中で尽きた列を「ステップを実行しない」正常終了として扱わない** |
| 寛容な読み取り | 縮小の内部の候補（区間削除などで `stepEnds` が意味を失った列） | `stepEnds` を無視して先頭から読む。範囲外は丸める。ステップの途中で尽きたら、そのステップを実行せずに試行を終える。無効な種類は棄却する。実行で記録された正規形（`stepEnds` を作り直したもの）を候補の結果とする |

例: 値が 1 個の列に終端 `[2]` が付いている、または値を引く途中で切れた列は、厳密な読み取りではそれぞれ `choiceBoundaryMismatch`、`choicesExhausted` になる。旧案では、正しい終端の列と区別できなかった。

**状態依存の添字について（利用者向けの指針）。** `Gen.element(of: state.items.map(\.id))` のように、現在のコレクションを添字で選ぶと、前のステップを削除したときに別の要素を指す。縮小を安定させたいときは、固定のカタログから選び、`isEnabled` で絞るほうがよい。ただし `isEnabled` には状態しか渡らず、選んだ後の値は渡らない。そのため、値ごとに有効かを決めたいときは、値ごとに種類を分ける（`deliver#1`, `deliver#2`, …）か、`generate` の中で `GenerationStop.rejected` を投げる（再生時の棄却）。§4.6 の `SyncSearch` は、添字版と「ID ごとの固定の種類」版の両方を持つ。

### 4.2 縮小の操作セット

縮小は、正規化した選択列に対する候補を作り、新しいシステムで再実行し、採用条件（§4.3）を満たす候補だけを残す。

**縮小前の再現の確認（改訂 2。prior-art.md の提案 1）。** パスを始める前に、元の反例の選択列（正規形）を、新しいシステムで 1 回だけ再実行する。

- 実行は、ほかの候補と同じ経路（`runCandidate`。寛容な読み取り）で行う。そのうえで、**主違反の仕様 ID と種別が元と同じ** で、かつ **記録された正規形（`values` と `stepEnds`）が元の選択列と一致する** ときだけ「再現した」とみなす。元の列は seed からの生成で記録した正規形なので、正規形が一致すれば、範囲外・途中で尽きた・ステップの区切りの不一致がどれも起きなかったことになり、厳密な読み取りと同じことを確かめられる。そのため、内部の境界（§9.1 の `runCandidate`）に読み方の引数を足さない。
- この 1 回は候補として `maxCandidates` と `candidatesTried` に数え、`coverage.shrinking` にも数える。採用（`candidatesAccepted`、`acceptedByPass`）には数えない。前のチェック点 C4（キャンセル・期限）と、隔離の規則（§3.1。`.notConfirmed` なら `stoppedBy: isolationNotConfirmed`）は、ほかの候補と同じ。`maxCandidates == 0` なら確認もせず、`stoppedBy: candidateBudget` で終える。
- **再現した**: 元の反例を現在の最良としてパスを始める（再実行の結果で置き換えない）。
- **再現しなかった**: 縮小をせず、元の反例をそのまま返す。判定は `violated` のまま（元の試行で違反を観測したことは変わらない）。理由は `ShrinkStatistics.rejections` の **新しいキー** で表す。
  - `originalChanged`: 再実行が違反したが、主違反の仕様 ID か種別が違う。
  - `originalNotReproduced`: それ以外（違反しなかった、正規形が違う、観測不能、システムエラー、生成の棄却、途中で尽きた）。観測不能のうち実時間に依存するものは、ほかの候補と同じく `timingDependentRejections` にも数え、`isTimingDependent` を真にする（§3.4）。
  - `stoppedBy` は `fixpoint`（「改善する候補がなかった」）にする。`ShrinkStatistics.StopReason` にケースを足すことと、結果に「再現性を確認できない」印を付けることは、公開 API の変更になるので、この改訂では行わず、§10.1 の判断事項 U1 にした。
- 根拠: Premise の `failureNotReproducible` / `failureChanged`（prior-art.md「取り込む点」1）。Phase 1 の同期 fixture では決定性の前提（§3.4）から常に再現するはずだが、Phase 2（TCA）・Phase 3（非同期）で前提が崩れたときに、縮小の結果を誤って信用しないため。費用は候補 1 回分。

**順序・重複除外・予算は固定する（レビュー中程度 3）。**

- パスを P1 → P2 → P3 → P6 →（P4 → P5。後述の条件つき）の順に試す。どれかで改善したら P1 に戻る。どのパスも改善しなければ固定点で終える。
- 各パスの中の候補の順序は、下の表の記述どおりに決定的にする。
- 一度試した候補（`values` の列そのもの）は、もう一度試さない。重複は `rejections["duplicate"]` に数え、候補の予算は消費しない。重複の判定には集合を使うが、使うのは「含まれるか」の判定だけで、走査順は使わない。**集合には、元の反例の正規形と、採用した各正規形も入れる**（改訂 2）。現在の最良と同じ列は実行しない。P3 は、置き換える値が現在の値と同じ位置（例: 値が 0 の位置での「0」）では候補を作らず、次の位置へ進む。Premise では、値が 0 の位置で現在と同じ列を候補にし、採用条件に「小さいか」の比較がないため、同じ位置に留まる欠陥があった（prior-art.md §Premise 2.4。コードからの推論）。この 2 つの規則で、その形にならないことを T27（§4.7）で確かめる。
- 全体の上限は `maxCandidates`。P5 と P6 には、それぞれパスごとの上限もある（表に記す）。

| # | パス | 内容 | 狙い |
| --- | --- | --- | --- |
| P1 | ステップのまとまりの削除 | 連続する `k` ステップ（`k` = n, n/2, …, 1）を `stepEnds` に沿って削除する。後ろから試す | 手数を大きく減らす（slice の `Shrink.swift:29-34` を一般化） |
| P2 | 選択値の区間削除 | 幅 8, 4, 2, 1 で値の区間を削除する。後ろから試す | ステップの途中の値（配列の長さなど）を減らす |
| P3 | 値の最小化（ヒューリスティック） | 各位置について前から順に、(1) 0、(2) `1…min(v−1, 4)` を小さい順に、(3) `v` が 5 以上なら二分の縮小（採用された値と現在値の中点を、下から試す）、(4) `v−1` を試す | 違反の保存は値について単調とは限らない（例: 1 と 8 だけが違反する場合、二分探索は 1 を見つけられない）。P3 は最小値を保証しない **決定的な試行順** と定義し、(2) の小さい値の線形走査で、よくある非単調の形を拾う |
| P6 | 削除と後続の調整 | ステップ `s` を後ろから選んで削除し、続く `W = 2` ステップの各値（種類の添字を除く）について、(a) 1 増やす、(b) 0〜7 の値を小さい順に入れ直す（対象の再選択。元の値と (a) の値は飛ばす）、(c) 1 減らす、を前の位置から順に試す。再実行の正規形で、要求した値より小さい値に丸められたら（範囲の上端を超えた）、その位置での増加をやめる。削除したステップごとの上限は 32 候補 | **seed 9 型の局所最小に効く形。** 前のステップを削除すると、後続の添字が指す対象がずれる。後続の payload が 0 のときは、減少では対象を直せず、増加か再選択が要る（§4.7） |
| P4 | 隣接ステップの入れ替え | ステップ `i` と `i+1` のまとまりを入れ替え、辞書順で小さくなるなら試す | 順序の正規化。後続の削除を可能にする |
| P5 | 値の組の調整 | 距離 8 以内の値の組 `(i, j)` について、(a) 入れ替え、(b) 両方を 1 減らす、(c) `i` を 1 減らして `j` を 1 増やす。パスごとの上限は 64 候補 | 2 か所を同時に動かす必要がある局所最小への対策 |

- **採用するパスの条件（レビュー軽微 3）。** P1、P2、P3、P6 は既定で入れる。P6 は seed 9 型の回帰（T21）に必要なので、最初から入れる。P4 と P5 は、PR-10 の除外実験（そのパスを外したときの最短到達率と候補数）で寄与を示せた場合だけ残す。**PR-10 の結果による決定（2026-12-05、docs/phase1/baseline.md）: Phase 1 の既定は P1 → P2 → P3 → P6 → P5。P5 は外すと 3 ケースで最短到達が下がるので既定に加えた（候補は約 26% 増える）。P4 は寄与がなかったのでコードを削除した。P2 の変種は採用しない。P5 の入れ替えを `first > second` に限る案（PR-7 レビュー軽微 6）は、候補が 9.8% 減るが `syncSearch.ordinal.A` の最短到達が 82 から 48 に下がるので見送った。**寄与がなければ削除し、`acceptedByPass` の記録だけを残す。
- 旧案の P6（削除して後続 2 ステップを P5 の規則で調整）には、減らす方向の操作しかなかった。seed 9 では後続の payload がすべて 0 なので、減らす操作では 4 手の形を作れない（レビューの実測。§4.7）。

**PR-10 で測る候補: P2 の変種「配列の長さと要素の同時削除」（改訂 2。prior-art.md の提案 2）。** 既定のパスには入れない。

- 内容: `Gen.array(of:count:)` が記録した長さ（`count.lowerBound` からのオフセット）を 1 減らし、同時に要素 1 つ分の値の区間を削除する。後ろの要素から試す。
- 理由: `Gen.array` は長さを先に引く（§3.3）。P2 で要素の値だけを削除すると長さが残り、後ろの値（次のステップの種類の添字など）が要素として読まれてずれる。長さと要素を同時に減らせば、ずれない。根拠は Premise の `collectionPass`（`ShrinkMachine.swift:71-88`）。
- 必要な情報: 要素ごとの値の範囲。`Gen.array` が `ChoiceSource` に要素の境界を知らせ、試行ランナーが `TrialOutcome` に載せて縮小器に渡す。**公開型 `ChoiceSequence` には持たせない。** `ChoiceSequence` は合成された `Hashable`（`Choices.swift`）なので、格納プロパティを足すと等価性と重複除外の意味が変わる。JSON にも出さない。prior-art.md の提案は「`ChoiceSequence` の内部に記録」だったが、この理由で置き場所を変えた。
- 判断: P4・P5 と同じく、PR-10 の除外実験（このパスを足したときの最短到達率と候補数）で寄与を示せた場合だけ残す。Phase 1 の fixture（Cart、SyncSearch）は配列の payload をほぼ使わないので、測定には `Gen.array` を使う合成の生成器が要る（PR-10 のテストの中に置く）。
- 変えるファイル（採用する場合。PR-10 で、所有する PR との調整を説明に書く）: `Sources/StateCheckCore/Generation/Gen.swift`、`Choices/ChoiceSource.swift`（PR-1）、`Internal/Boundaries.swift` の `TrialOutcome`（PR-0）、`Exploration/TrialRunner.swift`（PR-6）、`Shrinking/`（PR-7）。

### 4.3 採用条件

候補を採用するのは、次のすべてを満たすときだけ。

1. 判定が `violated` で、**主違反の仕様 ID が元と同じ**（CONCEPT §8）。種別（Invariant / Contract）も同じ。
2. 候補を寛容な読み取りで再実行し、記録された **正規形** を、現在の最良と比べて小さい。順序は (ステップ数, 選択値の数, 値の辞書順)。作った候補の列ではなく、再実行で得た正規形で比べる（レビュー重大 3）。
3. 保存するのは、その正規形（冪等性を保つ）。

棄却の理由（`ShrinkStatistics.rejections` のキー）: `passed`、`differentSpecification`、`differentKind`、`generationRejected`、`exhausted`（途中で尽きて違反しなかった）、`notQuiescent`、`systemError`、`notSmaller`、`duplicate`。縮小前の再現の確認（§4.2）の結果として `originalNotReproduced`、`originalChanged`（改訂 2）。この 2 つは採用条件の棄却ではなく、縮小を始めなかった理由で、値は 0 か 1。`notQuiescent` のうち実時間に依存するものは、`timingDependentRejections` にも数え、結果全体の `isTimingDependent` を真にする（§3.4）。

### 4.4 予算

- 既定は候補 1,000 回（`ShrinkConfiguration.maxCandidates`）。**暫定値**（D11）で、PR-10 で測ってから見直す。候補の回数は決定的な予算なので、同じ seed なら同じ縮小結果になる。縮小前の再現の確認（§4.2）の 1 回もこの予算に含む。
- Phase 0 では予算 200 で、4 手にならなかった 23 seed のうち 8 seed が予算を使い切った。5,000 にしても 21 seed が 4 手にならなかった（vertical-slice-review.md 軽微 2 の表。レビューでも再現）。予算を増やしても質は上がらないので、改善はパスで行う。
- 任意で実時間の上限（`timeLimit`）。これで止まった場合は `stoppedBy: timeLimit` を記録し、結果を実時間依存として扱う。
- 縮小の候補も、それぞれ新しいシステムで実行し、`tearDown` を呼ぶ。隔離を確認できなければ、縮小を打ち切る（§3.1）。

### 4.5 縮小品質の指標（D12）

- **検出率と最短到達率を分けて示す。** fixture ごとに、固定した条件（設定、seed 0〜199、候補の上限）で、
  - **検出率** = 目標の仕様 ID の違反を検出した seed の数 / 200、
  - **最短到達率** = 検出した seed のうち、縮小後の手数が既知の最小手数 `m` になった数 / 検出した seed の数。
  
  あわせて、手数の分布、予算を使い切った seed の数、候補の総数、パスごとの採用数を記録する。
- **fixture と最小手数**:
  - `Cart.allowsZeroQuantity`: 2 手（`add(A)`、`decrement(A)`）。
  - `Cart.removesFirstItem`: 3 手（`add(A)`、`add(B)`、`remove(B)`）。
  - `SyncSearch`（添字版・ID ごとの種類の版）: 仕様 `search.displayed-result-matches-query` で 4 手（§4.6 で具体トレースと下限を固定する）。
- **合格条件（この順で先に満たす）**:
  1. seed 9 型の回帰（T21）が通る。
  2. fixture ごとの検出率と最短到達率が、コミットした基準値ファイル（`Tests/AcceptanceTests/ShrinkQualityBaseline.json`）を下回らない。
- **目標値**: 最短到達率 95% は **暫定目標** とする。PR-10 の測定後に見直す。Phase 0 の 177/200（88.5%）は、別の候補空間（非同期スライスの選択列）での値なので、同期 fixture の率とは直接比べない。
- 同期 fixture なので速い見込み。Phase 0 では 90 試行が 0.02 秒だった（vertical-slice.md）。200 seed × 数百候補でも PR ごとの CI に入れられる見込み（推測。PR-10 で測る）。

### 4.6 `SyncSearch` fixture（Phase 3 の前に縮小の問題を再現する）

vertical-slice の局所最小は、非同期ランタイムではなく選択列の意味のずれから生じている（vertical-slice-review.md 軽微 2 の原因分析）。同じ構造を同期の Plain Swift で作り、Phase 1 で縮小品質を測る。非同期の挙動は検証しない。

**状態と規則**（VerticalSlice の `Search.swift` と同じ表示規則。レビュー中程度 4）:

- 状態: `query`、`isLoading`、`result: (ordinal, query)?`、`pending: [(ordinal, query)]`（発行順）、`issuedCount`。
- 表示: `displayedResult = isLoading ? nil : result`。**新しい応答を待つ間は結果を表示しない。**
- `queryChanged(q)`（`q` は固定のカタログ `["a", "ab", "abc"]` から）: `query = q`、`isLoading = true`、`result = nil`、`issuedCount += 1`、`pending` に `(issuedCount, q)` を足す。
- 応答の配送（成功・失敗）: 対象を `pending` から外す。成功の場合、バグ版は常に `result` を上書きし、修正版（クエリ照合）は応答のクエリが現在のクエリと一致するときだけ上書きする。どちらも、応答のクエリが現在のクエリと一致すれば `isLoading = false` にする。失敗の場合、クエリが一致すれば `result = nil`、`isLoading = false`。
- 仕様 A `search.displayed-result-matches-query`（Invariant）: `displayedResult` があれば、そのクエリが `query` と等しい。

**最小手数 4 を具体トレースで固定する。**

- 4 手の反例: `queryChanged("ab")`、`queryChanged("a")`、`deliver(#2, success)`、`deliver(#1, success)`。3 手目で `query == "a"` に一致する応答が来て `isLoading == false` になり、4 手目の古い `ab` の応答をバグ版が上書きし、表示中の結果が `ab` になる。
- 3 手以下では違反しない: 違反には `isLoading == false` と、現在のクエリと違う結果の両方が要る。`isLoading` を下げるには現在のクエリの応答が要り、その後に別のクエリの古い応答が要る。その古い応答は別のクエリで発行されていなければならないので、発行 2 回と配送 2 回の 4 手が要る。Phase 0 の「3 手の古い応答」（`a`, `ab`, `#1`）は、`isLoading` が真のままなので表示されず、違反しない。
- T11 の前提として、この fixture の 3 手以下のすべての Action 列を列挙し、違反が 0 件であることを検査する（状態空間が小さいので網羅できる）。

**対象の選び方の 2 版。**

- (a) **添字版**: 種類は `queryChanged`（添字 0）と `deliver`（添字 1。`pending` が空なら無効）。`deliver` の payload は、`pending` の中の位置と、成功・失敗。slice と同じく、意味が状態に依存する。§4.7 の seed 9 型の回帰はこの版で行う。
- (b) **ID ごとの固定の種類の版**: 種類は `queryChanged` と `deliver#1` … `deliver#K`（`K = maxSteps`）。`deliver#k` は、序数 `k` が保留中のときだけ有効で、payload は成功・失敗だけ。単一の `isEnabled(State)` に選んだ後の ID が渡らないという制約を、種類を分けることで回避する。なお、序数は発行の順番なので、前の `queryChanged` を削除すると後続の序数が付け直される（`deliver#2` が別のリクエストを指す）。この版は「種類の意味は固定だが、値の意味は付け直しでずれる」場合を測る。

**同じクエリの再発行を区別する独立したオラクル。** 仕様 A はクエリの文字列だけで照合するので、修正版（クエリ照合）と同じ盲点を持つ（vertical-slice-review.md 4）。そこで、照合の規則を共有しない仕様 B を用意する。

- 仕様 B `search.displayed-result-is-latest`（Invariant）: `displayedResult` があれば、その序数が `issuedCount` と等しい。
- バグ版の最小は、仕様 B では 3 手（`queryChanged("a")`、`queryChanged("a")`、`deliver(#1, success)`）。修正版（クエリ照合）も同じ 3 手で仕様 B に違反する。これが Phase 0 で指摘された再発行の盲点である。仕様 B も満たす修正版として、序数で照合する `fixedByOrdinal` を用意する。
- 縮小品質は、仕様 A と仕様 B をそれぞれ単独の `Specification` にして、(a)・(b) の両方の版で測る（主違反がもう一方の仕様に変わらないようにするため）。

### 4.7 seed 9 型の局所最小と回帰テスト

レビューは Phase 0 のスライスで seed 9 を再実行し、縮小が 5 手（選択列 `[0,1,0,0,0,1,1,0,0,1,0,0]`）に固定されることを確かめた。§4.6 (a) の添字版の符号化（種類 0 = `queryChanged`、1 = `deliver`。`deliver` の値は保留の添字と成否）では、同じ列が次の 5 手になる。

| ステップ | 値 | 意味 |
| --- | --- | --- |
| 1 | `0, 1` | `queryChanged("ab")` → #1 |
| 2 | `0, 0` | `queryChanged("a")` → #2 |
| 3 | `0, 1` | `queryChanged("ab")` → #3 |
| 4 | `1, 0, 0` | `deliver(pending[0] = #1 "ab", success)`。現在のクエリ `ab` と一致するので表示される |
| 5 | `1, 0, 0` | `deliver(pending[0] = #2 "a", success)`。バグ版が上書きし、表示が `a`、クエリが `ab` で違反 |

4 手にするには、**第 3 ステップを削除し、続く最初の配送の添字を 0 から 1 に上げる** 必要がある（`[0,1, 0,0, 1,1,0, 1,0,0]` = `ab`, `a`, `deliver(#2)`, `deliver(#1)`）。第 3 ステップを削除しただけでは、残りの最初の配送が縮んだ列の **3 手目**で `#1 "ab"` を配送し（現在のクエリは `a`）、**4 手目**の `#2 "a"` が現クエリに合う結果を表示するので、違反しない（改訂 3: 手番の説明を phase1-audit.md の実測に合わせた）。後続の値はすべて 0 なので、減らす操作では作れない。新しい P6 では、ステップ 3 を削除した後、続くステップの最初の値に「1 増やす」を試すので、この候補が作られる。

**回帰テスト T21**（PR-7 で追加）:

- 入力: `SyncSearch` の添字版のバグ版と仕様 A、上の 5 手の選択列を元の反例として縮小器に直接渡す（探索を介さない）。
- 合格条件: 4 手、主違反 `search.displayed-result-matches-query`、選択列が `[0,0,0,1,1,1,0,1,0,0]`（P5 を既定に加えた後の実測。P5 なしでは `[0,1,0,0,1,1,0,1,0,0]`）、候補 200 以内（実測 159。縮小前の再現の確認の 1 回を含む。§4.2）、`acceptedByPass["deleteAndAdjust"] >= 1`。同じ入力で 2 回実行して、候補の数と結果が一致する。
- 加えて、P3 の非単調な場合の決定性を合成の性質で確かめる（値が 1 と 8 のときだけ違反する性質で、8 から始めて 1 に縮む。2 回実行して同じ試行列になる）。

**回帰テスト T27「値が 0 の位置の後ろの値も縮む」**（改訂 2。prior-art.md の提案 5。T21 と同じ PR-7 で追加）:

- 入力: 合成の生成器（種類は 1 つ。`Gen.int(in: 0...15)` を 2 回引いて `(a, b)` を作る）と、「最後のステップの `b` が 1 以上なら違反」の Invariant。元の反例の選択列 `[0, 0, 8]`（種類の添字 0、`a = 0`、`b = 8`。1 手）を縮小器に直接渡す。先頭 2 つの位置はすでに 0。
- 合格条件: 選択列が `[0, 0, 1]` に縮む。候補 12 以内（実測して固定。P5 の入れ替え 2 件を含む。内訳はテストのコメント）。`runCandidate` に渡された列を記録し、**現在の最良と同じ列が一度も実行されない** こと（元の列 `[0, 0, 8]` も、採用後の `[0, 0, 1]` も、2 回目以降は渡されない）。同じ入力で 2 回実行して、試行列が一致する。
- 目的: DESIGN.md の採用条件（§4.3 の「小さいか」の比較）と重複除外（§4.2）では Premise の欠陥（prior-art.md §Premise 2.4）は起きないはずだが、パスの候補の作り方が現在と同じ列を出すと、採用条件の実装を誤ったときに同じ位置で繰り返しになる。その退行を検出する。

---

## 5. トレースと結果のスキーマ（version 1）

### 5.1 文書の分け方

| 文書 | `format` | 用途 | 版 |
| --- | --- | --- | --- |
| 具体的トレース | `statecheck.trace` | seed なしの再生。回帰テストに保存する最小の文書 | `schemaVersion: 1` |
| 選択列 | `statecheck.choices` | 同じ生成器での単一試行の再現と縮小 | `version: 1`（トレースとは別に版を管理する。CONCEPT §8） |
| 結果 | `statecheck.result` | 探索の結果全体。上の 2 つを埋め込む（埋め込みは省略されることがある。生成の失敗では `trace` がなく、出力方針では `choices` を省く。§5.3、§7.2）。文書化の公開入口は `ExplorationResult.document(codec:stateCodec:)`（改訂 3: Phase 1 には `ReplayResult` を文書化する公開入口はない。保存した探索の結果 JSON に含まれる `trace` は、`replay(json:)` で読んで再生できる） | `schemaVersion: 1` |

版の規則:

- 任意のフィールドを足すだけなら版を上げない。フィールドの削除、意味の変更、必須化は版を上げる。読み手は、知らない版を `invalidTrace(unsupportedSchemaVersion)` として扱う。知らないフィールドは無視する。
- **ステップ種別は開いた集合。** v1 で定めるのは `action` だけ。読み手は、知らない種別を `unknownStepKind` で拒否する。Phase 3 がイベントの種別を足すとき、その種別の必須フィールドは最初から必須として定める。旧案のように、完了イベントのフィールドを v1 に任意のまま予約すると、Phase 3 で必須にするときに版が変わる（レビュー中程度 10、軽微 4）。
- `$id` は GitHub Pages の URL `https://yuta24.github.io/swift-statecheck/schemas/<文書>/v<版>.json`（`<文書>` は `trace` / `choices` / `result`）。`producer.name` は `swift-statecheck`。N0 の結果（[naming.md](naming.md)）を受けてユーザーが決定した（2026-12-05）。URL に実際のスキーマを置くのは公開後でよい。

### 5.2 JSON Schema（要約）

```jsonc
// statecheck.trace v1
{
  "$id": "https://yuta24.github.io/swift-statecheck/schemas/trace/v1.json",
  "type": "object",
  "required": ["format", "schemaVersion", "steps"],
  "properties": {
    "format": {"const": "statecheck.trace"},
    "schemaVersion": {"const": 1},
    "expectation": {                       // 任意。再生で再現を判定するのに使う（§5.4）
      "type": "object",
      "required": ["status", "stepCount"],
      "properties": {
        "status": {"enum": ["passed","violation","notQuiescent","incomplete","systemError","invalidTrace"]},
        "specificationID": {"type": "string"},     // status == violation のとき必須
        "reasonCode": {"type": "string"},          // notQuiescent のコード、systemError の phase
        "stepCount": {"type": "integer", "minimum": 0}   // 結果が起きた手数。0 = 初期状態。steps の数以下
      }
    },
    "steps": {"type": "array", "items": {
      "type": "object", "required": ["kind"],
      "properties": {"kind": {"type": "string"}},          // v1 で既知なのは "action" だけ
      "if": {"properties": {"kind": {"const": "action"}}},
      "then": {
        "required": ["kind", "name"],
        "properties": {
          "name": {"type": "string"},              // codec が返す安定名
          "actionKind": {"type": "string"},        // 生成した ActionKind の名前。参考情報
          "payload": {},                            // 省略 = ペイロードなし。null = JSON の null
          "redacted": {"const": true}               // 秘匿したとき。そのとき payload は省略
        }
      }
    }}
  }
}
```

```jsonc
// statecheck.result v1（フィールドの一覧）
{
  "format": "statecheck.result",
  "schemaVersion": 1,
  "producer": {"name": "swift-statecheck", "version": "0.1.0"},
  "status": "violation",                                  // Verdict.Status
  "timingDependent": false,
  "specification": {"id": "cart.positive-quantity", "kind": "invariant", "message": null},
  "violations": [{"specificationID": "...", "kind": "invariant", "message": null}],
  "notQuiescent": null,      // {"code": "observationBudgetExceeded", "detail": null}
  "incomplete": null,        // {"code": "explorationTimeLimit"}
  "systemError": null,       // {"phase": "send", "stepIndex": 3, "errorType": "CartError", "errorDescription": null}
  "invalidTrace": null,      // {"code": "unknownActionName", "stepIndex": 2, "detail": null}
  "exploration": {"seed": "42", "runsConfigured": 100, "runsExecuted": 7, "failingRunIndex": 6,
                  "runSeed": "1234567", "maxSteps": 30, "observationBudgetMilliseconds": 2000},
  "originalStepCount": 14,   // 独立したフィールド（CONCEPT §8）
  "shrunkStepCount": 4,
  "shrink": {"candidatesTried": 83, "candidatesAccepted": 9, "stoppedBy": "fixpoint",
             "rejections": {"differentSpecification": 3, "passed": 60}, "timingDependentRejections": 0,
             "acceptedByPass": {"stepBlockDeletion": 5, "valueMinimization": 4}},
  "trace": { /* statecheck.trace v1。expectation にこの結果を入れる */ },
  "choices": { /* statecheck.choices v1。縮小後。OutputPolicy で省くことがある */ },
  "originalChoices": { /* 同上 */ },
  "observed": null,          // StateCodec があり、OutputPolicy が許すときだけ {"before": ..., "after": ...}
  "omitted": ["choices", "originalChoices", "freeText", "observed"],   // 出力方針で省いたもの
  "coverage": {
    "exploration": {"trials": 7, "steps": 50, "selectionBoundaries": 50, "deadEnds": 0,
                    "specifications": {"cart.positive-quantity": {"evaluated": 57, "satisfied": 56, "violated": 1, "notApplicable": 0}},
                    "actionKinds": {"add": {"enabled": 50, "generated": 20}}},
    "shrinking": { /* 同じ形 */ },
    "warnings": [{"code": "specificationNeverApplied", "subject": "cart.remove-deletes-only-target"}]
  },
  "timings": null            // includeTimings のときだけ
}
```

§8 の追加要件との対応:

| CONCEPT §8 の要件 | フィールド |
| --- | --- |
| 結果の種別、仕様 ID、元と縮小後の手数、試行数を独立したフィールドに | `status`、`specification.id`、`originalStepCount`、`shrunkStepCount`、`exploration.runsExecuted` |
| 完了イベントに発行時の入力（またはダイジェスト） | Phase 3 の受け入れ条件（§11.2）。v1 には予約しない |
| 再生結果に入力の手数・再生した手数・止まった理由 | `replay.inputStepCount` / `sentStepCount` / `observedStepCount` / `stopReason`（§5.4） |
| `notQuiescent` の理由コードを固定 | `notQuiescent.code`。§6.2 |
| 探索と縮小の coverage を分ける | `coverage.exploration` / `coverage.shrinking` |
| 再生の失敗に理由コード | `invalidTrace.code`。§5.4 |
| 選択列に生成器・PRNG の版と範囲外の扱い | `choices.metadata`（§4.1） |

### 5.3 codec、ワイヤ表現、出力方針

**codec。**

- `TraceCodec<Action>` は、`Action` と `EncodedAction {name, payload: TraceValue?, isRedacted}` を相互に変換する。クロージャは `@MainActor @Sendable`（D2）。任意の Action を自動でシリアライズできるとは仮定しない（CONCEPT §8）。
- **Action の安定名（レビュー中程度 7）。** `Mirror` によるケース名は、任意の `Codable` Action の名前の契約にならないので使わない。
  - `TraceCodec.codable`: 合成された `Codable` を持つ enum（SE-0295 の形）専用。符号化結果が 1 つのキーを持つオブジェクト `{"caseName": {...}}` なので、キーを `name`、値を `payload` とする。それ以外の形の符号化は `TraceEncodingFailure.unsupportedActionEncoding` で失敗させる。
  - `TraceCodec.codable(name:)`: 任意の `Codable` 型。名前は利用者が渡すクロージャで決め、符号化結果の全体を `payload` にする。
  - 復号では名前を照合し、知らない名前は `unknownActionName`、名前は合うがペイロードを復元できなければ `actionDecodingFailed`。
- `StateCodec<State>` は、観測した状態を書き出すときだけ使う（既定では書き出さない）。

**ワイヤ表現（v1 で定める）。**

| 項目 | 規則 |
| --- | --- |
| StateCheck 自身の 64 ビット値（`seed`、`runSeed`、選択列の `values`） | 10 進の **文字列**。言語や機械をまたいで値を失わない |
| ペイロードの整数 | JSON の整数は、`Int64` に収まれば `.int`、`UInt64` にだけ収まれば `.uint` に、正確に復号する。`Double` への退避はしない。どちらにも収まらなければ `malformedDocument` |
| ペイロードの小数 | `.double`。有限の値だけ。非有限は符号化の時点で `TraceEncodingFailure.nonFiniteNumber` |
| 小数表記の数値の判定（PR-8a 再レビュー。2026-12-05 決定） | 読み手は数値を `Decimal` で読み、整数値なら上の整数の規則、そうでなければ `.double` にする。`Decimal` で表せない数（例: `1e-200`）は `Double` で読み、有限で絶対値が 1 未満なら `.double`、それ以外は `malformedDocument`。**制限**: 有効桁が 38 桁を超える数値は `Decimal` の精度に丸めてから整数かどうかを判定する（`1.000…0001`（45 桁）は `.int(1)`）。StateCheck の書き手はそのような値を出力しない。厳密な判定には JSON の自前の走査が要るので、Phase 1 では行わない |
| 他言語との互換 | 2^53 を超える整数は、JavaScript などの読み手で精度を失うことがある（`2^53 + 1` は丸められる）。移植性が要る ID は、codec で文字列にすることを推奨する（文書に書く） |
| `null` とペイロードの欠落 | `payload` が省略 = ペイロードなし（`payload == nil`、`isRedacted == false`）。`"payload": null` = 値としての `null`（`.null`）。秘匿 = `"redacted": true` で `payload` は省略。`redacted: true` と `payload` が両方あれば `malformedDocument` |
| キーの順序 | `sortedKeys` |

**出力方針（レビュー重大 5）。** 共有用の出力（結果 JSON、トレース JSON、Swift Testing の issue の文面、添付）に何を載せるかを、`OutputPolicy` の 1 つの方針で決める。メモリ上の `ExplorationResult` は、利用者自身のプロセスの中の値なので、すべてを保持する。

| 出力されうるもの | `.full`（既定） | `.redacted` |
| --- | --- | --- |
| Action のペイロード | codec の結果のまま（`redacting` で選んだものは秘匿） | 同左 |
| 選択列（`choices`、`originalChoices`、観測不能の試行の選択列） | 載せる | **省く**。固定のカタログの添字などから、秘匿した値を復元できるため |
| 自由文（仕様の `message`、理由の `detail`） | 載せる | 省く |
| 観測した状態 | `StateCodec` を渡したときだけ載せる | 省く |
| システムエラーの説明文 | `includeErrorDescriptions` が有効なときだけ（どちらのモードでも） | 同左 |
| Action の名前、種類の名前、仕様 ID、理由コード、手数、seed | 載せる | 載せる（コードの識別子であり、値ではない） |

- `mode` を指定しなければ、codec が `redacting(_:)` で作られていれば `.redacted`、そうでなければ `.full` にする。個々の項目は `includeChoices` / `includeFreeText` / `includeObservedStates` で上書きできる。
- 省いた項目は、結果 JSON の `omitted` に名前を並べる。
- 秘匿したステップは再生できない（`invalidTrace(redactedPayload)`）。再生できることと秘匿の両立は、利用者が codec で選ぶ。
- T20 で、既知の秘密の文字列を、ペイロード、状態、仕様の `message`、`notQuiescent` の `detail`、エラーの説明、固定のカタログの添字（選択列）に仕込み、`.redacted` のすべての出力経路（結果 JSON、トレース JSON、`IssueReport.comment`、添付のバイト列）に秘密が現れず、選択列のキーもないことを確かめる。

### 5.4 再生と理由コード

```swift
@MainActor public func replay<System: TestSystem>(_ trace: Trace<System.Action>, specification: ..., observationBudget: ..., makeSystem: ...)
    async throws(ConfigurationError) -> ReplayResult<System.State, System.Action>
@MainActor public func replay<System: TestSystem>(choices: ChoiceSequence, specification: ..., actions: ..., observationBudget: ..., makeSystem: ...)
    async throws(ConfigurationError) -> ReplayResult<System.State, System.Action>
@MainActor public func replay<System: TestSystem>(json: [UInt8], codec: TraceCodec<System.Action>, specification: ..., observationBudget: ..., makeSystem: ...)
    async throws(ConfigurationError) -> ReplayResult<System.State, System.Action>
```

**入口と失敗の返し方（レビュー重大 4）。**

- `replay(json:codec:…)` が、保存したファイルを再生するための公開の入口。`statecheck.trace` と `statecheck.result`（その `trace` を使う）を受け付ける。復号の問題は **投げずに** `invalidTrace` の結果として返す。このとき `sentStepCount == 0`。
- `Trace(document:codec:)` は、文書の型からトレースを作る低レベルの入口。問題を `TraceDecodingFailure` として投げる。
- `ConfigurationError`（仕様 ID の重複など）だけは、どの入口でも投げる。
- 探索タスクのキャンセルは、`stopReason: cancelled`、判定 `incomplete(cancelled)`。`tearDown` が `.notConfirmed` を返すと、試行の判定が `passed` または `incomplete` の場合に限って判定は `incomplete(isolationNotConfirmed)` になる（`violated` / `systemError` / `notQuiescent` / `invalidTrace` はそのまま。§3.1）。判定が `incomplete(isolationNotConfirmed)` になった場合の停止理由は次のとおり（改訂 3: phase1-audit.md の実測を反映、改訂 4: phase1-audit-fixes-review.md の指摘。隔離未確認でも「すべて送って観測した」とみなすのは、全ステップの送信と、最後のステップの後の境界の観測が揃ったときだけ）:
  - 全ステップの送信と最後のステップの後の境界の観測が揃ったあとの隔離未確認: 判定 `incomplete(isolationNotConfirmed)`、停止理由 `.completed`。
  - それより前の取り消し: 判定が `incomplete(isolationNotConfirmed)` でも停止理由は `.cancelled`。0 手のトレースで、初期境界を観測する前に取り消された場合も `cancelled` にする（`.completed` は初期境界の観測を条件にする）。
- `ReplayResult.isolation` は、試行の `tearDown` が返した `IsolationReport` をそのまま返す（改訂 5。試行側の `TrialOutcome.isolation` と同じ値）。`nil` になるのは `makeSystem` が呼ばれなかったか投げたとき（入力の検査で `invalidTrace` になった、factory の前に取り消された、factory が投げた。構成エラーは `ReplayResult` を返さず投げるので対象外）で、`tearDown` が呼ばれなかったことを示す。システムを作ったあとに `invalidTrace` になった場合（Simulation のイベントの不一致、選択列の境界の不一致など）でも、そのあとの `tearDown` の結果が欄に入る。判定・`stopReason`・`expectation` の決まりはこの欄のために変えないので、`violated` など判定がそのままのときも、隔離を確認できなかった（前の試行の仕事が残っているおそれ）ことはこの欄だけで分かる。再生は探索のインスタンス追跡を使わない。同じインスタンスを返す factory でも、再生 1 回につき 1 回の `tearDown` が呼ばれ、その呼び出しの結果が欄に入る（探索は、factory が同一インスタンスを返すのを見つけると `incomplete(isolationNotConfirmed)` として止まる）。

**検査の優先順位**（先に見つかったものを返し、以降は検査しない）:

1. JSON として壊れている → `malformedDocument`。
2. `format` がない → `malformedDocument`。`format` か版が未知 → `unsupportedSchemaVersion`。
3. 必須フィールドの欠落、期待値の矛盾（`violation` なのに `specificationID` がない、`stepCount` が 0 未満または `steps` の数より大きい、`redacted` と `payload` が両方ある）→ `malformedDocument`。メモリ上の `replay(_ trace:)` も、ほかの入口と同じ条件・同じ順序で、システムを作る前にこの期待値の矛盾を同じ理由コード（`stepIndex` なし）で返す（改訂 5。`replay(simulationTrace:)` と `Trace(document:codec:)` が既に同じ検査をしている）。
4. ステップを前から順に **すべて** 復号する。最初に失敗したステップの `unknownStepKind` / `redactedPayload` / `unknownActionName` / `actionDecodingFailed` を、その `stepIndex` 付きで返す。この段階では何も送らない。全件を復号してから実行するので、後半のステップが壊れていれば 0 手で止まり、何手を返すかが曖昧にならない。
5. 実行する。初期境界、各ステップの `send`、境界の観測、仕様の評価。最初の違反・観測不能・システムエラーで止める。

**手数の定義。**

| フィールド | 意味 |
| --- | --- |
| `inputStepCount` | 入力のステップ数（トレースのステップ、または選択列のステップ） |
| `sentStepCount` | `send` を呼んだステップ数。`send` が投げたステップも数える |
| `observedStepCount` | ステップの後の境界を観測できた数。初期境界は数えない |
| `stopReason` | `completed`（すべて送り、すべて観測し、違反なし。0 手のトレースでは初期境界の観測も含む）/ `violation` / `notQuiescent` / `invalidTrace` / `systemError` / `cancelled` |

§3.4 の規則で送信中にキャンセルが成立した場合も停止理由は `cancelled` となり、中断した送信は `sentStepCount` に数え、`observedStepCount` は直前に観測した境界の手数を示す。

例: 縮小済みの 4 手に 1 手を足した 5 手のトレースが 4 手目で違反する場合（vertical-slice-review.md 5 のケース）、`inputStepCount = 5`、`sentStepCount = 4`、`observedStepCount = 4`、`stopReason = violation`。初期状態の違反は `sentStepCount = 0`、`observedStepCount = 0`、`stopReason = violation`。

**期待値との一致。** 再現したとみなすのは、次のすべてを満たすときだけ。

1. 状態（`status`）が同じ。
2. `violation` なら主違反の仕様 ID が同じ。`notQuiescent` なら理由コードが、`systemError` なら `phase` が同じ。
3. 止まった手数が `stepCount` と同じ（違反・観測不能は止まった境界の手数、`systemError` は投げたステップの番号 + 1、`passed` は `inputStepCount`）。
4. 最後の入力ステップの後で止まった（`sentStepCount == inputStepCount`）。

同じ仕様 ID の違反が途中で起きても、再現とは数えない（`notReproduced(stoppedBeforeEnd)`）。StateCheck が書くトレースは、常に `stepCount == steps.count` にする。違いは `ExpectationMatch` の `differentStatus` / `differentSpecification` / `differentReasonCode` / `stoppedBeforeEnd` / `differentStepCount` で返す。

**選択列の再生**は、§4.1 の厳密な読み取りで行う。

`InvalidTraceReason.Code`（Phase 1 で定めるもの。開いた集合）:

| コード | 意味 |
| --- | --- |
| `malformedDocument` | JSON として壊れている、必須フィールドの欠落、矛盾、範囲外の整数 |
| `unsupportedSchemaVersion` | 知らない `format` / 版 |
| `unknownStepKind` | 知らない、または未対応のステップ種別 |
| `unknownActionName` | codec が知らない Action 名 |
| `actionDecodingFailed` | 名前は合うが、ペイロードを復元できない |
| `redactedPayload` | 秘匿されたステップ |
| `choiceMetadataMismatch` | 選択列の版・PRNG・写像・ポリシーが未知。ポリシーは閉じた enum なので、未知の値は `ChoiceSequence` の復号で `DecodingError` になる。選択列の JSON を受け取る入口（PR-8）は、`metadata` の復号エラーをこの理由コードに写す（PR-1 レビュー中程度 1。2026-12-05 決定） |
| `generatorMismatch` | フィンガープリントの不一致 |
| `choiceBoundaryMismatch` | `stepEnds` の矛盾、またはステップの消費数との不一致 |
| `choiceOutOfRange` | 範囲外の値（正規化されていない） |
| `choicesExhausted` | ステップの途中で値が尽きた |
| `choiceRejected` | その状態で無効な種類を指している |

Phase 3 の照合に関するコード（入力の不一致、保留していない完了、仮想時刻の不一致）は、Phase 3 で受け入れテストとともに追加する。旧案にあった FNV-1a のダイジェストとミリ秒単位の仮想時刻は、実データで検証していないので v1 から外した（レビュー軽微 4）。

---

## 6. 観測境界との関係

### 6.1 接続点

Phase 1 の探索器は、すべての境界で §3.1 の手順（待機 → 同期の再判定と読み取り）をとる。同期システムでは既定実装がすぐに `.quiescent` を返すので、コストはほぼない。

Phase 3 で足すもの（Phase 1 の公開 API を壊さずに足せることを、PR-P3 のプローブで確かめる）:

| 足すもの | 所有 | Phase 1 での準備 |
| --- | --- | --- |
| 制御イベントを列挙・適用する能力（`TestSystem` を継承するプロトコル） | **Core**（別ターゲットからは Core の内部の供給元を実装できないため） | 探索器の「ステップの供給元」は内部実装に留める。PR-P3 は `@_spi(SimulationProbe)` の候補 API で、別ターゲットから実装できることを確かめる。SPI は安定した公開 API ではない |
| その能力を受け取る `explore` / `replay` のオーバーロード | Core | 既存の Action 専用の `explore` / `replay` のシグネチャは変えない |
| イベントのステップ | Core（型付きのイベント情報） | `TraceStep.kind` は開いた集合。`TraceStep.action` は Action のステップのアクセサとして維持する。`action == nil` だけでは完了・仮想時間・キャンセルを復元できないので、イベントの型付き情報を Core に足す |
| 独立したオラクルのためのイベント情報 | Core | `Transition` は struct で、プロパティを足せる |
| ランタイム固有の観測不能の理由 | Simulation が値を定義、型は Core | `NotQuiescentReason.Code` は開いた集合 |
| `parkedOnControlledWaits` | Core | `BoundaryResult` に最初から入れる（SUMMARY.md の「少なくとも 3 値」） |
| Task 照合を使う API の利用条件 | Simulation | `@available(macOS 15, iOS 18, …)` を、その API だけに付ける（D1） |

### 6.2 観測不能を「違反なし」と区別する

- 境界が観測できなければ、その試行を止め、`Verdict.notQuiescent` を返す。`passed` には決してしない（CONCEPT §9「結果」、§12）。
- そこまでのトレース、最後に観測できた状態、中断した操作を `InconclusiveTrial` に残す。観測できなかったステップの後では仕様を評価しない。

`NotQuiescentReason.Code`（開いた集合）:

| コード | 意味 | Phase |
| --- | --- | --- |
| `observationBudgetExceeded` | 予算内に境界へ到達しない。実時間に依存する | 1（擬似非同期の fixture で返す） |
| `observerCancelled` | 探索タスクはキャンセルされていないのに、アダプター内部の観測がキャンセルされた（§3.4） | 1 |

Phase 0 で見つかったほかの理由（所有者が不明な待機、子タスクによる文脈の継承、1 つの Effect の複数の待機、制御外の子タスク、Task 照合を使えない OS、キャンセル後の終了を確認できない）は、Phase 3 で受け入れテストとともにコードを足す（§11.2）。旧案ではこれらを Phase 1 の定数として先に定めていたが、実データで検証していないので外した（レビュー軽微 4）。

**Phase 3 の課題（PR-6 レビュー中程度 4）。** Phase 1 の探索器は、再判定の理由が timing 系でも `observerCancelled` でもなければ、予算を使い切るまで待ち直し、`observationBudgetExceeded` を返す。Phase 3 で決定的な理由（待ち直しても変わらないもの）を足すと、それらが実時間依存の `observationBudgetExceeded` に置き換わり、理由が消える。Phase 3 では「待ち直しても変わらない理由」を区別する手段（例: `NotQuiescentReason` の終端の属性、または予算切れのときに最後の再判定の理由を `detail` に残す）を決める。

### 6.3 実時間に依存する判定（CONCEPT §9 の未解決事項への回答）

- **実時間が入る場所を限る。** 観測予算（境界の待機の中）、探索全体の `timeLimit`、縮小の `timeLimit`。どれも単調時計で、チェック点で協力的に効く（§3.4）。
- **結果に印を付ける。** 結果全体の `isTimingDependent`。縮小中の予算切れも含める（§3.4）。§12「同じ seed なら同じ判定」の除外条件を、機械で判定できるようにする。
- **再試行しない（既定）。** 予算切れは安全側（違反なしにはならない）に倒れる。自動で再試行すると、フレークを隠しうる。Swift Testing の issue の文面で、予算を増やす方法を案内する。
- **観測予算 2 秒の意味（D11）。** `SynchronousTestSystem` は観測予算を消費しない。予算は、Effect を持つアダプターが境界に達するまでの上限である。既定値は暫定で、Phase 2・3 のアダプターで測ってから見直す。
- Phase 3 でランタイムを入れるとき、実時間に依存しない予算（ランタイムが数える処理のターン数など）を `ObservationBudget` に足すかを検討する。`ObservationBudget` は struct なので、プロパティを足せる。

### 6.4 制約と、拒否した待機の契約

- 同期 reducer の中の無限ループは MainActor を占有するので、観測予算でも中断できない（quiescence.md「制約・既知の問題」）。§12「ハング」のうち、Phase 1 が扱えるのは、境界の待機の中で中断される待機だけ。この制約を利用者向け文書に書く。
- **拒否した待機の扱い（D9。Phase 3 の契約だが、Core の契約に関わる）。** 判定の前に依存の失敗を注入すると、アプリケーションの状態が先へ進む（vertical-slice-review.md 6、レビュー）。そこで、次の協力契約にする。
  1. 拒否した時点で、まず試行の結果を確定する（観測不能の理由を記録し、判定を `notQuiescent` に決める）。アプリケーションには例外を返さず、待機を停止させたままにする。
  2. 結果を確定した後は、その試行で Effect が作る Action の配送を遮断する（アダプターのゲートを閉じる）。以後の状態は観測にも判定にも使わない。
  3. `tearDown` で、拒否して停止させている待機を、ゲートを閉じた後に **ちょうど 1 回だけ** 安全に解放する（例: `CancellationError` で再開する）。解放の操作は、重複して呼んでも 1 回しか効かない型付きのトークンで表す（推測: Phase 3 のランタイムの内部型。公開するかは Phase 3 で決める）。
  4. 解放後に終了を確認できなければ、`IsolationReport.notConfirmed` を返す（§3.1）。

---

## 7. Swift Testing 連携

### 7.1 API

```swift
// StateCheckTesting
@MainActor @discardableResult
public func expectNoViolations<System: TestSystem>(
    _ specification: ..., actions: ..., configuration: ... = .init(),
    codec: TraceCodec<System.Action>? = nil,
    sourceLocation: SourceLocation = #_sourceLocation,
    makeSystem: @MainActor () async throws -> System
) async -> ExplorationResult<System.State, System.Action>?

@MainActor @discardableResult
public func expectViolation<System: TestSystem>(of id: SpecificationID, ..., codec: ... = nil, ...) async -> ExplorationResult<...>?

public struct IssueReport: Sendable, Hashable {
    public var comment: String
    public var attachment: [UInt8]?              // OutputPolicy を通した結果 JSON
    public var attachmentFailure: TraceEncodingFailure?
}

extension ExplorationResult {
    @MainActor public func issueReport(codec: TraceCodec<Action>? = nil) -> IssueReport?   // 純粋関数。passed なら nil
    @MainActor public func recordIssue(codec: TraceCodec<Action>? = nil, sourceLocation: SourceLocation = #_sourceLocation)
}
```

### 7.2 探索中は報告せず、最終結果を 1 件の issue にする

- Core は `Issue.record` を呼ばない。`import Testing` もしない。
- `StateCheckTesting` は、`explore` が返した後に、`passed` 以外なら `Issue.record` を **1 回だけ** 呼ぶ。文面には、状態、主違反の ID、元と縮小後の手数、seed と試行番号、実時間依存かどうかを入れる。仕様の `message` などの自由文は、`OutputPolicy` が許すときだけ入れる。
- **再生用の選択列を文面に載せる（改訂 2。prior-art.md の提案 3）。** seed だけでは単一の試行を再現できない（§3.4 の 2）ので、`violated` なら縮小後の選択列を、`notQuiescent` / `systemError` なら観測不能の試行の選択列を、`statecheck.choices` v1 の JSON（メタデータと `generatorFingerprint` を含む。`sortedKeys`、1 行）として文面の 1 行に載せる。行は「`Replay choices: `」で始め、続く JSON を `ChoiceSequence` に復号すれば `replay(choices:)` にそのまま渡せる。codec がなくても作れる（`ChoiceSequence` 自身が `Codable`）ので、添付がない場合にも使える。
  - 載せる条件: 解決後の `includeChoices` が `true`（§5.3。`.redacted` では既定で `false`。`includeChoices` の明示的な上書きで許せる）、かつ値の数が 256 個以下（**暫定**。内部の定数で、公開の設定にはしない）。超えたら、行の代わりに「選択列は値が多いので省いた」と書き、続けて、添付があれば「添付の結果 JSON の `choices` を使う」、codec がなく添付がなければ「codec を渡すと結果 JSON に `choices` が載る」と案内する（改訂 3: phase1-audit.md の指摘。添付がないのに添付を案内していた）。codec を渡しても符号化に失敗した場合は、省いた理由までで止め、codec を渡すようには案内しない。添付ができないことは、既存の「添付の生成に失敗した」の行が伝える（改訂 4: phase1-audit-fixes-review.md の指摘）。
  - 根拠: Premise の再現用の blob（`ChoiceTrace.swift:64-68`、`FailureFormatter.swift:78-81`）。
  - **生成の失敗は例外（改訂 3）。** 判定が `systemError(phase: .generate)` のときは、失敗したステップの選択値が確定していないので選択列から再生できず、`Replay choices:` の行は載せない。代わりに「生成の失敗は選択列から再生できない」旨の文を載せる。この文は選択列の値を含まないので、`OutputPolicy` の `includeChoices` によらず表示する。
- **縮小前の再現の確認で再現しなかったとき**（§4.2。`shrink.rejections` に `originalNotReproduced` / `originalChanged` がある）は、文面に「元の反例は新しいシステムでの再実行で再現しなかった（または主違反が変わった）ので縮小していない。決定性の前提（§3.4）を確かめる」と書く。
- **利用者のコードで `#expect` / `Issue.record` を呼ばない（改訂 2。prior-art.md の提案 4）。** 仕様（`Invariant` / `Contract`）、`isEnabled`、`generate` と `Gen` の本体、`TraceCodec` / `StateCodec`、アダプター（`TestSystem` の各メソッドと `makeSystem`）の中では、Swift Testing の issue を記録しない。探索と縮小は同じコードを何百回も実行するので、そこで記録した issue は試行・候補ごとに重複して残る。Core は Testing に依存しないので、それを検出も抑制もできない。違反は仕様の戻り値で、生成の失敗は `GenerationStop` で、システムの失敗は `throw` で表す。SwiftQC は縮小中の候補を `withKnownIssue(isIntermittent: true)` で囲んで抑えたが、利用者の本物の issue まで隠すので採らない（prior-art.md「取り込まない点」）。この制約は利用者向け文書（PR-11）に書く。型では強制できない。
- `codec` があれば、出力方針を通した結果 JSON を `Attachment.record` で添付する。
- **codec が失敗したとき**: 判定の issue は 1 件のまま記録し、添付は付けず、文面に「添付の生成に失敗した（`TraceEncodingFailure` のコード）」と書く。codec の失敗で、判定の issue が失われたり 2 件目の issue が増えたりしないようにする（レビュー中程度 12）。
- `ConfigurationError` も 1 件の issue にして `nil` を返す。
- `expectViolation(of:)` は、意図的なバグの fixture（CONCEPT §6「Detection-power fixtures」）用。主違反の ID が一致しなければ issue を 1 件出す。
- issue の内容は、純粋関数 `issueReport(codec:)` で作り、`recordIssue` はそれを記録するだけにする。内容（文面、添付のバイト列）は、Swift Testing の内部を覗かずに単体テストで検査できる。
- テストは「Core が Testing に依存していない」ことを依存グラフで確かめる（T8）。

### 7.3 並列実行での安全性

- プロセス全体の設定を変えない。`useMainSerialExecutor` などの executor 設定には触れない（CONCEPT §5、tca-tasklocal.md）。
- グローバルな可変状態を持たない。乱数生成器は `explore` の呼び出しごとに作る。
- 環境変数を読まない（補助は後送り。§1.2）。
- `Issue.record` は、テストのタスクの中（`expectNoViolations` を呼んだタスク）から呼ぶ。
- 探索は MainActor の上で動くので、並列に走る複数のテストの探索は、MainActor の上で交互に進む。これは「複数の探索が交互に動いても干渉しない」ことの検証であり、マルチスレッドの競合の検証ではない。Thread Sanitizer の実行で補う。

---

## 8. テスト計画

### 8.1 fixture

`StateCheckFixtures` ターゲットに、意図的なバグを含む版と修正版を対にして置く。仕様はバグ版と修正版で同じものを使う。

| fixture | バグ版 | 検出する仕様 | 最小手数 |
| --- | --- | --- | --- |
| `Cart` | `allowsZeroQuantity` | `cart.positive-quantity`（Invariant） | 2 |
| `Cart` | `removesFirstItem` | `cart.remove-deletes-only-target`（Contract） | 3 |
| `Cart` | `invalidInitialState` | `cart.positive-quantity`（初期境界） | 0 |
| `SyncSearch` | 添字版 / ID ごとの種類の版の古い応答の上書き | 仕様 A `search.displayed-result-matches-query` / 仕様 B `search.displayed-result-is-latest` | A: 4、B: 3（§4.6） |
| `SlowSystem` | 境界の待機が制御時計で進まない擬似非同期システム | `notQuiescent(observationBudgetExceeded)` | — |
| `ScriptedSystem` | テスト用のアダプター。判定後の中断、再開、キャンセル、`tearDown` の結果、インスタンスの再利用をテストから操作できる | 境界・隔離の契約（T18、T19） | — |
| `ThrowingSystem` | `send` が特定の Action で投げる | `systemError(send)` | — |
| `CoverageGaps` | 適用されない契約、無効なままの種類、有効だが選ばれない種類 | 警告 | — |
| `Secrets` | 秘密の値を含む Action・状態・仕様メッセージ | 出力方針（T20） | — |

### 8.2 テスト

| ID | 内容 | 合格条件 | PR |
| --- | --- | --- | --- |
| T1–T3 | §12 の検出（数量、誤 ID、初期状態） | Core: バグ版は該当 ID の `violated`、修正版は同じ予算で `passed`（PR-6）。Testing: `expectViolation(of:)` / `expectNoViolations` で同じ結果（PR-9） | PR-6、PR-9 |
| T4 | 決定性 | (a) 同じ seed の探索を 5 回行い、判定・選択列・ステップ・coverage が一致する（PR-6）。(b) 可逆で安定な codec で、`DeterminismProbe` を別プロセスで 2 回実行し、結果 JSON のバイト列が一致する（PR-8）。`replay(choices:)` で反例の試行を再現できる | PR-6、PR-8 |
| T5 | seed なしの再生 | 結果からトレース文書だけを取り出してバイト列に書き、`replay(json:)` で読み戻すと、`expectation == .reproduced`。修正版では `passed` かつ `notReproduced(differentStatus)` | PR-8 |
| T6 | 縮小 | 元の手数より短く、主違反の ID が同じ。辞書順で小さい別違反の候補が実際に評価され、`differentSpecification` で棄却されたこと。採用時の比較が正規形で行われること | PR-7 |
| T7 | 観測不能 | `SlowSystem` と制御時計で `notQuiescent(observationBudgetExceeded)`、`isTimingDependent == true`、`passed` ではない。観測できなかったステップの後に仕様を評価していない | PR-6 |
| T8 | Core のみの利用 | `swift package show-dependencies` が空。Core のソースに `import Testing` がない | PR-0 |
| T9 | 外部 Action だけを生成 | fixture の利用者定義に対し、列挙していない Action が `send` されない（`send` を記録するシステムで確認） | PR-6 |
| T10 | coverage | `CoverageGaps` で `specificationNeverApplied`、`actionKindNeverEnabled`、`actionKindNeverGenerated`。成立・違反・適用対象外が各 1 件の仕様で `applied == 2`、`evaluated == 3`。`selectionBoundaries` が定義どおり（違反の境界と `maxSteps` 到達後の境界を除き、dead end を含む）。探索と縮小の集計が分かれている | PR-2、PR-6 |
| T11 | 縮小品質の回帰 | §4.5。fixture ごとの検出率と最短到達率が基準値を下回らない | PR-10 |
| T12 | 再生の失敗 | §5.4 の各コードと優先順位。後半のステップが壊れたトレースで `sentStepCount == 0`。5 手のトレースが 4 手で止まると `notReproduced(stoppedBeforeEnd)`。選択列: 値 1 個に終端 `[2]` で `choiceBoundaryMismatch`、途中で切れた列で `choicesExhausted`、範囲外で `choiceOutOfRange` | PR-8 |
| T13 | 並列実行での安定性 | 既定の並列実行で全テストを 10 回連続、Thread Sanitizer で 3 回連続、全件合格。`@Test(arguments:)` で多数の探索を同時に走らせ、逐次実行の結果と一致する | PR-12 |
| T14 | 選択列の冪等性・正規化 | 記録された選択列を再生すると同じ列が記録される。縮小の候補では範囲外の値が丸めた値で記録される。無効な種類を指す選択列は棄却される | PR-1、PR-6 |
| T15 | 性能のベースライン | 1 ステップあたりの時間、縮小の候補あたりの時間を記録する。合否には使わない | PR-10 |
| T16 | Swift Testing 連携 | `issueReport` の文面と添付のバイト列を単体テストで検査する。`withKnownIssue` の `matching:` で、issue が 1 件であること、`sourceLocation` が呼び出し元であることを確かめる。codec が投げても判定の issue が 1 件残る。添付の実ファイルは、既知の失敗だけを含むテストを子プロセスの `swift test` で実行し、添付の出力先を指定して、ファイルの存在と JSON の内容を確かめる（出力先を指定するオプションの名前と挙動は PR-9 で確かめる。推測）。**改訂 2 の追加**: `.full` で値が 256 個以下なら、文面の `Replay choices: ` の行を復号して `replay(choices:)` に渡すと元の結果を再現する（`violated` と `notQuiescent` / `systemError` の各 1 例）。257 個以上なら行がなく、省いた旨の文がある。`.redacted` と `includeChoices == false` では行がない。`originalNotReproduced` / `originalChanged` を持つ結果で、再現しなかった旨の文がある（§7.2） | PR-9 |
| T17 | 例（サンプル） | `Examples/CartExample` がビルドでき、README の例と一致する | PR-11 |
| T18 | 境界の不可分性 | `ScriptedSystem` で、(1) `awaitBoundary` が判定後に中断し、その間に状態が進んでから戻る、(2) 戻った後の再判定が観測不能で、残りの予算で待ち直す、(3) 待機中に探索タスクがキャンセルされる、の各場合に、評価した状態と判定が同じ時点のものであり、(3) は `incomplete(cancelled)` になる | PR-3、PR-6 |
| T19 | 試行の隔離 | 各中断経路（初期境界の前の `makeSystem` 後、`send` の途中、境界の待機中、`snapshot` の失敗、キャンセル、期限）で、`tearDown` がちょうど 1 回、正しい `TrialEnd` で呼ばれる。`.notConfirmed` で次の試行・候補を始めない。同じインスタンスを返す factory で `isolationNotConfirmed`。元の試行を閉じてから縮小が始まる | PR-6、PR-7 |
| T20 | 出力方針 | §5.3 の秘密の検査 | PR-8、PR-9 |
| T21 | seed 9 型の局所最小 | §4.7 | PR-7 |
| T22 | 構成・生成器の検証 | §3.3 の表の各項目。`runs == 0` は `ConfigurationError`、`maxSteps == 0` は初期状態だけを検査して `passed`。`int(in: Int.min...Int.max)` の端の値の往復。重みの写像が記録に影響しない | PR-4、PR-6 |
| T23 | 時間とキャンセル | 制御時計と明示的なゲートで、各チェック点のキャンセル・期限、§3.4 の優先順位、縮小中の予算切れが `isTimingDependent` に伝わることを確かめる | PR-6、PR-7 |
| T24 | ワイヤ表現 | `Int64.min` / `Int64.max` / `UInt64.max` / `2^53 + 1` の往復、非有限数の失敗、`null` とペイロードの欠落の区別、`.codable` の未対応の符号化、知らない Action 名 | PR-8 |
| T25 | 非 `Sendable` の利用例 | スケッチの `Notes.swift` と同等の例が Core のテストターゲットでコンパイルでき、探索が動く | PR-6 |
| T26 | 縮小前の再現の確認（改訂 2） | §4.2。(1) 決定的な fixture: 確認の 1 回が `candidatesTried` と `coverage.shrinking` に数えられ、`candidatesAccepted` と `acceptedByPass` には数えられず、その後パスが動く。(2) 2 回目以降の `makeSystem` で振る舞いを変えるテスト内のシステム（呼び出し回数で分岐する factory。fixture のファイルは変えない）で、再実行が違反しない場合: 判定は `violated` のまま、反例は元のまま（`choices == originalChoices`）、`rejections["originalNotReproduced"] == 1`、`candidatesTried == 1`、`stoppedBy == .fixpoint`。正規形だけが変わる場合も同じ。(3) 再実行が別の仕様に違反する場合: `rejections["originalChanged"] == 1`。(4) 再実行が制御時計で観測予算切れの場合: `originalNotReproduced` に加えて `timingDependentRejections == 1`、`isTimingDependent == true`。(5) `maxCandidates == 0` で確認をせず `stoppedBy == .candidateBudget`、`candidatesTried == 0`。(6) 確認の再実行で `tearDown` が `.notConfirmed` なら `stoppedBy == .isolationNotConfirmed` | PR-7 |
| T27 | 値が 0 の位置の後ろの値も縮む（改訂 2） | §4.7 | PR-7 |

### 8.3 CI（D10）

- macOS（Xcode 27.2、Swift 6.4.2、`xcrun swift test`）: 全テスト。T13 の繰り返しと TSan は、夜間の別ジョブにしてもよい。
- Linux（Swift 6.4 系。版は PR-0 で CI の設定に明記する）: Core と Testing のビルドとテスト（ベストエフォート）。Core のテストを独立したジョブにし、Testing の添付などプラットフォーム固有の部分とは別に合否を出す。
  - **制限（改訂 3。phase1-audit.md の指摘、2026-12-06 決定）**: Core のジョブは `swift build --target StateCheckCore` で Core を単独でビルドしてから、`swift test --filter StateCheckCoreTests` で Core のテストだけを実行する。ただし SwiftPM のテストランナーは全テストターゲットをまとめた 1 つなので、テストのビルドには `StateCheckTesting` や AcceptanceTests も含まれる（macOS で native ビルドを指定して確認）。Core が Testing なしでビルドできることは最初の手順で確かめられるが、現行の `Package.swift` と workflow では、Core のテストだけを統合側のビルドから分離できない。分離する構成変更の一案は Core のテストを別パッケージにすることで、Phase 1 ではこの制限を受け入れる。
- fixture の検出（T1–T3）と縮小品質（T11、T21、T27）は、仕様の回帰テストとして常時実行する（CONCEPT §6、§12 の最後の段落）。

---

## 9. 実装計画

PR を単位にし、依存のない PR を別々のエージェントが並行に進められるようにした。規模は S（〜300 行）、M（〜800 行）、L（それ以上）の目安。

### 9.1 先に固定する境界とファイルの所有

並行作業の衝突を避けるため、PR-0 で公開 API のスタブ（スケッチと同じシグネチャ、本体は `fatalError`）と、次の **内部の境界** を入れる。以降の PR は、自分が所有するファイルの中のスタブを置き換える。所有していないファイルを変える必要が出たら、その PR の説明に書き、所有する PR と調整する。

| 内部の境界 | 形（PR-0 で入れるシグネチャ） | 使う側 |
| --- | --- | --- |
| 試行ランナー | `runTrial(plan: TrialPlan, ...) async -> TrialOutcome`。`TrialPlan` は選択の読み方（seed／寛容／厳密）と予算、`TrialOutcome` は終了理由・ステップ・選択列の正規形・観測した状態・coverage の増分・`IsolationReport` | 探索（PR-6）、縮小（PR-7）、再生（PR-8） |
| 縮小器 | `shrink(original: TrialOutcome, runCandidate: (ChoiceSequence) async -> TrialOutcome, configuration:) async -> ShrinkOutcome` | PR-6 が呼ぶ。PR-7 が実装 |
| 結果の組み立て | `ExplorationResult` / `ReplayResult` の初期化子（内部） | PR-6、PR-8 |
| 文書化 | `ResultDocument` / `TraceDocument` の生成（内部の `DocumentWriter`） | PR-8 が実装、PR-9 が使う |

| ファイル／ディレクトリ | 所有 |
| --- | --- |
| `Package.swift`、CI 設定、`Sources/StateCheckCore/Internal/Boundaries.swift` | PR-0 |
| `Sources/StateCheckCore/Choices/`（`ChoiceSequence`、`ChoiceSource`、SplitMix64、写像）、`Generation/Gen.swift` | PR-1 |
| `Sources/StateCheckCore/Specification/`、`Coverage/` | PR-2 |
| `Sources/StateCheckCore/System/`（`TestSystem`、`SynchronousTestSystem`、`TrialEnd`、`ReducerSystem`）、`Sources/StateCheckFixtures/Scripted/` | PR-3 |
| `Sources/StateCheckCore/Generation/ActionGenerator.swift` | PR-4 |
| `Sources/StateCheckFixtures/`（`Scripted/` 以外） | PR-5a、PR-5b |
| `Sources/StateCheckCore/Exploration/`（試行ランナー、`explore`、チェック点、結果型） | PR-6 |
| `Sources/StateCheckCore/Shrinking/` | PR-7 |
| `Sources/StateCheckCore/Trace/`、`Replay/`、`Output/`、`Sources/DeterminismProbe/` | PR-8 |
| `Sources/StateCheckTesting/` | PR-9 |
| `Tests/AcceptanceTests/ShrinkQuality*`、`docs/phase1/baseline.md` | PR-10 |
| `Sources/Examples/`、README | PR-11 |
| `Sources/StateCheckSimulationProbe/`、`docs/phase1/connection-probes.md` の Phase 3 節 | PR-P3 |
| `Spikes/Phase2StoreProbe/`（別パッケージ）、`docs/phase1/connection-probes.md` の Phase 2 節 | PR-P2 |

### 9.2 PR の一覧

| PR | 内容 | 依存 | 完了条件（検証者が独立に確かめられること） | 規模 |
| --- | --- | --- | --- | --- |
| T0 | Premise と SwiftQC のソース精読（調査、コードなし） | — | `docs/phase1/prior-art.md`。縮小パス（特に P3・P6 に相当するもの）と stateful API で、取り込む点・取り込まない点を、ソースの場所付きで列挙する。PR-7 のパスの確定より前に終える | S |
| N0 | 名称とライセンスの確認（D3） | — | CONCEPT §16 の名称の利用可能性とライセンスの確認結果を `docs/phase1/naming.md` に書き、パッケージ名・モジュール名・スキーマの `$id`・`producer.name` を決める（またはユーザーの判断事項として挙げる）。PR-8 のマージより前に終える | S |
| PR-0 | パッケージの骨組みと境界の固定 | — | ルートの `Package.swift`（§2。macOS 14 / iOS 17）、全ターゲット、公開 API のスタブ（スケッチと同じシグネチャ）、§9.1 の内部の境界のスタブ、CI（macOS と Linux。Swift の版を明記）。`xcrun swift build --build-tests` が警告 0。T8 が合格 | M |
| PR-1 | 選択列・PRNG・`Gen` | PR-0 | SplitMix64 の出力を slice と同じ値でテストに固定。`draw(upTo:)` の写像（`multiplyHigh/1`）、`Gen` の組み合わせと `int(in:)` のジグザグ写像、`ChoiceSequence` の Codable（10 進文字列）。厳密・寛容の読み取りの単体テスト（T14 の一部、T22 のうち生成器の部分、T24 のうち選択列の部分）。`xcrun swift test --filter ChoicesTests` が合格 | M |
| PR-2 | Specification と coverage の集計 | PR-0 | `Invariant` / `Contract` / `Evaluation` / ID の検証 / 報告順 / coverage の集計と警告（`applied` の式、選択境界の定義）。T10 のうち集計の単体テスト。`--filter SpecificationTests` が合格 | M |
| PR-3 | `TestSystem` と境界・隔離の契約 | PR-0 | プロトコル、`SynchronousTestSystem`、`TrialEnd`、`IsolationReport`、`BoundaryResult`、理由コード、`ReducerSystem`、`ScriptedSystem`（T18・T19 用の操作可能なアダプター）。`ScriptedSystem` 自体の単体テスト（判定後の中断を再現できること）。`--filter SystemTests` が合格 | M |
| PR-4 | Action generator と生成の単体検査 | PR-1 | `ActionKind` / `ActionGenerator`、固定の列挙、重みの検証と写像、フィンガープリントの正規の文字列。**システムを使わない** 生成の単体テスト（固定の状態の値に対する種類の選択、無効な種類の棄却、生成器の失敗の分類。T22 の生成器の部分）。`--filter GenerationTests` が合格 | M |
| PR-5a | fixture の状態・reducer・仕様 | PR-2、PR-3 | §8.1 の各 fixture（`Scripted` を除く）の状態、Action、reducer（バグ版・修正版）、仕様。`SyncSearch` の 3 手以下の網羅で仕様 A の違反が 0 件、§4.6 の 4 手の具体トレースで違反、仕様 B の 3 手のトレースで違反（Action を直接 `send` するテスト。探索器を使わない）。`--filter FixtureTests` が合格 | M |
| PR-5b | fixture の生成器 | PR-4、PR-5a | 各 fixture の `ActionGenerator`（`SyncSearch` は添字版と ID ごとの種類の版）。§4.7 の 5 手の選択列が、添字版で表の 5 手に復号されることの検査 | S |
| PR-6 | 試行ランナーと探索（縮小なし） | PR-2、PR-3、PR-4、PR-5b | §3.4 のアルゴリズム、境界の手順、隔離、チェック点と優先順位、結果型、決定性の規則。縮小は PR-0 のスタブ（元の反例をそのまま返す）。T1–T3（Core 経由）、T4 (a)、T7、T9、T10、T14、T18、T19（縮小を除く）、T22、T23（縮小を除く）、T25。`--filter ExplorationTests` が合格。**改訂 2 の追加**: 縮小器に渡す `runCandidate` は、元の反例の選択列（正規形）を渡されたときにも寛容な読み取りで実行し、記録した正規形を `TrialOutcome.choices` に入れる（T26 の確認がこれに依存する）。縮小のスタブが返す統計値（`candidatesTried == 0` など）をテストで固定しない（PR-7 で再現の確認が候補を 1 回使うため） | L |
| PR-7 | 縮小器 | PR-6、T0 | §4.2 の縮小前の再現の確認とパス（P1、P2、P3、P6。P4・P5 は実装し、PR-10 の結果で残すかを決める）、重複除外（元と採用した正規形を含む）、§4.3 の採用条件、予算、統計、隔離の確認。T6、T19 の縮小の部分、T21、T23 の縮小の部分、**T26、T27（改訂 2）**。`ShrinkStatistics` のドキュメントコメント（`Sources/StateCheckCore/Exploration/Results.swift`。PR-6 の所有）の棄却キーの一覧に `originalNotReproduced` / `originalChanged` を足し、`stoppedBy: fixpoint` が「再現しなかったので縮小しなかった」場合も含むことを書く（コメントだけの変更。PR の説明に書く）。`--filter ShrinkTests` が合格 | L |
| PR-8 | トレース・スキーマ・再生・出力方針 | PR-6、N0 | 3 つの文書の Codable、`TraceCodec.codable` / `codable(name:)`、`StateCodec`、ワイヤ表現、`OutputPolicy`、3 つの `replay`、理由コードと優先順位、期待値との一致。T4 (b)、T5、T12、T20（Core の出力経路）、T24。`--filter TraceTests` が合格し、`DeterminismProbe` の 2 回の実行の出力が `cmp` で一致する | L |
| PR-9 | Swift Testing 連携 | PR-6、PR-8 | `expectNoViolations` / `expectViolation` / `issueReport` / `recordIssue`、codec 失敗時の規則。T1–T3（Testing 経由）、T16、T20（issue の文面と添付）。**改訂 2 の追加**: §7.2 の `Replay choices: ` の行（載せる条件と 256 個の上限）と、再現しなかった旨の文面。T16 の改訂 2 の追加分と、T20 で `.redacted` の `IssueReport.comment` にこの行がないこと。`--filter StateCheckTestingTests` が合格 | M |
| PR-10 | 縮小品質と性能のベースライン | PR-7 | T11 の仕組み、基準値ファイル、fixture ごとの検出率と最短到達率、P4・P5 の除外実験の結果、P2 の変種（§4.2「PR-10 で測る候補」。改訂 2）の測定と採否、T15 の測定（`docs/phase1/baseline.md`）。D11・D12 の暫定値を見直す材料を、数値付きで書く | M |
| PR-11 | サンプルと文書 | PR-9 | `Examples/CartExample`、README の導入例、State の前提条件、factory の条件、制約（§3.1、§6.4）、決定性の前提（§3.4）、`version` を上げる規則（§3.3）、利用者のコードで `#expect` / `Issue.record` を呼ばない制約（§7.2。改訂 2）。T17 | S |
| PR-12 | 並列実行の安定性 | PR-9 | T13 を CI に入れる | S |
| PR-P2 | Phase 2 の接続プローブ | PR-6 | 別パッケージ `Spikes/Phase2StoreProbe/` で、TCA の `Store` と `@ObservableState` を使う小さな Feature を Core の `TestSystem` に適合させ、Effect なしの Action と、開始・終了をアダプターで追える 1 つの Effect について、`explore` が動くことを確かめる。§11.1 の受け入れ条件のうち、プローブで確かめた項目と残った項目を `docs/phase1/connection-probes.md` に書く。product には入れない | M |
| PR-P3 | Phase 3 の接続プローブ | PR-6、PR-8 | `StateCheckSimulationProbe`（product にしない）で、`@_spi(SimulationProbe)` の Core 側の候補 API（イベントの能力、`explore` / `replay` のオーバーロード、型付きのイベント情報、`TraceStep` の新しい種別）を、別ターゲットから実装できることを確かめる。Task 照合を使う API に `@available(macOS 15, …)` を付け、Core を macOS 14 のままビルドできること。既存の Action 専用の API のシグネチャが変わらないこと（PR-6 の公開 API と差分がないこと）。結果を `docs/phase1/connection-probes.md` に書く | M |

### 9.3 依存図と波

```
T0 ──────────────────────────────────────────┐
N0 ─────────────────────────────────┐        │
PR-0 ─┬─ PR-1 ── PR-4 ───────┐      │        │
      ├─ PR-2 ─┬─ PR-5a ── PR-5b ─┬─ PR-6 ─┬─ PR-7 ─── PR-10
      └─ PR-3 ─┘                  │        ├─ PR-8 ─┬─ PR-9 ─┬─ PR-11
                     (PR-4 ───────┘)        │        │        └─ PR-12
                                            ├─ PR-P2 │
                                            └────────┴─ PR-P3
（PR-8 は N0 の後、PR-7 は T0 の後）
```

- 第 1 波: PR-0（1 つ）。並行して T0、N0。
- 第 2 波: PR-1、PR-2、PR-3。
- 第 3 波: PR-4、PR-5a。
- 第 4 波: PR-5b。
- 第 5 波: PR-6（1 つ。中核なので分けない）。
- 第 6 波: PR-7、PR-8、PR-P2。
- 第 7 波: PR-9、PR-10、PR-P3。
- 第 8 波: PR-11、PR-12。

各 PR の共通の完了条件: Swift 6 言語モードで警告 0、`xcrun swift test` が既定の並列実行で合格、所有していないファイルを変えた場合はその理由を PR の説明に書く、公開 API の変更はこの文書（またはスケッチ）との差分を PR の説明に書く。検証者は、PR のブランチで表の `--filter` のテストと全テストを実行して合否を判断する。

---

## 10. 決定事項

ユーザーが決定した（2026-12-05）。D2〜D12 は §10 の旧推奨どおりで、レビューの「判断事項 D1〜D12 への意見」の条件をすべて設計に入れた。

| # | 事項 | 決定 | 付けた条件と、反映した場所 |
| --- | --- | --- | --- |
| D1 | 最低 OS | **(b)**: Core と Testing は macOS 14 / iOS 17（tvOS 17、watchOS 10、visionOS 1）。Task 照合を使う Simulation の API だけに `@available(macOS 15, iOS 18, …)` を付ける | Core と Testing の下限は、実機・対応 SDK の検証で確かめる（PR-0 の CI、PR-11 の前）。Simulation の API にだけ利用条件を付ける形は PR-P3 で確かめる。§2.2、§6.1、スケッチの `Package.swift`。**検証の結果（2026-12-06、ユーザー決定で受け入れ）**: iOS 17 のランタイムは Xcode 27.2 から入手できず（`xcodebuild -downloadPlatform iOS -buildVersion 17.5` が「not available」）、macOS 14 の実機も用意できないため、次の範囲で D1 を満たしたとする。(1) iOS 17.0 を配置先にビルドしたパッケージ全体（`-target arm64-apple-ios17.0-simulator`）を iOS 26.2 シミュレータで `xcodebuild test` し、全テストが合格（Core 238 件。`CoreDependencyTests` の 2 件は macOS 専用で除外。Testing 25 件、Acceptance 14 件、プローブ 10 件）。(2) Core と Testing を実機向け（`-target arm64-apple-ios17.0`）にビルドし、ソースの警告 0。(3) macOS 14 を配置先にしたビルドと、Task 照合だけが macOS 15 を要することは PR-P3 で確認（connection-probes.md）。**未確認**: iOS 17 と macOS 14 の上での実行。tvOS・watchOS・visionOS は未検証 |
| D2 | `Sendable` の要求 | (a) 要求しない。結果型は条件付き `Sendable` | 生成・変換のクロージャ（`Gen` の本体・`map`・`flatMap`、`TraceCodec`、`StateCodec`、仕様、`isEnabled`、`generate`）を `@MainActor @Sendable` にした。非 `Sendable` な State の公開 API の利用例（`Notes.swift`）がコンパイルできることを確かめた。値セマンティクスの条件を文書にする。actor を越える結果は条件付き準拠。§3.1、§3.3、§3.0、T25 |
| D3 | パッケージ名・モジュール名 | (a) パッケージ `swift-statecheck`、モジュール `StateCheckCore` / `StateCheckTesting` で始める | 名称とライセンスの確認（N0）を、公開名とスキーマの識別子を固定する前の作業として計画に置いた。§5.1、§9 |
| D4 | 公開 API の命名と形 | 自由関数 `explore` / `replay`、`TestSystem`、`Contract`、`expectNoViolations` / `expectViolation(of:)`。MainActor 以外への一般化は後回し | Phase 3 の追加の入口が既存のシグネチャを保つことを PR-P3 で確かめる。§3.1、§6.1 |
| D5 | 既定の seed | (a) 固定（0） | 探索の幅は明示の seed で増やす（環境変数の補助は後送り）。master seed と run seed の使い方を区別し、run seed は診断用、単一試行の再現は選択列で行う。§3.4、§5.4 |
| D6 | 選べない操作の再生時の扱い | (a) 棄却 | 種類外（添字が範囲外）・無効・不完全な列を別の理由コードにした。状態依存の値を使う fixture（`SyncSearch` の 2 版）で縮小品質を測る。§4.1、§4.6、§5.4 |
| D7 | `snapshot()` を同期にする | (a) 同期 `throws` | 判定と読み取りを不可分にする契約をアダプターに課した: 待機の後、探索器の 1 つの同期区間で `currentBoundary()` と `snapshot()` を呼ぶ。`.quiescent` の既定実装は `SynchronousTestSystem` 専用。中断・再開・キャンセルを回帰テスト（T18）にする。CONCEPT §5 の対応する記述の更新は付録 B。§3.1 |
| D8 | `reset()` を外し、factory に一本化 | (a) factory のみ | 毎回新しいシステムと依存を作る条件、失敗・キャンセルを含むすべての終了での `tearDown` の通知（`TrialEnd`）、中断経路での配送の遮断と依存の切り離し、隔離を確認できない場合は次の試行・候補に進まない契約を入れた。CONCEPT の `reset()` の更新は付録 B。§3.1、T19 |
| D9 | 拒否した待機の扱い（Phase 3 の契約） | (a) 試行の終わりまで停止させる | 拒否時はまず結果を確定し、その後の Action の配送を遮断し、`tearDown` で拒否済みの待機を一度だけ安全に解放する、型付きの協力契約にした。§6.4 |
| D10 | Linux CI | (a) Phase 1 から Core と Testing を Linux でビルド・テスト（ベストエフォート） | Swift の版と確認範囲を CI に明記し、Core の合否を Testing の添付などとは別に出す。§8.3 |
| D11 | 既定の予算 | runs 100、maxSteps 30、観測予算 2 秒、縮小候補 1,000 を **暫定値** とする | PR-10 の測定（修正した fixture の分布と実行コスト）の後に見直す。観測予算 2 秒は Effect を持つアダプターのためのもので、同期システムは消費しない、と意味を分けて書いた。§3.4、§4.4、§6.3 |
| D12 | 縮小品質の目標 | 最短到達率 95% を **暫定目標** とする | 検出率と最短到達率を別に示す。seed 9 型の回帰と fixture ごとの基準値との比較を先に合格条件にする。PR-10 の測定の後に見直す。§4.5、§4.7。**PR-10 の結果（2026-12-05）: 6 ケース中 5 ケースは 100%。`syncSearch.ordinal.A`（ID ごとの種類の版、仕様 A）は 41.0% で、既知の未達として基準値に残す（ユーザー決定）。95% はほかのケースに適用する** |

### 10.1 ユーザーの判断事項（改訂 2 で追加）

改訂 2 は、公開 API（`Spikes/Phase1APISketch/` と `Sources/StateCheckCore` の公開シグネチャ）を変えずに提案 1〜6 を反映した。残った論点は下表のとおり決定した。U1 は (a)（2026-12-05）、U2 は (b)（2026-12-06）。

| # | 事項 | 選択肢 | 推奨 |
| --- | --- | --- | --- |
| U1 | 縮小前の再現の確認（§4.2）で再現しなかったことを、公開の結果にどう示すか（**決定 2026-12-05: (a)**） | (a) **現状のまま**: `ShrinkStatistics.rejections` のキー `originalNotReproduced` / `originalChanged` と、`stoppedBy: fixpoint` で表す。公開 API の変更なし。利用者は文字列のキーを調べる必要があり、`stoppedBy` だけでは「縮小しなかった」ことが分からない。(b) `ShrinkStatistics.StopReason` に `originalNotReproduced` / `originalChanged` を足す。公開の `enum` へのケースの追加なので、利用者の網羅的な `switch` が壊れる（ライブラリ進化モードでないため）。JSON の `shrink.stoppedBy` の値も増える（読み手が値を列挙していれば、スキーマの版の扱いを決める必要がある）。(c) `ExplorationResult`（または `Counterexample`）に「再現性を確認できなかった」印（例: `isReproductionUnconfirmed: Bool`、JSON では任意フィールド）を足し、`isTimingDependent` と同じく §12 の比較から機械的に除外できるようにする。公開の struct へのプロパティの追加なので既存のコードは壊れない（初期化子は内部）が、公開 API とスキーマの追加になる | Phase 1 は **(a)**。Phase 1 の同期 fixture では再現しないことが起きない前提で、実データがない。Phase 2 の TCA アダプターで非決定性が実際に観測されたら、PR-6 の公開 API を固める前ではなく Phase 2 の開始時に (c) を検討する（推測: (b) より (c) のほうが既存の利用者への影響が小さい）。(b) か (c) を Phase 1 で選ぶなら、PR-6 のマージ前に決める（`Results.swift` と §5.2 のスキーマを PR-6・PR-8 で変えるため） |
| U2 | 探索タスクのキャンセルで `send` が `CancellationError` を投げたとき（PR-6 レビュー軽微 2） | (a) `systemError(phase: .send)`。(b) `error is CancellationError && Task.isCancelled` なら試行は `incomplete(cancelled)` | **決定済み (b)（2026-12-06）**。両方の条件を満たす送信エラーを探索タスクのキャンセルとして扱い、他の送信エラーは `systemError(phase: .send)` とする（§3.4、§5.4）。対象は Action ステップの `send` だけで、SPI のイベント適用（`applySimulationEvent`）のエラーは従来どおり `systemError`。`CancellationError` を別の型に包んだエラーも対象外。Phase 2 でアダプターが取り消しを実際にどう伝えるかを確かめ、必要なら再判断する（U2-review.md） |

---

## 11. 後続 Phase への接続条件

### 11.1 Phase 2（TCA アダプター）の受け入れ条件

- Store の同期の読み取り（`Store.state`）と送信で、Core の `TestSystem` に適合する。`@ObservableState` を前提にする（tca.md §4.1）。
- 対応する Effect の範囲を明示する。開始・終了と、アダプターを経由したキャンセルを追える Effect から対応する。マーカーと待機件数による近似は誤った境界を生んだ（tca.md、tca-tasklocal.md）ので使わない。
- 汎用のラップでは、購読を解除したときの終了と、`AsyncStream` を中継する Action の順序が変わった（tca-tasklocal.md）。これらと、未対応・帰属不明・長寿命の Effect、キャンセルの完了が分からない場合は、観測不能（`notQuiescent`）として報告されることをテストで確かめる。
- 計測点に達する前の子 Task は見えない（CONCEPT §10）。協力的な Effect を生成時に計測することを、Phase 3 の接続条件にする。
- 内部応答 Action を生成しない実例として、`ActionKind` の列挙または述語で内部応答を除外した Feature を検証する（レビュー軽微 6）。
- **Core だけを外部から宣言する小さな利用側パッケージ** で、依存の解決とビルドが通ることを確かめる（package-traits.md の手順。レビュー軽微 5）。
- 実施前に、PR-P2 の結果（`docs/phase1/connection-probes.md`）を読む。

### 11.2 Phase 3（Simulation Runtime）の受け入れ条件

- Simulation が必要とする追加の能力、`explore` / `replay` のオーバーロード、型付きのイベント情報を Core が所有し、PR-P3 の SPI の候補から公開 API へ昇格させる。既存の Action 専用の API と `TraceStep.action` を維持する。
- イベントのステップ種別を足すとき、その必須フィールド（完了の対象の ID、入力の照合材料など）を最初から必須として定める。
- **入力の照合**: 完了イベントに発行時の入力（または秘匿・正規化したその要約）を記録し、再生時の不一致を理由コード付きの `invalidTrace` にする。正規化・秘匿を含む照合仕様とダイジェストのアルゴリズムは、利用者の入力を代表する複数の型の検証ベクトルで確かめてから確定する。実運用データの採取は完了条件に含めない（2026-12-08 改訂）。 [Phase 3 DESIGN.md §4.2](../phase3/DESIGN.md#42-発行時入力の照合と秘匿)
- **同時刻の待機の解除順**: 同じ仮想時刻に解除される複数の待機の順序を決め、それに依存しない、または記録して再現できることを確かめる（vertical-slice-review.md「確認できたこと 6」は MainActor の FIFO に依存していた）。
- **途中の境界の扱い**: 1 つの Effect が複数の制御待機を持つ場合の境界と、子タスクの扱い。
- Task 照合を使う API にだけ `@available(macOS 15, …)` を付け、Core と Testing の最低 OS を変えない（D1）。
- 拒否した待機の協力契約（§6.4）を実装し、ゲートの遮断と一度だけの解放をテストで確かめる。
- Phase 3 固有の観測不能の理由コードを、それぞれ受け入れテストとともに追加する。

---

## 付録 A. vertical-slice-review.md の【中】の指摘への対応

| 指摘 | 対応 |
| --- | --- |
| 1. 具体トレースの再生で入力と応答の整合を検証しない | Phase 1 では、Action の名前・ペイロードを codec で厳密に復元し、失敗を `unknownActionName` / `actionDecodingFailed` にする（§5.3）。入力の照合は Phase 3 の受け入れ条件（§11.2）。v1 にはフィールドを予約しない |
| 2. 縮小が局所最小で止まる。値が正規化されない | 種類の固定の列挙と棄却（§4.1）、丸めた値での正規化と冪等性（§4.1、T14）、P3 の決定的な試行順と P6 の削除＋増加・再選択（§4.2）、seed 9 型の回帰（§4.7、T21）、検出率と最短到達率の回帰（§4.5、T11） |
| 3. 観測予算が実時間 | 実時間が入る場所を限り、縮小中のものも含めて結果に `timingDependent` を付ける。既定で再試行しない（§3.4、§6.3） |

## 付録 B. CONCEPT.md に反映すべき差分（この改訂では変更していない）

| CONCEPT.md の箇所 | 現在の記述 | 反映すべき内容 |
| --- | --- | --- |
| §5 の暫定 API と Adapter contract | `reset()` で隔離する、`snapshot` は `async` | factory への一本化と隔離の条件（§3.1 の 4）、`snapshot()` の同期化と、待機 → 同期の再判定と読み取りの手順（§3.1 の 1）、`SynchronousTestSystem` の既定実装 |
| §5「State の前提条件」と §16 の `Sendable` | 未決定 | D2 の決定（要求しない、クロージャは `@MainActor @Sendable`、結果は条件付き） |
| §8 の完了イベントの入力 | スキーマに入力またはダイジェスト | Phase 3 の受け入れ条件へ移したこと（§5.1、§11.2） |
| §9 の未解決事項 | 実時間依存、拒否した待機の扱い | §3.4・§6.3 の回答と、D9 の協力契約（§6.4） |
| §11 Phase 1 の最低 OS | macOS 15 前提の記述があれば | D1 (b) |

---

## 改訂履歴

| 日付 | 版 | 内容 |
| --- | --- | --- |
| 2026-12-05 | 初版 | Task I。設計案と判断事項 D1〜D12 |
| 2026-12-05 | 改訂 1 | Task K。独立レビュー（DESIGN-review.md）の重大 5 件・中程度 12 件・軽微 6 件を反映。§10 を決定事項に書き換え、§9 の実装計画を組み直し、§4.2 の P3・P6 と §4.7 の seed 9 型の回帰を追加、§11・付録 B を新設。スケッチを最低 OS macOS 14 に下げ、非 `Sendable` の利用例を追加 |
| 2026-12-05 | 改訂 2 | Task T0r。T0（`docs/phase1/prior-art.md`）の「DESIGN.md への変更提案」1〜6 を反映。公開 API は変えていない。公開 API の変更を伴う点は §10.1 の U1 にした。テスト T26・T27 を追加 |
| 2026-12-05 | 改訂 3 | Phase 1 監査（phase1-audit.md）の文書の食い違いへの対応。§5.1 の結果文書の入口、§5.4 の 0 手再生の取消の停止理由、§7.2 の生成失敗の例外、§4.7 の手番の説明、§10.1 の見出しと決定状況を実装に合わせて修正 |
| 2026-12-24 | 改訂 5 | 再生まわりの実装との整合。§5.4 に `ReplayResult.isolation`（試行の `tearDown` の結果をそのまま返し、システムを作らなければ `nil`）と、メモリ上の `replay(_ trace:)` がほかの入口と同じ期待値の矛盾をシステム作成前に `malformedDocument` で返すことを明記 |

### 改訂 2: prior-art.md の変更提案への対応表

| 提案 | 反映した場所 | どう反映したか | 提案との違い |
| --- | --- | --- | --- |
| 1 縮小前の再現の確認 | §4.2「縮小前の再現の確認」、§4.3（棄却キー）、§4.4、§4.7 の T21、§7.2（文面）、§8.2 の T26、§9.2 の PR-6・PR-7、§10.1 の U1 | 元の選択列を新しいシステムで 1 回再実行し、主違反の ID・種別と正規形が一致すれば縮小を始める。一致しなければ縮小せず元の反例を返し、`rejections` の `originalNotReproduced` / `originalChanged` で示す。`maxCandidates` に数える | 提案は「厳密な読み取り」で再実行するとしていた。内部の境界 `runCandidate` に読み方の引数を足さずに済むよう、寛容な読み取り＋正規形の一致で同等の確認をする形にした。結果の印（`isTimingDependent` と同様のもの）と `StopReason` の追加は公開 API の変更なので行わず、U1 にした |
| 2 P2 の変種（長さと要素の同時削除） | §4.2「PR-10 で測る候補」、§9.2 の PR-10 | 既定のパスに入れず、PR-10 の除外実験で寄与を示せた場合だけ残す候補にした。変えるファイルを列挙した | 提案は要素の範囲を「`ChoiceSequence` の内部」に記録するとしていた。`ChoiceSequence` は合成された `Hashable` なので、格納プロパティを足すと等価性と重複除外が変わる。`ChoiceSource` → `TrialOutcome` で渡す形に変えた |
| 3 issue の文面に選択列 | §7.2、§8.2 の T16、§9.2 の PR-9 | `Replay choices: ` で始まる 1 行に `statecheck.choices` v1 の JSON を載せる。`OutputPolicy` が許し、値が 256 個以下（暫定）のときだけ。観測不能・システムエラーの試行の選択列も対象 | 上限は内部の定数にし、公開の設定にしない |
| 4 利用者のコードで `#expect` を呼ばない | §7.2（本文）、§3.2「決めたこと」（参照）、§9.2 の PR-11 | 対象（仕様、`isEnabled`、`generate`、`Gen`、codec、アダプター）、理由、代わりの表し方を書き、利用者向け文書に入れる | — |
| 5 値が 0 の位置の後ろの値も縮む回帰テスト | §4.2（重複除外の集合に元と採用した正規形を入れる、P3 は同じ値の候補を作らない）、§4.7 の T27、§8.2、§8.3、§9.2 の PR-7 | 合成の性質で `[0, 0, 8]` → `[0, 0, 1]`、現在の最良と同じ列を実行しないことを確かめる | 提案の例（「2 番目が 8 のときに違反し、1 まで縮む」）は、8 のときだけ違反する性質では 1 に縮まないので、「`b` が 1 以上なら違反」に変えた。重複除外の集合の中身を明記した |
| 6 §3.3 末尾の既存ライブラリとの関係 | §3.3 末尾 | T0 の結果と prior-art.md への参照に置き換えた | — |

### 改訂 2: 実装済みのコードとの整合

PR-0〜PR-5a のコード（2026-12-05 時点の `main`、コミット `427ad57`（旧 `9413dca`））を読み、改訂 2 と矛盾しないかを確かめた。コードは変えていない。

| コード | 改訂 2 との関係 | 必要な変更 |
| --- | --- | --- |
| `Sources/StateCheckCore/Internal/Boundaries.swift` の `ShrinkInterruption`（`cancelled` / `timeLimit`） | 矛盾しない。再現の確認は、ほかの候補と同じく C4 の後に行うので、C4 の結果の種類は増えない | なし |
| 同ファイルの `TrialOutcome`、`ShrinkOutcome` | 矛盾しない。確認に要る `verdict`、`violations`、`choices`（正規形）、`isolation` は揃っている | P2 の変種を採用する場合だけ、`TrialOutcome` に要素の範囲を足す（PR-10。PR-0 の所有） |
| `Sources/StateCheckCore/Shrinking/Shrink.swift` の `shrink` のシグネチャとスタブ | 矛盾しない。確認は既存の `runCandidate(ChoiceSequence, deadline)` で行える。スタブは `candidatesTried: 0`、`stoppedBy: .fixpoint` / `.disabled` を返すが、PR-7 の実装では有効時に確認で 1 回使う | PR-7 で本体を実装する（予定どおり）。PR-6 のテストはスタブの統計値を固定しない（§9.2 の PR-6） |
| `Sources/StateCheckCore/Exploration/Results.swift` の `ShrinkStatistics`（`rejections: [String: Int]`、`StopReason`） | 矛盾しない。新しいキーは開いた辞書に入る。ドキュメントコメントの棄却キーの一覧が古くなる | PR-7 でコメントを更新する（PR-6 の所有。§9.2 の PR-7）。`Spikes/Phase1APISketch/Sources/StateCheckCore/Results.swift` の同じコメントは、スケッチを更新し続けるなら合わせる（任意） |
| `Exploration/Exploration.swift` の `ShrinkConfiguration.maxCandidates`（`>= 0`） | 矛盾しない。`0` のときは確認もしない（§4.2） | なし |
| `Choices/ChoiceSource.swift` の `init(lenient:)` | 矛盾しない。確認は寛容な読み取りで行う | なし |
| `Choices/Choices.swift` の `ChoiceSequence`（合成された `Hashable`） | 提案 2 の原案（`ChoiceSequence` の内部に記録）とは合わないので、置き場所を変えた（上の表） | P2 の変種を採用する場合だけ、`Gen.swift`・`ChoiceSource.swift`（PR-1）、`TrialRunner.swift`（PR-6）を変える（PR-10） |
| `Sources/StateCheckTesting/StateCheckTesting.swift` の `IssueReport` | 矛盾しない。選択列の行と再現しなかった旨は `comment` の内容だけの変更 | PR-9 で実装する（予定どおり） |
| `Sources/StateCheckFixtures/` | 改訂 2 は fixture を足さない。T26 の非決定的なシステムと T27 の合成の生成器は、それぞれのテストの中に置く | なし |

### レビュー指摘への対応表

すべての指摘を反映した。部分的に別の方法をとったものは「方法の違い」に理由を書いた。

| 指摘 | 反映した場所 | どう反映したか | 方法の違い |
| --- | --- | --- | --- |
| 重大 1 判定とスナップショットの競合 | §3.1 の 1・2、T18、D7 | 待機（`awaitBoundary`）と、探索器の 1 つの同期区間での再判定（`currentBoundary()`）・読み取り（`snapshot()`）・評価に分けた。アダプターに同時点性の契約を課した。`.quiescent` の既定実装を `SynchronousTestSystem` 専用にした。中断・再開・キャンセルの回帰テストを入れた | レビューの代替案（アダプターが区間の中で状態を確保する）は採らなかった。判定と状態の対応をアダプターごとに実装させることになり、検査しにくいため |
| 重大 2 factory と `tearDown` の隔離 | §3.1 の 4、§3.4、T19、D8 | `TrialEnd`（理由、中断した操作、最後に観測した手数）、`IsolationReport`、中断経路の順序（配送の遮断 → 依存の切り離し → キャンセル）、隔離を確認できなければ次の試行・候補に進まない、元の試行を閉じてから縮小、factory の条件と同一インスタンスの検出 | — |
| 重大 3 破損した選択列 | §4.1「読み取りの規則」、§4.3 の 2、§5.4、T12 | 厳密な読み取り（版、ポリシー、写像、フィンガープリント、`stepEnds` の単調性と最終値、範囲、ステップごとの消費数）と、縮小の内部の寛容な読み取りを分けた。理由コード `choiceMetadataMismatch` / `choiceBoundaryMismatch` / `choiceOutOfRange` / `choicesExhausted` を追加。採用前に再実行の正規形で比較する | — |
| 重大 4 具体トレース再生の停止・再現条件 | §5.2 の `expectation`、§5.4、`ReplayResult`、T5・T12 | 期待値の必須項目（`status`、`stepCount`、条件付きで `specificationID` / `reasonCode`）と一致条件（途中の同一 ID は再現としない）、0 手の初期違反、`sentStepCount` / `observedStepCount`、全件を復号してから実行する優先順位、JSON の公開入口 `replay(json:)` と `cancelled` の停止理由 | — |
| 重大 5 redaction を通した値の復元 | §5.3「出力方針」、§7.2、T20 | `OutputPolicy` で、トレース・選択列・観測値・自由文を 1 つの方針で制御。秘匿する codec では選択列を既定で省く。`omitted` で省いたものを示す。すべての出力経路で秘密が消えることをテストする | — |
| 中程度 1 非 `Sendable` 対応が途切れる | §3.1、§3.3、§3.0、スケッチ `Notes.swift`、T25 | `Gen` の本体・`map`・`flatMap`、`TraceCodec`、`StateCodec` のクロージャを `@MainActor @Sendable` に、`Gen.element(of:)` を `@MainActor` にした。非 `Sendable` な State と Action の例をコンパイルした | — |
| 中程度 2 重み・値域・棄却・ゼロ試行 | §3.3「入力の検証と失敗の分類」「整数写像」、`ConfigurationError`、T22 | 無効な構成・生成器の失敗・正規の行き止まりを分けた。重みの範囲、種類の上限、`multiplyHigh` の写像、`Int.min...Int.max` のジグザグ写像、`runs == 0`（拒否）と `maxSteps == 0`（0 手の検査）の区別 | — |
| 中程度 3 P3・P6 と局所最小 | §4.2、§4.7、T21 | P3 を最小値を保証しない決定的な試行順と定義し、小さい値の線形走査を加えた。P6 を「削除 + 後続の単独増加・対象の再選択・減少」に変えた。順序・重複除外・候補の上限を固定した。seed 9 型の回帰を追加 | — |
| 中程度 4 `SyncSearch` の 4 手 | §4.6、PR-5a | 表示規則（`isLoading` 中は非表示）を仕様に入れ、4 手の具体トレースと 3 手以下の網羅検査で下限を固定。序数版を「ID ごとの固定の種類」に変え、付け直しの問題を明記。同じクエリの再発行を区別する仕様 B を追加し、両方式で測る | 「payload 選択時の棄却」の方式は、ID ごとの種類で足りるので fixture には入れず、利用者向けの指針として §4.1 に書いた |
| 中程度 5 実時間とキャンセル | §3.4「時間とキャンセル」、§6.3、T23 | 単調時計、チェック点 C1〜C4、協力的な上限の意味、優先順位、`observerCancelled` と `incomplete(cancelled)` の区別、縮小中の時間依存の伝播（`isTimingDependent`、`timingDependentRejections`）、制御時計とゲートでの検証 | — |
| 中程度 6 JSON のバイト一致 | §3.4「決定性」、T4 | 決定性の前提を利用者の生成器・オラクル・codec の純粋性と安定順に限定。直接比較と、別プロセスでの JSON の比較（`DeterminismProbe`）の 2 段にした | — |
| 中程度 7 payload のワイヤ表現 | §5.3「ワイヤ表現」、`TraceValue.uint`、`EncodedAction.isRedacted`、T24 | StateCheck 自身の 64 ビット値は 10 進文字列。ペイロードの整数の正確な復号、非有限数の拒否、`null` と欠落の区別、`Mirror` をやめて SE-0295 の形と `codable(name:)` で安定名を定めた | — |
| 中程度 8 フィンガープリントと単一試行の再現 | §3.3「フィンガープリントと版」、§3.4 の 2、§3.5 | 長さ前置の正規の文字列、`version` を上げる責任と条件。run seed は診断用と明記し、単一試行の再現を `replay(choices:)` に揃えた。曖昧だった `keepAllTrialChoices` を廃止 | — |
| 中程度 9 Phase 2 の受け入れ条件 | §11.1、PR-P2 | Store と `@ObservableState`、追える Effect からの対応、観測不能の検証、生成時計測を Phase 3 の接続条件に | — |
| 中程度 10 Phase 3 の所有モジュール | §5.1、§6.1、§11.2、PR-P3、`TraceStepKind` | 追加の能力・オーバーロード・イベント情報を Core が所有。v1 にイベントのフィールドを予約しない。SPI のダミー Simulation ターゲットで通す。入力の照合・同時刻の解除順・途中の境界を Phase 3 の受け入れ条件に | — |
| 中程度 11 PR の並行化 | §9 | 境界とファイルの所有を PR-0 で固定。PR-4 を生成の単体検査、PR-5 を状態・reducer・仕様（5a）と生成器（5b）に分割、PR-6 を縮小なしの Core 検査に。T4 の JSON と再生を PR-8、T1–T3 の Testing 経由を PR-9 に。T0・N0・PR-P2・PR-P3 を依存図に入れた。各 PR に `--filter` 付きの完了条件 | — |
| 中程度 12 Swift Testing の実行時条件 | §7.1、§7.2、T16 | `issueReport` を純粋関数にして内容を単体テストする。`withKnownIssue` の `matching:` で件数と `sourceLocation`。codec の失敗時も判定の issue を 1 件残す。添付の実ファイルは子プロセスの `swift test` で確かめる | 「失敗が既知の子テスト実行」は、Swift Testing に子テストの結果を取り出す公開 API がないため、純粋関数の検査と子プロセスの実行に分けた。添付の出力先オプションは PR-9 で確かめる（推測） |
| 軽微 1 `applied` の説明 | §3.5、T10、スケッチ `SpecificationCounts` | `applied = satisfied + violated` を明記し、各 1 件の集計例を T10 に入れた | — |
| 軽微 2 有効回数の分母 | §3.5「選択境界」、`Coverage.selectionBoundaries`、T10 | 選択境界を定義し、`actionKindNeverGenerated` を「有効だが未生成」として検証する | — |
| 軽微 3 追加 API を小さく | §1.2、§4.2「採用するパスの条件」、§6.1 | 環境変数の補助を後送り。供給元の抽象は公開せず SPI のプローブで確かめる。P4・P5 は PR-10 で寄与を示せた場合だけ残す | P6 は寄与の測定より前に入れる。seed 9 型の回帰（T21）に必要なことが、レビュー自身の実測で分かっているため |
| 軽微 4 予約と実装の区別 | §5.1、§5.4、§6.2、スケッチの理由コード | FNV-1a、ミリ秒単位、Phase 3 専用の定数を v1 から外した。未知のステップ種別の拒否と開いた理由コードだけを保証する。照合の具体仕様は Phase 3 の受け入れ条件に | — |
| 軽微 5 Core 単独利用のコンシューマー確認 | §11.1 | 別パッケージ化を維持し、Core だけを宣言する利用側パッケージの解決・ビルドを Phase 2 の受け入れ条件にした | — |
| 軽微 6 外部 Action の列挙は利用者の契約 | §3.3、§1.3、T9、§11.1 | `generate` を書く利用者の契約と明記。T9 は fixture の利用者定義に対する検査と明記。Phase 2 で内部応答を除外する実例を検証する | — |

判断事項への意見（D1〜D12）の反映は §10 の表に示した。
