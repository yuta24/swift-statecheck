# Phase 3 — Simulation MVP 設計

2026-12-08 の判断を反映した設計。実装カードは §6、採用した選択肢は §7.1 に記す。Phase 0 と PR-P3 の記録は出典を併記し、X118 で実行した検証は §5.3 に記す。

## 1. スコープ

試行ごとに制御 Dependency と仮想時間を注入し、外部 Action と保留イベントの選択を同じ探索・再生・縮小経路で扱う。外部 Action は利用者が宣言する。内部応答は依存の完了を受け取った Effect が配送する。仕様は初期状態と各観測境界の Invariant、各観測済みステップの Transition contract を使う。 [CONCEPT.md §6–9](../../CONCEPT.md#6-executable-specifications)

### 1.1 受け入れ基準

| 出典 | 受け入れ条件 | 検証・対応範囲 |
| --- | --- | --- |
| [CONCEPT.md §11 Phase 3](../../CONCEPT.md#phase-3--simulation-mvp) | 制御 Dependency が要求を保留し、成功・型付き失敗・完了順序・仮想時間を探索する | T02、T03、T05、T06 |
| [CONCEPT.md:403](../../CONCEPT.md#L403) | Plain Swift で古い応答の上書きを自動検出し、同じ仕様 ID のまま縮小し、保存トレースから seed なしで再現する | T10、T11 |
| [CONCEPT.md:404](../../CONCEPT.md#L404) | 正常版で完了順序・失敗・仮想時間を実際に通り、設定した予算内で観測不能や違反がない | T06、T10 |
| [CONCEPT.md:408](../../CONCEPT.md#L408) | 「1つのEffectが複数の制御待機を並行して持つ（Phase 3）」場合に「誤って境界と判定せず、`notQuiescent` を返す」 | U3.9 (b) の必須宣言により、並行本体は起動前に `notQuiescent` で拒否し、影響する境界の snapshot・仕様評価を0回とする。未宣言・宣言違反の子 Task は契約外の負例（T07、T14）。逐次本体に限る CONCEPT §9 の前提と一致し、CONCEPT の改訂は不要。 [CONCEPT.md:295–298](../../CONCEPT.md#L295-L298) |
| [CONCEPT.md:410](../../CONCEPT.md#L410) | 同じ ID で発行時入力が異なる実装に、保存トレースの応答を注入する前に理由コード付きで止める | T04 |
| [Phase 1 DESIGN.md:1113](../phase1/DESIGN.md#L1113) | Core が公開の能力・入口・型付きイベントを所有する。既存の Action 専用入口と `TraceStep.action` を維持する | T01、T03、T12 |
| [Phase 1 DESIGN.md:1114](../phase1/DESIGN.md#L1114) | 追加ステップの ID・照合材料などを定義し、必須フィールドの欠落を入力検査で拒否する | T04、T12 |
| [Phase 1 DESIGN.md:1115](../phase1/DESIGN.md#L1115) | 発行時入力の不一致は理由コード付きの `invalidTrace`。正規化・秘匿・ダイジェストは利用者の入力を代表する複数の型の検証ベクトルで確認してから確定する | T04、T13。S03 は合成検索入力の部分検証のみ。§4.2 のベクトル一式は SIM4b で検証する（U3.10 (a)） |
| [Phase 1 DESIGN.md:1116](../phase1/DESIGN.md#L1116) | 同時刻の待機を所定の順序で1件ずつ解除し、各解除後の境界を記録・再生する | T05、S02 |
| [Phase 1 DESIGN.md:1117](../phase1/DESIGN.md#L1117) | 逐次の複数待機は途中で観測でき、並行待機・子 Task の拒否を観測可能な停止と区別する | T02、T07 |
| [Phase 1 DESIGN.md:1118](../phase1/DESIGN.md#L1118) | Task 照合を使う公開入口だけに可用性制約を付け、Core / Testing の最低 OS を維持する | T01、S04 |
| [Phase 1 DESIGN.md:1119](../phase1/DESIGN.md#L1119) | 拒否を確定して配送を閉じ、終了処理でだけ拒否済みの待機を1回解放する | T08 |
| [Phase 1 DESIGN.md:1120](../phase1/DESIGN.md#L1120) | 各観測不能コードを実際のランタイム経路で発生させ、予算切れ・隔離未確認・実行エラーと区別する | T01、T06–T09 |
| [CONCEPT.md:401](../../CONCEPT.md#L401) | Plain Swift / TCA で同じ Core API を利用する | Plain Swift を Phase 3 のリリース必須とする。Phase 2 の TCA 経路を維持し、Simulation の TCA 側の実証は後続の SIM6 / T15 で行う（U3.3 (a)）。T03 |
| [CONCEPT.md:396–411](../../CONCEPT.md#L396-L411) の継続基準 | 協力契約内の同一 seed の判定・成果物、具体トレースの再生、複数 seed の縮小品質、並列隔離、Core 単独解決を回帰検証する。TCA の後続 SIM6 / T15 でも内部 Action の直接生成を禁止する。未宣言の子と実時間の期限に関する比較範囲は T14 に定める | T01、T04、T09、T10、T11、T14、T15（後続の SIM6） |

### 1.2 範囲外

- 任意の Swift Task のスケジューリング、子 Task の登録と join の一般化、任意の actor への展開、制御されていない I/O。Effect は協力的な逐次本体に限る。 [CONCEPT.md §9、§13](../../CONCEPT.md#9-deterministic-simulation-key-differentiator)
- ストリーム・長寿命購読、連続時刻の探索、任意の `Clock` 差し替え、キャンセル順の独立した探索、汎用タイムアウトやリトライ方針。型付きの失敗、制御下の sleep とその後の再試行、試行・Effect の安全な取消は扱う。 [CONCEPT.md §9、§11](../../CONCEPT.md#phase-3--simulation-mvp)
- BFS・部分順序削減、時間論理や Effect 専用 DSL、大域的な最短保証、TestStore テスト生成。TCA Simulation の同時提供は範囲外とし、SIM6 で後続対応する（U3.3）。 [CONCEPT.md §7–8、§10](../../CONCEPT.md#7-exploration-engine)

## 2. パッケージ・モジュール構成

### 2.1 ターゲットと所有

| 所有 | 成果物 |
| --- | --- |
| `StateCheckCore` | 外部イベントの値型、`SimulationEventSystem`、`explore` / `replay`、共通の試行・選択列・縮小、トレースと文書の読み書き |
| `StateCheckSimulation → StateCheckCore` | ルートに追加する library product と別ターゲット。依存待機の型消去、Task 所有と配送、仮想時刻、隔離を実装する。Core と同じパッケージで外部依存なし |
| `StateCheckTesting → StateCheckCore` | 既存結果型を使う。Simulation 用のアサーション入口と保存ポリシーを追加し、最終結果を1件報告する |
| `StateCheckTCA` | 現行の opt-in trait を使用。後続の SIM6 で TCA 側から Simulation へ接続する。通常の `StoreSystem` と Phase 2 利用例は既存入口で動く |

Core にランタイムを置く案はターゲットを減らせるが、Task 照合と OS 制約の対象が増える。別ターゲットにして、Core の試行実装と wire の所有を保つ。接続プローブは非 product で Core に依存する現行構成から、実ランタイムと回帰テストに置き換える。 [Phase 1 DESIGN.md:101](../phase1/DESIGN.md#L101) · [Phase 1 DESIGN.md:831](../phase1/DESIGN.md#L831) · [Package.swift:13](../../Package.swift#L13) · [Package.swift:22](../../Package.swift#L22) · [Package.swift:49](../../Package.swift#L49) · [Phase 1 PR-9 §4.2](../phase1/cards/PR-9.md#42-添付)

### 2.2 最低 OS と CI

D1 を引き継ぎ、配置先は macOS 14 / iOS 17 / tvOS 17 / watchOS 10 / visionOS 1。Task の照合を使う Simulation の Effect 起動・待機の入口と、それらを使う便利初期化子に `@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)` を付ける。Core の値型・再生入口、Testing、時刻の値型に追加の下限は付けない。厳密なランタイムを構築する呼び出し側は可用性で分岐する。動的な接続にも同じ可用性検査を置く。照合不可の環境で制御待機の入口に到達した場合は `simulation.taskIdentityUnavailable` を返す（U3.4）。 [Phase 1 DESIGN.md:112](../phase1/DESIGN.md#L112) · [Phase 1 DESIGN.md:1118](../phase1/DESIGN.md#L1118) · [TaskIdentity.swift:1](../../Sources/StateCheckSimulationProbe/TaskIdentity.swift#L1)

macOS の trait 無効ジョブに Plain Swift のシナリオを加え、夜間の既定並列反復と TSan に含める。Core 単体 consumer と Simulation 単体 consumer は TCA の pin / checkout / 成果物がないことを確認する。Linux は既存の Core / Testing を維持し、Simulation のビルド・対応試験は別の結果として記録する。Linux の Task 照合を実行してから対応を明記する。Apple の旧配置先では陽性・陰性の型検査を分け、実機または Simulator の実行は別記する。SIM6 の TCA 対象は現在の CI の 1.26.0 / 1.26.2。 [ci.yml:16](../../.github/workflows/ci.yml#L16) · [ci.yml:72](../../.github/workflows/ci.yml#L72) · [ci.yml:110](../../.github/workflows/ci.yml#L110) · [ci.yml:149](../../.github/workflows/ci.yml#L149) · [stability.yml:20](../../.github/workflows/stability.yml#L20) · [stability.yml:55](../../.github/workflows/stability.yml#L55) · [Phase 2 DESIGN.md §2.2](../phase2/DESIGN.md#22-ツールチェーンciロックファイル)

## 3. 公開 API 案

### 3.1 Dependency・保留イベント・探索入口

本番と同じ `(Request) async throws -> Response`、またはその関数を持つクライアントに、試行ごとの制御関数を注入する。検索なら `runtime.controlledDependency("search", inputMatch: searchInputMatch, outcomes: searchOutcomes)` をクライアントの `search` に渡す。登録と待機は MainActor 上で行う。SIM1 の Effect 登録口は `runtime.start(execution:operation:)` とし、既定値のない `SimulationEffectExecution` に `.sequential` または `.unsupportedChildTasks` を渡す（U3.9）。State / Action の型制約は既存と同じで、非隔離の依存関数に渡すときはその関数型が要求する `Sendable` 制約を満たす。 [CONCEPT.md §9](../../CONCEPT.md#9-deterministic-simulation-key-differentiator) · [quiescence.md:26–32](../phase0/quiescence.md#L26-L32)

- **登録。** `inputMatch` は発行時入力から `InputMatch` を作る同期関数。`outcomes` は版付きの有限カタログを作る同期関数で、各候補には非機密の ID と `Result<Response, Failure>` がある。入力に依存しないカタログは依存の登録時に検査して固定する。入力から生成するカタログは要求の発行時に検査して、その保留要求に固定する。同じキーの応答の意味を変えるときは版を上げる。空・重複や照合材料の作成失敗はランタイムの実行エラーにする（§3.3）。
- **保留と順序。** ランタイムは Effect の起動・配送・取消・終了と待機を仲介する。Effect ID は同期登録順。要求 ID とタイマー ID は Effect ID と当該 Effect 内の待機序数の組で、試行中に再利用しない。Core に渡す保留要求とタイマーは、ID の数値の組 `(effectID, ordinal)` の辞書順で並べる。先に `effectID` を比べ、同じなら `ordinal` を比べる。結果候補は ID の UTF-8 バイト順で並べる。型付きの値と continuation はランタイムに保持する。 [CONCEPT.md:110–119](../../CONCEPT.md#L110-L119) · [Phase 0 SUMMARY.md:56](../phase0/SUMMARY.md#L56)
- **観測と適用。** `simulationBoundary()` で候補の元になる保留記述と観測用の値を取得する。読み取りは副作用なしで、境界ごとに snapshot・仕様と同じ MainActor の同期区間で行う。Core が §4.3 の順で照合し、そのままランタイムが予約を同期確定する。この間に中断点はない。内部応答の配送・境界待ちは予約後に進む。Core の追加プロトコルと明示ラベルを使う（U3.1）。 [TrialRunner.swift:237–255](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L237-L255) · [TrialRunner.swift:354–441](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L354-L441) · [PR-P3-review.md「対応」](../phase1/PR-P3-review.md#対応codex)

```swift
@MainActor
public protocol SimulationEventSystem<State, Action>: TestSystem {
    func simulationBoundary() -> SimulationBoundary
    func applySimulationEvent(_ event: SimulationEvent) throws
    var terminalSimulationDiagnostic: SimulationTerminalDiagnostic? { get }
}
```

`terminalSimulationDiagnostic` はアダプターの必須実装とする。終端診断を持たない fixture は `nil` を明示する。境界が観測不能な間、`awaitBoundary(budget:)` は新しい通知か予算切れまで中断する。確定済みの終端診断は即時通知でき、取消は既存の規則に従う。

`SimulationBoundary` は現在時刻、整列済みの全保留要求とタイマー、試行内の最新発行 ID（全体および endpoint ごと）と各 endpoint の最新要求の成功済みの印を持つ。要求は ID、endpoint、入力の照合材料、結果候補の種別・ID・カタログ版を持ち、タイマーは ID と期限を持つ。選択可能なイベントは Core が保留と時刻から求める。発行順は同期登録で記録し、成功済みの印は最新要求の更新で初期化し、その要求の成功完了を予約したときに更新する。 [Phase 1 DESIGN.md §6.1](../phase1/DESIGN.md#61-接続点)

| Core の追加入口（引数ラベルの案） | 意味 |
| --- | --- |
| `explore(_:simulationActions:configuration:makeSystem:)` | `simulationActions` は `ActionGenerator`。試行ごとの factory は `SimulationEventSystem` を作る。既存の `ExplorationConfiguration`、`ExplorationResult`、型付きの `ConfigurationError` を再利用する。選択上の4種のイベントの重みはそれぞれ1に固定し、MVP の公開 API では調整できない |
| `replay(simulationTrace:specification:observationBudget:makeSystem:)` | メモリ内の具象ステップを適用する |
| `replay(simulationJSON:codec:specification:observationBudget:makeSystem:)` | 具象 trace または trace を含む result を読み、同じ再生経路へ渡す |
| `replay(simulationChoices:specification:actions:observationBudget:makeSystem:)` | 選択列の厳密な再生。共通の設定検査と生成器、試行、`ReplayResult` を使う |

隔離診断の通知先は、Core が `makeSystem` を呼ぶ間に限ってパッケージ内の `@TaskLocal` で渡す。Simulation ランタイムは初期化時に試行 ID と通知ハンドルを取り込み、依存にはそのハンドルを束縛する。構築時の受け渡し口は factory 終了時に閉じ、遅延呼び出しでは呼び出した側の TaskLocal を引かない（§3.3）。factory に公開引数を加える方式や `SimulationEventSystem` に通知用メンバーを増やす方式に比べ、factory と conformer の公開シグネチャを増やさずに済む。SIM0 でスコープと、別の探索の呼び出しでも通知先が変わらないことを検証する。factory の外で作るランタイムと replay 用のランタイムは探索通知ハンドルを持たずに構築できる。終了後の依存呼び出しは閉じた入口で取り消し、探索水準の診断は記録しない。試行内の `tearDown` と隔離報告は通常どおり扱う。Core は試行の実行から `tearDown` まで通知ハンドルの取得口を閉じる。外側の factory から replay を呼んだ場合も、内側の replay を終えた時点で外側の通知先を復元する。

現行の Action 専用の自由関数と暗黙の overload 解決を維持するため、Simulation を明示するラベルを使う。既存の `TrialPlan` に新しい供給元をつなぎ、初期観測、取消・期限のチェック点、集計、候補の再試行、隔離は共通の実装を使う。Testing の Simulation 入口には同じ明示ラベルを使い、現行の成果物生成・添付経路を使う。 [Exploration.swift:74](../../Sources/StateCheckCore/Exploration/Exploration.swift#L74) · [Exploration.swift:113](../../Sources/StateCheckCore/Exploration/Exploration.swift#L113) · [Replay.swift:5](../../Sources/StateCheckCore/Replay/Replay.swift#L5) · [Replay.swift:30](../../Sources/StateCheckCore/Replay/Replay.swift#L30) · [Replay.swift:53](../../Sources/StateCheckCore/Replay/Replay.swift#L53) · [TrialRunner.swift:127](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L127) · [StateCheckTesting.swift](../../Sources/StateCheckTesting/StateCheckTesting.swift)

既存のチェック点を引き継ぐ。C1 は factory の前、C2 は外部 Action・イベントの適用前、C3 は境界の通知後の同期再判定、C4 は縮小候補の実行前で、探索 Task の取消と実時間の期限を確認する。`tearDown` はこれらのチェックとは独立して行う。 [Phase 1 DESIGN.md:386](../phase1/DESIGN.md#L386)

### 3.2 仕様と SPI の昇格

`TraceStep.event: SimulationEvent?` とイベント用の初期化子を追加する。`Transition.simulation: SimulationTransition?` は Simulation の Action でも設定し、前後のランタイムの観測値と適用イベント（Action では nil）を保持する。イベント手では `Transition.action` と `TraceStep.action` が nil。初期境界は従来どおり Invariant のみを評価する。Action 専用の契約はイベント手で適用対象外になり、遷移全体を取る契約は `simulation` を読める。評価順は Invariant、Contract の順でそれぞれ宣言順。アプリ側の文字列や最新フラグに頼らず、完了した要求 ID、発行順、前後の保留集合で仕様を書ける。 [Specification.swift:47](../../Sources/StateCheckCore/Specification/Specification.swift#L47) · [Specification.swift:97](../../Sources/StateCheckCore/Specification/Specification.swift#L97) · [Specification.swift:149](../../Sources/StateCheckCore/Specification/Specification.swift#L149) · [CONCEPT.md:133](../../CONCEPT.md#L133) · [CONCEPT.md:158](../../CONCEPT.md#L158) · [vertical-slice-review.md §4](../phase0/vertical-slice-review.md#4-仕様の検出力がクエリ文字列の一致に縛られているオラクルが実装と同じ前提を共有している)

PR-P3 の `SimulationProbeEvent.complete(requestID:input:)` をこの公開の値型と値比較へ置換する。プローブで通した別ターゲットの conformer、共通の手の記録と境界観測、型付きイベントの引き渡しを再利用する。固定 Action 配列と先頭イベント優先、プローブ固有の結果型・コード・ステップ名は試作として扱い、製品の選択列・結果に置換する。SIM0 で Core の SPI プロトコルを同名の公開プロトコルに置換し、同じ PR でプローブ conformer と接続の回帰テストを公開経路へ移す。旧 SPI の宣言はこの時点で削除する。非 product ターゲットは実ランタイムの受け入れ試験へ移行した後の SIM5 で削除する。移行前後の公開シンボルと Action v1 の golden を比較し、旧シグネチャ、Action 再生時の `kindName` 正規化、既存 verdict / enum の case を保つ。 [SimulationProbe.swift:3–62](../../Sources/StateCheckSimulationProbe/SimulationProbe.swift#L3-L62) · [SimulationReplay.swift](../../Sources/StateCheckCore/Replay/SimulationReplay.swift) · [TrialRunner.swift:221–235](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L221-L235) · [TrialRunner.swift:237–255](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L237-L255) · [PR-P3 の結果と申し送り](../phase1/connection-probes.md#phase-3-への申し送り)

### 3.3 観測境界と協力契約

**走行と配送。** MainActor 上で各 Effect の状態を管理する。

| 状態 | 入る契機 | 次の状態 |
| --- | --- | --- |
| `queued` | Effect の起動を同期登録 | 起動許可で `running`。起動前の取消は `reserved` |
| `running` | 起動、または予約済みの待機を本体が消費 | 所有者を照合済みの制御待機が1つ登録されれば `parked`。本体が抜ければ `finished` |
| `parked` | Dependency または仮想 Clock の制御待機に入る | 完了・タイマー解除・取消の予約で `reserved` |
| `reserved` | 再開または取消を予約し、本体による消費または起動中止の確認を待つ | 本体が処理を再開したら `running`。本体を起動せずに終了したことを確認できたら `finished` |
| `finished` | 起動した本体の最後の内部配送と後続 Effect の同期登録を済ませて終了を確認した、または起動前取消で本体が起動しないことを確認した | 終端 |

全 Effect が `finished` なら `.quiescent`。未終了がすべて `parked` で未処理の配送・再開がなければ `.parkedOnControlledWaits`。その他は通知を待つ。終端診断は Effect の状態と別に記録し、どの状態の組み合わせでも観測を止める。待機を拒否したときは呼び出しを通常の保留集合に入れず、解放トークンを隔離まで別に保持する。拒否それ自体では Effect を `parked` や `finished` に遷移させない。 [CONCEPT.md §9](../../CONCEPT.md#observation-boundary-quiescence) · [Phase 0 SUMMARY.md:56–64](../phase0/SUMMARY.md#L56-L64) · [TrialRunner.swift:354–441](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L354-L441)

同じ外部手で複数の本体を起こす場合も、同期登録時の ID 順に起動許可を出し、1本が停止または終了してから次を許可する。後続 Effect の起動・複数の明示取消も同期予約し、通常試行の解除は1本ずつ行う。これで複数の独立 Effect が保留する一方、要求の発行順は Swift Task の起動順に委ねない。待機は通知用 continuation を同期登録し、登録・停止・終了・診断・中断・期限の通知で再判定する。Core の Simulation 経路は再通知を待って同期で再判定する。C3 の再待機前の1回の `Task.yield()` は公平性のための譲渡とし、同期は通知と再判定で行う。実時間は既存の観測予算、探索・縮小期限、隔離確認だけに使う。 [quiescence.md「走行中セグメントの追跡」](../phase0/quiescence.md#走行中セグメントの追跡) · [Phase 1 DESIGN.md §6.3](../phase1/DESIGN.md#63-実時間に依存する判定concept-9-の未解決事項への回答)

**所有者と複数待機。** TaskLocal は試行と Effect ID の伝播に使う。実 Task は本体全体を囲む非同期版 `withUnsafeCurrentTask` の借用スコープ内で照合し、同期の照合関数を `defer` で破棄する。借用した参照を別 actor や公開値へ渡さない。同じ本体が A を消費した後に B を待つ逐次処理では、B に到達した境界を観測する。 [quiescence.md:26–32](../phase0/quiescence.md#L26-L32) · [tca-tasklocal.md:68–89](../phase0/tca-tasklocal.md#L68-L89) · [Phase 2 DESIGN.md:219](../phase2/DESIGN.md#L219)

- **契約外の負例で子が先着。** 子が親の ID を継承して先に制御待機に入ると、実 Task の不一致を検出して `simulation.concurrentControlledWait` を記録し、その手の観測を止める。
- **契約外の負例で親の停止が先に観測される場合。** 子が制御待機の入口に来るまでは、親だけが停止しているように見える。この間に早すぎる snapshot と仕様評価が行われ得る。評価を通過して試行が続いていれば、子が計測点を通った時点で同じコード `simulation.concurrentControlledWait` で拒否する。早すぎる評価が違反を返せば、その試行は違反で確定する。子が計測点に届かない場合や試行が先に終わる場合は、並行待機の検出を保証できない。 [quiescence.md:75–79](../phase0/quiescence.md#L75-L79) · [TrialRunner.swift:400–439](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L400-L439)
- **必須の事前宣言。** 登録口は実行形の指定を必須とし、既定値を設けない。アダプターは Effect の同期登録時に逐次本体か、子 Task を起動する未対応本体かを宣言する。未対応本体は起動許可前に `simulation.unsupportedChildTask` で `notQuiescent` を確定し、影響する手の snapshot と仕様評価を0回にする（U3.9 (b)）。宣言に反して起動された子 Task、`Task.detached`、逃げるコールバックや購読は協力契約外の負例であり、自動検出は保証できない。

**取消と拒否。** 完了・取消を actor で直列化し、予約中を含め、1つの待機トークンを最初に確定した経路だけが取り出して resume する。取消要求と対象の配送停止を `Task.cancel()` やハンドラの通知より先に記録する。完了が先着した後の取消では成功を再送せず、未配送の応答をゲートで遮断する。明示取消を Action や応答の内部処理として扱う場合、同じ手の後の観測で本体の再停止または終了を待つ。探索 Task の取消は Core の停止理由として扱う。 [quiescence.md「キャンセルと観測境界」](../phase0/quiescence.md#キャンセルと観測境界) · [TrialRunner.swift:315–346](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L315-L346)

拒否は例外をすぐ投げず、(1) 最初の終端理由を同期で確定し、(2) 試行の入力・Effect 配送を閉じ、(3) `tearDown` の隔離手順で依存を切り離してから、内部の一回限りのトークンで拒否済み待機と残る保留を解放する。以後の状態を仕様評価に使わない。全終了経路で `tearDown` を1回呼び、探索 Task の取消と独立した上限付き確認で本体の終了と依存隔離を確認する。確認できなければ次の試行・縮小候補を開始せず、元の違反・観測不能と隔離診断を保持する。所有者不明の待機は解放後も呼び出し元の寿命を証明できなければ隔離未確認とする。 [Phase 1 DESIGN.md §6.4](../phase1/DESIGN.md#64-制約と拒否した待機の契約) · [TrialRunner.swift:152–170](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L152-L170) · [Phase 2 DESIGN.md §3.3](../phase2/DESIGN.md#33-試行の終了とキャンセル)

**所有者不明の診断先。** 制御依存を作ったランタイムが、自分の試行の診断として記録する。別試行の TaskLocal を持つ呼び出しも、依存の持ち主が稼働中なら、その持ち主で `simulation.unownedWait` にする。TaskLocal が指す別試行には診断を記録しない。 [CONCEPT.md:112–114](../../CONCEPT.md#L112-L114)

**`tearDown` 中の新しい依存呼び出し。** 配送口の閉鎖後から `tearDown` の完了までは、新しい呼び出しに `CancellationError` を返し、待機登録や Action の配送は行わない。拒否時に保持した既存の待機は、上記の手順で別に解放する。新しい呼び出し元の終了を確認できなければ、進行中の `tearDown` が `.notConfirmed` を返す。

**終了済みの依存への遅延呼び出し。** `tearDown` の完了後に閉じた依存が新たに呼ばれたら、待機登録や Action の配送をせず取り消す。同時に、依存を作った試行の ID と `simulation.lateDependencyAfterTearDown` を、元の探索が返る前ならその探索の隔離診断として記録する。依存は factory で取り込んだ元の探索の通知ハンドルを使う（§3.1）。最初の診断を MainActor 上で保持する。

`trialID` は通常試行と縮小候補を通じた1始まりの通し番号で、factory を呼ぶ試行に割り当てる。通常試行は0始まりの `runIndex = trialID - 1` で対応し、失敗した通常試行なら結果文書の `failingRunIndex` にも対応する。`runSeed` はその run に割り当てた seed。縮小中の ID は `trialID - runsExecuted` で縮小内の1始まりの開始順を表し、元の反例の再現確認も数える。縮小は元の run の選択列から行うため、`failingRunIndex` と `runSeed` は元の失敗を指す。 [Results.swift:92–109](../../Sources/StateCheckCore/Exploration/Results.swift#L92-L109) · [Exploration.swift:126–144](../../Sources/StateCheckCore/Exploration/Exploration.swift#L126-L144) · [Shrink.swift:82–91](../../Sources/StateCheckCore/Shrinking/Shrink.swift#L82-L91)

この診断で、元の探索は `IsolationReport.notConfirmed` と同じ扱いで新しい試行・縮小候補を止める。試行の factory を呼ぶ直前（C1）、縮小候補の開始と予算消費の前（C4）、候補の採用前、探索結果の確定前に診断を確認する。すでに開始した試行・候補は `tearDown` まで進め、遅延診断が記録された後に完了した候補は採用しない。確定済みの試行の verdict は保持する。探索の verdict が `.passed` または `.incomplete` なら `incomplete(isolationNotConfirmed)` とし、縮小を打ち切るときは `stoppedBy: isolationNotConfirmed` を使う。診断のコードと試行 ID は探索結果に残す。v2 の結果文書での表現は §4.3 に定める。 [CONCEPT.md:112–114](../../CONCEPT.md#L112-L114) · [TrialRunner.swift:127–171](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L127-L171) · [Shrink.swift:43–79](../../Sources/StateCheckCore/Shrinking/Shrink.swift#L43-L79)

探索の結果を返した後は通知先への記録を打ち切る。閉じた依存への呼び出しは引き続き取り消すが、返却済みの結果や他の探索に反映できない。

| 観測不能コード案 | 発生条件と扱い | ランタイム経路の検証 |
| --- | --- | --- |
| `simulation.unownedWait` | 試行の文脈がない、異なる試行、または開始登録に対応しない待機を制御依存の入口で拒否 | T07（文脈なし・未登録）、T14（稼働中の別試行） |
| `simulation.concurrentControlledWait` | 親 ID を継承した別 Task の待機、または同じ Effect への未消費の待機の重複を拒否 | T07（子先着・親先着・重複）、T14（順序別のコード比較） |
| `simulation.unsupportedChildTask` | 子 Task を起動する未対応本体を必須の事前宣言で判別し、起動前に拒否（U3.9） | T07（宣言から起動前に拒否） |
| `simulation.taskIdentityUnavailable` | 照合不可の環境を可用性判定で識別し、制御待機を拒否 | T01（可用性の型検査）、T09（判定結果を注入して通常の待機入口を実行） |
| `simulation.cancellationUnconfirmed` | 取消経路が終了通知を失ったことをアダプターが確定。終了通知が単に遅い場合は期限まで走行扱い | T09（取消経路で終了通知を失う試験アダプター） |
| `observationBudgetExceeded` / `observerCancelled` | 既存コード。追跡中の制御外待機は観測予算切れ、観測側だけの取消は `observerCancelled`。探索 Task の取消は `incomplete(cancelled)` | T09（制御外待機、観測側の取消、探索 Task の取消） |

不正な依存モデルと仮想時間は `systemError` とする。依存と時計は試行内で作られ、要求や時刻に応じて不正が判明するため、探索の設定検査で一括して判定できない。登録時に空・重複と分かる固定カタログや、発行時に候補・トークンを作れない依存モデルは `InvalidSimulationDependencyModel`（T09）。負の sleep、サポートする精度を超える時間、時刻の加算オーバーフローは `InvalidSimulationVirtualTime`（T06）。どちらもシナリオとして注入した依存失敗と区別し、登録時または待機時に検出したランタイムがゲートを閉じる。待機として拒否した呼び出しは `tearDown` で解放する。初期境界までのエラーは `.makeSystem`、各手の処理中のエラーは既存の `.send` に位置と型名を付ける。 [Results.swift:55–65](../../Sources/StateCheckCore/Exploration/Results.swift#L55-L65)

`SimulationTerminalDiagnostic` は固定の観測不能理由または上記の実行エラーを保持する。Core は `currentBoundary()` が観測不能なら同じ同期区間でこの現在値を読み、終端を即時に確定する。古い通知から終端を推定しない。固定診断を終端として扱い、C3 の優先順位と実時間依存の分類を引き継ぐ。隔離確認だけの失敗は `IsolationReport.notConfirmed` で報告する。 [Phase 1 DESIGN.md:853](../phase1/DESIGN.md#L853) · [TestSystem.swift:102](../../Sources/StateCheckCore/System/TestSystem.swift#L102) · [TrialRunner.swift:365–377](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L365-L377)

## 4. トレースとスキーマ

### 4.1 具象ステップと仮想時間

| `kind` | 必須フィールド（`kind` 以外） | 適用 |
| --- | --- | --- |
| `action` | v1 と同じ `name`。既存の codec と payload / redacted の規則 | 宣言した外部 Action のみ配送 |
| `dependencyCompletion` | `requestID`、`endpoint`、`inputMatch`（`algorithm`、`profile`、`token`）、`outcome`（`kind` が `success` または `failure`、`id`、`catalogVersion`）、`atTick` | 該当要求を一度だけ再開し、登録済みの型付き結果を返す |
| `advanceTime` | `fromTick`、`toTick` | 時刻だけを次の期限まで進める。解除は別の手 |
| `timerWake` | `timerID`、`deadlineTick`、`atTick` | 現時刻に期限を迎えた待機を1件だけ解除 |

`requestID` と `timerID` は `effectID` と `ordinal` を必須とする JSON オブジェクト。各成分および `outcome.catalogVersion` は正の `UInt64` を表す十進文字列。時刻は非負の `Int64` のナノ秒 tick を表す十進文字列で、試行開始は `"0"`。ASCII 数字だけを使用し、符号、余分な先頭ゼロ、範囲外の値、Action 用フィールドの混在を拒否する。既存 v1 の seed も十進文字列で書き出している。 [Documents.swift:110–118](../../Sources/StateCheckCore/Output/Documents.swift#L110-L118) · [choices/v1.json](../schemas/choices/v1.json)

v2 の `steps` に入る完了ステップの例。トークンは §4.2 の初期候補（S03）で合成入力から得た値。確定プロファイルの値ではない。

```json
{
  "kind": "dependencyCompletion",
  "requestID": {"effectID": "2", "ordinal": "1"},
  "endpoint": "search",
  "inputMatch": {
    "algorithm": "hmac-sha256",
    "profile": "search.input@1",
    "token": "7411ad564380f8800eff1d1beeda8f0557d7554b8274616e3c5f3d54f378f0e8"
  },
  "outcome": {"kind": "success", "id": "ok", "catalogVersion": "1"},
  "atTick": "0"
}
```

アプリには `runtime.now` の同期読み取りと `runtime.sleep(for:)` を注入できる。正の時間は表現域を検査して登録し、ゼロは取消を検査して即時に戻る。入力がナノ秒未満の精度を持つ場合は拒否し、丸めで別の同時刻を作らない。未来の最小期限へだけ進められ、期限到達済みの待機がある間は先の期限への進行を禁止する。期限到達後も外部 Action と Dependency 完了は候補になり、取消で期限到達済みの待機が消えるシナリオを扱える。同時刻の解除は、§4.4 の ID の順で並べた期限到達済みの待機から探索器が1つ選び、その1件を記録して境界を待つ。次の解除は次の手。追加の正の sleep はその時点の仮想時刻から計算する。Core の `maxSteps` は時間進行・各解除も1手と数える。上限に達した試行は最後の観測境界で止まり、残った保留は隔離手順で処理する。観測期限切れとは既存の判定規則で区別する。 [CONCEPT.md §9](../../CONCEPT.md#9-deterministic-simulation-key-differentiator) · [vertical-slice-review.md「確認できたこと」6](../phase0/vertical-slice-review.md#確認できたこと実行したコマンドと結果つき) · [Phase 0 の一括解除実装](../../Spikes/VerticalSlice/Sources/VerticalSlice/SimulationRuntime.swift#L195)

### 4.2 発行時入力の照合と秘匿

入力照合の単位は endpoint の要求。発行時の構造化入力を版付きのプロファイルで正規化し、鍵付きトークンを作って保留中に固定する。Core は値の形式と §4.3 の照合を担当し、トークン生成関数は利用側の依存登録で渡す。U3.7 (a) はこの保存方式と明示 opt-in を採用する。個別の正規化規則、秘匿、ダイジェストのアルゴリズムは SIM4b で以下の代表入力ベクトルが合格した時点で確定する（U3.10 (a)）。S03 の実測は合成検索入力の一部に限る。 [Phase 1 DESIGN.md:1115](../phase1/DESIGN.md#L1115) · [vertical-slice-review.md §1](../phase0/vertical-slice-review.md#1中具体トレースの再生がリクエストの入力応答の整合を検証しない) · [S03](#53-x118-で実施したスパイク)

| 代表入力の型 | 同じ入力として照合する例 | 別の入力として照合する例 |
| --- | --- | --- |
| 検索 `query: String`、`page: UInt32` | ページが同じで、`café` と e に結合アクセントを付けた表記。Unicode NFC で同値 | 先頭・末尾の空白の有無、`café` と `CAFÉ`、空文字と空白だけの文字列、ページ1と2 |
| 金額 `amount: Decimal`、`currency: String` | 同じ通貨で、`1`、`1.00`、`1e0` が同じ十進数値を表す場合。浮動小数点数への変換を挟まず正準表記にする | `1` と `1.01`、同じ金額で通貨が `JPY` と `USD` |
| フィルター `tags: [String]`、`region: String?` | 同じ順序の配列と同じ optional 値を持ち、外側のオブジェクトのキー順だけが異なる場合 | `nil` と空文字、空配列と空文字1件の配列、タグの順序違い、`["ab", "c"]` と `["a", "bc"]` |

期待する同値・相違は各 fixture の入力規約として先に定義する。同じ鍵・プロファイルで同値対は同じバイト列とトークン、相違対は異なるトークンになることを確認する。別プロセスでトレースを保存して再生し、同値対の完了が適用でき、相違対では理由コード付きで適用前に止まることを確認する。固定テスト鍵とバージョン付きのプロファイルで結果を記録し、方式・鍵・プロファイルの変更に対する拒否と出力方針も検査する。実運用データの採取は SIM4b の完了条件に含めない。

**初期候補。** S03 で試した `hmac-sha256` を検証に使う。検索例では、ドメイン識別子 `statecheck.simulation.input`、プロファイル ID、NFC の文字列と ASCII 十進のページを順に連結し、各 UTF-8 列に64 bit big-endian のバイト長を付ける。テスト鍵で得た32 byte を小文字16進64桁で表す。T13 で正規化の期待値、別プロセスでの再現、秘匿を確認し、通過した規則とアルゴリズムをプロファイルとして固定する。規則や鍵を変更したときはプロファイル版を上げる。Apple 側の試作は CryptoKit を使った。製品側の暗号処理は注入した関数が行い、パッケージの外部依存は増やさない。

鍵・生入力・エラー詳細・実際のレスポンス本文はイベントに入れない。別プロセスの検証には同じ鍵をトレースと別に供給する。トークンから同一入力の繰り返しが分かることも、保存許可の判断に含める。endpoint、プロファイル、結果 ID、仕様 ID、Action 種別名は非機密のラベルにする。 [Phase 1 DESIGN.md §5.3、§11.2](../phase1/DESIGN.md#53-codecワイヤ表現出力方針) · [OutputPolicy.swift:11–25](../../Sources/StateCheckCore/Output/OutputPolicy.swift#L11-L25)

Simulation の共有出力では既定で具象トレース、選択列、状態、自由文を省く。明示 opt-in と Action codec の許可がそろう場合だけ具象トレースを保存する。照合材料を削ったイベント文書は書き出さず、共有結果の `omitted` に `simulationTrace` を残す。直接の trace export はイベント用入口で保存を許可する必要があり、拒否時は既存の開いた `TraceEncodingFailure.Code` に専用コードを足す。明示 opt-in でも redacted Action のある場合は再生用 trace を省く。Swift Testing の添付と issue に同じ方針を適用し、特に Action 自体や choice が検索値を復元できる点をテストする。合成 fixture の保存テストは専用の Action codec と opt-in を使う。`OutputPolicy` には既定を省略とする Simulation 専用の許可プロパティを追加し、既存の初期化子は維持する。 [DocumentWriter.swift:9](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L9) · [DocumentWriter.swift:48](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L48) · [DocumentWriter.swift:73](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L73) · [DocumentWriter.swift:107](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L107) · [Trace.swift:332](../../Sources/StateCheckCore/Trace/Trace.swift#L332) · [PR-9 §4.2](../phase1/cards/PR-9.md#42-添付)

### 4.3 版・拒否理由・再生手数

イベント対応の `statecheck.trace` と `statecheck.result` は v2 とする（U3.2）。Simulation の result はトレースを省いた場合も v2 とし、イベント coverage と省略理由の表現を揃える。Simulation の具体トレースは v2、既存の Action 専用入口の writer・reader・JSON Schema は v1 のまま。新しい Simulation reader は v1 Action 文書と v2 を読み、v2 result に埋め込む trace は v2 の組だけを受け付ける。既存のバージョン定数・初期化子の意味を保ち、新しい trace export 入口と版別の判定で配線する。型付きイベントを公開する SIM0 から、v1 の trace / result writer（埋め込み trace を含む）はイベントを `unsupportedStepKind` で拒否する。イベントを含む v2 の書き出しは SIM4a で追加する。探索結果には内部で入口の由来を保持し、既存の `document(codec:stateCodec:)` や Testing の出力も Simulation の結果なら v2 の作成規則を適用する。 [Phase 1 DESIGN.md §5.1](../phase1/DESIGN.md#51-文書の分け方) · [Documents.swift:164](../../Sources/StateCheckCore/Output/Documents.swift#L164) · [Documents.swift:294](../../Sources/StateCheckCore/Output/Documents.swift#L294) · [ReplayRunner.swift:105–160](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L105-L160) · [DocumentWriter.swift:48–53](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L48-L53) · [DocumentWriter.swift:107–119](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L107-L119) · [trace/v1.json](../schemas/trace/v1.json) · [result/v1.json](../schemas/result/v1.json)

遅延呼び出しの診断がある場合、v2 の結果文書に `simulationIsolationDiagnostic` を追加する。値は固定の `code` と、元の試行を示す正の十進文字列の `trialID` を持つオブジェクト。診断がなければフィールドは省略する。試行の verdict や具象トレースの内容とは独立に保持する。

`statecheck.choices` の `values`、`stepEnds`、metadata のフィールドと読み取りの意味は v1 のまま。個々の整数が選ぶ操作は生成器の意味として `generatorFingerprint` で区別し、Simulation のレイアウトには独立の識別子と版を付ける（§4.4）。Phase 1 の版規則は文書フィールドの意味を変更するときに適用する。既存の Action 専用 `replay(choices:)` は、Simulation の列を factory 呼び出しと値の読み取りより前に `generatorMismatch` で拒否する（T11）。 [Phase 1 DESIGN.md:609–617](../phase1/DESIGN.md#L609-L617) · [ChoiceSource.swift:153–163](../../Sources/StateCheckCore/Choices/ChoiceSource.swift#L153-L163)

具象再生は、既存の設定検証、envelope の形式・版・期待値、ステップ構造、Action の復号を factory より先に検査する。対応版で未認識の `kind` は `unknownStepKind`、既知種別の必須項目欠落・型／正準表現違反は `malformedDocument` と位置で返す。未対応の版は `unsupportedSchemaVersion`。v1 文書の新イベント名は v1 にとって未知の種別であり、旧 SPI の `simulationProbe.complete` を製品の保存形式として読まない。v2 の種類・必須項目を schema と decoder の共通ケースで検査する。 [InvalidTraceReason.swift](../../Sources/StateCheckCore/Replay/InvalidTraceReason.swift) · [Documents.swift:297–324](../../Sources/StateCheckCore/Output/Documents.swift#L297-L324) · [PR-P3-review.md「対応」](../phase1/PR-P3-review.md#対応codex)

**適用前の照合。** 各手の取消・期限の検査（C2）の後、Core が `SimulationBoundary` の保留・時刻と記録を照合する。対象 ID から順に不足・不一致を切り分け、最初に該当した理由を返す。アダプターは検証済みのイベントを同期で予約し、適用する。現行 SPI の一括コード `probe.eventMismatch` は製品では下表の `InvalidTraceReason.Code` の定数に置き換える。 [TrialRunner.swift:237–255](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L237-L255) · [SimulationReplay.swift:46–67](../../Sources/StateCheckCore/Replay/SimulationReplay.swift#L46-L67) · [InvalidTraceReason.swift:7–25](../../Sources/StateCheckCore/Replay/InvalidTraceReason.swift#L7-L25)

| 順 | 追加する Core の定数 | Core が不一致と判定する条件 |
| --- | --- | --- |
| 1 | `eventNotPending` | 完了対象の要求、または解除対象のタイマーの ID が保留記述にない |
| 2 | `eventEndpointMismatch` | 要求の endpoint が異なる |
| 3 | `eventInputProfileMismatch` | 照合の方式またはプロファイルが異なる |
| 4 | `eventInputMismatch` | 同じ方式・プロファイルでトークンが異なる |
| 5 | `eventOutcomeUnavailable` | 結果種別、カタログ版、結果 ID の組が発行時の候補にない |
| 6 | `virtualTimeMismatch` | 完了の `atTick` が現在時刻と異なる。解除の `atTick`・`deadlineTick` が現在時刻・登録時の期限と一致しないか未到達。時刻進行の `fromTick` が現在時刻と異なるか、到達済みタイマーが残っているか、`toTick` が次の未来の期限と異なる |

**再生手数。** 不一致はコードとゼロ始まりの位置で返し、その手を予約・送信・観測の数に含めない。入力やトークンは診断に載せない。`inputStepCount` は全入力、`sentStepCount` は適用を試みた外部 Action とイベント、`observedStepCount` は観測まで進んだ手の数。適用自体の例外は既存の `.send` phase、早期違反・期待値の差・隔離は既存の `ReplayResult` の規則で報告する。 [ReplayRunner.swift:3–88](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L3-L88) · [PR-P3 カード §3.2](../phase1/cards/PR-P3.md#32-core-のオーバーロードと内部経路)

### 4.4 選択列と縮小

種類番号は宣言順の Action に続けて、成功、失敗、時刻進行、タイマー解除。seed 付き探索では有効な種類だけを既存の重み付き選択に渡す。選択上の4種のイベントの重みは各1で、Action の重みを上げるほど相対的に選ばれにくくなる。T10 ではデモの Action に標準の重み1を使い、イベントが実際に選ばれたことを確かめる。 [ActionGenerator.swift:5–7](../../Sources/StateCheckCore/Generation/ActionGenerator.swift#L5-L7) · [ActionGenerator.swift:102–107](../../Sources/StateCheckCore/Generation/ActionGenerator.swift#L102-L107)

| 操作の種類 | 1手の選択値 | 添字の定義域 |
| --- | --- | --- |
| Action | `[kind, …]` | 一覧の固定の種類番号と、既存の payload の生成値 |
| 成功・失敗 | `[kind, requestIndex, outcomeIndex]` | `requestIndex` はその種別の候補を1件以上持つ保留要求を `(effectID, ordinal)` の数値の辞書順に並べた位置。`outcomeIndex` は選んだ要求の同じ種別の候補を ID の UTF-8 バイト順に並べた位置。該当要求が0件ならその種類は無効 |
| 時刻進行 | `[kind]` | 到達済みタイマーがなく、次の未来の期限がある場合に有効。進行先はその期限に一意に定まる |
| タイマー解除 | `[kind, dueIndex]` | 到達済みのタイマーを `(effectID, ordinal)` の数値の辞書順に並べた位置 |

添字はすべてゼロ始まり。たとえば要求1に成功、要求2に成功と失敗 `timeout` がある場合、成功は要求1・要求2が対象。失敗では要求2だけが対象になり、`requestIndex = 0`、`outcomeIndex = 0` が要求2の `timeout` になる。候補が1件でも添字を記録する。

C2 の後で各手を一度だけ確定し、`stepEnds` で区切る。無効な種類番号は棄却する。候補添字は縮小の lenient 再実行でのみ新しい上限に丸めて記録し直し、strict 再生では種類・範囲・境界の不一致を拒否する。 [ChoiceSource.swift:54–115](../../Sources/StateCheckCore/Choices/ChoiceSource.swift#L54-L115) · [Phase 1 DESIGN.md §4.1](../phase1/DESIGN.md#41-表現)

Simulation の選択列 fingerprint に、Action 専用と区別できる Simulation 固有の識別子、長さ付きの Action generator fingerprint、Simulation の選択レイアウトの版を含める。既存の PRNG、lenient/strict 方針、choices の版は継承し、実装変更後の入力の厳密照合には具象トレースを使う。候補の区間・単一手削除、値の減少、入替・組み合わせ縮小を既存パスに通し、再生成で得た実際の手と正規化済み列を候補とする。元の違反を再確認し、新しい試行で同じ主要仕様 ID と種別を持つ厳密に小さい候補だけ採用する。大小は手数、値の個数、選択値の辞書順で比較する。初期設定の候補予算は現行の1,000。探索と縮小の coverage は分け、Action の既存集計とは独立にイベント種別の選択可能・選択・適用手数を記録する。選択は C2 を通過して確定した手、適用はランタイムが予約を受理した手を数える。イベントだけが選択可能な境界は dead end に数えない。 [Shrink.swift:5–118](../../Sources/StateCheckCore/Shrinking/Shrink.swift#L5-L118) · [Shrink.swift:170–174](../../Sources/StateCheckCore/Shrinking/Shrink.swift#L170-L174) · [ShrinkPass.swift](../../Sources/StateCheckCore/Shrinking/ShrinkPass.swift) · [Coverage.swift:83–100](../../Sources/StateCheckCore/Coverage/Coverage.swift#L83-L100) · [Phase 1 DESIGN.md §4.2–4.7](../phase1/DESIGN.md#42-縮小の操作セット)

## 5. テスト計画

### 5.1 受け入れテスト

以下は実装時の合格条件。`T` は Phase 3 内の番号、`S` は §5.3 の設計スパイク。実時間を待てば通るテストを避け、待機登録・予約・適用・配送・終了を通知とカウンタで照合する。期限そのもののテストには注入時計またはゼロ予算を使う。 [Phase 1 DESIGN.md §8.2–8.3](../phase1/DESIGN.md#82-テスト) · [Boundaries.swift:3](../../Sources/StateCheckCore/Internal/Boundaries.swift#L3)

| ID | テスト | 合格条件 |
| --- | --- | --- |
| T01 | ターゲット、互換性、可用性 | Core / Testing の既存 API を比較する。旧配置先から値型を型検査し、照合入口の無条件呼び出しは可用性診断、ガード付きと新配置先では成功。下位 OS が使える場合は可用性分岐と制御待機の拒否を実行する。Core 単体と Simulation 単体の consumer に TCA の pin / checkout / build 成果物なし。 |
| T02 | 型付き依存と逐次の待機 | 同じ Effect が Dependency → sleep → Dependency と直接 await。各手の前後の保留、最新発行 ID、時刻と状態を照合する。成功と型付き失敗を元のシグネチャで受け取り、結果の配送・終了は各1回。最初の再開予約と未消費の間に snapshot しない。 |
| T03 | 外部 Action とイベントの混在 | 初期 Invariant、外部 Action、完了の境界ごとに、適用・仕様順・coverage を比較。具象再生では外部 Action 述語を通す。候補列挙・入力検査に副作用がなく、内部応答を直接生成・配送できないことを確認する。 |
| T04 | 変更された実装への具象再生 | 具象 JSON だけを別プロセスで読み、同じ環境では同じ仕様 ID と手数を得る。同じ要求 ID の入力だけ変えて `eventInputMismatch`。方式／プロファイル、endpoint、未保留、結果版・結果 ID、期限と時刻も1項目ずつ変え、§4.3 の理由と位置で止める。不一致の手は適用0回、後続手は未実行、手数は一致した prefix のまま、`tearDown` は1回。C2 の取消が照合より先に効く。 |
| T05 | 同時刻のタイマー | 時刻進行だけでは配送0件。2件の同時刻タイマーを A → B、B → A と選び、各解除後の状態と残りの待機を照合する。期限前、先の期限への飛び越し、同じ ID の二重解除は拒否。優先度・Task 到着順を変え、記録から両順序を再生する。 |
| T06 | 仮想時間と回復 | 0、正値、表現域の上限を検査し、負値・ナノ秒未満・加算オーバーフローは実際の sleep から `systemError(InvalidSimulationVirtualTime)` で止める。既定の `maxSteps = 30` で5手の回復経路（§5.2）を収め、期限前の retry は0回、解除後にだけ新要求を発行する。 |
| T07 | 所有者と多重待機 | 下記の順序をゲートで作り、拒否位置・コード・snapshot と仕様の呼出回数を確かめる。試行の文脈なしと開始未登録は `simulation.unownedWait`。別の走行中 Effect も置き、重複を含めた保留総数が未完了総数と一致するだけでは境界にしない。 |
| T08 | 拒否と取消の競合 | 拒否が確定した後、`tearDown` 開始まで依存の catch に入らず、配送0件。解放後に catch が応答を試みても閉鎖済みのゲートで落ちる。通常の完了先着・取消先着、再開予約直後、起動前取消、二重取消でも各待機の resume は1回。拒否のトークンは通常の取消ハンドラから解放できない。 |
| T09 | 理由・期限・隔離 | 通常の制御待機入口に可用性の不可を渡して `taskIdentityUnavailable`、試験アダプターの取消で終了通知を失わせて `cancellationUnconfirmed` を発生させる。空・重複したカタログの登録と、要求時に候補やトークンを作れないモデルは `systemError(InvalidSimulationDependencyModel)`。制御外待機、観測側のみの取消、探索 Task の取消を再現し、期限結果・固定診断・隔離未確認を区別する。固定診断を確定させた後、観測残予算がゼロでもその診断と最後の観測値を保持し、隔離未確認なら次の factory / 縮小候補を開始しない。 |
| T10 | Plain Swift の検索デモ | seed 付き探索でバグを検出し、実行可能な4手へ縮小する CI 用 seed を固定。発行順の対照、同一入力の再発行、修正版の再生を検査する。正常版は既定の `maxSteps = 30` を起点に、成功・失敗・時刻進行・タイマー解除の選択回数と回復経路の到達を計測する（§5.2）。 |
| T11 | 選択列と縮小品質 | 成功／失敗で異なる添字の定義域、削除後の丸め、候補なしの種類、strict の範囲／境界／fingerprint 不一致を検査する。Simulation choices を旧 Action 専用 `replay(choices:)` に渡すと `generatorMismatch` で factory 未呼び出し。別仕様違反・未観測の候補を棄却し、隔離未確認では縮小を停止する。固定の複数 seed で検出率、4手到達率、手数分布、候補数・棄却理由を記録する。 |
| T12 | schema と旧 reader | standalone v1/v2、result の埋め込み、既存 v1 golden、v2 の隔離診断の有無、各必須フィールド欠落・不正な数値表現（0や先頭ゼロを含む不正な `catalogVersion` など）、未知 kind、未対応 version を検査。新 reader は v1 の Action を再生でき、旧 Action reader は v1 の未知 kind を `unknownStepKind` で、v2 を版エラーで拒否する。構造エラーで factory 未実行。v1 の trace / result writer はイベントを `unsupportedStepKind` で拒否し続ける。 |
| T13 | 照合プロファイルと出力方針 | §4.2 の検索・金額・フィルターの代表入力ベクトルをすべて通す。正規化後のバイト列とトークンの同値・相違、別プロセスでの保存・再生と入力不一致時の適用前停止、方式／プロファイル／鍵変更の拒否を確認する。既定 report・issue・添付の秘匿、opt-in での再生、Action codec の redaction 優先を検査し、結果を記録して照合仕様を確定する。 |
| T14 | 再現性と並列隔離 | 協力契約内では別プロセスで同一 seed の trace / choices / verdict（理由コードを含む）・coverage を比較する。実時間依存と未宣言の子がいる経路は成果物の一致比較から外す。契約外の負例で、どちらの到着順でも試行中に子を検出できた場合は `simulation.concurrentControlledWait` を複数 seed にわたり照合する。探索を並列に重ね、下記の隔離診断と影響範囲を反復・TSan で確認する。 |
| T15 | TCA 接続（後続の SIM6） | trait 有効の1.26.0 / 1.26.2で、外部2手から2つの有限 `.run` が保留でき、B → A を依存から再生。対応する内部 Action と後続 Effect の同期登録、取消・隔離、非対応 Effect の明示診断、旧 Phase 2 の回帰を確認。加えて native `.run` の同期配送順と比較する。 |

**T07 の事前宣言と契約外の負例。**

- SIM1 で実行形を指定した呼び出しを陽性対照とし、`execution:` を省いた呼び出しが失敗することを型検査の陰性試験で検証する。未対応本体と宣言した場合は `simulation.unsupportedChildTask` で `notQuiescent` とし、本体の起動、影響する手の snapshot・仕様評価がいずれも0回。
- 契約外の負例で子が先着する場合は、本体に停止前のゲートを置く。子の待機を検出して `simulation.concurrentControlledWait` で止まり、影響する手の snapshot・仕様評価は0回。
- 契約外の負例で親の停止が先に観測され、評価を通過する場合は、子が依存の入口に届く前に観測と仕様評価を1回通す。試行が続いている間に子を到達させ、`simulation.concurrentControlledWait` による `notQuiescent` と、検出後の追加評価0回を確かめる。
- 親先着の負例では、子をゲートで止めたまま早すぎる評価に違反を返させる。その試行は違反で確定し、`tearDown` の完了まで並行待機を検出できない。子を解放した後も、その試行の verdict は `notQuiescent` に変わらない。遅延呼び出しが探索中に届けば T14 の隔離診断で扱う。子が計測点に届かなければ、並行待機の検出は保証できない。

**T14 の隔離診断。**

- 稼働中の別試行の依存を呼ぶと、依存を所有する試行だけに `simulation.unownedWait` が入る。
- 入力と配送を閉じた後、`tearDown` の完了前に新しい依存呼び出しを行い、取消・待機登録0回・配送0回を確認する。呼び出し元の終了を確認できないケースでは `tearDown` が `.notConfirmed` を返す。
- `tearDown` で隔離済みと報告した依存を、元の探索が次の試行・縮小候補を始める前のテスト用ゲートで呼ぶ。待機登録・配送が0回で、元の探索に `simulation.lateDependencyAfterTearDown` と元の試行 ID が記録されること、次の factory は未呼び出しであることを、次の通常試行の開始前と次の縮小候補の開始前で確認する。記録した試行 ID が通常試行の `runIndex + 1` または縮小候補の `runsExecuted` と候補開始順の和に対応することも検査する。縮小の停止理由は `isolationNotConfirmed`。先に確定した違反は保持し、別の探索に停止や診断を伝播させない。
- すでに次の候補が開始してから診断が記録された場合は、その候補の `tearDown` を1回呼び、候補を採用せず、その次の factory を呼ばない。結果を返した後の呼び出しは閉じた依存で取り消され、返却済みの結果は変わらない。

T11 の基準は製品の探索で測る。初回は Phase 0 と同じ200 seed を記録し、可能なら seed 9 型の局所最小を回帰 fixture にする。基準を採用するときは seed 集合、探索・縮小の予算と設定、測定環境を固定し、検出率の分母と検出済みのうち4手に到達した割合を両方残す。Phase 0 や同期版の値は比較材料に使う。 [Phase 1 DESIGN.md §4.6–4.7](../phase1/DESIGN.md#46-syncsearch-fixturephase-3-の前に縮小の問題を再現する) · [Phase 1 baseline.md §2、§7](../phase1/baseline.md#2-fixture-ごとの検出率と最短到達率) · [vertical-slice-review.md §2](../phase0/vertical-slice-review.md#2中縮小は-seed-によって局所最小で止まる値の正規化もされない)

### 5.2 stale response の自動検出デモ

Plain Swift の小さな検索 reducer と、検索・待機を注入できる有限の Effect を用意する。本番側のアクション形を保ち、生成器は `.queryChanged` など外部入力だけを列挙する。応答は依存の continuation を解除した結果として内部配送される。バグ版と修正版で仕様・生成器・依存モデルを共有し、修正版だけ応答を発行時の要求世代で絞る。独立したオラクル `search.stale-response-preserves-display` は成功イベントの `requestID` と完了直前のランタイムの最新検索 ID を比較する。最新要求がすでに成功済みの境界で古い成功が届いたときに適用し、表示値と適用済みの世代が変化しないことを確認する。この条件では、発行順に完了した場合に古い応答が最新結果を上書きする余地がなく、違反には2入力と2完了の計4手が必要になる。同一文字列の再発行でも、要求と適用済みの世代の違いで判定できる。最新の成功が表示される契約も置き、応答をすべて無視する実装を対照で落とす。 [CONCEPT.md:133](../../CONCEPT.md#L133) · [CONCEPT.md:185–190](../../CONCEPT.md#L185-L190) · [vertical-slice-review.md §4](../phase0/vertical-slice-review.md#L71) · [Phase 1 DESIGN.md §4.6](../phase1/DESIGN.md#L548)

| 手 | 探索が選ぶ操作 | 観測の例 |
| --- | --- | --- |
| 1 | 外部 `.queryChanged(A)` | 検索1が保留 |
| 2 | 外部 `.queryChanged(B)` | 検索1と検索2が保留。最新は検索2 |
| 3 | 検索2の成功 | B の結果を表示 |
| 4 | 検索1の成功 | バグ版は A で上書きし、修正版は B を維持 |

`.queryChanged` が唯一の Action 種別（番号0）、入力の A / B を添字0 / 1で生成し、成功の種類番号は1、各要求の成功候補は1件とする。この場合の選択列は、手ごとに `[0, 0]`、`[0, 1]`、`[1, 1, 0]`、`[1, 0, 0]`。3手目で要求2が完了して保留から外れると、4手目の対象は残った要求1で、`stepEnds` は `[2, 4, 7, 10]` になる。

この4手を手製スクリプトと発行順 A → B の対照で先に確かめ、固定 seed の CI ではスクリプトなしの `explore` から同じ違反を得る。CI 用 seed と予算は製品実装後の測定で選ぶ。縮小済み trace だけをファイルに保存し、新しいプロセスの `replay(simulationJSON:...)` で同じ4手・違反 ID を再現する。修正版で同じ4手を処理した結果は `.passed` とし、元の違反の期待値との不一致も確認する。仮想時間と型付き失敗は sleep を挟んで再試行する経路を別に設け、その正の coverage を要求する。Phase 0 の seed 42 はその時点の生成器での証跡。 [vertical-slice.md:7–31](../phase0/vertical-slice.md#L7-L31) · [ReplayRunner.swift:68–92](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L68-L92)

回復経路の最短例は、検索 Action → 失敗完了 → 時刻進行 → タイマー解除 → 再検索の成功完了の5手。タイマー処理だけで2手を消費する。現行の `maxSteps = 30` に5手は収まるが、ランダム探索で回復経路と全イベント種別を固定の試行予算内に選べるかは未測定。T06 は5手を具象再生で確かめ、T10 は既定値から計測して不足する場合の予算と coverage を CI 用設定に記録する。 [Exploration.swift:20–27](../../Sources/StateCheckCore/Exploration/Exploration.swift#L20-L27)

TCA の後続カード SIM6 では、有限の `StoreEffect.run` と試行固有の注入依存に限定して同じ順序を検証する。生成時の登録、本体の入口・出口、ゲート付きの `Send`、後続 Effect の登録点を使う。Phase 2 の TCA 利用例は各手の本体完了を待つため、3a では追記バグを用いており、B → A の保証は Phase 3 に残っている。ネイティブ `.merge`、`.cancellable(id:)`、購読、`_EffectPublisher` 再購読や `AsyncStream` 中継は対象外。 [Phase 2 DESIGN.md:198–219](../phase2/DESIGN.md#L198-L219) · [Phase 2 DESIGN.md:230–244](../phase2/DESIGN.md#L230-L244) · [PR-TCA3.md「3a 実装記録」](../phase2/cards/PR-TCA3.md#L225) · [MIGRATION.md §3–6](../phase2/MIGRATION.md#3-keep-effect-bodies-finite) · [tca-tasklocal.md「公開 API での実行、帰属、意味の保存」](../phase0/tca-tasklocal.md#L47)

### 5.3 X118 で実施したスパイク

macOS 27.2.1（arm64）、Swift 6.4.2、Xcode 27.2 のローカル環境。コピー、ソース、ビルド、ログは [docs/README.md](../README.md) の表記で `$SCRATCH/x118/`。下表はこの環境で確認した結果。

| ID | 試験と結果 | 未検証の範囲 |
| --- | --- | --- |
| S01 | コピーの現行 `SimulationProbeTests` 10件が成功。Action → 型付き完了の記録、通知順、メモリ内再生、ID／入力不一致、C2、Action 専用経路の拒否を確認。追加の wire テスト1件も成功。現行 exporter は v1 でイベントに `kind: simulationProbe.complete` だけを書き、通常の JSON 再生は位置1の `unknownStepKind` で factory を呼ばずに停止。既存の `TraceTests` / `TraceWireTests` は計65件が成功。ログは `logs/spi-tests.log`、`logs/spi-wire.log`、`logs/trace-v1-tests.log`。 [SimulationProbeTests.swift:27–117](../../Tests/StateCheckSimulationProbeTests/SimulationProbeTests.swift#L27-L117) · [DocumentWriter.swift:107–119](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L107-L119) | 本物の依存 Task の停止・再開、製品の v2 形式、選択列縮小、永続化した照合トークンの再生。 |
| S02 | `order.swift` で同じ期限に到達した2件を模し、Task 優先度を低／高に分けて A → B と B → A を各100回試した。1件だけ予約して解除し、毎回その件だけが配送された境界を観測。予約直後に境界が成立しないことも確認。`logs/order-run.log`。 | 時刻の加算と期限キュー、複数 Effect の起動許可、取消競合、製品 trace への記録・再生、他 OS。 |
| S03 | `input-match.swift` で CryptoKit の HMAC-SHA256 を、NFC と長さ前置を適用した合成検索入力に使用。合成済み／分解済みの `café` は一致し、末尾空白・大小文字・ページ・鍵の変更で各々不一致。試作 JSON では `profile` と `token` を出力し、検索文字列は含まなかった。`logs/input-match-run.log`。 | 実サービスの入力意味論、実データ／鍵配布、製品 Wire の `algorithm` を含む schema、再生への配線、Action や choices を含む添付全体の秘匿、Linux でのベクトル照合。 |
| S04 | `identity.swift` の初回ビルドは macro plugin の sandbox で失敗した。`-Xfrontend -disable-sandbox` を付けると macOS 14 配置先でガード付きビルドに成功し、macOS 27.2.1 上で実行できた。親は await 後も一致し、通常の子 `Task` と `async let` は TaskLocal の ID を継承したが所有者とは不一致。借用終了後の照合関数の破棄も確認。`logs/identity-run.log`。 [TaskIdentity.swift:1–15](../../Sources/StateCheckSimulationProbe/TaskIdentity.swift#L1-L15) | macOS 14 での実行、Apple の他 OS、Linux、TaskGroup の再試行、製品の拒否・終了経路と参照寿命。 |
| S05 | コピーした Phase 0 の VerticalSlice の既存テスト11件が成功。検索の自動検出と4手縮小、固定 seed の反復、具象 JSON だけからの再生、正常版、子の待機の観測不能、仮想時間と失敗のテストが通った。`logs/vertical-slice-tests.log`。 [Spikes/VerticalSlice のテスト](../../Spikes/VerticalSlice/Tests/VerticalSliceTests/ExplorerTests.swift) | Phase 3 のオラクルと公開 API、発行時入力の照合、v2・同時刻の個別解除、TCA。 |

ここで検証したのは既存コードと小さなモデル。受け入れテスト T01–T15 は Phase 3 の実装時に行う。

## 6. PR 分割

規模は変更の見通し。S は単一責務の差分、M は製品コードと対応するテストを含む。カードには所有ファイル、依存、正負対照、受け入れ ID と検証コマンドを書く。Core の接続面を先に固定し、ランタイムと文書化が並行で進められるようにする。 [Phase 1 cards/README.md §1–3、§7](../phase1/cards/README.md#1-カードの一覧) · [Phase 2 DESIGN.md §6](../phase2/DESIGN.md#6-pr-分割)

| PR | 依存 | 成果物・完了条件 | 規模 |
| --- | --- | --- | --- |
| PR-SIM0 接続面 | U3.1、U3.4 | Core の能力、イベント値型、境界メタデータ、`Transition`、具象のメモリ内 replay。factory の間だけ有効な探索単位の隔離通知の受け渡しを §3.1 の方式で実装する。旧 SPI プロトコルを同名の公開型に置換し、同じ PR で conformer と回帰テストを移行。旧公開シグネチャを比較し、テスト用 conformer で C2、照合、終端診断まで通す。T01、T03、T04 のメモリ内経路、T12 の v1 writer のイベント拒否。 | M |
| PR-SIM1 依存・隔離 | SIM0、U3.6、U3.8、U3.9 | Simulation ターゲット、Effect 登録と開始・終了、型付き依存、所有 Task の照合、1回限りの予約・解除、配送ゲート、隔離と遅延呼び出しの通知。実時間予算と必須の事前宣言を実装する。T01 のターゲット、T02 の依存経路、T07–T08。T09 の試行単位の `.notConfirmed` で次の通常試行を止める検証には既存の Action 専用 `explore` を使う。 | M |
| PR-SIM2 仮想時間 | SIM1、U3.5 | 仮想時計、期限キュー、次の期限への進行、同時刻の1件ずつの解除。T02 の時間経路、T05–T06。 | M |
| PR-SIM3 生成・縮小 | SIM0 | Core の seed / strict / lenient 生成を共通ランナーへ配線し、Action とイベントの選択、縮小、coverage を追加し、候補開始・採用時に探索の隔離診断を確認する。T03、T11 の人工 fixture。 | M |
| PR-SIM4a 文書の構造 | SIM0、U3.2 | v2 schema・reader / writer・factory 前の形式検査、旧 v1 golden と v1 writer のイベント拒否の回帰。探索の隔離診断がある場合の v2 の結果文書も検査する。イベント coverage は §4.4 の定義を使い、構造の試験にはテスト値を渡す。T12。 | M |
| PR-SIM4b 照合と共有出力 | SIM4a、SIM1、SIM2、SIM3、U3.7、U3.10 | 保留要求の照合、別プロセスでの具象再生と変更・仮想時間の拒否、出力方針と Testing の入口。§4.2 の代表入力ベクトルで T13 を行い、結果を記録して照合仕様を確定する。T04、T13。 | M |
| PR-SIM5 検索デモ・CI | SIM1–SIM3、SIM4b | Plain Swift の正常・バグ fixture、README の再生例、複数 seed の測定と並列試験、プローブターゲットの削除。T10–T11、T14、T01 の consumer 検査、T09 の隔離未確認で次の縮小候補を止める検査。 | M |
| PR-SIM6 TCA 接続 | SIM5。後続対応（U3.3） | TCA 専用の接続、両 pin の有限 `.run`・出力・隔離のテスト、移行ガイドの追記。T15。 | M。昇格判定を別レビューにする |

SIM0 の後に SIM1、SIM3、SIM4a を進める。SIM4b は実ランタイムと仮想時間、探索の集計を文書と Testing に接続し、代表入力ベクトルの結果で照合仕様を確定する。SIM5 は確定したプロファイルで T10 の保存と再生を行い、Plain Swift の受け入れを完了する。SIM6 は TCA の後続対応とする。SIM4b 以降の完了条件に実運用データの採取や検証は含めない。

## 7. 決定事項

| ID | 設計上の扱い | 根拠 |
| --- | --- | --- |
| D3.1 | Core が探索の入口とイベント型を持ち、別 product の Simulation がランタイムを実装する。既存の Action 用契約と wire を維持する | [Phase 1 DESIGN.md:101](../phase1/DESIGN.md#L101) · [Phase 1 DESIGN.md:1113](../phase1/DESIGN.md#L1113) · [PR-P3](../phase1/connection-probes.md#pr-p3phase-3-simulation-の-spi) |
| D3.2 | 外部 Action と完了を分け、内部 Action は Effect の配送口を通す。初期 Invariant・境界の同期再判定と仕様評価を共有する | [CONCEPT.md §5–7](../../CONCEPT.md#5-core-abstractions) · [TrialRunner.swift:354–441](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L354-L441) |
| D3.3 | 拒否の理由確定、配送遮断、`tearDown` での一度だけの解放、隔離未確認での停止を守る | [Phase 1 DESIGN.md §6.4](../phase1/DESIGN.md#L863) · [Phase 2 DESIGN.md §3.3](../phase2/DESIGN.md#L221) |
| D3.4 | 具象入力の照合は適用前、縮小は選択列の候補再生成。同時刻の解除は1件ごとに境界を求め、選択を記録する | [CONCEPT.md §8–9](../../CONCEPT.md#8-counterexample-shrinking-and-replay) · [Phase 1 DESIGN.md §11.2](../phase1/DESIGN.md#L1111) |

MVP の `SimulationEvent` は public enum の case 3つに固定する（選択上の種類は成功・失敗を分けた4種）。case の追加は網羅的な `switch` を壊すため破壊的変更として扱う。

### 7.1 ユーザー決定事項

以下は2026-12-08に決定した。U3.9 (b) は協力契約内の保証として CONCEPT §12 の条件を満たすため、CONCEPT の改訂は不要。U3.10 (a) は Phase 1 §11.2 の入力照合条件に反映した。 [CONCEPT.md:295–298](../../CONCEPT.md#L295-L298) · [CONCEPT.md:408](../../CONCEPT.md#L408) · [Phase 1 DESIGN.md:1115](../phase1/DESIGN.md#L1115)

| ID | 決定日 | 採用 | 不採用案と代償 |
| --- | --- | --- | --- |
| U3.1 公開 API | 2026-12-08 | **(a)** Core の追加プロトコルと明示ラベル。既存入口の overload 解決と共通結果型を保つ。 [SimulationProbeSPI.swift:6–60（基点 `3f16da8`）](https://github.com/yuta24/swift-statecheck/blob/3f16da8526a437ad9dc62cb3573a4b5701534bfe/Sources/StateCheckCore/Simulation/SimulationProbeSPI.swift#L6-L60) | (b) ランタイムの wrapper と別入口は呼び出しを試行ランタイムに集約できるが、Core の接続点が別途必要で、Testing と再生の配線が増える。 |
| U3.2 スキーマの版 | 2026-12-08 | **(a)** Simulation trace / result v2、choices v1。Action 専用 v1 を維持し、選択の意味は fingerprint で区別する（§4.3）。 [Phase 1 DESIGN.md:615–618](../phase1/DESIGN.md#L615-L618) | (b) trace v1 のステップ拡張は envelope を流用できるが、同じ版で reader に受理できるステップ種別が異なる。 |
| U3.3 TCA の同時提供 | 2026-12-08 | **(a)** Plain Swift を Phase 3 のリリース必須とする。TCA Simulation の実証は後続の SIM6 / T15。Phase 2 の TCA 経路を維持する。 [Phase 2 DESIGN.md:219](../phase2/DESIGN.md#L219) · [PR-TCA3.md:225–239](../phase2/cards/PR-TCA3.md#L225-L239) | (b) 有限な型付き `.run` も同時提供すると、Store の配送タイミング、Task 帰属、両 pin の検証がリリース条件に増える。 |
| U3.4 最低 OS | 2026-12-08 | **(a)** D1 の配置先を維持し、Task 照合を使う入口だけに可用性指定を付ける。Linux の対応表記は T01 の実測に合わせる。 [Phase 1 DESIGN.md:112](../phase1/DESIGN.md#L112) | (b) 照合可能な OS までルート下限を引き上げると既存利用側に影響する。(c) 旧 OS で監査済み逐次本体を許可すると Task の同一性を証明できない。 |
| U3.5 仮想時間 | 2026-12-08 | **(a)** 次の期限まで進め、到達済みの待機を1件ずつ解除する。進行と解除は別の手。 [CONCEPT.md §9](../../CONCEPT.md#9-deterministic-simulation-key-differentiator) | (b) 任意の刻みと汎用 `Clock` は既存 API に接続しやすいが、探索空間、丸め、隔離・再生契約が増える。 |
| U3.6 Concurrency の制御 | 2026-12-08 | **(a)** 協力的 Effect、実 Task の同一性照合、MainActor の予約と通知で制御する。 [CONCEPT.md:118–119](../../CONCEPT.md#L118-L119) · [CONCEPT.md:295–303](../../CONCEPT.md#L295-L303) | (b) 子 Task の登録・join を追跡する方式は導入側の移行とランタイムの状態管理が増える。(c) プロセスの executor 切り替えは他テストに干渉し、停止や結果消費の証明も別途必要。 |
| U3.7 照合と保存 | 2026-12-08 | **(a)** 版付き・鍵付きトークンを、明示許可があるときに保存する。§4.2 の候補を U3.10 (a) のベクトルと T13 で検証し、結果を記録して正規化・秘匿・アルゴリズムを確定する。 | (b) 正規化した生入力の保存は再生しやすいが、個人データや秘密が残り、秘匿すると再生できなくなる。 |
| U3.8 観測予算 | 2026-12-08 | **(a)** 現行の実時間予算と固定診断の即時停止。T14 と縮小候補を計測した後に通知回数の上限が要るか見直す。 [CONCEPT.md:489](../../CONCEPT.md#L489) · [Phase 1 DESIGN.md §6.3](../phase1/DESIGN.md#L855) | (b) 通知回数の上限を併用しても、通知が来ない停止には実時間の予算が必要。 |
| U3.9 並行待機の保証範囲 | 2026-12-08 | **(b)** Effect の同期登録で起動前の宣言を必須にする。並行本体は起動前に拒否し、影響する手の snapshot と仕様評価は0回。未宣言・宣言違反は協力契約外の負例。 [CONCEPT.md:408](../../CONCEPT.md#L408) · [quiescence.md:75–79](../phase0/quiescence.md#L75-L79) | (a) 計測点での拒否だけに限ると移行は容易だが、親が停止してから子が計測点に来るまでに評価が走り得る。CONCEPT:408 の改訂が必要になる。 |
| U3.10 照合を確定する検証 | 2026-12-08 | **(a)** 代表入力の検証ベクトルを承認基準にする。Phase 1 §11.2 を改訂し、§4.2 / T13 で同値・相違、別プロセス再生と秘匿を検証する。 [Phase 1 DESIGN.md:1115](../phase1/DESIGN.md#L1115) | (b) 旧条件を維持して実運用データで検証すれば実サービス固有の入力規約も確認できるが、データを確保するまで SIM4b、SIM5 の Plain Swift 受け入れ、後続 SIM6 の完了を待つことになる。 |

## 8. リスクと未検証事項

| リスク | 未検証の範囲と確認方法 |
| --- | --- |
| 観測の前提 | 必須の事前宣言に従う登録経路では、並行本体の起動を拒否し、影響する境界の評価を0回とする。未宣言・宣言違反は契約外。親の停止が先に観測されると早すぎる違反判定が確定し、並行待機を検出できないまま縮小・保存に進み得る。T07 と T14 はこの限界を負例で扱う。直接 I/O や同期 reducer による MainActor 占有も強制停止の対象外。 [quiescence.md:75–79](../phase0/quiescence.md#L75-L79) |
| 通知・取消・配送の競合 | S02 は2待機の1件ずつの解除。起動待ち、取消との競合、内部 Action が後続 Effect を登録するときの未消費区間、拒否後の一度限りの解放は未検証。T02、T05、T08、T09、T14 で順序とゲートを確認する。 [Phase 0 SUMMARY.md:56–64](../phase0/SUMMARY.md#L56-L64) |
| 終了後の隔離診断 | `tearDown` 後に閉じた依存が呼ばれた場合、探索の返却前なら診断で次の試行・縮小候補を止める。すでに始まった分の `tearDown` は続ける。探索が結果を返した後の呼び出しや、制御依存に一度も到達しない Task からの隔離違反は結果に反映できない。T14 で開始前・開始後・返却後を区別する。 [CONCEPT.md:112–114](../../CONCEPT.md#L112-L114) |
| 具象再生と機密 | S03 で確認した範囲は合成検索入力の一部。§4.2 の代表入力ベクトル一式、別プロセスの再生、出力の秘匿は未検証で、SIM4b の T13 で確定する。採用するベクトルは fixture の意味論を検査する。各利用先固有の同値規則は、利用先のプロファイルで確認する。T04 と T12–T13 でプロファイルずれ、鍵変更、カタログ版、Action や選択列からの値の復元を検査する。 [vertical-slice-review.md:37–44](../phase0/vertical-slice-review.md#L37-L44) · [DocumentWriter.swift:48–81](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L48-L81) |
| 縮小と探索の打ち切り | 要求添字・タイマー添字は手を削ると意味が変わり得る。Phase 0 の200 seed 中21 seed は4手より長い局所最小に止まった。Phase 3 の検出率、最短到達率・時間は未測定。T10–T11 の結果に基づき初期予算とパスを決める。 [vertical-slice-review.md:46–62](../phase0/vertical-slice-review.md#L46-L62) · [Phase 1 DESIGN.md:548–577](../phase1/DESIGN.md#L548-L577) |
| TCA とプラットフォーム | TCA の Task 起動順やネイティブ Store の配送と厳密観測を結び付ける実装、最低 OS・Simulator での実行、Linux の Simulation、並列反復・TSan は未検証。今回の個別スパイクは §5.3 の macOS 上の範囲に限る。T01、T14 と後続の SIM6 / T15 で確認する。 [Phase 2 DESIGN.md §8](../phase2/DESIGN.md#8-リスクと未検証事項) · [PR-TCA3.md:233–240](../phase2/cards/PR-TCA3.md#L233-L240) |
