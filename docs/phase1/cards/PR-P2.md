# PR-P2 — Phase 2 の接続プローブ（TCA `Store`）

- 作成　Codex（Task C14、2026-12-05）
- 想定実装者　Codex か Claude Sonnet（TCA のビルドの失敗を自分で調べられるモデル）
- 推奨レビュー担当　実装者と別のモデル
- 推定規模　ソース 約 250 行、テスト 約 250 行、文書 約 80 行。M
- 根拠　DESIGN.md §1.1 S12、§6.1–6.2、§9.1（所有表の最後の行）、§9.2 の PR-P2、§10 の D1・D4・D7・D8、§10.1 の U2、§11.1。`docs/phase0/tca.md`（§2.3、§4、§5）、`docs/phase0/tca-tasklocal.md`、`docs/phase0/package-traits.md`、`Spikes/TCAAdapter/Package.resolved`。監査 `docs/phase1/phase1-audit.md` の「§11.1 Phase 1 の先行実証（PR-P2）」の行

## 1. 目的と依存

別パッケージ `Spikes/Phase2StoreProbe/` で、TCA の `Store` と `@ObservableState` を使う小さな Feature を Core の `TestSystem` に適合させ、次の 2 つで `explore` が動くことを確かめる。

1. Effect を返さない Action（`.none`）。
2. 開始と終了をアダプターで追える **1 つの** Effect（協力的な `.run`。アダプターの補助 `Effect.tracked` で作る）。

確かめた項目と残った項目を、DESIGN §11.1 の受け入れ条件に照らして `docs/phase1/connection-probes.md` の PR-P2 の節に書く。

これは Phase 2 のアダプター本体ではない。対応する Effect を「アダプターの補助で作った協力的な `.run`」に限り、汎用の Effect の追跡（マーカーと待機件数の近似。tca.md §2.3 の 6、tca-tasklocal.md）は **使わない**（§11.1 の 2 項目め）。

- 依存は PR-6（`explore` と `TestSystem` の観測境界）。
- ルートの `Package.swift` の product・target・dependencies に入れない。ルートの `xcrun swift test` の対象にもならない。
- **依存解決にはネットワーク接続が必要。** TCA とその推移的な依存（swift-syntax など）を GitHub から取得する。キャッシュが十分ならオフラインで解決できることもある。解決できない場合は失敗の出力を §4.3 に残し、依存解決・実行の確認は未実施とする（§7 の注意 1）。

## 2. 所有ファイル

次のファイルを新規に作る。

| ファイル | 内容 |
| --- | --- |
| `Spikes/Phase2StoreProbe/Package.swift` | §3.1 のとおり |
| `Spikes/Phase2StoreProbe/Package.resolved` | 解決の結果を PR の変更に含める（`Spikes/TCAAdapter/` と同じ扱い） |
| `Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/EffectTracker.swift` | §3.2 |
| `Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/ProbeFeature.swift` | §3.3 |
| `Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/StoreSystem.swift` | §3.4 |
| `Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/ProbeSpecification.swift` | §3.5 |
| `Spikes/Phase2StoreProbe/Tests/Phase2StoreProbeTests/StoreProbeTests.swift` | §5（スイート `StoreProbeTests`） |
| `docs/phase1/connection-probes.md` | PR-P2 が §4.3 の骨組みを作り、PR-P2 の節を埋める |

PR-P3 は自分の節を `docs/phase1/connection-probes-P3.md` に書く。両 PR の結果がそろったら、オーケストレーターが共有文書の PR-P3 の仮置きをその節で差し替える。

編集範囲外には、ルートの `Package.swift`、`Sources/` と `Tests/` のすべて、`.github/`、`README.md`、`docs/phase1/DESIGN.md`、`docs/phase1/connection-probes-P3.md`、`Spikes/` のほかのディレクトリ（`Spikes/TCAAdapter/` を含む）がある。参照には使ってよい。Core に足りない API があったら、足さずに connection-probes.md と PR の説明に書く。

## 3. コード

コードを完全に指定できる部分は下に書いた。4 つのソースは表どおり別ファイルに置く。`ProbeFeature.swift` で Core を import すると、Core の `Observation` と `@ObservableState` の展開が参照する `Observation` モジュールが衝突することがある。解決した依存版でコンパイラーが別の書き方を要求した場合は、同じ振る舞いを保ち、差分を PR の説明に書く。

### 3.1 `Package.swift`

```swift
// swift-tools-version: 6.2
import PackageDescription

// Phase 2 connection probe (DESIGN.md §9.2 PR-P2). Not part of the root package.
let package = Package(
    name: "Phase2StoreProbe",
    platforms: [.macOS(.v14), .iOS(.v17)],
    dependencies: [
        // The repository root. Its package identity is the directory name ("swift-statecheck").
        .package(path: "../.."),
        // Same version as the Phase 0 spike (Spikes/TCAAdapter/Package.resolved, tca.md).
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", exact: "1.26.2"),
    ],
    targets: [
        .target(
            name: "Phase2StoreProbe",
            dependencies: [
                .product(name: "StateCheckCore", package: "swift-statecheck"),
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ]
        ),
        .testTarget(
            name: "Phase2StoreProbeTests",
            dependencies: [
                "Phase2StoreProbe",
                .product(name: "StateCheckCore", package: "swift-statecheck"),
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
```

- TCA は `exact: "1.26.2"`（D-P2-1）。推移的な依存の版は SwiftPM に解決させ、結果の `Package.resolved` を変更に含める。`Spikes/TCAAdapter/Package.resolved` と版が違った依存があれば、connection-probes.md の「解決した版」の表に両方を書く（違っていても合わせない）。
- リポジトリのディレクトリ名が `swift-statecheck` でないと `package: "swift-statecheck"` が解決しない（推測。SwiftPM は path 依存の identity をディレクトリ名から作る）。そうなったら、その旨を記録して、手元のディレクトリ名に合わせた identity で試す。

### 3.2 `EffectTracker.swift`

アダプターの補助で作った Effect の開始と終了を数える。開始は reducer の中（`Store.send` の同期区間）で、終了は Effect のタスクから届くので、ロックで守る。

```swift
import ComposableArchitecture
import Foundation

/// Counts effects created with `Effect.tracked(by:_:)`. Starts are registered synchronously while
/// the reducer runs inside `Store.send`; ends arrive from the effects' own tasks.
public final class EffectTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var nextEffectID = 0
    private var running: Set<Int> = []
    private var acceptsResponses = true
    private var started = 0
    private var ended = 0
    private var nextWaiterID = 0
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]

    public init() {}

    public var inFlightCount: Int { lock.withLock { running.count } }
    public var startedCount: Int { lock.withLock { started } }
    public var endedCount: Int { lock.withLock { ended } }

    @MainActor
    var canDeliverResponse: Bool { lock.withLock { acceptsResponses } }

    @MainActor
    func stopDelivery() { lock.withLock { acceptsResponses = false } }

    func begin() -> Int {
        lock.withLock {
            nextEffectID += 1
            running.insert(nextEffectID)
            started += 1
            return nextEffectID
        }
    }

    func end(_ id: Int) {
        let resumed: [CheckedContinuation<Void, Never>] = lock.withLock {
            guard running.remove(id) != nil else { return [] }
            ended += 1
            guard running.isEmpty else { return [] }
            defer { waiters.removeAll() }
            return Array(waiters.values)
        }
        for continuation in resumed { continuation.resume() }
    }

    /// Returns when no tracked effect is running, or when the calling task is cancelled.
    func waitUntilIdle() async {
        let waiterID = lock.withLock { () -> Int in
            nextWaiterID += 1
            return nextWaiterID
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow = lock.withLock { () -> Bool in
                    if running.isEmpty || Task.isCancelled { return true }
                    waiters[waiterID] = continuation
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        } onCancel: {
            let continuation = lock.withLock { waiters.removeValue(forKey: waiterID) }
            continuation?.resume()
        }
    }

    /// `true` when no tracked effect is running within `timeout` (wall clock).
    func waitUntilIdle(timeout: Duration) async -> Bool {
        if inFlightCount == 0 { return true }
        guard timeout > .zero else { return false }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await self.waitUntilIdle()
                return self.inFlightCount == 0
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }
}

extension Effect {
    /// A cooperative `.run` whose start and end the adapter can see. The start is registered when
    /// the reducer builds the effect (inside `Store.send`); the end after the operation
    /// returns, including when the cooperative operation sees cancellation.
    public static func tracked(
        by tracker: EffectTracker,
        _ operation: @escaping @MainActor @Sendable (_ send: Send<Action>) async -> Void
    ) -> Self {
        let id = tracker.begin()
        return .run { send in
            defer { tracker.end(id) }
            await operation(send)
        }
    }
}
```

### 3.3 `ProbeFeature.swift`

`Reducer` の `body` を TCA の `Reduce` で定義し、マクロは `@ObservableState` に限る（D-P2-3）。TCA 1.26.2 で deprecated の `reduce(into:action:)` は呼び出さない。この形を含めて §6 のプローブ所有コードの警告 0 を確認する。

```swift
import ComposableArchitecture

public struct ProbeFeature: Reducer {
    @ObservableState
    public struct State: Equatable, Sendable {
        public var count = 0
        /// Number of `startWork` effects whose response has not been reduced yet.
        public var pending = 0
        public var completed = 0
        public init() {}
    }

    public enum Action: Equatable, Sendable, Codable {
        case decrement
        /// Starts one tracked effect that sends `workFinished`.
        case startWork
        /// Internal response sent by the effect. Never generated (DESIGN §11.1, T9).
        case workFinished
    }

    public enum Variant: Sendable {
        case correct
        /// Bug without an effect: `decrement` goes below zero.
        case allowsNegative
        /// Bug in the effect's response: `workFinished` counts two completions.
        case doubleCompletion
    }

    let tracker: EffectTracker
    let variant: Variant
    let workGate: (@MainActor @Sendable () async -> Bool)?

    public init(
        tracker: EffectTracker,
        variant: Variant,
        workGate: (@MainActor @Sendable () async -> Bool)?
    ) {
        self.tracker = tracker
        self.variant = variant
        self.workGate = workGate
    }

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .decrement:
                if state.count > 0 || variant == .allowsNegative { state.count -= 1 }
                return .none
            case .startWork:
                state.pending += 1
                return .tracked(by: tracker) { [tracker, workGate] send in
                    if let workGate, !(await workGate()) { return }
                    guard tracker.canDeliverResponse, !Task.isCancelled else { return }
                    send(.workFinished)
                }
            case .workFinished:
                state.pending -= 1
                state.completed += variant == .doubleCompletion ? 2 : 1
                return .none
            }
        }
    }
}
```

### 3.4 `StoreSystem.swift`

```swift
import ComposableArchitecture
import StateCheckCore

public enum StoreSystemError: Error { case tornDown }

extension NotQuiescentReason.Code {
    /// A tracked effect is still running at the synchronous re-check. Not timing dependent, so the
    /// explorer waits again with the remaining budget (DESIGN §6.2).
    public static let probeEffectInFlight = Self(rawValue: "probe.effectInFlight")
}

/// `TestSystem` over a TCA `Store` (DESIGN §11.1). Boundaries are observable when no tracked
/// effect is running. Effects not created with `Effect.tracked` are invisible to this adapter.
@MainActor
public final class StoreSystem: TestSystem {
    public typealias State = ProbeFeature.State
    public typealias Action = ProbeFeature.Action

    public let tracker: EffectTracker
    private var store: StoreOf<ProbeFeature>?
    private var tasks: [StoreTask] = []
    public private(set) var sentActions: [Action] = []
    public private(set) var tearDownReport: IsolationReport?

    public init(
        variant: ProbeFeature.Variant = .correct,
        workGate: (@MainActor @Sendable () async -> Bool)? = nil
    ) {
        let tracker = EffectTracker()
        self.tracker = tracker
        self.store = Store(initialState: ProbeFeature.State()) {
            ProbeFeature(tracker: tracker, variant: variant, workGate: workGate)
        }
    }

    public func send(_ action: Action) async throws {
        guard let store else { throw StoreSystemError.tornDown }
        sentActions.append(action)
        // The reducer runs synchronously here, so a returned tracked effect is already counted.
        tasks.append(store.send(action))
    }

    public func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        if await tracker.waitUntilIdle(timeout: budget.wallClock) { return .quiescent }
        // On caller cancellation, pass a synchronous hint so Core can handle the interruption.
        if Task.isCancelled { return currentBoundary() }
        return .notQuiescent(.init(
            code: .observationBudgetExceeded,
            detail: "\(tracker.inFlightCount) tracked effect(s) still running"
        ))
    }

    public func currentBoundary() -> BoundaryResult {
        tracker.inFlightCount == 0 ? .quiescent : .notQuiescent(.init(code: .probeEffectInFlight))
    }

    public func snapshot() throws -> State {
        guard let store else { throw StoreSystemError.tornDown }
        return store.state
    }

    public func tearDown(_ end: TrialEnd) async -> IsolationReport {
        // Close delivery on the main actor before issuing cancellation or suspending.
        tracker.stopDelivery()
        store = nil
        for task in tasks { task.cancel() }
        tasks.removeAll()
        // Keep the bounded wait alive even when the exploration invoking tearDown was cancelled.
        let idle = await Task { [tracker] in
            await tracker.waitUntilIdle(timeout: .seconds(2))
        }.value
        let report: IsolationReport = idle
            ? .isolated
            : .notConfirmed(reason: "\(tracker.inFlightCount) tracked effect(s) did not end after cancellation")
        tearDownReport = report
        return report
    }
}
```

### 3.5 `ProbeSpecification.swift`

```swift
import StateCheckCore

public enum StoreProbe {
    public static let countNonNegativeID: SpecificationID = "probe.count-non-negative"
    public static let noPendingAtBoundaryID: SpecificationID = "probe.no-pending-at-boundary"
    public static let startWorkCompletesOnceID: SpecificationID = "probe.start-work-completes-once"

    @MainActor
    public static let specification = Specification<ProbeFeature.State, ProbeFeature.Action> {
        Invariant(countNonNegativeID) { $0.count >= 0 }
        // Holds only if the boundary waits for the effect: a quiescent boundary has no response left.
        Invariant(noPendingAtBoundaryID) { $0.pending == 0 }
        Contract(startWorkCompletesOnceID, when: { action -> Bool? in action == .startWork ? true : nil }) {
            before, _, after in after.completed == before.completed + 1
        }
    }

    @MainActor
    public static let effectFreeActions = ActionGenerator<ProbeFeature.State, ProbeFeature.Action> {
        ActionKind("decrement", action: .decrement)
    }

    /// The only effectful external action. The internal response has no ActionKind.
    @MainActor
    public static let workActions = ActionGenerator<ProbeFeature.State, ProbeFeature.Action> {
        ActionKind("startWork", action: .startWork)
    }
}
```

通常の探索は既定の `workGate: nil` を使う。テスト用のゲートは試行ごとに作り、`.startWork` 1 回だけに使う。`true` はゲートから通常どおりに復帰して応答へ進む合図、`false` は応答を送らずに終了する合図とする。待機から復帰して応答を送る前の許可確認と `Send` は MainActor の同じ同期区間に置く。終了記録は応答を送る場合は `Send` が戻った後、送らない場合はそのまま `defer` で行う。

## 4. 決めたこと

### 4.1 カードでの決定

| # | 決定 | 理由 |
| --- | --- | --- |
| D-P2-1 | TCA は `exact: "1.26.2"` | Phase 0 の資料（tca.md、tca-tasklocal.md、`Spikes/TCAAdapter/Package.resolved`）が 1.26.2 で実測した。版をそろえると Phase 0 のソースの行番号の根拠をそのまま使える。新しい版の評価は Phase 2 で行う |
| D-P2-2 | Core にはルートのパッケージへの path 依存（`../..`）で接続する | 作業中の Core をそのまま検証できる。URL 依存（タグ）はまだない。外部の Core 専用利用側の検証（§11.1 の 6 項目め）は Phase 2 に残す |
| D-P2-3 | `Reducer.body` を `Reduce` で定義し、マクロは `@ObservableState` に限る | TCA 1.26.2 の deprecated の API への依存を避け、§6 で所有コードの警告 0 を確認する |
| D-P2-4 | 追う Effect は `Effect.tracked(by:_:)` で作った協力的な `.run` だけ。汎用の Effect のラップ（`_reduce` での `concatenate` のマーカー、`_EffectPublisher`）は使わない | §11.1 の 2 項目め。マーカーと待機件数の近似は誤った境界を生んだ（tca.md §2.3 の 6、tca-tasklocal.md「設計上の推奨」） |
| D-P2-5 | 開始の登録は Effect を作る時点（reducer の中）、終了は `.run` の本体の最後（例外とキャンセルを含む） | `Store.send` が戻る前に開始が数えられる（tca.md §2.3 の 6「開始」）。`send` と `awaitBoundary` の間に取りこぼしがない |
| D-P2-6 | 走行中の追跡対象があれば `currentBoundary` は `probe.effectInFlight` を返す。Core はこれを待ち直しに使い、未観測のまま予算が尽きると最終理由は `observationBudgetExceeded`（`isTimingDependent == true`）になる | 観測を呼んだ探索 Task がキャンセルされたら同期再判定のヒントを返す。予算が残っていれば Core がキャンセルと判定する。`observerCancelled` は探索 Task が生きている間にアダプター自身の観測だけがキャンセルされた場合のコードで、このアダプターにはその経路がない（DESIGN §3.1、§6.2） |
| D-P2-7 | 応答ゲートを閉じて Store を切り離し、全 `StoreTask` に `cancel()` を送る。その後、探索 Task のキャンセルを継承しない非構造化 `Task` で追跡 Effect の終了を最大 2 秒（実時間）待つ | 時間内に終了すれば `.isolated` となり、キャンセルされた試行の `.incomplete(cancelled)` を保つ。期限までに確認できなければ `.notConfirmed` となり、Core はその試行を `.incomplete(isolationNotConfirmed)` にする（D8、§3.1、テスト 6・7） |
| D-P2-8 | `TestStore` は使わない | tca.md §5.1（探索には `Store` を使う）。`useMainSerialExecutor` のプロセス共通の設定（tca-tasklocal.md）を避ける |
| D-P2-9 | 通常の観測は終了通知で進める。テスト 5 は閉じたゲートと観測予算 0 を使う | 時計やスケジューラの相対順でテストケースを作らない。通常の観測と後始末には上限を設ける |
| D-P2-10 | CI には入れない | ネットワークからの依存解決と TCA のビルド（初回は数分。tca.md §2.1）が要る。ルートの CI（`ci.yml`）は別の担当が直している。Phase 2 の CI 方針は今後の判断 |

### 4.2 調べること（実装者の調査）

次の各項目について、行ったことと結果を connection-probes.md の「調査」の表に書く。テストにしなかった確認は、実行したコードの要点（数行）と出力を書く。

| # | 調べること | 記録の形 |
| --- | --- | --- |
| I1 | 解決した版。`Package.resolved` の全 pin と、`Spikes/TCAAdapter/Package.resolved` との違い | 表（identity、版、TCAAdapter での版） |
| I2 | 依存の初回ビルドの時間と、2 回目以降の時間。ビルドの警告（自分のターゲットと依存で分ける） | 数値と、警告の件数・代表的な文 |
| I3 | テスト 8 で `StoreTask.cancel()` を起動前に呼び、`.run` の本体が後から実行されるかを測る | 開始・到達・終了の件数を記録する。別の依存解決結果などで終了が記録されなければ、起動前キャンセルにより `tearDown` が `.notConfirmed` になる経路として、固定したテストの期待値との差を報告する |
| I4 | `Effect.tracked` を通さない `.run` を返す Action をアダプターが見落とすこと（誤った `.quiescent`）。Feature に一時的な Action を足して確かめてよいが、提出するコードには残さない | 結果と、Phase 2 でこれを `notQuiescent` にするための材料（§11.1 の 3 項目め） |
| I5 | `store.state` の読み取りで、Perception / Observation の実行時の警告が出るか | 出力の有無と文面 |
| I6 | U2（DESIGN §10.1）: `Store.send` は投げないので、この経路で `send` が `CancellationError` を投げることはないこと。`tearDown` 以外で Effect が取り消される経路の有無 | 1〜3 行の所見 |

### 4.3 `docs/phase1/connection-probes.md` の形式

PR-P2 が次の骨組みで共有ファイルを作り、PR-P2 の節を埋める。PR-P3 の見出しの下は「未実施」と記載する。並行作業の PR-P3 は別ファイル `docs/phase1/connection-probes-P3.md` に自分の節を書き、両方の結果がそろったらオーケストレーターが仮置きを差し替える。

```markdown
# Phase 1 の接続プローブの結果

DESIGN.md §9.2 の PR-P2・PR-P3 の結果。§11.1・§11.2 の受け入れ条件のうち、プローブで確かめた項目と残った項目を示す。

## PR-P2（Phase 2: TCA `Store`）

### 環境と実行したコマンド

（OS、Xcode、`xcrun swift --version`、コマンドと終了コード、テストの件数）

### 解決した版

| identity | 版・revision | `Spikes/TCAAdapter` での版・revision |
| --- | --- | --- |

### §11.1 との照合

| §11.1 の項目 | 状態（確かめた／一部／残った／該当なし） | 根拠（テスト名、ファイル:行） | Phase 2 に残すこと |
| --- | --- | --- | --- |

### 調査（I1〜I6）

| # | 手順・根拠 | 実測結果 |
| --- | --- | --- |

### Phase 2 への申し送り

（箇条書き）

## PR-P3（Phase 3: Simulation の SPI）

未実施。
```

§11.1 との照合の表の行は、§11.1 の箇条書きの順に 7 行（最後の「実施前に PR-P2 の結果を読む」は「該当なし」）。次の状態を想定する。実測と違う場合は実測を書く。

| §11.1 の項目 | 想定 |
| --- | --- |
| Store の同期の読み取りと送信、`@ObservableState` | 確かめた（テスト 1〜4） |
| 対応する Effect の範囲の明示、開始・終了・アダプター経由のキャンセル | 一部（協力的な `.run` 1 種類とアダプターの `StoreTask.cancel()`。`.cancellable(id:)` / `.cancel(id:)`、`.merge`、`.publisher`、長寿命の Effect は残った） |
| 汎用のラップの問題と、未対応・帰属不明・長寿命の Effect を `notQuiescent` にする | 一部。テスト 5 は追跡済みの Effect が観測時に未終了の例。I4 は未対応の Effect を見落とし、誤って `.quiescent` を返す例 |
| 計測点の前の子 Task | 残った（Phase 3 の接続条件） |
| 内部応答 Action を生成しない実例 | 確かめた（テスト 2。`ActionKind` の列挙） |
| Core だけを宣言する外部の利用側パッケージ | 残った（このプローブは TCA にも依存する） |
| Phase 2 の実施前に PR-P2 の結果を読む | 該当なし（Phase 2 の担当への引き継ぎ） |

## 5. テスト

`Tests/Phase2StoreProbeTests/StoreProbeTests.swift`。スイートは `@MainActor struct StoreProbeTests`。

```swift
import ComposableArchitecture
import Phase2StoreProbe
import StateCheckCore
import Testing
```

`@testable import` を使わない（公開 API だけで適合できることを示すため）。

| # | テスト名 | 入力 | 期待値 |
| --- | --- | --- | --- |
| 1 | `effectFreeActionExercisesCore` | `actions: StoreProbe.effectFreeActions`。正しい版と `.allowsNegative` をそれぞれ探索 | 正しい版は `.passed`、開始・終了とも 0。バグ版は `.violated(StoreProbe.countNonNegativeID)`。反例を取り出し、`counterexample.steps.map(\.action) == [.decrement]` を確認する。比較する配列の型は `[ProbeFeature.Action?]` |
| 2 | `effectResponseIsObservedButNeverGenerated` | `actions: StoreProbe.workActions`、正しい版を 3 試行。factory で作ったシステムをローカル配列に保持 | `.passed`、`runsExecuted == 3`、試行ごとの `sentActions == [.startWork]`、開始・終了が各 1、`tearDownReport == .isolated`。応答状態は `pending == 0` と完了数の仕様の通過でも確かめる |
| 3 | `boundaryWaitsForTheTrackedEffect` | 閉じた `AsyncStream<Void>` の `next() != nil` を返すゲートを渡し、`try await system.send(.startWork)`。再判定と snapshot の後に `release.yield(())` と `release.finish()` を呼び、`await system.awaitBoundary(budget: .default)` が `.quiescent` を返してから同期再判定する | 解放前は `.notQuiescent(.init(code: .probeEffectInFlight))`、`pending == 1`、開始 1 / 終了 0。同期再判定は `.quiescent`、`pending == 0`、`completed == 1`。先に読んだ State の値と、最後に `tearDown` が `.isolated` を返し終了が 1 回であることも確認 |
| 4 | `effectResponseBugIsFound` | `actions: StoreProbe.workActions`、`.doubleCompletion` | `.violated(StoreProbe.startWorkCompletesOnceID)`、反例は `[.startWork]`、違反時の `observation.after` は `pending == 0`、`completed == 2` |
| 5 | `blockedEffectIsNotQuiescentAndIsCancelled` | `actions: StoreProbe.workActions`、観測予算 0。Effect の起動を同期してから観測する。ゲートは値を流さない `AsyncStream<Void>` で、Effect のキャンセルハンドラーで `release.finish()` して終了させる | `.notQuiescent` の `code == .observationBudgetExceeded`、`isTimingDependent == true`、`inconclusive?.steps.map(\.action) == [.startWork]`、最後の観測は初期状態。Effect のキャンセル通知あり、開始 1 / 終了 1、`tearDownReport == .isolated` |
| 6 | `cancelledExplorationConfirmsIsolation` | 起動済みの Effect が閉じたゲートを待っている間に探索 Task をキャンセルする。Effect のキャンセル通知を受けてから別の Task がゲートを解放する | `TrialEnd.reason == .cancelled`、開始 1 / 終了 1、`tearDownReport == .isolated`、最終判定は `.incomplete(.init(code: .cancelled))` |
| 7 | `cancelledExplorationTimesOutWaitingForIsolation` | テスト 6 と同じ経路でキャンセルし、`tearDown` が戻るまでゲートを閉じておく | `TrialEnd.reason == .cancelled`、終了 0 のまま `tearDown` に 2 秒以上かかって `.notConfirmed`。最終判定は `.incomplete(.init(code: .isolationNotConfirmed))`。結果を確認してからゲートを解放し、終了を待つ |
| 8 | `storeTaskCancelledBeforeEffectStartsStillRecordsEnd` | TCA の `Store` と `ProbeFeature` を直接使う。MainActor の同じ同期区間で `Store.send(.startWork)`、ゲート到達 0 の確認、戻り値の `cancel()` の順に実行し、その後 `await task.finish()`。ゲートは到達を記録して `false` を返す | TCA 1.26.2 の期待値は開始 1、ゲート到達 1、終了 1。結果を I3 に残す |

テスト 5〜7 ではテスト専用の `TestSystem` ラッパーから `StoreSystem` に処理を委譲する。ラッパーの `send(.startWork)` は転送後、ゲート内の待機を設置した Effect が送る一度限りの到達通知（`AsyncStream<Void>` の `yield` と `finish`）を待ってから戻る。テスト 5 の到達通知は、キャンセルハンドラーを設置した後、閉じたストリームの `next()` を呼ぶ直前に送る。ハンドラーは `release.finish()` と別の一度限りのキャンセル通知を送る。I3 では別に起動前キャンセルを測る。

テスト 6・7 では探索を非構造化 `Task` で実行する。ラッパーはゲート到達を受け取った直後に `withUnsafeCurrentTask { $0?.cancel() }` でこの探索 Task をキャンセルしてから `send` を戻す。観測予算は十分に取る（例: 30 秒）。ゲートには `withCheckedContinuation` を使い、Effect のキャンセルハンドラーはキャンセル通知だけ送り、ゲートを復帰させない。ゲートに継続を格納した後に到達通知を送る。ラッパーの `tearDown` では受け取った `TrialEnd` と委譲にかかった時間を `ContinuousClock` で記録する。テスト 6 はキャンセル通知の後にテスト本体から継続を解放する。テスト 7 は探索結果の受け取り後に解放し、`await system.awaitBoundary(budget: .default)` で終了を確認する。固定時間の sleep や `Task.yield` の反復で同期を取らない。

テスト 1・4〜7 は `ExplorationConfiguration(seed: 0, runs: 1, maxSteps: 1, shrinking: .init(isEnabled: false))` を共通に使い、テスト 5〜7 は `configuration.observationBudget` に上記の観測予算を指定する。テスト 2 はテスト 1 の設定で `runs: 3`。

## 6. 完了条件と検証コマンド

リポジトリのルートで実行する。

```sh
# 1. 依存の解決（ネットワークが必要）
xcrun swift package --package-path Spikes/Phase2StoreProbe resolve

# 2. ビルド（ログを残す）
xcrun swift build --package-path Spikes/Phase2StoreProbe --build-tests > "$TMPDIR/pr-p2-build.log" 2>&1

# 3. テスト（既定の並列実行。3 回）
xcrun swift test --package-path Spikes/Phase2StoreProbe --filter StoreProbeTests
xcrun swift test --package-path Spikes/Phase2StoreProbe
xcrun swift test --package-path Spikes/Phase2StoreProbe

# 4. ルートのパッケージが変わっていないこと
xcrun swift build --build-tests
xcrun swift test
```

- 手順 2 のログで、`Spikes/Phase2StoreProbe/Sources` と `Tests` のファイルに対する `warning:` と `error:` が 0 行。依存（TCA など）や SwiftPM 自身の警告は数えないが、件数を I2 に書く。
- 手順 3 の 3 回すべてで `StoreProbeTests` の 8 件が合格し、テスト 8 の起動前キャンセルを I3 に記録する。
- 手順 4 で、ルートの全テストが従来どおり合格する。ルートの `Package.resolved` が作られたり変わったりしていない（`git status` で確かめる）。
- `docs/phase1/connection-probes.md` の PR-P2 の節が §4.3 の形式で埋まっている。
- PATH の swiftly 6.3.3 は使わない（TCA の依存でクラッシュする。DESIGN §2.2）。`xcrun swift --version` が 6.4.2 であることを確かめる。
- サンドボックスの中で manifest のコンパイルが `sandbox_apply: Operation not permitted` で失敗する場合は、DESIGN §3.0 と監査の「検証の結果」のとおり `--disable-sandbox`、`--scratch-path`、`--cache-path`、`--config-path`、`--security-path`、`CLANG_MODULE_CACHE_PATH` を足す（`--package-path` と併用できる）。マクロの子プロセス自身で同じ診断が出る環境では、そのビルドに `-Xswiftc -disable-sandbox` も必要になる。使用したオプションを connection-probes.md の「環境と実行したコマンド」に書く。

## 7. 実装者への注意

1. **ネットワーク。** 手順 1 が失敗したら、`Spikes/TCAAdapter/.build` のチェックアウトをコピーするなどの回避をしない。SwiftPM のキャッシュ（`~/Library/Caches/org.swift.swiftpm`）から解決できた場合は、その旨を記録してよい。
2. **ルートを変えない。** ルートの `Package.swift` に path やターゲットを足さない。ルートの `Package.resolved` を作らない（作られた場合はこの作業で作成したものか確かめてから除く）。
3. **Core に足さない。** `TestSystem` の要件、`BoundaryResult`、`NotQuiescentReason.Code` で足りない表現があっても、Core を変えずに記録する。理由コードはこのパッケージの中の `extension` で足す（`probe.` で始める）。
4. **`Effect.tracked` の外の Effect を返さない。** Feature の Action はすべて `.none` か `Effect.tracked` を返す。I4 は一時的な確認に限る。
5. `@unchecked Sendable` は `EffectTracker`（ロックで守った値だけを持つ）にだけ付ける。
6. `TestStore`、`withDependencies`、`useMainSerialExecutor` を使わない。
7. 確かめていないことを「確かめた」と書かない。テストで確かめたことはテスト名、調査で確かめたことは I の番号を根拠にする。推測は「推測」と書く。
8. `git commit` しない。

## 8. オーケストレーターへの質問

U2 の判断は DESIGN §10.1 の予定どおり Phase 2 開始前に残す。このプローブで `Store.send` が `CancellationError` を投げる経路が見つかった場合は、その再現手順と現在の判定を報告し、Core の判定仕様を変えるか確認する。現時点で着手を止める質問はない。
