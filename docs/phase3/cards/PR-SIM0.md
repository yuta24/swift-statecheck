# PR-SIM0 — Simulation の Core 接続面

設計の基点は `2715068`。本カードは実装前の指示書。§6.3・§6.4 に X126・X128 で実行した試作の範囲を記す。 [Phase 3 DESIGN.md §6](../DESIGN.md#6-pr-分割)

## 1. 目的と範囲

Core が所有する Simulation の能力、値型、境界メタデータと、具象トレースのメモリ内再生を公開する。旧 SPI の `SimulationEventSystem` を**同じ変更で**同名の公開プロトコルに置き換え、別ターゲットの conformer から通常の import で使えることを示す。試行の作成時に探索単位の隔離診断の通知先を渡す接続点も設ける。U3.1 の明示ラベル、U3.4 / D1 の配置先を継承する。完了条件は T01・T03・T04・T12（v1 writer の拒否）のうち §5 の範囲。 [Phase 3 DESIGN.md §3・§7.1](../DESIGN.md#3-公開-api-案) · [Phase 1 DESIGN.md:1113–1120](../../phase1/DESIGN.md#L1113-L1120) · [旧接続カード](../../phase1/cards/PR-P3.md)

後続カードの前提を次のように置く。SIM1 が依存ランタイム・実 Task 照合・`start(execution:operation:)`・配送ゲート・実際の終了後通知を実装する。SIM2 が仮想 Clock と期限キューを実装する。SIM3 が生成・探索・縮小、探索・縮小の停止判定と探索結果への隔離診断の集約を実装する。SIM4a / b が v2 文書と公開の JSON replay、実際の入力照合モデルを実装する。TCA 側の接続は SIM6。 [Phase 3 DESIGN.md §6](../DESIGN.md#6-pr-分割)

## 2. 所有ファイル

パスはリポジトリルート相対。旧 SPI を残さず、通常 API に依存する fixture と回帰テストまで一緒に切り替える。 [旧 SPI（基点 `3f16da8`）](https://github.com/yuta24/swift-statecheck/blob/3f16da8526a437ad9dc62cb3573a4b5701534bfe/Sources/StateCheckCore/Simulation/SimulationProbeSPI.swift) · [プローブ](../../../Sources/StateCheckSimulationProbe/SimulationProbe.swift)

| 操作 | ファイル | 内容 |
| --- | --- | --- |
| 追加 | `Sources/StateCheckCore/Simulation/SimulationEvents.swift` | 値型、能力プロトコル、終端診断。 |
| 追加 | `Sources/StateCheckCore/Simulation/SimulationFactoryContext.swift` | パッケージ内の factory スコープと所有元の通知ハンドル。 |
| 追加 | `Sources/StateCheckCore/Replay/SimulationReplay.swift` | 公開のメモリ内 replay、factory 前の検査と保留記述の照合。 |
| 変更 | `Sources/StateCheckCore/Trace/Trace.swift`、`Sources/StateCheckCore/Specification/Specification.swift` | 旧 SPI の値を公開の `TraceStep.event`、`Transition.simulation` に置換。 |
| 変更 | `Sources/StateCheckCore/Internal/Boundaries.swift`、`Sources/StateCheckCore/Exploration/TrialRunner.swift` | 試作の探索入力を削除し、既存の試行・再生を再利用。C2 と適用の同期区間、C3 のメタデータと終端診断、factory スコープを接続。 |
| 変更 | `Sources/StateCheckCore/Replay/InvalidTraceReason.swift`、`Sources/StateCheckCore/Replay/Replay.swift` | 照合理由を追加。既存の Action 専用の具象 replay はイベント payload を復元せず拒否する。 |
| 変更 | `Sources/StateCheckCore/Output/DocumentWriter.swift`、`Sources/StateCheckCore/Exploration/Results.swift` | v1 writer はイベントの書き出しを明示的に拒否。`sentStepCount` の公開ドキュメントにイベント適用も含める。 |
| 削除 | `Sources/StateCheckCore/Simulation/SimulationProbeSPI.swift` | 試作用の型・関数・SPI を削除。 |
| 変更 | `Sources/StateCheckSimulationProbe/SimulationProbe.swift`、`Tests/StateCheckSimulationProbeTests/SimulationProbeTests.swift` | 通常 import の conformer と外部モジュールからの回帰。Swift Task 照合の既存ファイル `TaskIdentity.swift` と非 product ターゲットは SIM5 まで利用する。 |
| 追加 | `Tests/StateCheckSimulationProbeTests/SimulationFactoryContextTests.swift` | パッケージ内の別モジュールから factory スコープと隔離通知の所有元を検査。 |
| 追加 | `Tests/StateCheckCoreTests/SimulationTrialFactoryContextTests.swift` | `@testable import StateCheckCore` で内部の `runTrial(plan:specification:isolationHandle:makeSystem:)`（既定引数を省いた呼び出し形）を直接実行し、Core 側の factory 配線を検査。 |
| 変更 | `Tests/StateCheckCoreTests/SendCancellationTests.swift`、`Tests/StateCheckCoreTests/TraceWireTests.swift` | 3入口の Action 送信中取消の回帰と、v1 writer のイベント拒否。 |

`Package.swift`、`StateCheckTesting`、`StateCheckTCA`、v1 のスキーマとゴールデンの変更は完了条件に含めない。テスト用の利用側 Swift ファイル、API 抽出結果、ビルドは検証領域に作る。 [Package.swift:7–34](../../../Package.swift#L7-L34) · [Package.swift:39–55](../../../Package.swift#L39-L55)

## 3. API と処理の契約

### 3.1 Core の値型と能力

次を `SimulationEvents.swift` の宣言とする。型はメモリ内で使用し、v2 のエンコード・デコードを型の合成 `Codable` に委ねない。ID は正の成分の数値の組、時刻は非負のナノ秒 tick。照合トークンはメモリ内ではバイト列とし、プロファイルと v2 の表現は SIM4a / b の担当。 [Phase 3 DESIGN.md §3.1・§4.1](../DESIGN.md#31-dependency保留イベント探索入口)

```swift
public struct SimulationEventID: Sendable, Hashable, Comparable {
    public let effectID: UInt64
    public let ordinal: UInt64

    public init?(effectID: UInt64, ordinal: UInt64) {
        guard effectID > 0, ordinal > 0 else { return nil }
        self.effectID = effectID
        self.ordinal = ordinal
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.effectID, lhs.ordinal) < (rhs.effectID, rhs.ordinal)
    }
}

public struct SimulationInstant: Sendable, Hashable, Comparable {
    public let tick: Int64
    public static let zero = Self(tick: 0)!

    public init?(tick: Int64) {
        guard tick >= 0 else { return nil }
        self.tick = tick
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.tick < rhs.tick
    }
}

public struct InputMatch: Sendable, Hashable {
    public let algorithm: String
    public let profile: String
    public let token: [UInt8]

    public init(algorithm: String, profile: String, token: [UInt8]) {
        self.algorithm = algorithm
        self.profile = profile
        self.token = token
    }
}

public struct SimulationOutcome: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable { case success, failure }
    public let kind: Kind
    public let id: String
    public let catalogVersion: UInt64

    public init?(kind: Kind, id: String, catalogVersion: UInt64) {
        guard catalogVersion > 0 else { return nil }
        self.kind = kind
        self.id = id
        self.catalogVersion = catalogVersion
    }
}

public enum SimulationEvent: Sendable, Hashable {
    case dependencyCompletion(
        requestID: SimulationEventID, endpoint: String, inputMatch: InputMatch,
        outcome: SimulationOutcome, at: SimulationInstant
    )
    case advanceTime(from: SimulationInstant, to: SimulationInstant)
    case timerWake(timerID: SimulationEventID, deadline: SimulationInstant, at: SimulationInstant)
}

public struct SimulationBoundary: Sendable, Hashable {
    public struct Request: Sendable, Hashable {
        public let id: SimulationEventID
        public let endpoint: String
        public let inputMatch: InputMatch
        public let outcomes: [SimulationOutcome]

        public init(id: SimulationEventID, endpoint: String, inputMatch: InputMatch, outcomes: [SimulationOutcome]) {
            self.id = id
            self.endpoint = endpoint
            self.inputMatch = inputMatch
            self.outcomes = outcomes
        }
    }

    public struct Timer: Sendable, Hashable {
        public let id: SimulationEventID
        public let deadline: SimulationInstant

        public init(id: SimulationEventID, deadline: SimulationInstant) {
            self.id = id
            self.deadline = deadline
        }
    }

    public struct LatestRequest: Sendable, Hashable {
        public let id: SimulationEventID
        public let succeeded: Bool

        public init(id: SimulationEventID, succeeded: Bool) {
            self.id = id
            self.succeeded = succeeded
        }
    }

    public let now: SimulationInstant
    public let requests: [Request]
    public let timers: [Timer]
    public let latestIssuedID: SimulationEventID?
    public let latestByEndpoint: [String: LatestRequest]

    public init(
        now: SimulationInstant, requests: [Request], timers: [Timer],
        latestIssuedID: SimulationEventID?, latestByEndpoint: [String: LatestRequest]
    ) {
        self.now = now
        self.requests = requests
        self.timers = timers
        self.latestIssuedID = latestIssuedID
        self.latestByEndpoint = latestByEndpoint
    }
}

public struct SimulationTransition: Sendable, Hashable {
    public let before: SimulationBoundary
    public let after: SimulationBoundary
    public let event: SimulationEvent?
}

public enum SimulationTerminalDiagnostic: Sendable {
    case notQuiescent(NotQuiescentReason)
    case systemError(any Error)
}

@MainActor
public protocol SimulationEventSystem<State, Action>: TestSystem {
    func simulationBoundary() -> SimulationBoundary
    func applySimulationEvent(_ event: SimulationEvent) throws
    var terminalSimulationDiagnostic: SimulationTerminalDiagnostic? { get }
}

```

`terminalSimulationDiagnostic` に既定実装は設けない。終端診断を持たない fixture は `var terminalSimulationDiagnostic: SimulationTerminalDiagnostic? { nil }` を明示する。アダプターで要件の実装を忘れればコンパイル時に検出できる。境界が観測不能な間、`awaitBoundary(budget:)` は新しい通知か予算切れまで中断する。確定済みの終端診断は即時通知でき、取消は既存の規則に従う。

アダプターは保留要求・タイマーを `SimulationEventID` の昇順に返す。結果候補は ID の UTF-8 バイト順。ID の重複や同一 endpoint 内の結果 ID の重複がないことはアダプターの契約。ラベル比較は Swift の `String` の等価性を使い、同値と見なされるラベルを別候補にしない。最新発行 ID は実際の発行順の情報で、ID のソートから推測しない。読み取りは副作用なし。SIM1 / 2 の実ランタイムに先立ち、同期 fixture でこの形を使う。 [Phase 3 DESIGN.md §3.1](../DESIGN.md#31-dependency保留イベント探索入口)

次のプロパティと初期化子は、それぞれの既存宣言の本体に足す。`SimulationTransition` の値は Core が生成するので public initializer は不要。Action 用初期化子は既存の引数、型制約とシンボルを保ち、`event = nil` を設定する。旧 SPI のプロパティ・初期化子・種別定数は削除する。

```swift
// TraceStep<Action> の追加
public private(set) var event: SimulationEvent?

public init(event: SimulationEvent) {
    switch event {
    case .dependencyCompletion: self.kind = .dependencyCompletion
    case .advanceTime: self.kind = .advanceTime
    case .timerWake: self.kind = .timerWake
    }
    self.action = nil
    self.kindName = nil
    self.event = event
}

// TraceStepKind の追加
public static let dependencyCompletion = Self(rawValue: "dependencyCompletion")
public static let advanceTime = Self(rawValue: "advanceTime")
public static let timerWake = Self(rawValue: "timerWake")

// Transition<State, Action> の追加
public let simulation: SimulationTransition?
```

`Transition` の内部初期化子は旧 SPI 引数を `simulation: SimulationTransition? = nil` に置き換える。通常の Action 専用経路は `nil`、Simulation の Action 経路にもメタデータを渡す。Simulation のイベント手では `Transition.action` は `nil`、`Transition.simulation?.event` は適用したイベント。初期境界では Invariant だけを評価する。その後の順序は Invariant → Contract、各々の宣言順。Action 形式とパターン形式の Contract は、イベント手では既存規則どおり適用対象外。 [Trace.swift:11–45](../../../Sources/StateCheckCore/Trace/Trace.swift#L11-L45) · [Specification.swift:47–106](../../../Sources/StateCheckCore/Specification/Specification.swift#L47-L106)

この節と §3.2 / §3.3 の Core API は Task を同定する API を呼ばないため、追加の `@available` は付けない。既存 `TaskIdentity.swift` の照合関数と後続 SIM1 の照合を必要とする公開入口には `@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)` を付ける。macOS 14 の非 SPI client の型検査で Core 側を陽性対照にする。 [Phase 3 DESIGN.md §2.2](../DESIGN.md#22-最低-os-と-ci) · [TaskIdentity.swift:1–15](../../../Sources/StateCheckSimulationProbe/TaskIdentity.swift#L1-L15)

### 3.2 メモリ内の具象 replay

```swift
@MainActor
public func replay<System: SimulationEventSystem>(
    simulationTrace: Trace<System.Action>,
    specification: Specification<System.State, System.Action>,
    observationBudget: ObservationBudget = .default,
    makeSystem: @MainActor () async throws -> System
) async throws(ConfigurationError) -> ReplayResult<System.State, System.Action>
```

1. 現行 `validateReplayConfiguration(specification:actions:nil,observationBudget:)` を先に呼ぶ。次に期待値を検査し、手数が負または入力手数より大きい場合と、違反期待値に仕様 ID がない場合は `malformedDocument`（位置なし）。新入口にだけ適用する。入力手数は常に `simulationTrace.steps.count`。
2. factory より前に全ステップを入力順で検査する。`action` は `action != nil`・`event == nil`。イベントは対応する `kind`・`event != nil`・`action == nil`・`kindName == nil`。既知種別で型・フィールドが矛盾したら `malformedDocument`、未知種別なら `unknownStepKind`。位置はゼロ始まり。検査失敗は `invalidReplayResult` を使い、送信・観測とも0件、factory は呼ばない。
3. 正常な入力は `runReplay` の `.simulationReplay(trace)` に渡す。既存の `runTrial`、期待値比較、結果集計と `tearDown` を再利用する。内部 Runner では `maxSteps` で入力の前方を実行し、上限で入力が残れば `.maxSteps` で終了する。公開入口では入力全手を上限とする。入力 mode を見て Simulation の型付き能力を取得し、通常入口では conformer であっても Simulation の観測・適用を有効にしない。初期妥当性確認後、境界の再判定・状態 snapshot・`simulationBoundary()`・仕様評価を同じ MainActor の同期区間に置く。最後に観測したメタデータを次の手の照合に使う。
4. Action は元の `send` を呼び、既存 replay と同じく記録上の `kindName` は `nil` にする。ユーザー入力か内部入力かはアダプターの `send` の契約。イベントは C2（取消・期限）→ 下表の照合 → 1件の記録と適用 → 次の境界観測。C2 から同期の `applySimulationEvent` まで `await` を挟まない。既存の `performStep` の async クロージャに同期の適用を包むだけではこの条件を表現できない。Action 経路と共用できる記録処理を使い、イベント用の同期適用とその後の await を分ける。同期保証に `Task.yield()` を使わない（C3 の再待機前に公平性のための1回の譲渡は可）。
5. 照合不一致では `sentStepCount` と `observedStepCount` を増やさない。適用が throw した場合は送信・coverage に1件、観測は増やさず、`systemError(.send)` と当該位置を残す。イベントの `CancellationError` を Action 送信中の特例に含めない。同期 C3 の再判定が `notQuiescent` のとき、現在値の `terminalSimulationDiagnostic` を先に扱う。固定の `notQuiescent` または `systemError` を保持し、古い `awaitBoundary` のヒントで上書きしない。診断が `.systemError(error)` なら、Core が最初の観測では `.makeSystem`、手の後では `.send` と位置を付ける。どちらの固定診断でも `tearDown` に渡す `TrialEnd.reason` は verdict に対応する `.notQuiescent` または `.systemError`。`interruptedOperation` は `.awaitBoundary(stepCount: steps.count)`、`lastObservedStepCount` は直前に観測した境界の手数（初期境界に未到達なら `nil`）を保持する。固定診断がない場合は C3 の期限と中断の優先規則を引き継ぐ。Simulation で再待機が必要なら、残予算を渡して `awaitBoundary` の次の通知を待ち、現在の境界を再判定する。

比較を行うのは Core。成功・失敗の型付き実値を握るのはアダプター。照合の順は次の表で、現行 `probe.eventMismatch` は削除する。各名前は Core の `InvalidTraceReason.Code` の同名 static 定数と raw value にする。

| 照合順 | コード | 具象 trace の内容と最後の観測済み境界が一致する条件 |
| --- | --- | --- |
| 1 | `eventNotPending` | 完了の要求 ID または解除のタイマー ID が保留中に存在する。時刻進行には ID がない。 |
| 2 | `eventEndpointMismatch` | 完了の endpoint が保留記述と一致する。 |
| 3 | `eventInputProfileMismatch` | 完了の `algorithm` と `profile` が発行時のものと一致する。 |
| 4 | `eventInputMismatch` | 完了のトークンが発行時のトークンとバイト単位で一致する。 |
| 5 | `eventOutcomeUnavailable` | 完了の結果種別・ID・カタログ版の組が発行時の候補にある。 |
| 6 | `virtualTimeMismatch` | 完了の時刻は現在時刻。解除の時刻は現在時刻、期限は登録時の期限で、期限に到達済み。進行は現在時刻から次の未来の期限までで、到達済みタイマーが残っていない。 |

通常の `replay(_:)` はイベント種別を `unknownStepKind` で拒否する。`TraceStep.kind` と `action` は既存どおり mutable なので、イベント生成後に Action 形に書き換えたステップも、`event != nil` なら `malformedDocument` で拒否する。v1 の trace / result writer（埋め込み trace を含む）は新しい3種の `kind` または `event != nil` を持つトレースを `TraceEncodingFailure.Code.unsupportedStepKind` と最初の該当位置で拒否する。先行する Action の codec を実行する前に検査する。現行 writer は Action がなければ kind だけの v1 ステップを書けるため、公開イベントを通すと再生不能な文書ができる。既存 reader と Action だけの v1 出力は維持する。

[Replay.swift:30–46](../../../Sources/StateCheckCore/Replay/Replay.swift#L30-L46) · [ReplayRunner.swift:3–101](../../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L3-L101) · [TrialRunner.swift:221–255](../../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L221-L255) · [TrialRunner.swift:354–441](../../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L354-L441) · [DocumentWriter.swift:48–53](../../../Sources/StateCheckCore/Output/DocumentWriter.swift#L48-L53) · [DocumentWriter.swift:107–119](../../../Sources/StateCheckCore/Output/DocumentWriter.swift#L107-L119) · [Phase 3 DESIGN.md §4.3](../DESIGN.md#43-版拒否理由再生手数)

### 3.3 隔離通知を factory に渡すパッケージ内 API

factory のシグネチャを保つ。内部の `runTrial` に `isolationHandle: SimulationIsolationHandle? = nil` を足し、`TrialExecution.run` に渡す。入力検査と C1 の両方を通った後の factory 呼び出しを、入力経路に関係なく `SimulationFactoryContext.withIsolationHandle(isolationHandle, operation: makeSystem)` で囲む。C1 の失敗と構造の検査失敗では scope を開かない。Core と同じパッケージ内の将来のランタイムは初期化時に取得したハンドルを保存し、後からそのハンドルだけに通知する。ハンドルの送信先は所有元の探索の受信口。通知クロージャを束縛するときは探索を強参照して依存の寿命を伸ばさない。探索の集約・終了時の封印は SIM3、実際の依存取消は SIM1 の担当。本カードの fixture は偽の受信口へ通知する。

```swift
@MainActor
package final class SimulationIsolationHandle {
    package let trialID: UInt64
    private let notify: @MainActor @Sendable (UInt64) -> Void

    package init(trialID: UInt64, notify: @escaping @MainActor @Sendable (UInt64) -> Void) {
        self.trialID = trialID
        self.notify = notify
    }

    package func reportLateDependencyAfterTearDown() {
        notify(trialID)
    }
}

@MainActor
package enum SimulationFactoryContext {
    @MainActor
    private final class Access {
        var handle: SimulationIsolationHandle?

        init(_ handle: SimulationIsolationHandle?) {
            self.handle = handle
        }
    }

    @TaskLocal private static var access: Access?

    package static func captureIsolationHandle() -> SimulationIsolationHandle? {
        access?.handle
    }

    package static func withIsolationHandle<System>(
        _ handle: SimulationIsolationHandle?,
        operation: @MainActor () async throws -> System
    ) async rethrows -> System {
        let slot = Access(handle)
        defer { slot.handle = nil }
        return try await $access.withValue(slot) { try await operation() }
    }
}
```

- open な `Access` を TaskLocal に入れ、正常帰還・throw・取消で factory が抜けた時に同期で `handle = nil` にする。単に TaskLocal の値を復元するだけでは、factory 内で作った子 Task が古い値を継承して後から取得できる。`defer` で共有の受け渡し口も閉じる。factory 内で適法に取得済みのハンドルは、以後の依存呼び出しの通知に使える。
- factory 外では探索通知ハンドルを取得できない。すべての `runTrial` 経路で isolationHandle の値を明示的に束縛する。現行の Action 専用の探索・縮小・replay と Simulation の具象 replay は既定の `nil` を渡す。内側の試行の実行と `tearDown` は `nil` のスコープで囲む。外側の factory に通知ハンドルがあっても、内側の replay の factory・送信・観測・`tearDown` からは取得できず、戻ると外側を復元する。ハンドルなしでもランタイムを構築できる。閉鎖後に新しい依存が呼ばれたら取り消し、探索水準の通知は行わない。試行内の `tearDown` の隔離報告は通常どおり扱う。
- `@testable` の内部テストで非 nil と既定 nil の `runTrial` を実行し、factory への配線と C1・入力検査の短絡を検証する。別モジュールのテスト用 factory と偽の2受信口では、同じ試行 ID で別探索の通知先を検査する。通知先は現在の TaskLocal ではなくハンドルの所有元。実探索の `trialID` 採番、遅延診断による次試行・縮小停止と v2 への出力は後続カードで通す。 [Phase 3 DESIGN.md §3.1・§3.3](../DESIGN.md#31-dependency保留イベント探索入口)

## 4. SPI の移行手順

1. `SimulationEvents.swift` に公開プロトコルを追加する変更で、`SimulationProbeSPI.swift` を削除し、すべての conformer を更新する。同名の SPI と公開型が同じモジュール内に並ぶ段階を作らない。`.simulationExplore`、固定 Action 配列の入口、`SimulationProbeExploration` も削除する。製品の `explore(simulationActions:…)` は SIM3 の責務。テストの入力は `Trace(steps: …)` に移し、探索エンジンに scripted 配列の分岐を残さない。
2. プローブの初期値は `.zero`、比較ケースの要求は固定の `effectID: 1, ordinal: 1`、endpoint は `"probe.search"`。入力 `7` を例えば `[7]` で照合する合成プロファイル、成功候補 `"ok"`、版 `1` を使う。ハッシュや実時計を使わない。タイマー用には期限 tick 5 の保留を作れる fixture を足す。外部 `.start` と試験用の内部応答を区別し、完了が適用されたときだけ内部経路で状態を変える。ログは外部 `send`、予約・適用、境界通知、snapshot、`tearDown` を別々に記録する。
3. `SimulationProbeTests` の探索・再生の肯定例を公開 replay に置き換える。境界列 `quiescent → parkedOnControlledWaits → quiescent`、適用1回、`tearDown` 1回、入力 ID・入力不一致、C2 先着、未知種別、Action 用入口の拒否、`kindName` の正規化を維持する。プローブの `terminalSimulationDiagnostic` は現在の固定診断を返し、対象外の fixture は `nil` を明示する。macOS 15 以降での現在 Task 自己照合も残す。
4. `SendCancellationTests.swift` の import を `@testable import StateCheckCore` に変える。`SimulationSendSystem` は時刻 `.zero` で空の `SimulationBoundary` を返し、同期の `applySimulationEvent` で予期しないイベントを記録し、`terminalSimulationDiagnostic` は明示的に `nil` を返す。具象 Action、choices、`simulationTrace:` の3引数ケースを保つ。これを見落とすと Core テストターゲットがコンパイルできない。
5. `rg -n 'SimulationProbeSPI|@_spi\(SimulationProbe\)|SimulationProbeEvent|SimulationProbeExploration|simulationExplore|simulationCompletion|availableSimulationEvents|\bsimulationEvent\b|probe\.eventMismatch' Sources Tests` の該当が0件になることを確認する。非 product の manifest と既存の可用性対照は保持。

[SimulationProbeTests.swift](../../../Tests/StateCheckSimulationProbeTests/SimulationProbeTests.swift) · [SendCancellationTests.swift:70–110](../../../Tests/StateCheckCoreTests/SendCancellationTests.swift#L70-L110) · [SendCancellationTests.swift:150–164](../../../Tests/StateCheckCoreTests/SendCancellationTests.swift#L150-L164)

## 5. 受け入れと担当の境界

| ID | SIM0 の合格条件 | 後続 |
| --- | --- | --- |
| T01.a 公開境界 | consumer から通常の `import StateCheckCore` だけで conformer、イベント初期化子、`Transition.simulation`、新旧の replay が macOS 14 配置先で型検査に通る。旧配置先で Task 照合の無条件呼び出しは availability 診断、ガード付きと macOS 15 配置先は成功。通常公開 API の既存宣言・関係の差分は0で、追加は §6.2 の範囲。普通の consumer から package 通知 API は不可。ルートの product/platforms/trait と Core 単独の TCA 非依存を維持する。 | Simulation product の consumer、SIM1 の照合入口と下位 OS の拒否、Apple 各最低 OS の実行、Linux での実ランタイム。 |
| T03.a 混在する trace | 固定の `.start(7) → completion` で外部 `send` は1回、イベント適用は1回、`sentStepCount = observedStepCount = 2`、`tearDown = 1`。各手で before / after の保留・最新発行情報、イベント手の `action == nil` と Action 形式 Contract の `notApplicable`、初期 Invariant と評価順を比較する。`advanceTime → timerWake` のメモリ内 trace も同期 fixture で実行する。内部応答を具象 Action に偽装した入力は fixture の `send` が状態を変える前に拒否する。通常の Action 専用 replay では Simulation メタデータを読まない。 | seed 付き候補選択・生成と coverage は SIM3、実 Task の応答配送は SIM1、仮想時計による実際の解除は SIM2、TCA は SIM6。 |
| T04.a factory 前 | 未知 kind、既知の kind とイベント種別の混在、欠けた payload、不正な期待値をそれぞれ作る。理由・位置、factory 0、手数0・実行0を確認する。設定不正は入力の検査より先に型付きで throw。旧 Action 入口は正常なイベントを `unknownStepKind` として拒否。 | JSON の schema / codec / envelope の事前検査は SIM4a。 |
| T04.b C2 と照合 | `start` の直後に ID、endpoint、方式・プロファイル、トークン、結果種別 / ID / 版、時刻を個別に1項目変えて表の理由を得る。2項目不正の組を1件加え、表で先の理由を確認。タイマーの ID・期限・未到達、進行先の飛び越しと到達済み待機も反例にする。どの不一致手も適用なしで後続未実行、送信・観測は従前の prefix、`tearDown = 1`。不一致の直前の観測で探索 Task を取消すと C2 が先に効く。適用自体が throw した手では送信だけ増える。 | 実依存、別プロセスと発行時入力モデルは SIM4b。 |
| T03 / T04 の終端回帰 | 最新状態の固定診断が `notQuiescent` のとき、後続 snapshot と評価は0。予算0でも現行の時間切れ理由に置き換えない。古い通知だけなら現在値を使う。初期 / 適用後の `.systemError` を `.makeSystem` / `.send` に分類する。初期境界と、初期観測済みの1手目の後で固定診断を返す例を作る。各例で `tearDown = 1`、`TrialEnd.reason` は固定診断に対応し、`interruptedOperation` はそれぞれ `.awaitBoundary(stepCount: 0)` / `.awaitBoundary(stepCount: 1)`、`lastObservedStepCount` は `nil` / `0` と比較する。即時に返る古い通知の回帰では、再待機前の譲渡でキューに載った MainActor の作業が進み、次の再判定で観測できることを確認する。既存の Action 送信中取消の3ケースは、送信2・観測1・終了1を維持する。 | T09 のランタイム自身の拒否・隔離は SIM1、候補停止は SIM5。 |
| 接続の回帰 | `SimulationFactoryContextTests` で factory 内でのみ取得、正常終了・throw・取消後に遅れて継承した子からは取得不可。取得済みのハンドルは別 scope の同じ試行 ID から呼んでも元の受信口だけに通知。factory 外と public replay の factory 内はハンドルなしで構築可能。replay を外側の scope から呼んでも通知先は `nil`、戻ったら外側は復元。拒否された具象 trace から factory 呼び出しは0回。 | 本物の依存が終了後に `CancellationError` を返すことと T14 の探索停止は SIM1 / SIM3 / SIM5。 |
| 接続の回帰（内部 Runner） | `SimulationTrialFactoryContextTests` は `@testable import StateCheckCore` で、固定 `TrialPlan` と偽の通知先を使い内部 `runTrial` を呼ぶ。(a) 非 nil のハンドルを factory 内で `===` で確認し、正常帰還後は外側の scope が復元される。(b) C1 の期限切れと事前取消で factory 0・通知 0。(c) `invalidInput` が拒否する不正な具象 trace で factory 0・通知 0。(d) 子 Task が factory 中に同一ハンドルを取得したことを同期してから factory が throw する。終了後にゲートを開け、同じ子 Task から新規取得できないことを確認する。(e) 入れ子の replay では factory・送信・観測・`tearDown` で外側のハンドルを取得できない。(f) 内部の `maxSteps` を0・1・全手数に設定し、送信する前方の手と停止理由を照合する。通知 0 は SIM1 以降の回帰用の検査。 | 実探索が試行 ID を採番して渡し、診断で停止する検証は SIM3 / SIM5。 |
| T12 の v1 出力の回帰 | 公開イベントを含む `Trace.document(codec:)` は `unsupportedStepKind` と位置を返す。先行 Action の codec は未実行。`@testable` の fixture で同じイベント入り trace を返す反例付き `ExplorationResult` を組み、`result.document(codec:stateCodec:)` でも埋め込み trace の同じ理由と位置で拒否する。Action だけの出力は既存ゴールデンに一致。 | v2 の書き出しと v1 の回帰継続は SIM4a。 |

## 6. 検証コマンド

### 6.1 ビルドとテストのマトリクス

以下は**実装後の検証**。リポジトリルートから Bash で実行する。`SCRATCH` は指定されたリポジトリ外の作業領域、`WORK` は今回の作業 ID。実装 PR の `BASE` には統合先と HEAD の `git merge-base` を指定する。X126 の試作を再現するときだけ `WORK=x126`、`BASE=2715068` とする。下の共通セットアップの後、ホストに対応するセルを同じシェルで続ける。copy とキャッシュはセルごとに分ける。コマンドを `tee` に流しても終了コードを落とさない。macOS の TCA 有効側は現行 CI の 1.26.0 / 1.26.2 に固定し、クリーン解決にはネットワークを使う。 [PR-TCA2 §6](../../phase2/cards/PR-TCA2.md#6-検証コマンド) · [現行 CI](../../../.github/workflows/ci.yml#L174-L221)

```bash
set -euo pipefail
: "${SCRATCH:?Set SCRATCH to the assigned external workspace}"
ROOT="$PWD"
: "${WORK:?Set WORK to the assigned work ID}"
: "${BASE:?Set BASE to the merge base with the PR target}"
mkdir -p "$SCRATCH/$WORK"
CHECK="$(mktemp -d "$SCRATCH/$WORK/sim0-verify.XXXXXX")"
SWIFT=(swift)
if [[ "$(uname -s)" == Darwin ]]; then SWIFT=(xcrun swift); fi
INPUTS=(Package.swift Sources Tests README.md docs/schemas docs/phase2/MIGRATION.md Examples)
OFF=(--disable-default-traits)
TEST_SCOPE=(
  Tests
  ':(exclude)Tests/StateCheckSimulationProbeTests/SimulationProbeTests.swift'
  ':(exclude)Tests/StateCheckSimulationProbeTests/SimulationFactoryContextTests.swift'
  ':(exclude)Tests/StateCheckCoreTests/SimulationTrialFactoryContextTests.swift'
  ':(exclude)Tests/StateCheckCoreTests/SendCancellationTests.swift'
  ':(exclude)Tests/StateCheckCoreTests/TraceWireTests.swift'
)
git --no-optional-locks diff --exit-code "$BASE" -- Package.swift
git --no-optional-locks diff --exit-code "$BASE" -- "${TEST_SCOPE[@]}"
test -z "$(git --no-optional-locks ls-files --others --exclude-standard -- "${TEST_SCOPE[@]}")"

copy_work() {
  mkdir -p "$1"
  tar --exclude .git --exclude .build --exclude .swiftpm -cf - "${INPUTS[@]}" |
    tar -xf - -C "$1"
}
copy_base() {
  mkdir -p "$1"
  git --no-optional-locks -C "$ROOT" archive "$BASE" "${INPUTS[@]}" |
    tar -xf - -C "$1"
}
spm() {
  local area="$1" root="$2" command="$3"
  shift 3
  mkdir -p "$area/tmp" "$area/xdg"
  TMPDIR="$area/tmp" XDG_CACHE_HOME="$area/xdg" \
  CLANG_MODULE_CACHE_PATH="$area/clang" SWIFTPM_MODULECACHE_OVERRIDE="$area/swift" \
    "${SWIFT[@]}" "$command" --package-path "$root" --disable-sandbox --manifest-cache none \
      --scratch-path "$area/build" --cache-path "$area/cache" \
      --config-path "$area/config" --security-path "$area/security" "$@"
}

no_tca_artifacts() {
  test -z "$(find "$1" -name 'StateCheckTCA*.swiftmodule' -o -name 'libStateCheckTCA.*' -o -path '*/StateCheckTCA*.build/*.o')"
}

no_tca_resolution() {
  local lock="$1"
  shift
  test -z "$(find "$@" -iname '*composablearchitecture*' -o -iname '*swift-composable-architecture*')"
  if [[ -f "$lock" ]] && grep -Fq 'swift-composable-architecture' "$lock"; then
    return 1
  fi
}
```

先に manifest と §2 の所有範囲外のテストを基点と照合する。所有範囲外のテストは既存公開 API のソース互換の対照になる。macOS の trait 無効セルは Core 単独とルート全体を分ける。Core 単独では TCA モジュール・ライブラリ・オブジェクトがないことを確認する。全体ビルドで生成される空の TCA モジュールは CI と同じ扱いとし、TCA パッケージの取得や pin、実行対象の TCA テストがないことを別に確認する。 [macOS CI](../../../.github/workflows/ci.yml#L49-L61)

```bash
copy_work "$CHECK/after"
copy_base "$CHECK/base"
spm "$CHECK/core-only" "$CHECK/after" build "${OFF[@]}" --target StateCheckCore
no_tca_artifacts "$CHECK/core-only/build"
spm "$CHECK/after-off" "$CHECK/after" package "${OFF[@]}" resolve
spm "$CHECK/after-off" "$CHECK/after" package "${OFF[@]}" show-dependencies --format json > "$CHECK/off-graph.json"
python3 - "$CHECK/off-graph.json" <<'PY'
import json, pathlib, sys
graph = json.loads(pathlib.Path(sys.argv[1]).read_text())
assert graph["dependencies"] == graph["traits"] == []
PY
spm "$CHECK/after-off" "$CHECK/after" build "${OFF[@]}" --build-tests
spm "$CHECK/after-off" "$CHECK/after" test "${OFF[@]}" --skip-build list > "$CHECK/off-tests.txt"
if grep -Eq 'StateCheckTCATests' "$CHECK/off-tests.txt"; then exit 1; fi
spm "$CHECK/after-off" "$CHECK/after" test "${OFF[@]}" --skip-build 2>&1 | tee "$CHECK/off-test.log"
for suite in SimulationProbeTests SimulationFactoryContextTests SimulationTrialFactoryContextTests; do
  grep -Fq "$suite" "$CHECK/off-tests.txt"
  grep -Fq "Suite $suite passed" "$CHECK/off-test.log"
done
test -n "$(find "$CHECK/after-off/build" -name StateCheckTCA.swiftmodule)"
test -n "$(find "$CHECK/after-off/build" -name StateCheckTCATests.swiftmodule)"
no_tca_resolution "$CHECK/after/Package.resolved" "$CHECK/core-only" "$CHECK/after-off"
spm "$CHECK/base-off" "$CHECK/base" build "${OFF[@]}" --build-tests
```

macOS の有効セルは次を同じシェルで続ける。`packageHasNoExternalDependencies` は trait 無効専用の対照なので、有効セルでだけ除外する。TCA は今回の機能接続の対象外だが、import・型推論・公開 API の回帰を両版で確認する。pin 検査で版と checkout の revision を照合し、strict build/test の前後で lockfile を比較する。 [CI の pin 検査](../../../.github/workflows/ci.yml#L198-L210)

```bash
for version in 1.26.0 1.26.2; do
  area="$CHECK/tca-$version"
  work="$area/package"
  copy_work "$work"
  spm "$area/after" "$work" package --traits TCA resolve
  spm "$area/after" "$work" package --traits TCA resolve swift-composable-architecture --version "$version"
  cp "$work/Package.resolved" "$area/resolved"
  strict=(--only-use-versions-from-resolved-file --traits TCA)
  revision="$(python3 - "$area/resolved" "$version" <<'PY'
import json, pathlib, sys
pins = json.loads(pathlib.Path(sys.argv[1]).read_text())["pins"]
pin, = [p["state"] for p in pins if p["identity"] == "swift-composable-architecture"]
assert pin["version"] == sys.argv[2] and pin["revision"]
print(pin["revision"])
PY
)"
  spm "$area/after" "$work" build "${strict[@]}" --build-tests
  spm "$area/after" "$work" test "${strict[@]}" --skip-build list > "$area/tests.txt"
  grep -Eq 'StateCheckTCATests' "$area/tests.txt"
  grep -Eq 'SimulationProbeTests' "$area/tests.txt"
  grep -Eq 'SimulationFactoryContextTests' "$area/tests.txt"
  grep -Eq 'SimulationTrialFactoryContextTests' "$area/tests.txt"
  spm "$area/after" "$work" test "${strict[@]}" --skip-build \
    --skip 'CoreDependencyTests.*packageHasNoExternalDependencies' 2>&1 | tee "$area/test.log"
  cmp "$area/resolved" "$work/Package.resolved"
  test "$(git --no-optional-locks -C "$area/after/build/checkouts/swift-composable-architecture" rev-parse HEAD)" = "$revision"

  copy_base "$area/base-package"
  cp "$area/resolved" "$area/base-package/Package.resolved"
  spm "$area/base" "$area/base-package" build "${strict[@]}" --product StateCheckTCA
  cmp "$area/resolved" "$area/base-package/Package.resolved"
done
```

Linux は CI と同じ Ubuntu 24.04 の `swift:6.4.2-noble` コンテナで、次のブロックを実行する。manifest とテストの git 照合はホスト側で1回行う。コンテナ内では共通セットアップの変数の初期化と `copy_work` 以降の関数定義を使う。`copy_base` は Linux セルから呼ばれない。CI の native build system と既定 trait を使う。Core 単独セルで `StateCheckCoreTests`、統合セルで既定構成の全テストを実行する。統合セルの一覧と合格ログで Core 側の `SimulationTrialFactoryContextTests` とプローブ側の `SimulationProbeTests` / `SimulationFactoryContextTests` を確認する。Apple SDK の可用性・symbol graph と TCA 有効セルは macOS に限る。Linux を実行できない場合は未検証と記録する。SIM1 の Task 照合・待機ランタイムは担当外。 [CI の Linux セル](../../../.github/workflows/ci.yml#L71-L147)

```bash
swift --version
linux_core="$CHECK/linux-core"
core_package="$linux_core/package"
copy_work "$core_package"
spm "$linux_core/core" "$core_package" build --target StateCheckCore
no_tca_artifacts "$linux_core/core/build"
spm "$linux_core/tests" "$core_package" package resolve
spm "$linux_core/tests" "$core_package" test --filter StateCheckCoreTests 2>&1 | tee "$linux_core/core-test.log"
grep -Eq 'Suite SimulationTrialFactoryContextTests passed' "$linux_core/core-test.log"
no_tca_resolution "$core_package/Package.resolved" "$linux_core/core" "$linux_core/tests"

linux_integration="$CHECK/linux-integration"
integration_package="$linux_integration/package"
copy_work "$integration_package"
spm "$linux_integration/run" "$integration_package" package resolve
spm "$linux_integration/run" "$integration_package" build --build-tests
spm "$linux_integration/run" "$integration_package" test list > "$linux_integration/tests.txt"
if grep -Fq StateCheckTCATests "$linux_integration/tests.txt"; then exit 1; fi
spm "$linux_integration/run" "$integration_package" test 2>&1 | tee "$linux_integration/test.log"
for suite in SimulationTrialFactoryContextTests SimulationProbeTests SimulationFactoryContextTests; do
  grep -Fq "$suite" "$linux_integration/tests.txt"
  grep -Fq "Suite $suite passed" "$linux_integration/test.log"
done
test -n "$(find "$linux_integration/run/build" -name StateCheckTCA.swiftmodule)"
test -n "$(find "$linux_integration/run/build" -name StateCheckTCATests.swiftmodule)"
no_tca_resolution "$integration_package/Package.resolved" "$linux_integration/run"
```

### 6.2 公開 API 差分と可用性

macOS の同一ツールチェーンで通常の symbol graph を抽出する。基点だけを `-include-spi-symbols` 付きでも抽出し、SPI の陽性対照を取る。比較は PR-P3 §6.2 の考え方と同じく、`precise` ID、宣言断片、アクセス、型制約、可用性、関係を保持し、文書コメント・ソース位置だけを除く。Core は既存項目の変更・削除0と許可した追加、Testing と TCA は各セルで増減・変更0。 [PR-P3 §6.2](../../phase1/cards/PR-P3.md#62-通常の公開-api-差分-0)

```bash
extract_api() {
  local area="$1" package="$2" dir="$3" module="$4" bin
  shift 4
  bin="$(spm "$area" "$package" build "$@" --show-bin-path)"
  mkdir -p "$dir" "$area/symbol-cache"
  TMPDIR="$area/tmp" xcrun swift symbolgraph-extract -minimum-access-level public \
    -module-name "$module" -target "$(uname -m)-apple-macosx14.0" \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" -module-cache-path "$area/symbol-cache" \
    -I "$bin" -I "$bin/Modules" -output-dir "$dir"
}
for module in StateCheckCore StateCheckTesting; do
  extract_api "$CHECK/base-off" "$CHECK/base" "$CHECK/api/base/off" "$module" "${OFF[@]}"
  extract_api "$CHECK/after-off" "$CHECK/after" "$CHECK/api/after/off" "$module" "${OFF[@]}"
done
for version in 1.26.0 1.26.2; do
  area="$CHECK/tca-$version"
  extract_api "$area/base" "$area/base-package" "$CHECK/api/base/$version" StateCheckTCA \
    --traits TCA --only-use-versions-from-resolved-file
  extract_api "$area/after" "$area/package" "$CHECK/api/after/$version" StateCheckTCA \
    --traits TCA --only-use-versions-from-resolved-file
done
bin="$(spm "$CHECK/base-off" "$CHECK/base" build "${OFF[@]}" --show-bin-path)"
mkdir -p "$CHECK/api/base/spi" "$CHECK/base-off/symbol-cache"
TMPDIR="$CHECK/base-off/tmp" xcrun swift symbolgraph-extract -minimum-access-level public \
  -include-spi-symbols -module-name StateCheckCore -target "$(uname -m)-apple-macosx14.0" \
  -sdk "$(xcrun --sdk macosx --show-sdk-path)" -module-cache-path "$CHECK/base-off/symbol-cache" \
  -I "$bin" -I "$bin/Modules" -output-dir "$CHECK/api/base/spi"
```

```bash
python3 - "$CHECK/api" <<'PY'
import json
from pathlib import Path
import sys

api = Path(sys.argv[1])
root_types = {
    "SimulationEventID", "SimulationInstant", "InputMatch", "SimulationOutcome",
    "SimulationBoundary", "SimulationEvent", "SimulationTransition",
    "SimulationTerminalDiagnostic", "SimulationEventSystem",
}
extension_members = {
    ("TraceStep", "event"), ("TraceStep", "init(event:)"),
    ("TraceStepKind", "dependencyCompletion"), ("TraceStepKind", "advanceTime"),
    ("TraceStepKind", "timerWake"), ("Transition", "simulation"),
    ("TraceEncodingFailure", "Code", "unsupportedStepKind"),
}
reasons = {
    "eventNotPending", "eventEndpointMismatch", "eventInputProfileMismatch",
    "eventInputMismatch", "eventOutcomeUnavailable", "virtualTimeMismatch",
}
extension_members.update(("InvalidTraceReason", "Code", name) for name in reasons)
entry = ("replay(simulationTrace:specification:observationBudget:makeSystem:)",)

def read(path, module):
    main = path / f"{module}.symbols.json"
    assert main.is_file(), main
    assert json.loads(main.read_text())["symbols"], main
    symbols, relationships = {}, {}
    for file in sorted([main, *path.glob(f"{module}@*.symbols.json")]):
        graph = json.loads(file.read_text())
        for symbol in graph["symbols"]:
            key = (file.name, symbol["identifier"]["precise"])
            symbols[key] = {k: v for k, v in symbol.items() if k not in {"location", "docComment"}}
        for relation in graph["relationships"]:
            relationships[(file.name, json.dumps(relation, sort_keys=True))] = relation
    return symbols, relationships

for cell, module in (
    ("off", "StateCheckCore"), ("off", "StateCheckTesting"),
    ("1.26.0", "StateCheckTCA"), ("1.26.2", "StateCheckTCA"),
):
    old, old_rel = read(api / "base" / cell, module)
    new, new_rel = read(api / "after" / cell, module)
    removed = old.keys() - new.keys()
    changed = {k for k in old.keys() & new.keys() if old[k] != new[k]}
    assert not removed and not changed and old_rel.keys() <= new_rel.keys(), (cell, module, removed, changed)
    added = new.keys() - old.keys()
    added_paths = {tuple(new[k]["pathComponents"]) for k in added}
    if module == "StateCheckCore":
        assert {(name,) for name in root_types} | extension_members | {entry} <= added_paths, added_paths
        assert all(p[0] in root_types or p in extension_members or p == entry for p in added_paths), added_paths
        identifiers = {new[k]["identifier"]["precise"] for k in added}
        for key in new_rel.keys() - old_rel.keys():
            relation = new_rel[key]
            assert {relation["source"], relation["target"]} & identifiers, relation
        spi, _ = read(api / "base" / "spi", module)
        assert entry in {tuple(s["pathComponents"]) for s in spi.values()}, "missing base SPI replay"
        assert entry not in {tuple(s["pathComponents"]) for s in old.values()}, "base SPI leaked"
    else:
        assert not added and old_rel == new_rel, (cell, module, added_paths)
    print(cell, module, len(old), "->", len(new))
PY
```

Swift の graph でオーバーロードの表示名や所属ファイル名が変わった場合は、`precise` ID と宣言断片を開いて原因を記録する。新しい型に付いた自動合成メンバーの関係は許可し、無関係な既存項目の差分を許可リストに入れない。通常 graph が空のままでの合格や、古い SPI が public graph に残ったままでの合格は認めない。末尾の `rg`（§4）も実行する。

T01 の陽性・陰性対照では拡張子 `.swift` の consumer を `$CHECK` に作る。陽性ファイルは §3.1 の conformer を通常 import から実装し、§3.2 の replay を呼ぶ。ほかに `import StateCheckCore` して `@MainActor` の関数から `SimulationFactoryContext.captureIsolationHandle()` を参照する負例、`import StateCheckSimulationProbe` して `currentTaskMatchesItself()` をガードなし / `if #available` 付きで呼ぶ対照を作る。次の関数で型検査し、成功した対照と陰性診断を残す。package API は同一ソースを `StateCheckCore` のコピーと同じ package name（この手順のコピー名は `after`）と外部 package name の両方で型検査する。同一名の陽性対照で、名前の誤記による偽の合格を防ぐ。package name が異なるビルド構成を使った場合は、Core のコンパイラ引数で実値を確認して合わせる。陰性は別の構文エラーや module 解決エラーでは成立しない。 [PR-P3 §6.1](../../phase1/cards/PR-P3.md#61-可用性の陽性陰性対照)

```bash
bin="$(spm "$CHECK/after-off" "$CHECK/after" build "${OFF[@]}" --show-bin-path)"
mkdir -p "$CHECK/client-cache"
typecheck() {
  local minimum="$1" source="$2" package_name="${3:-SIM0Consumer}"
  TMPDIR="$CHECK/after-off/tmp" xcrun swiftc -swift-version 6 -package-name "$package_name" \
    -target "$(uname -m)-apple-macosx$minimum" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -module-cache-path "$CHECK/client-cache" -I "$bin" -I "$bin/Modules" -typecheck "$source"
}
typecheck 14.0 "$CHECK/PublicConsumer.swift"
typecheck 14.0 "$CHECK/GuardedTaskIdentity.swift"
typecheck 15.0 "$CHECK/UnguardedTaskIdentity.swift"
if typecheck 14.0 "$CHECK/UnguardedTaskIdentity.swift" > "$CHECK/task-availability.log" 2>&1; then exit 1; fi
grep -Eq 'currentTaskMatchesItself.*only available.*macOS 15' "$CHECK/task-availability.log"
typecheck 14.0 "$CHECK/PackageOnlyConsumer.swift" after
if typecheck 14.0 "$CHECK/PackageOnlyConsumer.swift" > "$CHECK/package-only.log" 2>&1; then exit 1; fi
grep -Eq 'SimulationFactoryContext.*(inaccessible|in scope)|cannot find .*SimulationFactoryContext' "$CHECK/package-only.log"
```

### 6.3 X126 の先行試作

macOS 27.2.1（arm64）、Xcode 27.2（27B52）、Apple Swift 6.4.2。`$SCRATCH/x126/` の開発用コピーと小さいモジュールだけで確認した。

| 試作 | 実測 | この試作で未検証の範囲 |
| --- | --- | --- |
| S0-A 現行の対照 | `2715068` をコピーして trait 無効で `SimulationProbeTests` を実行し10件合格。通常の import からは `SimulationEventSystem` が見えない。macOS 14 配置先で既存 Task 照合の無条件呼び出しは終了1、ガード付きと macOS 15 配置先では終了0。 | 追加 API、最低 OS 上での実行、実ランタイム、TCA 有効側。 |
| S0-B 公開シグネチャ | コピーで旧 SPI プロトコルを一時改名し、§3.1 の値型・能力と `TraceStep.event`、`Transition.simulation`、新 replay の署名を重ねた。Core の build と通常 import の macOS 14 配置先の型検査は終了0。Core の通常 graph は基点663 → 試作760、既存宣言の削除・変更と既存関係の削除は0。基点の SPI 付き graph は679。未移行の全テストの build は終了1で、`SendCancellationTests.swift` の `SimulationSendSystem` が新能力に適合しないことを確認した。 | 新 replay 本体は署名のみ。旧 SPI の完全削除、製品の API 差分、状態観測・照合・v1 抑止は実装後に検証。 |
| S0-C factory スコープ | §3.3 のコードを独立モジュールとして Swift 6、macOS 14 配置先でコンパイル。別モジュールを同じ package name でリンクし、環境の macOS 上で実行。入れ子の `nil`、正常帰還 / throw の後に継承した Task が取得できないこと、同じ ID を持つ2受信口で元の受信口だけに届くことを確認。異なる package name から参照した型検査は想定どおり終了1。 | Core の `runTrial` との配線、取消時の Core 回帰、実際の replay/factory 外のランタイムと隔離処理、最低 OS と Linux での実行。 |
| S0-D v1 出力の対照 | S0-B のコピーで未移行の取消 fixture を一時改名した試作 SPI に合わせ、新しい公開時刻進行イベントを現行 writer に渡した。テスト1件が終了0で、v1 に `advanceTime` の kind が残る一方、イベントの payload は保持されないことを確認した。 | §3.2 の拒否分岐と Action v1 ゴールデンの実装後の検査。 |

### 6.4 X128 の内部 Runner 試作

macOS 27.2.1（arm64）、Xcode 27.2（27B52）、Apple Swift 6.4.2。対象は `$SCRATCH/x128/trial/` の Core（基点 `2715068`）。X126 の factory scope を移し、既存の `runTrial` と `TrialExecution.run` に optional ハンドルを通した。trait 無効の `SimulationTrialFactorySpikeTests` は終了0、5件合格。同じ試作コピーで `--filter StateCheckCoreTests` を実行すると、この5件を含む251件が合格した。ログは `$SCRATCH/x128/logs/run-trial.log` と `$SCRATCH/x128/logs/trial-core-tests.log`。

- `@testable import StateCheckCore` から内部入口を呼び、非 `nil` の同一性、入れ子の既定 `nil` と外側の復元を確認した。C1 の期限切れと事前取消では factory・通知とも0件。既存の Action 用具象 trace の未知 kind でも factory・通知とも0件。通知 0 は SIM1 以降の回帰用の検査。factory が throw した後でゲートを開け、継承した子 Task からハンドルが取得できないことを確認した。取消テストの子 Task からは `Sendable` の停止理由だけを返した。
- 同じ通常 import の consumer を試作 Core と同じ package name（`trial`）で型検査すると終了0、外部名（`SIM0Consumer`）では終了1で `cannot find 'SimulationFactoryContext' in scope`。配備先指定は両方 macOS 14。
- SIM0 の Simulation 用入力検査と public replay の配線、型付きイベント処理、v1 writer の変更、製品版の全検証セルは未実装・未検証。

## 7. 実装分割、停止条件と記録

### 7.1 分割と規模

| 順 | 内容 | 規模の目安 |
| --- | --- | --- |
| 0a | 公開値型、プロトコル、`TraceStep`、`Transition` と旧 SPI 名の同時置換。v1 writer の拒否と非 SPI conformer の型検査。 | M、値型と既存宣言の接続 |
| 0b | メモリ内 replay、検査と C2 / C3 の配線、旧プローブと取消の回帰移行。 | M、Runner と回帰の中心 |
| 0c | factory スコープ、通知分離、API 比較とマトリクス。 | S〜M、パッケージ境界と試験 |

全体は設計の M を出発点とする。0a と 0b の完成品は同じ PR に入れ、旧 SPI が参照できる状態と新公開型の同名衝突を基点として残さない。0c の scope の単体検証は並行して作成可能だが、配線の検査は 0b の後に行う。

### 7.2 停止条件と要判断

- `SimulationEvent` は public enum の case 3つに固定する（選択上の種類は成功・失敗を分けた4種）。case の追加は利用者の網羅的な `switch` を壊すため破壊的変更として扱う。wire 上の `TraceStepKind` は未知の種別を扱える開いた集合を維持する。
- 新しい public API を使うために Package の最低 OS、既存 `TestSystem`、Action 専用シグネチャ、公開 enum の既存 case を変える必要が出た場合は、差分と再現コマンドを記録して設計を確認する。
- 正常な既存 API graph に削除・変更がある、Action v1 ゴールデンに変化がある、C2 から同期適用まで中断点を除けない、または §5 の内部 Runner テストで factory 終了後の子 Task が新しくハンドルを取得できる場合は、実装で解消してから完了判定する。基点でも失敗する環境は同じ条件で対照を取り、結果を区別する。
- 通知先の受け渡しは §3.3 を採用する。factory 引数への明示注入は分かりやすいが、公開シグネチャを増やす。アダプターのプロトコルに注入用メンバーを足すと型で入口は分かるが、構築中に作る依存へ渡す手順が増える。scope の明示失効を含むパッケージ内 TaskLocal が U3.1 の既存入口維持と両立する。
- このカードに残る実装時の選択は内部共有ヘルパーの名前と配置。公開 API の追加や他カードの責務への繰り上げが必要になった場合は、その理由を記録する。SIM1 の `start(execution:operation:)` と T07 の宣言省略の型検査は本カードの受け入れ外。

### 7.3 実装時の記録欄

| 項目 | 実装時に記入 |
| --- | --- |
| 基点、検証対象、変更したファイル | 基点は `3f16da8`。X130 の 0a・0b・0c は§2 の所有18ファイルと本カード・DESIGN。X132 では X131 の指摘を `TrialRunner.swift`・`SimulationEvents.swift`・`SimulationProbe.swift`・`SimulationTrialFactoryContextTests.swift`・本カード・DESIGN に反映。検証用のコピー、成果物、ログは `$SCRATCH/x132/`。 |
| 実行 OS / toolchain / SDK、配置先、trait、pin と revision | macOS 27.2.1（26B131、arm64）、Xcode 27.2（27B52）、Swift 6.4.2、Swift 6 language mode、macOS SDK 27.2。consumer は macOS 14 / 15 配置先。trait 無効の依存・trait はともに空。TCA 1.26.0 は `e2fa1df6cd9eec6fa6314aa20513e47da576f24e`、1.26.2 は `377da4061db10d26337a71bb279c506bb951f50f`。各版とも checkout と pin が一致し、厳密ビルド・テスト後の lockfile が一致。 |
| build / test / typecheck のコマンドと終了、T01・T03・T04・T12 および scope のテスト名 | X132 の macOS セルはすべて終了0。Core 単独 `build --target StateCheckCore` で TCA 成果物0件。全体 `build --build-tests`・`test --skip-build` は trait 無効316件、TCA 有効は各356件（TCA 各41件）合格。基点の trait 無効は296件合格。T01 の `PublicConsumer.swift`・ガード付き14／ガードなし15・同一 package name は終了0。T03・T04 の `SimulationProbeTests`、scope の `SimulationFactoryContextTests` と `SimulationTrialFactoryContextTests`、`SendCancellationTests` の3入口取消、T12 の `TraceWireTests` と v1 ゴールデンも全セルで合格。コマンド全文・テスト名は `$SCRATCH/logs/X132-report.md`。 |
| Core・Testing・TCA の通常 graph と SPI 陽性対照、想定した追加、既存差分 | X132 の §6.2 は終了0。基点比では Core 663→766、追加103は許可範囲内。関係986→1129、追加143は新シンボルに接続。基点の SPI 付き Core は679で旧 replay を検出。Testing は9→9（関係10→10）、TCA は両版45→45（関係67→67）。基点の既存宣言・関係の削除・変更0件。X130 製品比も宣言・関係の差分0件。旧 SPI の検索は0件。 |
| 対照の失敗内容、既知 issue・skip、未検証セル、後続カードへの申し送り | `simulationRetryLetsQueuedMainActorWorkRun` は修正前に終了1（C3 が約2秒で観測予算切れ、観測0手）、修正後は終了0（観測1手）。ガードなし14は Task 照合の可用性診断で終了1。外部 package name は `SimulationFactoryContext` がスコープ外で終了1。Swift コンパイラ警告0件。TCA の macOS キャッシュ DB に読み取り専用の診断が出たが各セルは終了0。既知 issue 6件、計測テスト skip 5件、TCA 有効は依存なし対照1件を除外。Linux は未検証（CI で確認）。最低 OS の実行は未検証。SIM1 は factory で取得した通知先と C3 の再通知待機契約を引き継ぐ。 |

## 8. レビューで見ること

- 公開 conformer とメモリ内 replay の成立を、非 SPI client と既存 Action API の同じ検証セルで確認できるか。
- 不一致の理由・位置、C2 先行、同期適用、C3 の再判定がテストの prefix と一致し、v1 の保存でイベントが失われないか。
- メタデータを snapshot と同じ観測に結び付け、普通の Action 専用 replay には混入させていないか。
- factory の継承 scope が閉じ、正規に取り込んだ通知先だけが残るか。外側の探索を内側の replay が使う余地がないか。
- マトリクスの証跡が製品の実装と一致し、X126 / X128 の試作と製品の完了条件を区別できるか。
