# PR-TCA1 — 型付き Effect、境界と終了契約

- 作成　Codex（Task X44、2026-12-06）
- 基点　`main` の `30dd560`（旧 `bd53cd2`）。先行カードは PR-TCA0。
- 2026-12-06 の決定　カードはこの1ファイルに置き、PR-TCA1a（§3）、PR-TCA1b（§4）の順に直接コミットする。結果は §5 に記録する。 [D45 レビュー](PR-TCA1-review.md)
- 根拠　[Phase 2 DESIGN §3–8](../DESIGN.md#3-公開-api-案)・[D31 の対応と再確認](../DESIGN-review.md#対応codex)・[PR-TCA0 のカード](PR-TCA0.md)・[PR-TCA0 実装レビュー](PR-TCA0-impl-review.md)

## 1. 目的と範囲

試行ごとの通常の TCA `Store` を `TestSystem` として使い、`StoreEffect` が生成する有限の `.run` を本体の終了まで追跡する。同期の `.none` と内部 Action を送る `.send`、配送停止、試行専用 Dependency の切断、隔離の確認までを契約として定める。PR-TCA1a で T14、T11、両版の isolation を記録し、U2.5 (b) の必要性を再評価する。PR-TCA1b で内部の生成・配送・観測を実装し、PR-TCA1c で終了・隔離と公開 API の受け入れを揃える。境界は U2.6 (a)、対応 Effect は U2.2 (a) に従う。

| 後続 | 担当範囲 |
| --- | --- |
| PR-TCA2 | 状態依存の外部 Action 生成、内部 Action を含む具体トレースの拒否・診断、実 Store 経由の送信中取消の受け入れ、Plain Swift との比較・探索・縮小・再生、並列試行の回帰（T03、T09、T10、T12）。外部入力述語と送信前後の取消チェックは PR-TCA1b で実装する。 |
| PR-TCA3 | README、移行ガイド、実行可能な利用側の例、local Git / HTTPS と Xcode からの導入、T11 の利用側受け入れ（T02、T11、T13）。 |
| Phase 3 以降 | 制御待機、仮想時間、非同期イベント探索、Task 照合。raw Effect や未移行の合成 reducer の取り込み、合成・ID 取消の追跡、長寿命購読中の観測や参照型 State は初回対応の外。 |

## 2. 所有ファイル

PR-TCA1a は新規の `StoreRuntimeIssueTests.swift`、T11 の独立スパイク、このカードの T14・T11・isolation の結果を担当する。ルートの `Package.swift` は基点の内容を使う。§5.2 の分割に従い、PR-TCA1b は内部の生成・配送・観測と T04–T07 を担当し、既存の T01 を再検証する。PR-TCA1c は `TestSystem` 適合、終了・隔離、T08、公開 API と型付き T01 への移行を担当する。

| ファイル | 変更 |
| --- | --- |
| `Package.swift` | 既存。1a は基点 `30dd560`（旧 `bd53cd2`）とバイト一致。`import ComposableArchitecture` 経由で T14 の reporter API を使う（§3.1）。 |
| `Sources/StateCheckTCA/StateCheckTCA.swift` | 既存。1c で仮の `SynchronousStoreSystem` を削除し、下記の `StoreSystem.swift` に置き換える。 |
| `Sources/StateCheckTCA/StoreSystem.swift` | 1b で内部の `StoreSystem`、`StoreSystemError`、`NonExternalActionError` を追加し、Store、入力述語、同期の reducer 橋渡し、StoreTask、境界を実装する。1c で `TestSystem` に適合し、終了・隔離と公開 API を揃える。 |
| `Sources/StateCheckTCA/StoreEffect.swift` | 1b で内部の `StoreEffect`、理由と制限付き送信口、製品用 `asEffect()`、試行への内部変換を実装する。公開は 1c。 |
| `Sources/StateCheckTCA/EffectTracker.swift` | 1b で試行状態、個別 ID、配送ゲート、診断、期限・取消・変更通知の待機を内部実装する。1c で終了の追跡と公開メンバーを揃える。登録・変更・閉鎖の操作はアダプター内部に置く。 |
| `Sources/StateCheckTCA/StoreDependencyScope.swift` | 1c で公開の試行専用 Dependency ラッパー、ゲート閉鎖エラー、隔離根拠の内部集約を追加する。 |
| `Tests/StateCheckTCATests/StoreSmokeTests.swift` | 既存の T01 を 1b で再検証する。1c で通常の `import StateCheckTCA` と型付き公開 API に移行し、既存の `SmokeFixture.swift` を再利用する。CI が検出する `StateCheckTCATests.StoreSmokeTests` と `Suite StoreSmokeTests passed` は維持する。 |
| `Tests/StateCheckTCATests/StoreEffectFixture.swift` | 1b で T04–T07 用の `@ObservableState`、Action、ネイティブ Store の対照、ゲートを追加する。T08 用の試行専用依存キーは 1c。マクロのあるファイルに `StateCheckCore` を import しない。 |
| `Tests/StateCheckTCATests/StoreEffectTests.swift` | 1b で T04–T07 の型付き契約と観測結果を内部 API で検査する。追跡器の計測点と T06 の時計注入には内部入口を使う。 |
| `Tests/StateCheckTCATests/StoreIsolationTests.swift` | 1c で T08、起動前後の取消と依存隔離の検査を追加する。 |
| `Tests/StateCheckTCATests/StoreRuntimeIssueTests.swift` | 1a で T14 を追加する。`import ComposableArchitecture` 経由で `withIssueReporters`／`IssueReporter`／`IssueSeverity` を使う。ファイル内 private の `ProbeAction`・`EffectProbe`・`RecordingReporter` で構成し、`StateCheckTCA` への依存を持たない。 |

ルートパッケージに追加する Swift ファイルは import を含めて `#if TCA` で囲う。T11 の固定ソース、差分、lockfile は独立スパイクに置き、再現手順と結果を §5.2 に記録する。計測用のスクリプトとログは一時領域に保存する。1b の設計書の更新範囲は DESIGN §3.1–3.2。Core、Testing、v1 ワイヤ、既存 CI、ルートの README、既存スパイクは所有範囲外。Core の API・挙動・テストの変更が必要になったら、§5 の停止条件に従う。 [PR-TCA0 のカードレビュー](PR-TCA0-review.md)・[PR-P2 の実測](../../phase1/connection-probes.md#pr-p2phase-2-tca-store)

## 3. PR-TCA1a — T14・T11・isolation の先行確認

### 3.1 T14 と reporter の依存

1. **T14。** 両版の通常の `Store` で、ゲートに残る本体への `StoreTask.cancel()`（Store を保持）と、本体が残っている状態での Store の解放（取消と区別する対照）を試す。弱参照で Store の解放を確認し、起動前・起動後、解放時・解放後の処理・後始末の各時点を記録する。発生操作を切り分けられるよう `withIssueReporters` のスコープに Store の生成からゲート解放・終了通知までを含める。同じ Store の経路から意図的に raw `Effect.run` の非キャンセルエラーを 1 件報告させる陽性対照を置き、メッセージと件数で reporter の捕捉を証明する。
2. 2026-12-06 の決定に従い、`Package.swift` は基点 `30dd560`（旧 `bd53cd2`）の内容を使う。T14 は `import ComposableArchitecture` から、TCA が再エクスポートする `Dependencies` 経由で `IssueReporting` の `withIssueReporters`、`IssueReporter`、`IssueSeverity` を使う。Swift 6.4.2 の TCA 1.26.0 では overlay の `_IssueReporting` が推移依存の `IssueReporting` を再エクスポートし、1.26.2 では TCA が推移依存の同モジュールを参照する。Swift 6.2.3 では両版とも overlay の `Package@swift-6.0.swift` が `IssueReporting` を提供する。4 構成の選択 manifest、strict グラフと pin、陽性対照での捕捉を §5.2 に記録する。Swift 6.2.3 は CI 対象外の互換性対照とする。 [DESIGN §2.2.1 と D2.5](../DESIGN.md#221-tca-1260-と-1262-のローカル比較x35)
3. T14 結果を §5.2 に先に記録する。正常利用で issue が出たら原因と解消手順を確定し、再検査してから T08 に進む。意図した負例でだけ再現する既知の issue は対象版・メッセージ・操作・理由を記録し、T08 の該当箇所だけを `withKnownIssue` で囲う。探索中の仕様違反は Core の結果として扱う。通常の Store、ホストの executor 設定、既定の並列実行を使う。 [Phase 0 の issue 収集と TestStore の挙動](../../phase0/tca.md#23-6-つの調査項目実行時の実測)

### 3.2 T11 の移行試作

1. Phase 0 の `SearchFeature` の `.buggyStaleResponse` と `.guarded` を移し、`body` から対象の遷移と有限の `.run` を切り出す。State と Action、内部応答 `.searchResponse` を再利用する。元コードに Effect からの外部 Action 送信がないことを記録し、外部 Action を送る対照を内部応答に分ける差分を添える。
2. `.cancelInFlight` の製品側は `.cancellable(id: CancelID.search, cancelInFlight: true)` を遅延生成する `.unobserved(.unsupportedEffect, …)` に包み、元の取消を保つ。試行はその分岐で生成クロージャを呼ばず、観測不能にする。ID 取消が必要な挙動まで探索対象にする場合は U2.5 (b) を要する候補として記録し、同じ意味と本体の完了を証明できるかを調べてユーザーに判断を求める。
3. 親・子1つ・有限の `.run` を持つ最小の `Scope` 合成を別に試す。製品の `Scope` の内側で子の型付き遷移を `Reduce` から呼ぶ形と、試行のルート遷移から対象の子分岐を経由して親 Action への配送・子 Effect の生成時登録を維持する形を比べる。親子の処理順、内部応答のルーティング、分岐だけを移して意味を保てる条件を確認する。既存の合成に手を入れずに追跡する必要がある形は U2.5 (b) の要否を表に記す。`ifLet` / `forEach`、`.merge`、ID 取消を調べた範囲と未検証の範囲も区別する。
4. 製品ターゲットでも `StateCheckTCA` を使う経路と、Feature 自身のコマンドを製品ではネイティブ `Effect`、テストでは `StoreEffect` に変換する経路を比較する。依存グラフと配布物に加わるモジュール、同じ条件でのビルド時間、TCA・アダプターへの追随コスト、二重実装の有無を記す。ネイティブ `.run` と同期区間の actor 隔離・順序を照合し、MainActor を占有する処理と別 actor の async 依存へ移せる処理を特定する。通常の非 isolation の async 依存キーへの注入も試す（§4.1）。macOS 14 / iOS 17 を配置先とし、実行した OS は別に記録する。
5. §5.2 に移行の形ごとの可否と U2.5 (b) の要否を記録する。共有遷移と `asEffect()` は 2026-12-06 の決定 1 どおり非隔離とし、`.run` の本体の `@MainActor` はこの試作まで維持する。本体の隔離を外す必要性が出た場合は製品と試行の配送・隔離・観測への影響を示して再判断し、契約変更が必要ならユーザーに相談する。1a の時点では公開 API を固定しない。試作と記録を PR-TCA3 に渡し、利用側の `expectNoViolations` / `expectViolation` はそこで受け入れる。 [SearchFeature の元実装](../../../Spikes/TCAAdapter/Sources/TCAAdapterSpike/Features/SearchFeature.swift)・[DESIGN T11 と U2.5](../DESIGN.md#u25-既存-feature-の書き直しの要否旧-u21-を統合)

### 3.3 両版でコンパイルする isolation の形

`StoreEffect` は非隔離の `Sendable` な値型とし、`asEffect()` は `nonisolated`、共有遷移は `(inout State, Action) -> StoreEffect<Action>` とする。製品側の入口は両版の非隔離の `Reduce` 初期化子（`Reducer/Reducers/Reduce.swift:5–22`）へそのまま渡す。`.run` の共有本体は `@MainActor @Sendable` とし、ネイティブの `@Sendable` な async operation から `await` する。この変換で製品利用者が書くのは次の形になる。

```swift
Reduce { s, a in transition(&s, a).asEffect() }
```

試行のルートでは、入口の配送ゲートと生成時登録をアダプター内部の `MainActor.assumeIsolated` で実行する。同期の共有遷移は橋の外で評価し、変換の橋へは `Sendable` な `StoreEffect` を渡す。

```swift
Reduce { state, action in
    guard MainActor.assumeIsolated({ gate.isOpen }) else { return .none }
    let effect = transition(&state, action)
    return MainActor.assumeIsolated { gate.adapt(effect) }
}
```

両タグで `Store` が `@preconcurrency @MainActor`（`Store.swift:115–117`）、ルート初期化時に `RootCore` を作る（同 `411–418`）。公開 `send` が `core.send` に至り（同 `188–190, 377–381`）、`@MainActor` の `Core` に適合する `RootCore` が同期に `reducer._reduce` を呼ぶ（`Core.swift:9–14, 42–48, 68–77, 112–119`）。内部応答も同じ `Core` の `send` に戻り、`.run` のタスクは明示的に `@MainActor` に置かれる（同 `135–141, 157–163, 184–188`）。この経路を橋の根拠とし、試行は通常の `Store` を経由する。`.send` の即時性は別途 §4.2 の main queue 条件を満たす場合に扱う。

`.send` の値を直接保持し、試行側で配送前に分類する checked `Sendable` の案では `Action: Sendable` が必要。`State: Sendable` や共有遷移の `@Sendable` は上の橋では不要。遅延生成の `makeEffect` は非隔離の `@Sendable () -> Effect<Action>` とし、捕捉値も送信可能にする。X46 のコンパイルの結果と制約を外した対照は §5.1 に記す。1a では T11 の製品・試行ターゲットでもこの形を両版でコンパイルし、T14 の結果と合わせて 1b の着手条件とする。

**PR-TCA1a の受け入れ。** §6.1 の無効側の検査をすべて、1a 時点の全テスト（既存の規則どおり）、§6.2 の `StoreRuntimeIssueTests` のフィルタ、T11 の試作と §3.3 の isolation の形の両版ビルドを実行し、§5.2 の 1a の行と、1a・1b にまたがる行の該当欄を埋める。公開 API は固定しない。

**DESIGN との差。** 2026-12-06 の決定 1 により、DESIGN §3.1–3.2 の `reduce: @MainActor` と、MainActor 上で変換するという記述は、本カード §3.3 の形で置き換える。DESIGN の改訂は PR-TCA1b のコミットと同時に行う。

## 4. PR-TCA1b・1c — 境界・配送、終了・隔離と公開 API

1a の記録を踏まえ、`StoreSystem`、`StoreEffect`、`StoreDependencyScope`、`EffectTracker` を公開型の候補とする。追跡器の登録・配送ゲート・時計の注入口は内部に置く。着手前の差分行数とレビュー時間の見積もりが M を超えたため、1b は内部の生成・配送・観測と T04–T07 を担当する（§5.2）。1c で終了・隔離と T08 を揃え、境界と隔離の受け入れを同時に満たして公開する。

### 4.1 公開 API の案と再利用


主要なシグネチャの案を示す。実 TCA 両版での 1a のコンパイルと T11 を踏まえて 1c で確定し、差分は §5.2 に記録する。

```swift
@MainActor
public final class StoreSystem<State: ObservableState, Action: Sendable>: TestSystem {
    public init(
        initialState: State,
        isExternalAction: @escaping @MainActor (Action) -> Bool,
        configureDependencies: @escaping @MainActor
            (inout DependencyValues, StoreDependencyScope) -> Void,
        reduce: @escaping (inout State, Action) -> StoreEffect<Action>
    )
    public func send(_ action: Action) async throws
    public func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult
    public func currentBoundary() -> BoundaryResult
    public func snapshot() throws -> State
    public func tearDown(_ end: TrialEnd) async -> IsolationReport
}

public enum StoreSystemError: Error, Sendable {
    case tornDown
}

public struct NonExternalActionError: Error, Sendable, CustomStringConvertible {
    public var description: String {
        "外部 Action として宣言されていない Action が入力に含まれる"
    }
}

public struct StoreEffect<Action: Sendable>: Sendable {
    public struct Send: Sendable {
        @MainActor public func callAsFunction(_ action: Action)
    }
    public enum UnobservedReason: String, Sendable {
        case unsupportedEffect
        case unattributedEffect
        case longLivedEffect
        case cancellationUnconfirmed
    }

    public static var none: Self { get }
    public static func send(_ action: Action) -> Self
    public static func run(
        operation: @escaping @MainActor @Sendable (Send) async -> Void
    ) -> Self
    public static func unobserved(
        _ reason: UnobservedReason,
        makeEffect: @escaping @Sendable () -> Effect<Action>
    ) -> Self
    public nonisolated func asEffect() -> Effect<Action>
}

public enum StoreDependencyError: Error, Sendable {
    case trialClosed
}

@MainActor
public final class StoreDependencyScope {
    internal init()

    public func wrap<Input, Output>(
        _ operation: @escaping @MainActor @Sendable (Input) throws -> Output
    ) -> @MainActor @Sendable (Input) throws -> Output

    public func wrapAsync<Input: Sendable, Output: Sendable>(
        _ operation: @escaping @MainActor @Sendable (Input, StoreDependencyScope) async throws -> Output
    ) -> @Sendable (Input) async throws -> Output

    public func checkOpen() throws
    public func declareNoDependencies()
    public func declareAllDependenciesWrapped()
    public func markIsolationUnconfirmed(reason: String)
}
```

- `StoreSystem` が Store、`EffectTracker`、Dependency scope を試行ごとに所有する。送信口と scope の初期化・閉鎖は内部に置き、scope の `init` が公開シンボルグラフに出ないことを確認する。利用者は `configureDependencies` で scope と新規の試行専用実体を使い、ラップした操作を依存キーに注入して §4.3 の宣言を行う。引数なしの操作には `Void` を使える。エラーを返せないキーは利用側のクライアントで `.trialClosed` を隔離された戻り値に変換する。`isExternalAction` は副作用なしで入力と応答を分類する。State は値セマンティクスを持ち、スナップショットと可変参照を共有しない。型制約は §3.3 の `Action: Sendable` と TCA の `State: ObservableState` を使う。
- `wrapAsync` の戻り値は非隔離の async 閉包とし、内部の明示的な `await` で MainActor のラップ済み操作へ移る。`SearchClient.search` の型に対し、次の形を T11 と T08 の正例に使う。同期の `wrap` は `@MainActor` のキーに使える。非隔離の同期キーではキーを `@MainActor` または async に変える。既存キーを維持する場合は全呼び出しが MainActor 上と確認できる箇所に限り、利用側で明示的な同期の橋渡しを検討する。

```swift
deps.searchClient.search = scope.wrapAsync { query, scope in
    let results = try await trialSearch.search(query)
    try scope.checkOpen()
    return results
}
```
- §3.3 の `Reduce` の同期橋渡しと PR-TCA0 の `Store.state` の読み取りを使う。依存は `Store(initialState:reducer:withDependencies:)` で設定する。T01 のバグ版・修正版を `.none` と明示的な依存なし宣言で再実行する。修正版の最終値は境界の仕様または終了前の観測で採り、Store 解放後には `snapshot()` が `.tornDown` を投げる。外部として宣言されていない入力は配送前に `NonExternalActionError` を投げる。再生では `systemError(phase: .send)` の `errorType` に `NonExternalActionError`、`includeErrorDescriptions` が有効な場合に上記の説明が残る。詳細の探索・再生テストは T03。
- PR-P2 の生成時登録、本体を囲む終了通知、イベントで起こす待機、`StoreTask` の保持を移す。8 件のうち同期接続は T01、境界待機は T04、保留・探索中断・隔離上限・起動前取消は T06/T08 に対応する。内部応答を生成しない例と Effect 応答のバグ検出は T03/T10 へ引き継ぐ。I4 の raw `Effect` の受け口、単純な件数による判定、プローブの公開カウンターや汎用 `Effect.tracked` 拡張は公開契約に含めない。 [PR-TCA0 の smoke](../../../Tests/StateCheckTCATests/StoreSmokeTests.swift)・[PR-P2 の 8 件](../../../Spikes/Phase2StoreProbe/Tests/Phase2StoreProbeTests/StoreProbeTests.swift)
- 製品側の `asEffect()` は `.none` と `.send` をネイティブに変換し、`.run` では TCA の `@Sendable (ComposableArchitecture.Send<Action>) async throws -> Void` の入口から同じ MainActor 本体を呼ぶ。`makeEffect` は製品側 reducer の Action 処理中にだけ評価する。`.cancel(id:)` は両版とも生成時に取消を実行するので、呼び出し側も raw Effect を先に作ってクロージャへ捕捉しない。初回の変換は公開 API を使う。 [DESIGN §2.2.1、§3.1–3.2、§4](../DESIGN.md#3-公開-api-案)

### 4.2 生成・配送・観測

1. 入力は MainActor で `Task.checkCancellation()` → 配送ゲートと `isExternalAction` の検査 → `Store.send` で同期適用 → `StoreTask` を保存 → `Task.checkCancellation()`。送信は非同期本体を待たず返る。送信後に取消を検出した場合は素の `CancellationError` を伝え、適用済みの状態と保持したハンドルを残す。Core は C1（生成前）、C2（各送信前）、C3（待機後）で取消と期限を確認し、Action の `send` の例外かつ `Task.isCancelled` なら U2 (b) を適用する。記録した送信の手数と最後の観測済み手数は別に扱う。依存自身の取消は本体内で処理する。 [Phase 1 §3.4](../../phase1/DESIGN.md#34-explore-の設定予算アルゴリズム)・[U2 レビュー](../../phase1/U2-review.md)
2. 試行側の reducer は入口で全体の配送ゲートを再検査する。`.run` をネイティブ Effect に変換する同期区間で試行内の新しい ID を登録し、起動前から未完了にする。起動時に入口を記録し、試行・ID 専用の送信口を渡す。本体全体を囲う `defer` で一度だけ終了を記録し、送信口を無効にする。取消要求は別のイベントとして記録する。子 Task、購読、コールバックは本体の外に逃がさず、対応する依存を直接 await する。生成・入口・出口・配送の計測点を残す。試行ゲートで配送を許可した件数と実際に reducer に届いた件数を分ける。TCA の `Send` 自身も `Task.isCancelled` なら配送を落とす（両タグの `Effect.swift:189–193`）。開始前に逃げた Task を自動で検出する保証はなく、TaskLocal の継承は実 Task の同一性を証明しない。
3. `.run` の配送は MainActor 同期区間で試行ゲート、所属、実行中の ID、未取消、`isExternalAction == false` を検査し、許可された Action を TCA の `Send` にその場で渡す。同期 `.send` も同じ分類で内部 Action のみネイティブ `.send` に変換する。両タグの `Effect.swift:147–149` は `Just` を使い、`Core.swift:122–141` が `UIScheduler.shared` で購読する。解決済み `combine-schedulers` の `UIScheduler.swift:38–44, 71–72` は main queue の queue-specific 値がある場合に即時実行する。試行側はこの条件を main queue の queue-specific 検査で確かめる。条件を満たさない実行環境で `.send` が生成された場合は、同期配送の前提を満たさない診断を記録して配送を閉じ、`.none` を返す。ホストの executor 設定は切り替えない。アダプター側に Action の中継キューを作らない。内部応答が次の対応 Effect を作る場合もルート reducer で新規登録する。閉鎖後・取消要求後の配送は捨てる。配送が開いている間の外部 Action、無効な所有者・終了済み送信口は診断を残して全体の配送を閉じる。`.unobserved` は理由を同期記録して配送を閉じ、`makeEffect` を評価せず TCA に `.none` を返す。最初の診断を保持し、その後本体がすべて戻っても観測不能のままとする。
4. 未完了 ID も診断もない稼働中の試行は `.quiescent`。それ以外は内部の保留理由で `.notQuiescent`。待機登録と状態検査を MainActor 上で直列化し、状態変更・期限・取消の競合で継続を一度だけ解放する。`ContinuousClock` の期限を入口で決め、イベントで延長しない。観測不能のまま実際の期限に達したとき（予算ゼロならその場）に `observationBudgetExceeded` と `detail`（最初の該当診断、未終了 ID を安定順で列挙）を確定し、通知と直後の同期再判定の両方から返す。未終了が制御外待機で続く場合と取消要求済みの ID は区別する。確定前に探索 Task の取消で待機が解けた場合は期限切れを新たに確定せず、その時点の `currentBoundary()` をそのまま返して Core の C3 に委ねる。すでに実際の期限で確定した理由は維持する。`observerCancelled` は探索 Task が継続中で、アダプター側の観測だけを取り消した場合に使う。`currentBoundary()` は最新状態を同期に計算し、Core は再判定・`snapshot()`・仕様評価を単一の MainActor 区間で行う。観測時計は `EffectTracker.ObservationClock` として内部に置き、現在時刻と指定期限までの取消可能な待機を注入できるようにする。公開初期化子は `ContinuousClock` を使い、T06 は `StoreSystem` の `observationClock:` 付き internal 初期化子を `@testable import` で使って、同一の単調時計の時刻と期限通知を進める。Phase 2 で観測可能とするのは `.quiescent` のみ。完了の根拠は本体個別の終了通知とし、マーカー・待機件数・yield や固定 sleep は使わない。 [Phase 1 D7](../../phase1/DESIGN.md#31-testsystem)・[Core の再判定](../../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L362)・[Phase 0 の中継と TaskLocal の実測](../../phase0/tca-tasklocal.md#公開-api-での実行帰属意味の保存)

### 4.3 tearDown と隔離

1. Core は正常終了・違反・観測不能・エラー・取消・期限切れを含め、新規の試行／縮小候補ごとに `tearDown(_:)` を一度呼ぶ。ファクトリが同じインスタンスを返した場合は Core が再利用を拒み、2 回目の `tearDown` を呼ばずに `isolationNotConfirmed` を返す。T08 でファクトリが試行ごとに異なるシステムと scope を作ることを確認する。 [Core の再利用検査](../../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L139)MainActor の同一同期区間で **入力と Effect 配送を停止 → 依存 scope を閉鎖 → 未終了 ID に取消要求を記録 → 保存した `StoreTask.cancel()` → Store の解放** と進む。T04 では配送を閉じた直後に一時的に Store を保持し、取消要求より前に遅延応答の配送を試みる対照でゲート自体の遮断を確かめる。
2. `wrap` / `wrapAsync` は実体の呼び出し前に `checkOpen()` を実行し、`wrapAsync` は戻り値を渡す前にも検査する。実体内で suspend する場合は復帰後の書き込み・コールバックなどの直前にも、同じ scope の `checkOpen()` を使う。可変状態と実体は毎回新たに作り、ラッパーのコピーは元の閉鎖状態を共有する。依存の初期状態は未申告とする。利用者は副作用経路がなければ `declareNoDependencies()`、全経路が試行専用でゲートを通るなら `declareAllDependenciesWrapped()` を明示的に呼ぶ。空の設定・ラッパーの作成だけでは未申告のままとする。実体・コールバック・可変状態が試行外へ逃げ得る経路や、既知のゲート外依存は `markIsolationUnconfirmed(reason:)` で申告する。宣言の繰り返しは冪等とし、ゲート外依存の最初の理由は肯定の宣言や後続の申告で上書きしない。終了報告を確定した後は申告によってその結果を変更しない。ラップ忘れは動的に検出できない。利用者が全依存を包んだと誤って宣言すると `.isolated` を返し得ることを T08 の限界として記録する。
3. 起動前に取消しても利用者コードに入ることがある。I3 は 1.26.2 の 3 回すべてで `start/arrival/end = 1/1/1`。T08 ではラッパーの入口に入り、依存実体と Store の応答配送が各 0 回、本体終了が 1 回になることを確認する。取消後に運よく本体が飛ばされることに依存せず、試行側のゲートと依存遮断で示す。起動前・後は MainActor の同期区間と本体到達通知で固定する。 [PR-P2 I3–I6](../../phase1/connection-probes.md#調査i1i6)
4. 取消済みの探索 Task から呼ばれても、閉鎖・取消要求の後で取消状態を継承しない `Task { @MainActor in … }` を起動し、その `.value` を待つ。同じ MainActor 上の通知と単調時計で、入口で確定した隔離期限（暫定最大 2 秒、観測予算とは別）まで確認を続ける。閉鎖・切断済み、全登録本体の終了、依存なしまたは全依存ラップ済みの明示宣言、ゲート外依存の申告なしが揃えば `.isolated`。それ以外は `.notConfirmed(reason:)` とし、理由は `effectBodiesUnfinished`（未起動・未終了 ID）、`dependencyOutsideGate`（最初の申告理由）、`dependenciesUndeclared`（宣言なし）を区別する。両方の問題があれば本体、依存の順で該当理由を残す。`StoreTask.cancel()`、`isCancelled`、`finish()`、購読解除は終了の証拠にしない。保留本体を待機レースの子タスクにして暗黙 join しない。Core は次の試行と次の縮小候補を停止し、既に得た違反や `notQuiescent` を維持する。`passed` / `incomplete` は既存規則で `incomplete(isolationNotConfirmed)` になる。 [Phase 1 D8](../../phase1/DESIGN.md#31-testsystem)・[DESIGN §3.3](../DESIGN.md#33-試行の終了とキャンセル)

### 4.4 テストと受け入れ

| 設計 ID | 合格条件 |
| --- | --- |
| T04 | ゲート付き `.run` で `send` が先に戻ること、起動前の登録、途中の観測不能、内部応答からの別 ID、全終了後のスナップショットを確認する。再判定の対照はテスト用 `TestSystem` ラッパーで下位の `awaitBoundary` が最初に `.quiescent` を返した直後に別のゲート付き `.run` を開始する Action を一度だけ `send` し、元の `.quiescent` を Core に返す。新 ID が残る間は同期再判定が観測不能で、仕様評価が走らないことを確認する。main queue の条件を記録し、同期 `.send` と直後の外部入力の順をネイティブ Store と比べる。閉鎖後の遅延応答は Store 保持中に解放して状態が進まないことを確認する。製品の `Reduce` と試行の両方で、共有遷移が非隔離のまま製品と同じ形でコンパイルでき、`.run` の本体が `@MainActor @Sendable` で実行されることを、実際のコンパイルと実行で確認する。 |
| T05 | I4 の raw `Effect` を reducer の戻り値に置く負例と型付きの正例を §6.2 の固定ソースで両版とも手元でビルドし、§5.2 に結果を記録する。明示 `.unobserved` の plain `.run`・Publisher・`AsyncStream` 中継は生成クロージャも本体も起動 0。メモリと `.full` の保存結果で `observationBudgetExceeded` と `detail` を確認し、追跡済み本体が残る対照では未終了 ID も確認する。`OutputPolicy(mode: .redacted)` の `includeFreeText` を既定のまま使い、`detail` が落ちて同じ理由コードが残ることを確認する。実行時の検査は `StoreEffectTests` として CI で実行し、CI の外で行うのは固定ソースによるコンパイルの対照だけとする。 |
| T06 | `.unobserved(.longLivedEffect, …)` と追跡済み本体が制御外ゲートに残る場合を検査する。予算ゼロで観測不能になり、仕様評価は初期境界まで、最後の観測済み手数は 0 のまま。`StoreSystem` の `observationClock:` 付き internal 初期化子で、予算内の通知・再待機では確定せず、同じ期限まで時計を進めた時点で `observationBudgetExceeded` が確定することを検査する。 |
| T07 | `unattributedEffect` の宣言と、終了済み送信口など協力経路で検出した無効な送信元を別診断にする。同期 `.send` と非同期 `.run` から外部 Action を送る対照ではゲートの許可と reducer への到着が各 0 件で、`detail` に `externalActionFromEffect` が入る。本体が2つの独立したゲートを順に直接 await する対照では、片方が解けても本体の ID は残り、2つ目を解放して本体が終了するまで境界を出さない。終了済み送信口の再使用を試す対照と、開始前に逃げた Task を一般には検出できない限界を記録する。 |
| T08 | 両版で起動前・起動後の順序と I3 の対照を確認。ラッパーの入口 1、実体・配送許可・reducer 到着は各 0、本体終了 1。非隔離の async キー、コピー経由の閉鎖、開始済み依存の await 復帰後の書き込み直前の遮断、試行ごとに別のシステムと scope が生成されることを確認する。協力する終了と有効な明示宣言で `.isolated`、宣言なしは全終了でも `dependenciesUndeclared`。探索が観測予算まで続く保留対照では `notQuiescent` と `effectBodiesUnfinished` を確認する。探索 Task の取消で観測待機が解ける対照では期限切れを新設しないことと、観測だけを取り消す対照の `observerCancelled` を検査する。取消済み（入口で `Task.isCancelled == true`）の `tearDown` で期限前に終了する対照と上限まで保留する対照を作り、後者は `effectBodiesUnfinished` とする。ゲート外依存の宣言は本体終了後も `dependencyOutsideGate` で最初の理由を保持し、既存の違反を維持して `stoppedBy == .isolationNotConfirmed`、縮小候補の生成 0。報告後の申告で結果が変わらないことと、誤った全ラップ宣言ではラップ忘れを検出できない限界を記録する。後始末でゲートを解放し、版別の起動・到達・終了・依存実行の件数を残す。 |

T05 の旧方式による購読解除や中継順序の対照は Phase 0 の実測を参照し、TCA1b の必須テストから外す。 [Phase 0 の中継と TaskLocal](../../phase0/tca-tasklocal.md)

T05・T06 の探索は `runs: 1, seed: 0, maxSteps: 1` で問題の入力だけを生成し、`verdict == .notQuiescent`、`isTimingDependent == true`、`inconclusive` の選択列と最後の観測済み状態を照合する。終了・配送・観測者の順序はゲートとイベントで同期する。実時間を使うのは予算の確認に限る。

macOS の trait 有効 1.26.0 / 1.26.2 の両セルで T01、T04–T08、T14 と既存の全テスト（Core のグラフ検査 1 件を除外）が既定並列で合格すること。macOS と Linux の trait 無効側では既存ジョブの全検査が通り、TCA テスト検出 0、依存グラフ・pin・取得物に TCA と reporter の追加依存が現れないこと。Linux は既存のダミー対照も通す。Swift 6 の所有コードのコンパイル警告 0、通常利用経路の Observation / Perception の警告と予期しない runtime issue 0。依存・ツールチェーンに診断があれば別に件数と出所を記録する。Core / Testing の通常の公開 API 差分 0 と v1 ワイヤの既存テスト合格を確認する。 [DESIGN §5–6](../DESIGN.md#5-テスト計画)

## 5. 結果と停止条件

### 5.1 X46 の isolation コンパイル結果（2026-12-06）

ネットワークを使わず、X41 の版別ローカルチェックアウトの `HEAD` を各タグと照合し、そのセルで既にビルド済みの `ComposableArchitecture` と推移モジュールを読み込んだ。macOS 27.2.1 arm64、macOS SDK 27.2、Apple Swift 6.4.2（`swiftlang-6.4.2.1.9`）で、配置先は `arm64-apple-macosx14.0`。リンク・実行、iOS、T11 の Feature 移行と T14 の reporter は 1a の検証に残す。

| TCA | 照合した revision | 製品 `Reduce` と試行の橋 | `Action: Sendable` を外す対照 | 共有遷移を橋の中に置く対照 |
| --- | --- | --- | --- | --- |
| 1.26.0 | `e2fa1df6cd9eec6fa6314aa20513e47da576f24e` | 終了 0、`.o` 生成、警告 0 | 終了 1、`case send(Action)` の関連値が非 Sendable | 終了 1、`sending 'transition' risks causing data races` と `sending 'state' risks causing data races` |
| 1.26.2 | `377da4061db10d26337a71bb279c506bb951f50f` | 終了 0、`.o` 生成、警告 0 | 終了 1、`case send(Action)` の関連値が非 Sendable | 終了 1、同じ2件のデータ競合診断 |

正例は `StoreEffect<Action: Sendable>: Sendable` に `.none`、`.send(Action)`、`.run(@MainActor @Sendable (Send) async -> Void)`、`.unobserved(@Sendable () -> Effect<Action>)` を格納し、非隔離の製品 reducer と試行 reducer を通常の `Store` に組み込む。State は非 Sendable な参照を含む型をコンパイル対照として使った。共有遷移を橋の外で呼ぶと、State や遷移に追加の送信可能性制約は要らない。共有遷移を橋の中へ入れる対照では最初の `-typecheck` が通ったため、1a もオブジェクト生成かターゲットのビルドまで行う。

X46 の一時領域 `x46/` に固定した `Isolation.swift` と対照2本、`compile.sh`、版別のログ・終了コード・revision を保存した。`X46_TCA_MATRIX` に X41 の行列ディレクトリを渡して `compile.sh` を実行する。以下は1セルの呼び出し形。`TCA_MODULES` は同じタグ・SDK・Swift で解決してビルドしたセルの `build/out/Products/Debug` または `debug/Modules` を指定する。

```bash
xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library -c \
  -target arm64-apple-macosx14.0 -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -module-cache-path "$X46_PROBE/cache" -I "$TCA_MODULES" \
  "$X46_PROBE/Isolation.swift" -o "$X46_PROBE/Isolation.o"
```

### 5.2 実装時の記録欄

X49 のコマンド、ログ、版別の全 pin は `/private/tmp/claude-501/s/737580278225/scratchpad/x48/x49` に保存した。以下の `$X49` はこのディレクトリ。ホストは macOS 27.2.1 arm64（26B131）。必須セルは Xcode 27.2（27B52）、Swift 6.4.2、macOS／iOS Simulator SDK 27.2。対照は Xcode 26.2（17C52）、Swift 6.2.3、macOS SDK 26.2。

| 担当 | 結果 | 記録項目 |
| --- | --- | --- |
| 1a | T14 通常の Store の runtime issue | 4 構成すべてで strict グラフが成立。Swift 6.4.2 の両版で T14 が合格。Swift 6.2.3 の通常のテストは基点でも再現した SimulationProbe の診断で終了 1。Swift 6.2.3 は同じ pin と TCA テストソースを保持し、manifest から無関係なターゲットを除いた一時コピーで両版の strict T14 が合格（X49）。全合格セルで正常経路 0 件、reporter の陽性対照 1 件。 |
| 1a | T11 移行差分と U2.5 再評価 | 両版でバグ版・ガード版の有限検索と親子 1 組の `Scope` を移行できた。製品の `cancelInFlight` は従来の取消を維持し、試行は `.unsupportedEffect` を記録。調べた 3 形（有限検索・`cancelInFlight`・親子 1 組の `Scope`）を移行する範囲では、初回の契約に U2.5 (b) を加える根拠は生じなかった。`ifLet`／`forEach`／`.merge`／明示的な `.cancel(id:)` は追補の試作で確認した（下表）。既存合成を無改修で透過追跡する要件は未検証で、要件にするなら (b) が要る。 |
| 1a | T11 の製品と試行の isolation ビルド | 両版で macOS 14 と iOS 17 Simulator 向けの試作をビルド。macOS 27.2.1 上で両版の試作を実行。非隔離の共有遷移と `asEffect()`、`@MainActor @Sendable` の本体、試行側の `assumeIsolated` の橋が成立。 |
| 1b | 内部の生成・配送・観測、T04–T07 | 全範囲の事前見積もりは約 1,150–1,500 差分行、レビュー 90–120 分で M 超。§4 冒頭に従い、1b は内部実装に絞った（事前見積もり約 700–950 行、50–70 分。実差分 +923/−9 行）。両版で T04–T07 の 13 テストと既存の T01 が合格。 |
| 1b | T05 手元のコンパイル正例・負例 | §6.2 の固定ソースを同一バイト列で使用。各版の一時コピーで fixture が参照する `StoreEffect` の宣言にアクセス修飾子を付け、strict pin のまま `build --build-tests` を実行。正例は両版とも 0、`-Xswiftc -D -Xswiftc T05_RAW_EFFECT` を渡した負例は両版とも 1。主診断は 7:24 の `cannot convert return expression of type 'Effect<Int>' to return type 'StoreEffect<Int>'`。版別ログ・lockfile は X53 の `cell-<版>/t05/`。 |
| 1c | 終了・隔離と T08、公開 API | 事前見積もりは約 530–690 差分行、レビュー 45–60 分で M 以内。`StoreSystem` の `TestSystem` 適合、依存ラッパー、上限付きの終了待機と隔離を実装し、仮の `SynchronousStoreSystem` を削除した。T01 は通常の import と型付き API に移行し、修正版の最終値は仕様で観測した。API と受け入れの記録は下記。 |
| 1c | 1b 所有ファイルの追従 | 公開の `snapshot() throws` に合わせ、1b 担当の `StoreEffectTests.swift` を 9 行だけ追従させた。`snapshot()` の呼び出し 7 か所と、同ファイル内の `private` な `ExplorationSystem.snapshot()` が `StoreSystem.snapshot()` に委譲する 1 か所に `try` を付けた。閉ゲートの対照で閉鎖後の `send` の期待値を `.tornDown` から `.deliveryClosed` に改めた（下行の申し送りどおり）。X61 は §2 の所有範囲外として停止し、オーケストレーターの判断で 1c に含めた。 |
| 1c | X56 レビューからの申し送り | `tcaBoundaryPending` は 1c ではアダプター独自の保留通知のまま。Core が即時終端に使うのは `observationBudgetExceeded` と `observerCancelled` で、名前付きコードの追加は Phase 3 の受け入れと合わせる。配送閉鎖後の `send` は `.deliveryClosed`、Store 解放後の `snapshot()` は `.tornDown`。`register()` は新規 ID の追加前に既存の観測期限を判定する。注入時計の `sleep` は `now` と同じ単調時計の絶対期限を受け取り、期限到達または取消まで待機する。テストで観測エラーを注入する場合は、連続した即時エラーが Core の密な再試行につながる点に留意する。 |
| 1a・1b | CI と API 差分（1a の結果） | Swift 6.4.2 の有効 2 セルで X49 は各 298 件検出。既存 CI の Core グラフ検査 1 件を除いた実行集計は各 297 件（既知 issue 6 件、計測用 skip 5 件を含む）。独立コピーで保存 lockfile から再ビルド・再検出し、全 pin と 298 件の一覧が一致。X51 では応答の陽性対照を加え、各 299 件検出、同じ除外で実行集計は各 298 件（同じ既知 issue・skip）。無効側は 295 件検出・実行集計（既知 issue 6 件、計測用 skip 5 件を含む）、ビルド警告 0、依存／trait と TCA テスト検出は 0。Core・Testing とも公開 API 差分 0。Linux ダミーは macOS でシェルステップを抽出実行。 |
| 1b | X53 の行列と API 差分 | Swift 6.4.2 の有効 2 セルは各 312 件検出、Core グラフ検査 1 件を除く 311 件の実行集計で合格（既知 issue 6 件、計測用 skip 5 件を含む）。保存 pin での別コピーの検出一覧と lockfile が一致。通常ビルド・テストのコンパイル警告 0。両版で iOS Simulator 向け製品ビルド成功。無効側は 295 件、TCA 検出 0、依存・trait は空、ビルド警告 0。基点 `443be1f`（旧 `809ac26`）に対する Core・Testing の公開 API 差分 0、有効両版の `StateCheckTCA` 公開シンボル 0。Linux ダミーのシェル手順は macOS で合格。 |
| 1b | X56 のレビュー対応と行列 | Swift 6.4.2 の有効 2 セルは各 314 件検出、Core グラフ検査 1 件を除く実行集計 313 件で合格。T04–T07 は各 15 テスト。無効側は 295 件検出・実行集計、TCA 検出 0。各セルのコンパイル警告 0。期限到達と本体の終了が重なる対照で、終了前の ID を含む予算切れ理由を保持した。対応の詳細は [実装レビュー](PR-TCA1b-impl-review.md#codex-の対応)。 |

**X61 の公開 API。** `StoreSystem` の初期化子と `TestSystem` の5要件、`StoreSystemError`、`NonExternalActionError.description`、`StoreEffect` の4つの生成入口と `asEffect()`、`Send.callAsFunction(_:)`、`UnobservedReason` の4ケース、`StoreDependencyScope` のラッパー・ゲート検査・3つの宣言、`StoreDependencyError.trialClosed` を公開対象とした。§4.1 の案に `.deliveryClosed` を足し、公開初期化子は時計注入用の内部初期化子へ委譲する。§4 冒頭の候補 `EffectTracker` は、試行の公開観測が `StoreSystem` の要件で完結するため内部に置く。送信口と scope の生成、追跡器の状態と時計も内部に置く。T11 追補の `.merge` と ID 取消は `.unobserved` に分類し、製品用の生成タイミングを保つ。合成分岐の移行差分は PR-TCA3 へ引き継ぐ。

**X61 の受け入れ証跡。** Swift 6.4.2、TCA 1.26.0・1.26.2 の両方で、一時コピーに既存 `StoreEffectTests` の API 追従（`snapshot()` の `try` と `.deliveryClosed`）を適用し、各版 322 件検出・321 件実行で合格した。検出した TCA のテスト関数は 27 本。うち T08 は 8 関数で、3 関数を各 2 ケースで実行するため計 11 ケース。各版の起動前／起動後の取消で、本体起動／終了、ラッパー入口／依存実体、配送許可／到着はそれぞれ 1／1、1／0、0／0。進行中だった依存では await 復帰後の書き込みと閉鎖後の戻り値を遮断した。取消済みの探索からの期限前終了と期限到達、未申告、ゲート外の最初の理由、違反維持と縮小候補 0、試行ごとの新規 Store と scope を検査した。§4.4 の観測だけを取り消す対照は、1b の T06 `t06ObserverCancellationIsOnlyAnObservationHint` で `observerCancelled` を確認した。誤って全経路を宣言した場合の包み忘れは検出できない。有効両版の公開シンボルは 45 件で一致。無効側は 295 件で TCA 検出 0、Core・Testing の公開 API は基点 `7cf97bb`（旧 `dc4a568`）から差分 0。詳細は X61 の報告に記録した。

**追従適用後の作業ツリー検証（2026-12-07）。** オーケストレーターが `StoreEffectTests.swift` の追従 9 行を 1c として適用し、作業ツリーの複製で検証した。`bash x61/verify.sh 1.26.0` と `bash x61/verify.sh 1.26.2` は両方とも終了コード 0。各版 322 件検出・321 件実行で合格し、コンパイル警告 0 件、`Suite StoreSmokeTests passed` を確認した。`bash x61/verify.sh off` も終了コード 0 で、295 件合格、コンパイル警告 0 件だった。

**起動前取消の申し送り。** T08 の起動前取消の対照は、取消済みでも `.run` 本体が起動して終了する I3 の挙動を両版で確認する。将来の TCA が起動前に本体を省略する場合は、終了通知が届かず、2 秒の隔離期限で `notConfirmed(effectBodiesUnfinished)` になるため、対応版を追加する際にこの対照を見直す。 [PR-P2 I3](../../phase1/connection-probes.md#調査i1i6)

**X53 の境界と配送。** 試行の `.run` は生成時に ID 1 を登録し、内部応答が ID 2 を作る。両本体が戻った後の状態は同じ非隔離の遷移を使う製品 Store と一致。同期 `.send` のホストの main queue 条件は両版で成立し、直後の外部入力との順序はネイティブ Store と一致。Store を保持して配送だけを閉じた対照では遅延応答の許可・到着は各 0 件、終了は 1 件。Core の再判定の対照では新規 ID が残り、仕様評価は 0 回。

**X53 の観測不能。** T05 で plain `.run`、Publisher、`AsyncStream` 中継の raw Effect 生成・実行は各 0 件。`.full` の JSON にはメモリ上と同じ理由と `detail`、既定の `.redacted` には理由コードを保存。追跡済み本体が残る対照は未終了 ID を `[1, 2]` の順で保持した。T06 のゼロ予算では最後の観測済み手数 0、選択値 `[0]` と各手の終端 `[1]`。注入時計の 2 秒時点の変更通知でも 5 秒の元の期限を保持し、期限を進めた時点の未終了 ID 2 を確定。探索 Task の取消では新しい期限切れを作らず、観測だけの取消は `observerCancelled` を返した。

**X53 の送信口と計測点。** `unattributedEffect` の宣言、終了済みの送信口の `invalidEffectSender`、外部 Action の `externalActionFromEffect` を区別。同期・非同期とも外部 Action の許可と reducer 到着は各 0 件。二つのゲートを直接 await する本体は二番目を解放して戻るまで同じ ID が残る。生成、入口、出口、配送許可、reducer 到着を内部で計測する。開始前に逃げた Task の一般的な検出は Phase 3 の課題とする。終了手順と依存隔離は 1c の担当。

X53 のコマンド、版別の pin・診断、Linux 実行環境の確認結果は `/private/tmp/claude-501/s/737580278225/scratchpad/logs/X53-report.md`、生ログと再現スクリプトはその隣の `../x53/` に保存した。

Swift 6.4.2 の有効 2 セルは X49・X51 とも通常の T14 とテスト実行の警告 0。
X49 の SwiftPM ユーザーキャッシュ DB 書き込み診断は解決・版固定・strict グラフで各 2 行、有効側のビルド・一覧・テストで各 4 行（いずれも版ごと）。詳細ビルドの manifest 起動表示は 1.26.0 で 16 行、1.26.2 で 15 行。X51 の strict グラフでは `--skip-update` の非推奨警告が各 1 行。検証コマンドは終了 0、pin は一致。ネットワークの利用範囲は依存取得。

**T14 の記録。** 通常の `Store` と既定の executor／並列実行を使用。取消直後は Store の弱参照が残り、ハンドルは取消済み。解放直後は弱参照が nil。解放でも effect のタスクは取り消される（`StoreTask` のハンドルは未取消）。両版の `RootCore` が破棄する `effectCancellables` の `AnyCancellable` がタスクを取り消す（`Core.swift:59,194–196`）。起動前の操作では本体が取消済みで起動し、起動後の操作ではゲートから取消済みで復帰。各回とも終了通知まで到達し、取消済みの本体からの応答は 0 件（`Effect.swift:191–193`）。Store を保持して取消なしでゲートを開く対照では `response delivered` が 1 回現れた。Store 生成から `finish()` と後始末までの issue は各 0 件。raw `Effect.run` の陽性対照は `PositiveControl.t14UnhandledControl` を含む 1 件を捕捉した。X49 と X51 のログを実行順に引く。

```text
T14 positive control (1 issue): An "Effect.run" returned from "StateCheckTCATests/StoreRuntimeIssueTests.swift:89" threw an unhandled error.
T14 positive control (1 issue): An "Effect.run" returned from "StateCheckTCATests/StoreRuntimeIssueTests.swift:117" threw an unhandled error.
```

| TCA pin と checkout revision | Swift 6.4.2 の manifest と reporter | Swift 6.2.3 の manifest と reporter |
| --- | --- | --- |
| 1.26.0 `e2fa1df6cd9eec6fa6314aa20513e47da576f24e` | TCA `Package.swift` (6.1) → overlay 1.13.1 の `Package.swift` (6.4)。product `IssueReporting` → `_IssueReporting` → `swift-issue-reporting` 2.1.2 の `IssueReporting`。 | TCA `Package.swift` (6.1) → overlay 1.13.1 の `Package@swift-6.0.swift` → overlay の `IssueReporting`。 |
| 1.26.2 `377da4061db10d26337a71bb279c506bb951f50f` | TCA `Package.swift` (6.4) → `swift-issue-reporting` 2.1.2 の `IssueReporting`。 | TCA `Package@swift-6.1.swift` → overlay 1.13.1 の `Package@swift-6.0.swift` → overlay の `IssueReporting`。 |

両タグは `Dependencies` を、解決された `swift-dependencies` 1.17.2 の `Dependencies/Internal/Exports.swift` は `IssueReporting` を再エクスポートする。後者の選択 manifest は 6.4.2 では `Package.swift` (6.4)、6.2.3 では `Package@swift-6.0.swift`。ルートの直接依存は TCA 1 件。推移 pin の revision は `swift-issue-reporting` が `b23bb4493c439d3e05152bc167014235ba3d47fc`、overlay が `d9308ad679143c26a30dec52daefe82f54af2b82`。6.2.3 の全体 `test --filter StoreRuntimeIssueTests` と T14 を除く `test --skip …` は `TaskIdentity.swift:4:11` の `SendingRisksDataRace` で各版とも終了 1。基点 `30dd560`（旧 `bd53cd2`）の同ターゲットで同じ診断を再現。元 manifest の strict `build --target StateCheckTCATests` と対象を絞った一時コピーの strict `test --filter StoreRuntimeIssueTests` は両版で終了 0、lockfile は元のコピーとバイト一致。

`TaskIdentity.swift` を `-typecheck` すると Swift 6.4.2 は SDK 26.2／27.2 とも成功した。SIL 生成を行う `-emit-sil` では SDK 26.2 で両コンパイラが `SendingRisksDataRace` を出し、6.4.2＋SDK 27.2 は成功した。SDK 27.2 の async 版 `withUnsafeCurrentTask` には呼び出し元の隔離を引き継ぐ `nonisolated(nonsending)` が付く。
Swift 6.2.3＋SDK 27.2 は標準ライブラリの interface を読み込めず、逆方向の組み合わせでの切り分けは未確定。影響は製品外の `StateCheckSimulationProbe` に限る。

**T11 の結論表（Swift 6.4.2 の両版）。** 固定ソース、差分、版固定と再現コマンドを [Phase2T11Migration](../../../Spikes/Phase2T11Migration/README.md) に収録。移設先でも両版の macOS 実行は各 11 テスト・4 スイート（追補の 4 形を含む）が通り、iOS Simulator 向けビルドは配置先 iOS 17.0 で成立した。D59 でテストに加えた検査と整理の後も両版で同じ 11 テスト・4 スイートが合格した（2026-12-07）。追補ソースの iOS Simulator 向けビルドも両版で成功し（iPhoneSimulator 27.2 SDK、Xcode 27.2、Swift 6.4.2、警告 0・エラー 0、lockfile は実行前後で一致、2026-12-07）、README の iOS 手順は現行の 11 テストのソースに当てはまる。iOS Simulator での実行は未確認。追補の 4 形の結果表と根拠は [FINDINGS-untested-forms.md](../../../Spikes/Phase2T11Migration/FINDINGS-untested-forms.md)、静的レビューは [FINDINGS-untested-forms-review.md](../../../Spikes/Phase2T11Migration/FINDINGS-untested-forms-review.md)。

| 形 | 移行可否 | U2.5 (b) の要否と根拠 |
| --- | --- | --- |
| `SearchFeature` の `.buggyStaleResponse`／`.guarded` | 可。State／Action と内部 `.searchResponse` を維持。B → A の応答でバグ版は A を表示、ガード版は B を維持。従来の reducer、ネイティブ製品、型付き製品、試行でスナップショットが一致。試行では 2 本を生成時登録し、各本体の終了を確認。 | 不要。共有コマンドを生成して製品／試行で変換できる。元コードが送る Action は内部応答のみ。外部 Action を再送する対照も内部応答へ分けられ、同じ状態変化になった。 |
| `SearchFeature` の `.cancelInFlight` | 製品は可。元の `.cancellable` を遅延生成し、B は通常終了、A は取消済みで復帰し、B の結果を維持。試行で生成クロージャの呼び出し、依存開始、ID 登録は各 0 件。結果は `.unsupportedEffect`。 | 初回の観測不能扱いでは不要。既存 reducer を変更せず ID 取消まで探索する契約には (b) の再判断と U2.2 の拡張が必要。任意の取消済み本体の完了を証明する仕組みは未検証。 |
| 親子 1 組の `Scope` | 可。製品では `Scope` 内の `Reduce`、試行では対象の子遷移をルートから呼び、応答を `.child(.response)` に戻した。子の開始を反映した親の記録 → checkpoint → 子の応答を反映した親の記録で一致。試行で生成時登録・送信・終了が各 1 回。 | 対象分岐を移せる場合は不要。既存合成を変更せず透過追跡する要件には (b) の再判断が必要。`ifLet`、`forEach`、`.merge`、明示的な `.cancel(id:)` は追補の試作で確認した（下表）。 |
| `ifLet`（追補） | 可。製品は `ifLet` の内側の子 `Reduce` を共有遷移から組み立てる。従来・ネイティブ製品・型付き製品・試行で子の `steps == 2` と親イベント列が一致し、子が先・親ローカルが後。試行は合成を使わずルート遷移で `.child` 分岐を経由して子 Effect を親 Action へ写し、生成時登録・送信・終了を各 1 回観測。テストで走らせたのは present と子アクションのみで、dismiss は未走行。 | 対象分岐を書き直す範囲では不要（`Scope` と同じ）。既存合成を無改修で透過追跡する要件には (b) が要る。 |
| `forEach`（追補） | 可。製品は `forEach` の内側の要素 `Reduce` を共有遷移から組み立て、2 要素で `steps == 2` とイベント順が一致。試行はルート遷移で `.rows(.element(id:action:))` を ID ごとに分岐し、各要素で登録・送信・終了を各 2 回観測。テストで走らせたのは要素の追加と要素アクションのみで、要素の削除は未走行。移行差分として `case row(id:action:)` → `case rows(IdentifiedAction<…>)` が要る（`forEach` を使う限り。`ForEachReducer.swift:120–130`）。 | `ifLet` と同じ。 |
| `.merge`（追補） | 製品は可。型付き製品は `.unobserved` の遅延生成で `.merge` をそのまま作り、従来・両製品で 2 本が同時に走り応答が一致する（生成時評価の規則を守る）。試行は `.unobserved`（登録 0・本体 0・`pending` 空・依存の開始 0 件）で、状態は従来と一致しない。 | 追跡まで求めるなら (b) と U2.2 の拡張が要る。橋の `Storage` に join がなく `.run` は 1 本の逐次本体しか表せないため、1 本に畳むと同時性と 2 本体の個別の終了が失われる。 |
| 明示的な `.cancel(id:)`（追補） | 製品は可。型付き製品は `.cancellable(id:)` を張る走行側と `.cancel(id:)` の両方を `.unobserved` の遅延生成で作る（`.cancel(id:)` は両版とも Effect の生成時点で取消を実行する。`Effects/Cancellation.swift:106–117`）。従来・両製品で本体が取消を観測し（`finishes == ["A:true"]`）、応答は適用されない。試行は `.unobserved` が 2 回で本体 0 本。 | `.merge` と同じ。走行中の ID 登録は TCA の `.cancellable(id:)` が持つため試行の ID と対応しない。ID のスコープ、取消通知、本体終了の対応付けが要る。 |

**追補の 4 形の限定。** 「既存合成を無改修で透過追跡する」要件には U2.5 (b) が要る。`ifLet` は子 Effect の `._cancellable(id: NavigationID)`（`IfLetReducer.swift:228–229`）と nil 化時の `._cancel`（`169–186`）、`forEach` は要素消失時の `._cancel`（`ForEachReducer.swift:199–213`）を自動で行うが、試行が合成を使わずルート遷移で書き直す限りこの取消は起きない。未走行経路も残る。`ifLet` の dismiss（子→nil と自動取消）と `forEach` の要素削除はテストで走らせておらず、子の状態が nil のまま子アクションが来る経路では TCA の `ifLet` は `reportIssue` し（`IfLetReducer.swift:193–222`）、試行の `ifLetTrialTransition` は子遷移を飛ばして親遷移だけを実行する（`TypedComposedProduct.swift:63–77`）。この差（診断を出すか、黙って親だけ進めるか）は透過追跡の契約で決める。`forEach` の `IdentifiedAction` 制約は `forEach` を使う限り生じる移行差分で、移行ガイドの材料にする。

**Isolation と配布物。** 非 Sendable の State と捕捉値を持つ非隔離の共有遷移で、実 Store の MainActor 上の同期呼び出し、ゲート閉鎖時に遷移に入らない挙動、`.send` と `.run` の応答を確認。型付き本体の await 前後の同期区間は MainActor を占有する。通常の非隔離の `@Sendable (String) async throws -> [String]` キーにラッパーを注入し、MainActor でスコープを照合してから別 actor に検索を委譲。閉鎖後は `.trialClosed` となり、別 actor は未呼び出し。遷移と検索応答を共有し、コマンドから Effect への変換は各製品経路で持つ。ネイティブ製品は TCA に追随し、型付き製品ではアダプターの契約・版にも追随する。

両版の macOS 実行は各 7 テスト合格（1a 時点。追補の 4 形を加えた現行ソースでは各 11 テスト）。両版の実 Store で、同期 reduce → 本体の await 前 → await 後 → 応答 reduce の順が一致した。ホストではネイティブ本体の await 前後がメインスレッド外、型付き本体はメインスレッド上だった。型付き本体と両 reducer で MainActor の前提も実行時に検査した。

各製品を独立した scratch と取得済みキャッシュで debug／2 jobs の条件で 1 回ずつビルドした。型付き製品に `StateCheckTCA` と `StateCheckCore` のモジュールとアーカイブメンバーが加わった。静的アーカイブの実測は次のとおり。

| TCA | ネイティブ製品 | 型付き製品 |
| --- | --- | --- |
| 1.26.0 | 43.689 秒、14,487,488 B | 46.827 秒、17,543,224 B |
| 1.26.2 | 42.572 秒、14,462,968 B | 45.367 秒、17,518,688 B |

**再現。** `bash "$X49/matrix.sh" <版> <64|62>` は全体 resolve、版指定 resolve、strict `show-dependencies --format json` と T14 を実行。Swift 6.2.3 の互換性対照は `swift62-verify.sh <版>`、基点の診断照合は `baseline62.sh`。 `export-path.sh` は manifest と再エクスポートを保存。 `diagnose.sh` で必須 2 セルのタグ・checkout と対象 14 blob を照合し、ソース差分 0 と manifest 差分を確認。 `off.sh`、`api.sh`、`dummy.sh`、版別の `accept64.sh <版>` は各終了 0。Core 663 シンボル・985 関係、Testing 10 シンボル・11 関係で一致。試作は `probe.sh <版> macos` と `probe.sh <版> ios`、製品の独立した計測は `products.sh <版>`。テストバイナリの `LC_BUILD_VERSION` で macOS 14.0／iOS Simulator 17.0 を確認。iOS Simulator 実行は CoreSimulatorService の接続エラーで未確認。X51 の再検証コマンドとログの場所は [対応表](PR-TCA1a-impl-review.md#対応codex) に記録。

**停止条件。** Core または Testing の契約・挙動・ワイヤを変える必要が出た場合、macOS のどちらかの必須版で T14 の捕捉・依存解決・ビルド・境界または終了契約が成立しない場合、正常経路の issue を解消できない場合、T11 で U2.5 (b) が必要になった場合は、該当する実装を進めずユーザーに判断を求める。版・最小再現・変更の必要性と両セルの結果を示す。対応に合成や ID 取消が必須になった場合も U2.2 の再判断として扱う。Linux の実 TCA は既存行列の対象外で、ダミーと無効ジョブを維持する。


## 6. 検証コマンド

実装後に Bash で実行する。PR-TCA0 と同様に `--disable-sandbox` と scratch/cache/config/security、両モジュールキャッシュを分離する。マクロ実行で `sandbox_apply: Operation not permitted` が出た場合は対象の build/test に `-Xswiftc -disable-sandbox` を追加し、初回診断も残す。実ルートからは lockfile をコピーせず、前後に `git status --porcelain=v1 --untracked-files=all --ignored=matching -- Package.resolved` を比較する。全テスト用コピーには PR-TCA0 実装レビューに従って `README.md` と `docs/schemas` を含める。 [PR-TCA0 §6](PR-TCA0.md#6-検証コマンド)・[PR-TCA0 実装レビュー](PR-TCA0-impl-review.md)

```bash
set -euo pipefail
ROOT="$PWD"
CHECK="$(mktemp -d "${TMPDIR:-/tmp}/statecheck-tca1.XXXXXX")"
BASE=30dd560  # 旧 bd53cd2
SWIFT=(swift)
if [[ $(uname -s) == Darwin ]]; then
  SWIFT=(xcrun swift)
  xcodebuild -version
  sw_vers
  xcrun --sdk macosx --show-sdk-version
fi
"${SWIFT[@]}" --version
uname -m

copy_root() {
  mkdir -p "$1/docs"
  cp -R "$ROOT/Package.swift" "$ROOT/Sources" "$ROOT/Tests" "$ROOT/README.md" "$1/"
  cp -R "$ROOT/docs/schemas" "$1/docs/"
}

spm() {
  local area="$1" root="$2" command="$3"
  shift 3
  mkdir -p "$area"
  CLANG_MODULE_CACHE_PATH="$area/clang" SWIFTPM_MODULECACHE_OVERRIDE="$area/swift" \
    "${SWIFT[@]}" "$command" --package-path "$root" --disable-sandbox \
    --scratch-path "$area/build" --cache-path "$area/cache" \
    --config-path "$area/config" --security-path "$area/security" "$@"
}
```

### 6.1 無効側・公開 API・ローカルタグ（ネットワーク不要）

```bash
OFF="$CHECK/off"
copy_root "$OFF"
spm "$CHECK/core-only" "$OFF" build --target StateCheckCore 2>&1 | tee "$CHECK/off-core.log"
spm "$CHECK/off-all" "$OFF" package --disable-default-traits resolve 2>&1 | tee "$CHECK/off-resolve.log"
spm "$CHECK/off-all" "$OFF" package --disable-default-traits show-dependencies --format json > "$CHECK/off-graph.json"
spm "$CHECK/off-all" "$OFF" build --build-tests 2>&1 | tee "$CHECK/off-build.log"
spm "$CHECK/off-all" "$OFF" test list > "$CHECK/off-tests.txt"
spm "$CHECK/off-all" "$OFF" test 2>&1 | tee "$CHECK/off-test.log"
if grep -Fq StateCheckTCATests "$CHECK/off-tests.txt"; then exit 1; fi
test -z "$(find "$CHECK/core-only" -iname 'StateCheckTCA*' -o -iname 'libStateCheckTCA*')"
test -z "$(find "$CHECK/core-only" "$CHECK/off-all" \( -iname '*composablearchitecture*' \
  -o -iname '*swift-composable-architecture*' -o -iname '*issuereporting*' \
  -o -iname '*swift-issue-reporting*' -o -iname '*xctest-dynamic-overlay*' \))"
if [[ -f "$OFF/Package.resolved" ]] &&
  grep -Eq 'swift-composable-architecture|swift-issue-reporting|xctest-dynamic-overlay' "$OFF/Package.resolved"; then
  exit 1
fi
mkdir "$CHECK/base"
git archive "$BASE" | tar -x -C "$CHECK/base"
spm "$CHECK/api-before" "$CHECK/base" package dump-symbol-graph --minimum-access-level public
spm "$CHECK/api-after" "$OFF" package dump-symbol-graph --minimum-access-level public
```

PR-TCA0 §6.1 と同じ無効側のチェックに reporter の identity・module・成果物の不在を加える。`off-graph.json` の `dependencies` と `traits` は空、`off-tests.txt` に `StateCheckTCATests` は 0 件。Core 専用 scratch にアダプター成果物 0、全体ビルドのアダプター／テストモジュールは空。PR-P3 §6.2 の `read_graphs` と通常グラフ比較部を使い、実際の出力先を比較する。Core と Testing の各 primary graph は非空、拡張グラフを含めた識別子・宣言・制約・可用性・関係の差分は 0。除外するのはソース位置・文書コメント・表現上の順序のみ。 [PR-P3 §6.2](../../phase1/cards/PR-P3.md#62-通常の公開-api-差分-0)

タグ付き checkout が既にある場合は `TCA_LOCAL` を環境変数で指定し、先行比較を行える。未設定なら §6.2 で各セルの解決済み checkout から比較する。

```bash
export GIT_NO_LAZY_FETCH=1
if [[ -n "${TCA_LOCAL:-}" ]]; then
  git -C "$TCA_LOCAL" rev-parse '1.26.0^{commit}' '1.26.2^{commit}'
  git -C "$TCA_LOCAL" --no-pager diff --no-ext-diff --no-textconv --exit-code 1.26.0 1.26.2 -- \
    Sources/ComposableArchitecture/{Effect.swift,Effects,Core.swift,Store.swift,Reducer/Reducers/Reduce.swift,Observation}
  git -C "$TCA_LOCAL" --no-pager diff --no-ext-diff --no-textconv 1.26.0 1.26.2 -- \
    Package.swift Package@swift-6.1.swift
fi
```

### 6.2 有効側 2 版（クリーンな取得にはネットワークが必要）

macOS で版ごとに前置きから別の一時領域で実行する。TCA・推移依存の fetch と、必要な SwiftSyntax アーティファクトの初回取得はネットワークを使う。保存済み lockfile を使う場合も、checkout やアーティファクトが手元になければ取得が必要。オフラインで実行する場合は、全 pin と成果物が揃った同版のローカルのコピーを使い、通信を遮断した環境で strict コマンドから実行する。TCA のローカルタグだけでは依存を揃えられない。

```bash
TCA_VERSION="${TCA_VERSION:-1.26.0}"  # 別セルは 1.26.2
ON="$CHECK/on-$TCA_VERSION"
AREA="$CHECK/run-$TCA_VERSION"
LOCK="$ON/Package.resolved"
copy_root "$ON"

spm "$AREA" "$ON" package --traits TCA resolve 2>&1 | tee "$CHECK/resolve.log"
cp "$LOCK" "$CHECK/initial-Package.resolved"
spm "$AREA" "$ON" package --traits TCA resolve swift-composable-architecture \
  --version "$TCA_VERSION" 2>&1 | tee "$CHECK/pin-resolve.log"
cp "$LOCK" "$CHECK/Package.resolved"
LOCKED=(--only-use-versions-from-resolved-file --traits TCA)
spm "$AREA" "$ON" package "${LOCKED[@]}" show-dependencies --format json > "$CHECK/on-graph.json"
TCA_CHECKOUT="$AREA/build/checkouts/swift-composable-architecture"
git -C "$TCA_CHECKOUT" rev-parse HEAD > "$CHECK/tca-checkout-revision.txt"
python3 - "$LOCK" "$TCA_VERSION" "$CHECK/tca-checkout-revision.txt" <<'PY'
import json
from pathlib import Path
import sys

lock, version, revision = sys.argv[1:]
pins = json.loads(Path(lock).read_text())["pins"]
pin = next(pin for pin in pins if pin["identity"] == "swift-composable-architecture")
assert pin["state"]["version"] == version
assert pin["state"]["revision"] == Path(revision).read_text().strip()
PY

# 1a で実行してカードに記録する。
spm "$AREA" "$ON" test "${LOCKED[@]}" --filter StoreRuntimeIssueTests 2>&1 | tee "$CHECK/t14.log"
# 以下は 1b の全スイートが実装された段階で実行する。
spm "$AREA" "$ON" build "${LOCKED[@]}" --product StateCheckTCA -v 2>&1 | tee "$CHECK/on-build.log"
spm "$AREA" "$ON" test "${LOCKED[@]}" list > "$CHECK/on-tests.txt"
spm "$AREA" "$ON" test "${LOCKED[@]}" --skip 'CoreDependencyTests.*packageHasNoExternalDependencies' \
  2>&1 | tee "$CHECK/on-test.log"

IOS="$CHECK/ios-$TCA_VERSION"
copy_root "$IOS"
cp "$CHECK/Package.resolved" "$IOS/Package.resolved"
spm "$CHECK/ios-run" "$IOS" build "${LOCKED[@]}" --product StateCheckTCA \
  --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" --triple arm64-apple-ios-simulator -v \
  2>&1 | tee "$CHECK/ios-build.log"
```

- PR-TCA0 §6.2 の `pin` で版固定直後・ビルド／テスト後・保存 pin での再ビルド／検出後の全 pin を照合する。1a で `StoreRuntimeIssueTests` と既存 `StoreSmokeTests`、1b で `StoreEffectTests`、1c で `StoreIsolationTests` と型付きの `StoreSmokeTests` を両版の検出一覧と実行ログで確認する。版指定 resolve の失敗時は PR-TCA0 と同様に一時コピーで `exact:` の lockfile を生成し、配布用の `from:` のコピーで strict に再現できるか確認して診断と結果を記録する。
- T11 試作のビルドでは一時ルートの製品・テストターゲットを選ぶ。macOS の詳細ログで `*-apple-macosx14.0`、上の Simulator SDK を使う iOS ビルドで `*-apple-ios17.0-simulator` を確認し、ホストやシミュレータで実行した場合はその OS も記す。 [PR-TCA0 実装レビューの配置先確認](PR-TCA0-impl-review.md)
- 現行 CI の `macos-tca` が両版でテストターゲット全体を動かす。T05 のコンパイル負例と T11 試作は手元で実行し、証跡は §5.2 に記録する。T14 で今の行列が成立しない場合は §5 の停止条件を適用する。 [現行 CI](../../../.github/workflows/ci.yml)

**解決済みソースの比較。** 各セルで上の `TCA_CHECKOUT` を保存し、両セルの絶対パスを `TCA_RESOLVED_1260` と `TCA_RESOLVED_1262` に渡す。§6.1 の先行比較を行った場合も、実際にビルドした pin を確認するこの比較を記録する。

```bash
export GIT_NO_LAZY_FETCH=1
checkouts=("${TCA_RESOLVED_1260:?}" "${TCA_RESOLVED_1262:?}")
versions=(1.26.0 1.26.2)
paths=(Sources/ComposableArchitecture/{Effect.swift,Effects,Core.swift,Store.swift,Reducer/Reducers/Reduce.swift,Observation})
for i in 0 1; do
  repo="${checkouts[$i]}"
  version="${versions[$i]}"
  git -C "$repo" ls-tree -r HEAD -- "${paths[@]}" > "$CHECK/tca-$version-sources.txt"
  test -s "$CHECK/tca-$version-sources.txt"
  git -C "$repo" ls-tree HEAD -- Package.swift Package@swift-6.1.swift \
    > "$CHECK/tca-$version-manifests.txt"
done
diff -u "$CHECK/tca-1.26.0-sources.txt" "$CHECK/tca-1.26.2-sources.txt"
manifest_status=0
diff -u "$CHECK/tca-1.26.0-manifests.txt" "$CHECK/tca-1.26.2-manifests.txt" \
  > "$CHECK/tca-manifest-diff.txt" || manifest_status=$?
test "$manifest_status" -le 1
```

X44 では対象実装の差分 0 と manifest の差を確認した。X46 でも版別 checkout の blob を照合して同じ結果を確認した。版別の実行結果は §5.2 に追記する。

**T05 の手元の型検査。** 両版で、同じ固定ソース、同じ一時コピー、同じ lockfile を使う。正例では型付き reducer を製品と同じ `Reduce` に渡し、負例ではフラグ1つで reducer の戻り値を raw `Effect` に切り替える。CI の対象には加えない。

```bash
TYPECHECK="$CHECK/t05-$TCA_VERSION"
TYPEAREA="$CHECK/t05-run"
copy_root "$TYPECHECK"
cp "$CHECK/Package.resolved" "$TYPECHECK/Package.resolved"
cat > "$TYPECHECK/Tests/StateCheckTCATests/StoreEffectCompileProbe.swift" <<'SWIFT'
#if TCA
import ComposableArchitecture
import StateCheckTCA

private func t05Reduce(_ state: inout Int, _ action: Int) -> StoreEffect<Int> {
    #if T05_RAW_EFFECT
    return Effect<Int>.run { _ in }
    #else
    return .run { _ in }
    #endif
}

private func t05ProductReducer() -> Reduce<Int, Int> {
    Reduce { s, a in t05Reduce(&s, a).asEffect() }
}
#endif
SWIFT

positive=0
spm "$TYPEAREA" "$TYPECHECK" build "${LOCKED[@]}" --build-tests \
  > "$CHECK/t05-positive.log" 2>&1 || positive=$?
printf '%s\n' "$positive" > "$CHECK/t05-positive.status"
test "$positive" -eq 0

negative=0
spm "$TYPEAREA" "$TYPECHECK" build "${LOCKED[@]}" --build-tests \
  -Xswiftc -D -Xswiftc T05_RAW_EFFECT > "$CHECK/t05-negative.log" 2>&1 || negative=$?
printf '%s\n' "$negative" > "$CHECK/t05-negative.status"
test "$negative" -ne 0
grep -F "cannot convert return expression of type 'Effect<Int>' to return type 'StoreEffect<Int>'" \
  "$CHECK/t05-negative.log"
cmp "$TYPECHECK/Package.resolved" "$CHECK/Package.resolved"
```

§5.2 の T05 に正例の成功と負例の失敗を版別に記録し、負例の主診断が fixture の `t05Reduce` の戻り値の型不一致であることを確かめる。依存解決・import・マクロの失敗は型契約の証拠から除く。

## 7. レビューで見ること

- T14・T11 が API 確定より先に記録され、陽性対照が両版で実際に捕捉されているか。依存の identity と選択された module が一致し、正常経路の issue を一律に抑えていないか。U2.5 (b) の判断に移行差分と製品側の MainActor 隔離の両方があるか。
- 公開 API が通常の `Store`、公開 `Reduce`、型付き生成口を通り、型制約が §3.3 の実測と一致するか。製品側だけが `makeEffect` を Action 処理時に評価するか。T01 が公開入口で引き続き通るか。
- 各有限本体を起動前に登録し、応答からの後続 ID、同期順序、有効な送信口の条件、最初の観測不能診断を確認できるか。本当の予算切れでのみ理由を確定し、Core の再判定と観測済み状態・保存時の扱いに整合するか。
- 取消後にも利用者コードが走る I3 の対照があり、配送停止・依存切断・取消記録・要求が順序どおりか。依存のコピーや await 復帰後の書き込みを遮断し、個別の終了が確認できないと隔離未確認になるか。U2 (b) の送信後チェックより前にハンドルを保存するか。
- 両版の pin・実行ログ、無効ジョブの枝刈り、警告、公開 API 差分 0 が確認できるか。既存 CI と所有ファイルの境界、試作と後続 PR の受け入れの境界が保たれているか。
