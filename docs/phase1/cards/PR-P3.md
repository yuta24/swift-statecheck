# PR-P3 — Phase 3 の接続プローブ（Simulation の SPI）

- 作成　Codex（Task C14、2026-12-05）
- 想定実装者　Codex か Claude Sonnet
- 推奨レビュー担当　実装者と別のモデル
- 規模　M
- 根拠　DESIGN §2.2、§6.1–6.2、§9.1–9.2、§10 D1・D4、§11.2。Phase 1 監査の「§11.2 Phase 1 の足場と先行実証」、Phase 0 の `docs/phase0/quiescence.md` と `Spikes/Quiescence/Sources/Quiescence/SimulationRuntime.swift`。公開 API の比較は `docs/phase1/PR-0-review.md` の手順を使う。

## 1. 目的と依存

PR-6 と PR-8a・PR-8b が入った Core を使う。既存の非 product ターゲット `StateCheckSimulationProbe` が Core を `@_spi(SimulationProbe) import StateCheckCore` で読み、イベントの列挙・適用能力を実装する。Core の SPI オーバーロードで「外部 Action で完了候補を作る → 完了イベントを適用する」を探索し、得られた型付きメモリ内トレースを新しいインスタンスで再生する。

Task の同一性比較の利用条件を Simulation に閉じ込め、Core と Testing の配置先を macOS 14 / iOS 17、ほかの下限も現行のまま保つ。通常の import で見える API の比較と、従来の Action 専用の再生経路の検証を行う。Phase 2 や TCA の依存はない。

## 2. 所有ファイル

| ファイル | 既存の担当（DESIGN §9.1） | PR-P3 の変更 |
| --- | --- | --- |
| `Sources/StateCheckCore/Simulation/SimulationProbeSPI.swift` | — | 新規。能力・イベント・SPI オーバーロード・内部の入力検証 |
| `Sources/StateCheckCore/Trace/Trace.swift` | PR-8 | §3.1 のイベントの格納と種別。既存の Action 初期化子に `nil` の初期化だけ足す |
| `Sources/StateCheckCore/Specification/Specification.swift` | PR-2 | `Transition` に SPI のイベントを持たせる。内部初期化子に既定値付きの引数を追加 |
| `Sources/StateCheckCore/Internal/Boundaries.swift` | PR-0 | 内部の `TrialPlan.Input` に §3.2 の 2 ケースを足す |
| `Sources/StateCheckCore/Exploration/TrialRunner.swift` | PR-6 | 内部の入力処理とチェックポイントを §3.2 の範囲で再利用する |
| `Sources/StateCheckSimulationProbe/SimulationProbe.swift` | PR-P3 | 予約スタブに §3.3 の fixture を実装 |
| `Sources/StateCheckSimulationProbe/TaskIdentity.swift` | PR-P3 | 新規。§3.3 の Task 照合 |
| `Tests/StateCheckSimulationProbeTests/SimulationProbeTests.swift` | — | 新規。§5 のテスト |
| `Package.swift` | PR-0 | `.testTarget(name: "StateCheckSimulationProbeTests", dependencies: ["StateCheckSimulationProbe", "StateCheckCore"])` の追加だけ |
| `docs/phase1/connection-probes-P3.md` | — | 新規。§4.3 の PR-P3 の節だけを書く |

PR-0〜PR-12 はすべてコミット済み。PR-P3 はそれらを含む `main` を基点に上表の変更を取り込むため、既存担当との取り込み順の調整は不要。接続で追加した箇所を PR の説明に書く。オーバーロードは新規ファイルに置く。

編集範囲は上表のとおり。マニフェストの products、最低 OS、依存パッケージ、既存ターゲットの依存を保つ。共有の `docs/phase1/connection-probes.md` は PR-P2 が作成し、オーケストレーターが §4.3 の PR-P3 の節を統合する。

## 3. コードと試行の流れ

### 3.1 Core が所有する候補 API

`SimulationProbeSPI.swift` の宣言。プロトコルの `State` と `Action` は `TestSystem` の associated type を使う。列挙は MainActor の同期呼び出しで、観測後に得られる候補を優先順に返す。fixture では高々 1 件。

```swift
@_spi(SimulationProbe)
public enum SimulationProbeEvent: Sendable, Hashable {
    case complete(requestID: Int, input: Int)
}

@_spi(SimulationProbe)
@MainActor
public protocol SimulationEventSystem<State, Action>: TestSystem {
    func availableSimulationEvents() -> [SimulationProbeEvent]
    func applySimulationEvent(_ event: SimulationProbeEvent) async throws
}

@_spi(SimulationProbe)
public struct SimulationProbeExploration<State, Action> {
    public let verdict: Verdict
    public let trace: Trace<Action>
    public let lastObservedState: State?
}
```

`TraceStepKind` に次を足す。生の文字列は SPI の実験用。

```swift
@_spi(SimulationProbe)
public static let simulationCompletion = Self(rawValue: "simulationProbe.complete")
```

`TraceStep<Action>` に次を足す。既存の `init(action:kindName:)` の中では `self.simulationEvent = nil` を設定する。

```swift
@_spi(SimulationProbe)
public private(set) var simulationEvent: SimulationProbeEvent?

@_spi(SimulationProbe)
public init(simulationEvent: SimulationProbeEvent) {
    self.kind = .simulationCompletion
    self.action = nil
    self.kindName = nil
    self.simulationEvent = simulationEvent
}
```

`TraceStep` の Action 用・イベント用の初期化子は、それぞれ一方の payload だけを設定する。§5 の不正入力は、Action 用のステップの `kind` だけを変更し、完了イベントに必須の payload が欠けた場合の factory 前の拒否を確かめる。両方の payload を設定できる追加の初期化子は用意しない。

`Transition<State, Action>` に `@_spi(SimulationProbe) public let simulationEvent: SimulationProbeEvent?` を足し、内部初期化子の末尾に `simulationEvent: SimulationProbeEvent? = nil` を足して代入する。Action 専用の契約には従来どおりイベントで `notApplicable` が入る。一般形 `Contract(_:transition:)` は SPI を import した利用側から、イベントの ID・入力・前後状態を独立に照合できる。

### 3.2 Core のオーバーロードと内部経路

```swift
@_spi(SimulationProbe)
@MainActor
public func explore<System: SimulationEventSystem>(
    _ specification: Specification<System.State, System.Action>,
    simulationActions: [System.Action],
    maxSteps: Int,
    observationBudget: ObservationBudget = .default,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> SimulationProbeExploration<System.State, System.Action>
```

```swift
@_spi(SimulationProbe)
@MainActor
public func replay<System: SimulationEventSystem>(
    simulationTrace: Trace<System.Action>,
    specification: Specification<System.State, System.Action>,
    observationBudget: ObservationBudget = .default,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action>
```

実装は次のとおり。

1. `TrialPlan<State, Action>.Input` に `.simulationExplore(actions: [Action])` と `.simulationReplay(Trace<Action>)` を足す。既存の `.generated` / `.trace` は維持する。新しいケースの処理に入ったときだけ `system` を `any SimulationEventSystem<State, Action>` にキャストする。SPI の入口が適合を要求するため、このキャストが失敗する場合は内部の配線の誤り。
2. 探索は `maxSteps < 0` を `.invalidMaxSteps(maxSteps)` で拒否し、仕様と予算は `validateReplayConfiguration(specification:actions:nil,observationBudget:)` で検査する。初期境界を観測した後、手数上限まで「列挙した最初のイベント、なければ入力配列の次の Action」を一手ずつ適用する。どちらもなければ終了。各ステップの後で観測する。イベント列挙は、初期観測または直前のステップの観測が成功した場合だけ行う。Core の `runTrial` を `clock: .continuous()`、`deadline: nil` の plan で 1 回呼び、`verdict`・`steps`・`lastObservedState` を結果に写す。結果の `trace.expectation` は `nil`。
3. 再生は同じ構成検査を行う。factory を呼ぶ前に `simulationTrace.steps` を先頭から検査する。`.action` には Action があり、イベントがないこと。`.simulationCompletion` には Action がなく、`simulationEvent` があり、`kindName == nil` であること。既知の種別と中身の不整合は `.malformedDocument`、その他の種別は `.unknownStepKind`。最初の不整合の 0 始まりの位置を付けて `invalidReplayResult` を返す。検査後は `runReplay(input: .simulationReplay(simulationTrace), …)` をそのまま使い、期待値・手数の扱いを共有する。再生中の完了イベントは、列挙中の候補と ID・入力の両方が一致するときだけ適用する。不一致なら内部で `InvalidTraceReason.Code(rawValue: "probe.eventMismatch")` とその位置を返し、そのステップを適用済みに数えない。**照合は C2 の中断確認の後、ステップを `steps` に追加する前に行い**、取り消し済みの試行では `.incomplete(.cancelled)` を優先する。不一致ならステップを追加せずに `invalidTrace` を返すので、`sentStepCount` はそれまでに送信・適用したステップ数になる（§5 の `replayRejectsAMismatchedCompletion` の `sentStepCount == 1` はこの順を前提にする。P2-P3-cards-review.md「修正の確認」の新しい問題 1）。
4. 両ケースで Action は `TestSystem.send`、イベントは `applySimulationEvent` に渡す。既存の `TrialExecution.send` の共通部分を、処理を引数に取る内部ヘルパーとして再利用する。C2 の中断確認、ステップの追加、送信または適用、観測の順を保つ。イベントのステップも `steps` に積むので、SPI の経路では `ReplayResult.sentStepCount` は「`send` を呼んだ、または `applySimulationEvent` を呼んだステップ数」になる。`Results.swift` の公開コメント（「Steps whose `send` was called」）は Action 専用の経路の説明として変えず、この読み替えを connection-probes-P3.md に記録する（同 新しい問題 2）。厳密・寛容の選択列の確定と生成の coverage は従来の Action 経路だけが行う。観測時に `steps.last?.simulationEvent` を `Transition` に渡す。待機 → 同期再判定 → 同期 snapshot と仕様評価、試行後の `tearDown` は共通の処理に任せる。イベント適用の例外はプローブ内では既存の `.send` フェーズで扱う。

`TraceStep.action` は既存の型とシグネチャを維持する。従来の `replay(_:specification:…)` にイベントを渡すと `.unknownStepKind` になる。新しい経路はこのプローブのメモリ内トレースに限る。選択列の記録・縮小・JSON イベントの形式を Phase 3 の仕様として定める必要はない。

Phase 1 で v1 JSON に書き出すのは Action 専用のトレースに限る。`DocumentWriter` は現行実装を使い、イベントのステップを含むトレースを書き出した場合は v1 の読み手が `unknownStepKind` で拒否する。

### 3.3 別ターゲットの fixture と Task 照合

`SimulationProbe.swift` の先頭は `@_spi(SimulationProbe) import StateCheckCore`。Core の `@testable import`、Core 側に fixture を置く方法、TCA や Foundation の追加は不要。

```swift
@_spi(SimulationProbe) import StateCheckCore

@MainActor
final class ProbeSystem: SimulationEventSystem {
    enum Action: Equatable, Sendable {
        case start(input: Int)
    }

    struct State: Equatable, Sendable {
        var pendingInput: Int?
        var completedInput: Int?
    }

    enum ProbeError: Error {
        case wrongEvent
    }

    private var state = State()
    private(set) var appliedEvents: [SimulationProbeEvent] = []
    private(set) var tearDownCount = 0

    func send(_ action: Action) async throws {
        switch action {
        case .start(let input):
            state.pendingInput = input
        }
    }

    func availableSimulationEvents() -> [SimulationProbeEvent] {
        guard let input = state.pendingInput else { return [] }
        return [.complete(requestID: 1, input: input)]
    }

    func applySimulationEvent(_ event: SimulationProbeEvent) async throws {
        guard availableSimulationEvents() == [event] else { throw ProbeError.wrongEvent }
        switch event {
        case .complete(_, let input):
            state.pendingInput = nil
            state.completedInput = input
        }
        appliedEvents.append(event)
    }

    func currentBoundary() -> BoundaryResult {
        state.pendingInput == nil ? .quiescent : .parkedOnControlledWaits
    }

    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        currentBoundary()
    }

    func snapshot() -> State {
        state
    }

    func tearDown(_ end: TrialEnd) async -> IsolationReport {
        state.pendingInput = nil
        tearDownCount += 1
        return .isolated
    }
}
```

fixture は各試行で新しく作り、1 試行につき `.start(input: 7)` を 1 回使う。テストから fixture を読むときだけ `@testable import StateCheckSimulationProbe` を使う。テストの Core import は `@_spi(SimulationProbe) import StateCheckCore`。

`TaskIdentity.swift` を同じターゲットに置く。Phase 0 の VerticalSlice の `SimulationRuntime.start` と同様に、非同期版の `withUnsafeCurrentTask` で所有 Task を借りる。借用が有効な間に別の非同期関数を呼び、その中から現在の Task を同期版で取得する照合クロージャを呼ぶ。`UnsafeCurrentTask` の寿命は各 API のクロージャ内に限る。

```swift
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
@MainActor
public func currentTaskMatchesItself() async -> Bool {
    await withUnsafeCurrentTask { owner in
        guard let owner else { return false }
        return await checkTaskIdentity {
            withUnsafeCurrentTask { $0 == owner }
        }
    }
}

@MainActor
private func checkTaskIdentity(_ matchesOwner: @MainActor () -> Bool) async -> Bool {
    await Task.yield()
    return matchesOwner()
}
```

利用条件はこの関数、または実測で必要になった Task 照合を呼ぶ関数だけに付ける。イベントの型、能力、オーバーロード、fixture は通常の macOS 14 向けのコードから呼べる。新しい SDK で macOS 14 向けにコンパイルする検証と、ホスト OS で関数を実行する検証の結果を別々に記録する。

## 4. 決めたことと記録

### 4.1 カードでの決定

| # | 決定 | 理由 |
| --- | --- | --- |
| D-P3-1 | イベント・能力・入口は Core の `@_spi(SimulationProbe)`。ターゲットは非 product のまま | DESIGN §6.1 の所有境界と、外部モジュールから適合できることを確認する |
| D-P3-2 | メモリ内の完了イベントに必須の `requestID` と型付き `input` を持たせ、`TraceStep` と `Transition` で検査する | トレースの再生と独立したオラクルのため。整数はこの fixture の値 |
| D-P3-3 | SPI 探索は 1 試行・上限付き・候補一件の順を実証し、再生と観測は既存ランナーを使う | 実際の観測まで接続し、乱択・縮小・ワイヤ形式の仕様決定は Phase 3 に残す |
| D-P3-4 | 非同期版 `withUnsafeCurrentTask` による所有 Task の照合を Simulation に置き、全プラットフォームの利用条件を D1 のとおり付ける | Core の最低 OS から型付きイベントの経路を使える。§6.1 で非同期 API 自体の利用条件を確認する |
| D-P3-5 | 公開 API は基点のコミットとの通常のシンボルグラフ差分 0 と、SPI を含むグラフの陽性対照で確かめる | シンボルの追加・削除、シグネチャ、可用性、関係の差分を取り、抽出漏れを検出する |
| D-P3-6 | 通常の `replay` にイベントを渡すテストを入れ、SPI 再生内の不一致だけに実験用理由 `probe.eventMismatch` を使う | 既存の v1 読み手と理由コードを保ちながら、照合箇所を実証する |

### 4.2 実装者が調べること

| # | 確認対象 | 記録する内容 |
| --- | --- | --- |
| I1 | 別ターゲットでの SPI の適合と `TraceStep` / `Transition` の利用 | Swift 6 で通った宣言、試して失敗した形と診断、最小の修正点。候補がカードと違った場合は最終シグネチャを残す |
| I2 | Task 照合の利用条件 | 配置先 triple、SDK、呼び出し側のガード有無と関数の注釈を外した対照の終了コード・診断、Task 同一性テストを実行した OS |
| I3 | 公開 API、product 境界 | 基点 SHA、抽出コマンド、モジュール別のシンボル・関係件数と差分、SPI 陽性対照、`dump-package` の products と platforms |
| I4 | Phase 3 に持ち越す仕様 | §11.2 の各項目を §4.3 に対応付け、fixture と本番の違い、未検証の条件、追加の所有変更が必要ならその箇所を記録 |

### 4.3 `docs/phase1/connection-probes-P3.md` の形式

PR-P3 は次の節だけを別ファイルに書く。PR-P2 が共有の `docs/phase1/connection-probes.md` を作り、両 PR の結果がそろったら、オーケストレーターが共有ファイルの PR-P3 の仮置きをこの節で差し替える。

```markdown
## PR-P3（Phase 3: Simulation の SPI）

### 環境と実行したコマンド

OS・Xcode・Swift・SDK・基点 SHA、各コマンドの終了コード、テスト件数。

### §11.2 との照合

| §11.2 の項目 | 状態（確かめた／一部／残った） | 根拠（テスト名、ファイル:行、診断） | Phase 3 に残すこと |
| --- | --- | --- | --- |
| 途中の境界の扱い | 一部 | 探索テストで fixture の保留から `.parkedOnControlledWaits` を通知し、完了イベントまでの配線を確認 | 多重待機や子 Task を含む実 Task の停止の証明 |

### 調査（I1〜I4）

| # | 手順・根拠 | 実測結果 |
| --- | --- | --- |

### Phase 3 への申し送り
```

§11.2 の箇条書き順に 8 行。候補 SPI の昇格、必須フィールド、入力照合は、候補の往復・整数の照合までを「一部」とする。入力の秘匿・正規化・ダイジェストは実データで検討する。「途中の境界の扱い」は上の例に沿って fixture と実 Task の確認範囲を示す。同時刻の解除順、拒否した待機の協力契約、正式な観測不能コードは「残った」。Task 照合 API の可用性分離は成功した検証の範囲を書く。D1 の最低 OS 実機での実行は別項目として記す。

## 5. テスト

`SimulationProbeTests` は `@MainActor` の Swift Testing スイート。一般形の `Contract` は Action で `.notApplicable` を返す。イベントでは `action == nil`、ID が 1、型付き入力が `before.pendingInput` と `after.completedInput` に一致、`after.pendingInput == nil` を確認する。Action 専用のパターン形 `Contract` も置き、イベント時に評価されないことを coverage の `notApplicable` で確かめる。

| テスト名 | 入力と期待値 |
| --- | --- |
| `explorationEnumeratesAndAppliesTypedCompletion` | `simulationActions: [.start(input: 7)], maxSteps: 2`。結果は `.passed`、順序は `.action` → `.simulationCompletion`。Action とイベントの payload は相互に排他的。イベントは `.complete(requestID: 1, input: 7)`、最後の状態は `pendingInput == nil` / `completedInput == 7`。fixture の `appliedEvents` に同じイベントが 1 件あり、`tearDownCount == 1`。保留から `.parkedOnControlledWaits` を返す fixture で観測境界の配線を確かめる |
| `replayAppliesTheRecordedCompletion` | 上の探索結果を新しいシステムで SPI 再生。`.passed`、`inputStepCount`・`sentStepCount`・`observedStepCount` が各 2。fixture のイベント適用は 1 回で、結果のイベント・状態が一致する。仕様評価の回数はこの再生の `coverage.specifications` で確認し、Action 専用契約の `notApplicable == 1`、イベント用契約の `satisfied == 1` と `notApplicable == 1` を要求する |
| `replayRejectsAMismatchedCompletion` | 2 手目を別の ID または別の入力で置き換える。両ケースで `invalidTrace` のコード `probe.eventMismatch`、`stepIndex == 1`、`sentStepCount == 1`、`observedStepCount == 1`、イベントの適用は 0 回、`tearDown` は 1 回 |
| `replayPrioritizesCancellationOverAMismatchedCompletion` | Action の観測中に仕様評価から試行を取り消し、次の完了イベントを候補と不一致にする。`.incomplete(.cancelled)`、送信・観測各 1 手、イベントの適用は 0 回、`tearDown` は 1 回 |
| `replayNormalizesActionKindName` | `kindName` 付きの Action ステップと完了イベントを SPI 再生。既存の `.trace` 経路と同様、結果の Action ステップの `kindName` は `nil` |
| `replayRejectsAMalformedCompletionBeforeFactory` | `TraceStep(action:)` の `kind` だけを `.simulationCompletion` にしたものを入力。理由は `.malformedDocument`、位置 0、factory は呼ばない |
| `replayRejectsANamedCompletionBeforeFactory` | 2 手目の完了イベントの `kindName` を非 `nil` にする。理由は `.malformedDocument`、位置 1、factory は呼ばない |
| `replayRejectsAnUnknownKindBeforeFactory` | 2 手目の `kind` を未知の種別にする。理由は `.unknownStepKind`、位置 1、factory は呼ばない |
| `actionOnlyReplayStillRejectsAnEvent` | 型付きイベントを含むトレースを、`simulationTrace:` のない既存のオーバーロードへ渡す。`invalidTrace`、コード `.unknownStepKind`、位置 1、factory は呼ばない |
| `taskIdentityMatchesInAnAsyncTask` | 非同期のテスト内で全対象 OS の `if #available` を使い、利用可能なホストで `await currentTaskMatchesItself()` が `true` を返すことを確認。条件を通った OS を I2 に記録する |

`InvalidTraceReason` の内部初期化子をテストで呼ぶ必要はない。`case .invalidTrace(let reason)` から公開の `code` と `stepIndex` を読む。

## 6. 完了条件と検証コマンド

ルートで実行。基点は着手直前の、PR-0〜PR-12 を含む `main` のコミット。比較は同じ Xcode / Swift / SDK と同じ配置先で行う。作業中の変更を含まない基点のソースを一時領域に出す。

```sh
xcrun swift --version
xcodebuild -version
sw_vers
xcrun --sdk macosx --show-sdk-version

PROBE_CHECK="$(mktemp -d "${TMPDIR:-/tmp}/statecheck-p3.XXXXXX")"
PROBE_BASE="$(git rev-parse HEAD)"  # 着手前に取得し、以降はこの SHA を使う
mkdir "$PROBE_CHECK/base"
git archive "$PROBE_BASE" | tar -x -C "$PROBE_CHECK/base"

xcrun swift package dump-package > "$PROBE_CHECK/package.json"
xcrun swift build --scratch-path "$PROBE_CHECK/build" --target StateCheckCore -v > "$PROBE_CHECK/core.log" 2>&1
xcrun swift build --scratch-path "$PROBE_CHECK/build" --target StateCheckSimulationProbe -v > "$PROBE_CHECK/probe.log" 2>&1
xcrun swift test --scratch-path "$PROBE_CHECK/build" --filter SimulationProbeTests
xcrun swift test --scratch-path "$PROBE_CHECK/build" --filter TraceTests
xcrun swift test --scratch-path "$PROBE_CHECK/build"
```

両ビルドのログで Swift の `-target …-apple-macosx14.0` を確認し、実際の triple を記録する。`dump-package` の products が `StateCheckCore` と `StateCheckTesting`、platforms が基点と同じことを確認する。Swift 6 で所有コードの警告 0、フィルター付きと全テストが合格。

### 6.1 可用性の陽性・陰性対照

新しい macOS SDK を使う。上のログで確認した macOS 14 の triple と、同じアーキテクチャの macOS 15 の triple を使う。以下は arm64 の場合。最初の対照は関数自身の注釈を除いた一時コピーを検査し、非同期 API の利用条件を確かめる。続く対照はビルド済みモジュールを import して、利用側のガードの有無を検査する。陰性対照は指定した診断で失敗すること。

```sh
PROBE_SDK="$(xcrun --sdk macosx --show-sdk-path)"
sed '/^@available(/d' Sources/StateCheckSimulationProbe/TaskIdentity.swift \
  > "$PROBE_CHECK/task-unannotated.swift"

# macOS 14: 非同期版 withUnsafeCurrentTask 自体が macOS 15 以降と診断されること
xcrun swiftc -typecheck -swift-version 6 -warnings-as-errors -target arm64-apple-macosx14.0 \
  -sdk "$PROBE_SDK" "$PROBE_CHECK/task-unannotated.swift"

# macOS 15: 同じ注釈なしの実装が成功すること
xcrun swiftc -typecheck -swift-version 6 -warnings-as-errors -target arm64-apple-macosx15.0 \
  -sdk "$PROBE_SDK" "$PROBE_CHECK/task-unannotated.swift"

PROBE_BIN="$(xcrun swift build --scratch-path "$PROBE_CHECK/build" --show-bin-path)"
PROBE_MODULES="$PROBE_BIN"
if [ -d "$PROBE_BIN/Modules" ]; then
  PROBE_MODULES="$PROBE_BIN/Modules"
fi
cat > "$PROBE_CHECK/task-availability.swift" <<'SWIFT'
import StateCheckSimulationProbe

@MainActor
func check() async -> Bool {
    await currentTaskMatchesItself()
}
SWIFT

# macOS 14: 失敗し、currentTaskMatchesItself が macOS 15 以降だという診断が出ること
xcrun swiftc -typecheck -swift-version 6 -warnings-as-errors -target arm64-apple-macosx14.0 \
  -sdk "$PROBE_SDK" -I "$PROBE_MODULES" "$PROBE_CHECK/task-availability.swift"

# macOS 15: 同じコードが成功すること
xcrun swiftc -typecheck -swift-version 6 -warnings-as-errors -target arm64-apple-macosx15.0 \
  -sdk "$PROBE_SDK" -I "$PROBE_MODULES" "$PROBE_CHECK/task-availability.swift"

cat > "$PROBE_CHECK/task-guarded.swift" <<'SWIFT'
import StateCheckSimulationProbe

@MainActor
func check() async -> Bool? {
    if #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) {
        return await currentTaskMatchesItself()
    }
    return nil
}
SWIFT

# macOS 14: ガード付きなら成功すること
xcrun swiftc -typecheck -swift-version 6 -warnings-as-errors -target arm64-apple-macosx14.0 \
  -sdk "$PROBE_SDK" -I "$PROBE_MODULES" "$PROBE_CHECK/task-guarded.swift"
```

Core の SPI 経路まで含むプローブとテストが macOS 14 を配置先としてビルドされることもログで確認する。実際の macOS 14 実機での実行は、このコンパイルの結果とは別に扱う。

### 6.2 通常の公開 API 差分 0

```sh
xcrun swift package --package-path "$PROBE_CHECK/base" --scratch-path "$PROBE_CHECK/api-before" \
  dump-symbol-graph --minimum-access-level public
xcrun swift package --scratch-path "$PROBE_CHECK/api-after" \
  dump-symbol-graph --minimum-access-level public
xcrun swift package --scratch-path "$PROBE_CHECK/api-spi" \
  dump-symbol-graph --minimum-access-level public --include-spi-symbols
```

抽出コマンドが表示した出力先のディレクトリを順に下の 3 引数に渡す。通常のグラフでは Core・Testing の全公開シンボル（宣言断片・アクセス・可用性・型の制約・正確な識別子）と関係を比較する。ドキュメントとソース位置だけは取り除く。配列の最上位の順番と JSON のキー順は比較から外す。SPI グラフになると、同じ Core に候補の関数と型が現れることも確かめる。

```sh
python3 - "$PUBLIC_BEFORE_DIR" "$PUBLIC_AFTER_DIR" "$WITH_SPI_DIR" <<'PY'
import difflib
import json
from pathlib import Path
import sys

def canonical(item):
    return json.dumps(item, sort_keys=True, ensure_ascii=False)

def read_graphs(directory, module):
    base = Path(directory)
    primary = base / f"{module}.symbols.json"
    if not primary.is_file():
        raise SystemExit(f"missing graph: {primary}")
    result = {}
    for path in sorted([primary, *base.glob(f"{module}@*.symbols.json")]):
        graph = json.loads(path.read_text())
        symbols = [
            {key: value for key, value in symbol.items() if key not in {"location", "docComment"}}
            for symbol in graph["symbols"]
        ]
        result[path.name] = {
            "symbols": sorted(map(canonical, symbols)),
            "relationships": sorted(map(canonical, graph["relationships"])),
        }
    if not result[primary.name]["symbols"]:
        raise SystemExit(f"empty graph: {primary}")
    return result

def counts(graphs):
    return tuple(sum(len(graph[key]) for graph in graphs.values())
                 for key in ("symbols", "relationships"))

def lines(graphs):
    for file, graph in graphs.items():
        for kind, entries in graph.items():
            yield f"{file} {kind}\n"
            for entry in entries:
                yield entry + "\n"

before, after, spi = sys.argv[1:]
failed = False
for module in ("StateCheckCore", "StateCheckTesting"):
    old = read_graphs(before, module)
    new = read_graphs(after, module)
    print(f"{module}: {counts(old)} -> {counts(new)} (symbols, relationships)")
    if old != new:
        print("".join(difflib.unified_diff(list(lines(old)), list(lines(new)),
                                          fromfile="before", tofile="after")))
        failed = True

def paths(graphs):
    return {tuple(json.loads(item)["pathComponents"])
            for graph in graphs.values() for item in graph["symbols"]}

expected = {("SimulationEventSystem",), ("SimulationProbeEvent",),
            ("SimulationProbeExploration",),
            ("TraceStep", "simulationEvent"), ("TraceStep", "init(simulationEvent:)"),
            ("Transition", "simulationEvent"),
            ("TraceStepKind", "simulationCompletion")}
public = paths(read_graphs(after, "StateCheckCore"))
with_spi = paths(read_graphs(spi, "StateCheckCore"))
spi_entries = {path for path in with_spi if path[0].startswith((
    "explore(_:simulationActions:", "replay(simulationTrace:"))}
if (expected & public or not expected <= with_spi or len(spi_entries) != 2
        or spi_entries & public):
    raise SystemExit("SPI control failed (check the pathComponents emitted by this toolchain)")
print("SPI control:", sorted(expected | spi_entries))
raise SystemExit(int(failed))
PY
```

ツールチェーンが SPI の `pathComponents` を別の表示形式で出した場合は、該当する宣言断片と正確な識別子を読んでから陽性対照の探索だけを調整し、変更点を I3 に書く。比較結果は差分 0 とする。並行作業で無関係な公開 API 差分が出たら、先に共通の基点をそろえて再検証する。

## 7. 実装者への注意

- 多重待機・実際の Effect・仮想時間・子 Task・長寿命 Effect は Phase 3 の対象。fixture の保留を `.parkedOnControlledWaits` に写すことと、実際の Task の停止を証明することは区別する。
- SPI 候補がコンパイルできない場合は、アクセス制御、制約付き existential、Swift 6 の隔離のどこが原因かを最小のコードで確認し、I1 に残す。安定 API を広げる必要が出たら設計判断として相談する。
- サンドボックス中の SwiftPM のエラーには DESIGN §3.0 の `--disable-sandbox`、書き込み可能な `--scratch-path` / `--cache-path` / `--config-path` / `--security-path` と `CLANG_MODULE_CACHE_PATH` を使い、実際のコマンドを記録する。
- ルートの検証は外部依存の解決を必要としない。作ったログや比較用スクリプトは一時領域に置く。`git commit` しない。

## 8. オーケストレーターへの質問

実装の結果、候補 SPI を通すために既存の公開宣言や v1 のワイヤに変更が必要と分かった場合は、得られた診断と代替案を持ち帰る。候補 SPI の昇格と照合材料の秘匿・正規化は Phase 3 の判断として残す。
