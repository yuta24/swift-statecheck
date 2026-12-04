# Phase 0 — TCA 公開API調査と TCA アダプター PoC

作業ディレクトリ: `Spikes/TCAAdapter/`
対象: TCA 1.26.2（`.build/checkouts/swift-composable-architecture`）

> **この版の位置づけ**
> 前版は「ビルド・テストを一度も実行できていない」状態で書かれていた。本版は
> `xcrun swift build` / `xcrun swift test` を実際に実行し、**31 テスト / 7 スイートが
> 連続 3 回パス**した結果に基づいて書き直したものである。
> 実行して確かめたことは「検証できた事実」に、確かめていないことは「未検証・推測」に分けた。
> 落ちたテストを成功として書いていない（落ちた 3 件は §2.5 に、原因と修正を残した）。
>
> 実行環境: `xcrun swift --version` →
> `Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1)`, `Target: arm64-apple-macosx27.2.0`
> （Xcode 27.2）。Swift 6 language mode（`swift-tools-version: 6.2`、`swiftLanguageModes` 未指定）。

---

## 1. 目的とスコープ

CONCEPT.md §10 の 6 項目（状態取得と Action 送信 / Effect 発行 Action の観測 / Dependency と Clock /
試行終了時のキャンセル / 失敗の収集 / **Effect 追跡による観測境界**）を、TCA の**公開 API だけ**で
どこまで実現できるかを実測し、最小アダプターの PoC を作る。

制約（遵守）:

- ネットワーク未使用。`Package.swift` の dependencies は未変更、`Package.resolved` も未変更。
- TCA の internal / `@_spi` API には依存していない（`_reduce` は `public` なプロトコル要件）。
- Swift 6 モード・strict concurrency。警告は §2.1 に記載（自ターゲットは警告 0）。
- 固定 sleep / `Task.yield` の反復を同期保証に使っていない（§4.5 に用途を明記）。

---

## 2. 検証できた事実（実行したコマンドと結果つき）

### 2.1 ビルドとテスト（実行した）

タスク指定のコマンドは `--disable-automatic-resolution` のみだったが、この環境では
**マニフェストのサンドボックス起動が拒否される**ため `--disable-sandbox` を追加した。

```
$ cd Spikes/TCAAdapter
$ xcrun swift build --disable-automatic-resolution
error: 'tcaadapter': Invalid manifest (compiled with: [... "-package-description-version", "6.2.0", ...])
sandbox-exec: sandbox_apply: Operation not permitted

$ xcrun swift build --disable-automatic-resolution --disable-sandbox
...
Build complete! (0.57 sec)

$ xcrun swift test --disable-automatic-resolution --disable-sandbox
━ Test run with 31 tests in 7 suites passed after 0.218 seconds with 1 known issue.
```

- 依存（TCA + swift-syntax ほか）の初回ビルドはこのマシンで数分。2 回目以降は数秒。
- **自ターゲット（`Sources/TCAAdapterSpike` / `Tests/...`）の警告は 0 件**。
  `touch Sources/TCAAdapterSpike/Support/EffectTracker.swift` して
  `xcrun swift build --build-tests ... 2>&1 | grep -iE "warning|error"` が無出力であることを確認。
- `swift build` が出す残りの警告は SwiftPM 自身のもの:
  `warning: .../org.swift.swiftpm/configuration is not accessible or not writable, disabling user-level cache features.`
- テストは 3 回連続で同結果（`31 tests ... passed ... 1 known issue` ×3）。並列実行に起因する
  フレークは観測されていない（ただし §3 の並列度の項を参照）。
- 「1 known issue」は**意図的に記録した既知の問題**（§2.3 の 5 番）。テスト失敗ではない。

### 2.2 コンパイルプローブ（一時ファイルを作り、結果を記録して削除）

| # | プローブ | 結果（実際のコンパイラ出力） |
| --- | --- | --- |
| P1 | `@ObservableState` を付けていない State で `store.state` を読む | `error: property 'state' requires that 'PlainState' conform to 'ObservableState'` |
| P2 | 同じ State で `store.withState { $0.n }` | `warning: 'withState' is deprecated: Use '@ObservableState', instead. See .../migratingto1.7#Using-ObservableState` |
| P3 | `Package.swift` に宣言せず `import IssueReporting` | **コンパイル成功**（エラーなし）。`IssueReporters.current` も参照できた |

P1/P2 は「`snapshot()` には `@ObservableState` が実質必須」という設計制約の直接証拠。
P3 は前版の「`IssueReporting` は import できないので失敗の収集は不可能」という結論を**覆す**。
理由は SwiftPM が依存グラフ全体のプロダクトを import 検索パスに置くため。§4.7 に危うさを書く。

### 2.3 6 つの調査項目（実行時の実測）

すべて下記のテストで確認した（テスト名は §6 の表と一致）。

**1. 状態の取得と Action の送信 — 可能（両方）**

- `Store`: `store.state`（`State: ObservableState` 必須、P1）と `store.send(_:) -> StoreTask`。
  `snapshot()` は同期読み出しで、`send` 直後の値がそのまま観測できる。
- `TestStore`: `store.state` と `await store.send(_:)`。ただし **`Store` と同じ意味では使えない**:
  effect が送った Action は `TestReducer._reduce` の `.receive` 経路で
  `receivedActions` に「その時点の state」として積まれるだけで、`store.state` には反映されない
  （`TestStore.swift:2367-2390`、とくに `:2387`）。`_skipReceivedActions` が
  `reducer.state = receivedActions.last!.state` で初めて反映する（`TestStore.swift:2097-2098`）。
  - 実測: この drain を入れない最初の実装では、TestStore アダプターの検索テストが
    `state.appliedQuery == nil` で必ず落ちた（§2.5 の失敗 #3）。`skipReceivedActions(strict: false)`
    を `settle` に組み込んで解決。
  - 危険: `exhaustivity == .off(showSkippedAssertions: false)` のまま次の `send` を呼ぶと、
    その冒頭で `self.reducer.receivedActions = []` と**キューを捨てる**（`TestStore.swift:927`）。
    drain を忘れると状態更新が黙って失われる。
- 結論: `Store` ベースは「同期スナップショット + 明示送信」で CONCEPT の `snapshot()/send` に素直に合う。
  `TestStore` は「受信 Action のアサーション」に最適化されており、探索向けの読み出しには drain が要る。

**2. Effect が発行する Action の観測 — 公開 API のフックは無いが Reducer ラップで可能**

- `Origin`（store 由来か effect 由来か）は `internal`（`Core.swift:4`）。公開 API では区別できない。
- すべての Action は `Reducer._reduce(into:action:)`（`Reducer.swift:36`、`public` 要件）を通るので、
  ラップすれば**全ての Action を順序つきで観測できる**。実測:
  `actions produced by effects are observable through the reducer wrapper` がパス
  （テストが一度も送っていない `.searchResponse` が `observedActions` に現れる）。
- `TestStore` 側は `receive(_:)` で「アサートする形」でのみ観測できる。
- 発生元は区別できないので、**外部 Action か内部応答 Action かは利用者に宣言させる**必要がある（§5.4）。

**3. Dependency 差し替えと Clock 制御 — 可能（ただし仮想時間は追跡不能）**

- `withDependencies { $0.searchClient = ... }` で Store 生成を包む ambient 注入は効く（実測パス）。
- `Store(initialState:reducer:withDependencies:)`（`Store.swift:145`）は ambient を**上書き**する（実測パス:
  ambient 側の `pendingQueries` が空、override 側だけが呼ばれる）。
  実装は初期化時に `@Dependency(\.self)` を読み、reducer を `dependency(\.self, ...)` で包む。
- `TestClock` は `Clocks`（TCA が re-export）で使える。**しかし仮想時間の待機は追跡できない**（実測）:
  `.startWithClock` の effect は `TestClock` 上で停止しているのに、トラッカーから見ると
  in-flight のままで `settle` は `.timedOut` を返す。`clock.advance(by: .seconds(1))` 後に初めて
  `.quiescent` になる。→ Clock をラップして待機の開始・再開を登録する実装が別途必要（§7-3）。

**4. 試行終了時の Effect キャンセル — 3 経路で挙動が異なる（実測）**

| 経路 | 実測結果 | 根拠 |
| --- | --- | --- |
| `StoreTask.cancel()` | マーカーが走り、終了種別は `.cancelled` | テスト `cancelling StoreTask ends tracking as .cancelled` |
| `Store` の破棄（参照を落とす） | `effectCancellables` の破棄で effect Task が cancel され、マーカーが走る | テスト `releasing the store cancels its effects`（`Core.swift:128-133, 153-156, 191-196`） |
| `.cancellable(id:)` + `Effect.cancel(id:)` | マーカーは走るが終了種別は **`.completed`** | テスト `Effect.cancel(id:) ends tracking, but end kind is not 'cancelled'` |
| `TestStoreTask.cancel()` | `async` で effect グラフの完了まで**待つ**（`StoreTask.cancel()` との差） | `TestStore.swift:2277-2280`、テスト `TestStore adapter: TestStoreTask.cancel() ...` |

3 行目の理由はソースで説明できる: `.cancellable` は `.run` のとき
`withTaskCancellation`（`Effects/Cancellation.swift:36, 163`）で**内側に別 Task** を作り、`cancel(id:)`
（同 `:106`）はその内側だけをキャンセルする。外側 Task はキャンセルされないので、終了マーカー内の
`Task.isCancelled` は `false` になる。さらに `.run` は `catch is CancellationError { return }`
（`Effect.swift:108`）でキャンセルを正常終了に変換する。
→ **「キャンセルされた」を `Task.isCancelled` だけで判定してはいけない。** アダプターが
`StoreTask.cancel()` を明示的に記録する必要がある。

**5. 探索中の失敗を即時報告せず収集する — 可能（`IssueReporting` を import できた）**

- P3 のとおり `import IssueReporting` は通る。`withIssueReporters`（`IssueReporter.swift:223, 237`）に
  自前の `IssueReporter` を渡すと、**TestStore の失敗を収集できる**（実測:
  `TestStore failures are collected, not reported, under withIssueReporters` が
  `"state change does not match expectation"` を 1 件取得）。
- `withIssueReporters([])` で**完全に抑止**できる（実測: `An empty reporter list silences TestStore entirely`）。
- スコープは task-local（`IssueReporters._current` は `@TaskLocal`）で、外に漏れない（実測:
  `Collected issues do not leak out of the withIssueReporters scope`）。
- **ただし `.off` は「収集」でも「完全抑止」でもない**（実測 + ソース）:
  - `reportIssueHelper` は `.off(showSkippedAssertions: false)` のとき何も報告しない（`TestStore.swift:2191-2220`）。
  - ところが **明示的な `assert` クロージャが実際の state と食い違うと、TCA は exhaustivity を
    `.on` に強制して**報告する（`TestStore.swift:1119-1124` の `self.withExhaustivity(.on) { expectationFailure(...) }`）。
  - 実測: 前版のテスト「`.off` で誤ったアサートが抑止される」は**落ちた**（`−999 / +1` が報告された）。
    現在は「`.off` は *アサートしていない* 変化を抑止する」「明示アサートの食い違いは報告される」の
    2 テストに分け、後者を Swift Testing の `withKnownIssue` で「既知の問題」として記録している。
- 結論: **収集は可能**。ただし (a) `Package.swift` に無いモジュールに依存する脆さ（§4.7）、
  (b) `TestStore` のバッファリング（項目 1）とプロセスグローバル（§4.6）が付いてくる。

**6. 最重要: 観測境界のための Effect 追跡 — 公開 API だけで「開始」は確実、「終了」は条件付き**

実装は `Sources/TCAAdapterSpike/Support/EffectTracker.swift`。

- **開始**: `TrackedReducer._reduce` が基底 reducer の返り値 effect を
  `tracker.track(effect, sourceAction:)` に渡し、その場で（同期で）登録する。
  `send` が戻る前に登録済みであることを実測（`start is registered synchronously ...`。
  `send` と読み出しの間に `await` を置いていない）。
- **終了**: `effect.concatenate(with: .run { _ in tracker.end(id, cancelled: Task.isCancelled) })`
  （`Effect.concatenate` は `Effect.swift:383`。`.run` + `.run` の実装は `Effect.swift:400-420` で
  `await lhsOperation(send)` の後に無条件で `await rhsOperation(send)` を呼ぶ）。
  **キャンセル時にもマーカーが走る**ことを実測で確認（§2.3 項目 4 の表）。
- **`.none` を返す Action でも** 1 つのマーカー effect が走る（`concatenate` が `.none` を吸収する）。
  実測: `a pure action returns to quiescence without in-flight effects` で
  `endedEffects.count == 1`。Action あたりの追加コストは「Task 1 個ぶん」。
- **境界判定（ここが今回の最大の学び）**: 最初の実装は
  「in-flight が 1 つ以上 かつ 制御 Dependency の待機が 1 つ以上 → 境界」としていたが、**誤りだった**。
  `send` は前の Action の停止中 effect を見て即座に「境界」と判断してしまい、**新しい effect の
  Task がまだ 1 行も走っていない**うちに返る。実測（初回実行の失敗）:
  `send(.searchQueryChanged("A"))` の後に `send(.searchQueryChanged("B"))` しても
  `client.pendingQueries == ["A"]` のまま（B が依存を呼んでいない）。検索アダプターの 5 テストが落ちた。
  修正後の規則（`EffectTracker.settle`）:
  1. 制御 Dependency の**待機数 >= in-flight 数**（すべての in-flight effect が停止点を持つ）ときだけ
     `.blockedOnControlled`。
  2. **resume ハンドシェイク**: 依存側が `beginResume(token)`（`resume()` を呼んだ瞬間）→
     `endResume(token)`（`await` から戻った瞬間）を記録し、`pendingResumes > 0` の間は境界にしない。
     これが無いと「resume 直後・まだ effect が値を処理していない」状態を境界と誤認する。
  3. in-flight 0 かつ待機 0 かつ resume 無し → `.quiescent`（`Task.yield()` 1 回後の版一致で再確認）。
  4. 予算切れ → `.timedOut`（**違反なしではない**）。
  この規則で、検索の B→A 完了順テスト（stale response の検出）を含む全テストがパスする。

### 2.4 ソースで確認した公開 API（根拠のパスと行番号）

すべて `Spikes/TCAAdapter/.build/checkouts/` 配下。

| 項目 | 根拠 | 内容 |
| --- | --- | --- |
| `Store.send` | `swift-composable-architecture/Sources/ComposableArchitecture/Store.swift:188` | `public func send(_ action: Action) -> StoreTask` |
| `StoreTask` | `Store.swift:575, 583, 588, 596` | `cancel()`(:583) は同期、`finish() async`(:588) は effect グラフを await、`isCancelled`(:596) |
| effect Task の生成と後始末 | `Core.swift:77, 128-133, 153-156, 191-196` | `_send` が effect ごとに `AnyCancellable` を `effectCancellables` に保持し、破棄で cancel |
| `Origin` | `Core.swift:4` | `enum Origin { case effect, store }` は **internal**（公開 API では発生元不明） |
| 状態（Store） | `Observation/Store+Observation.swift:29` | `public var state: State`（`State: ObservableState` 必須） |
| 状態（非推奨） | `Internal/Deprecations.swift:262` | `withState` は deprecated（P2 で実測） |
| Store 初期化時の Dependency | `Store.swift:145` | `withDependencies:` は **optional クロージャ = escaping**（PoC のコンパイルエラー原因） |
| reducer の入口 | `Reducer.swift:36`（要件）、`:70`（既定実装） | `_reduce(into:action:)` は public。`reduce(into:)` を直接呼ぶのは deprecated |
| `Effect.concatenate` | `Effect.swift:383, 400-420` | suffix は「完了またはキャンセル」後に走る |
| `Effect.run` のキャンセル | `Effect.swift:108` | `catch is CancellationError { return }` |
| effect からの send | `Effect.swift:192, 211` | `guard !Task.isCancelled else { return }`（キャンセル済み effect は Action を送れない） |
| `.cancellable` | `Effects/Cancellation.swift:36, 163` | `.run` では内側 Task を作って await |
| `cancel(id:)` | `Effects/Cancellation.swift:106` | `.publisher` を返す |
| `TestStore.send` | `TestStore.swift:885` | `await` 版。`exhaustivity` に応じて未受信 Action を破棄/処理 |
| 未受信 Action の破棄 | `TestStore.swift:927` | `.off(showSkippedAssertions: false)` では `receivedActions = []` |
| `TestStore.state` | `TestStore.swift:486` | `public var state: State`（`State: Equatable`） |
| effect Action のバッファ | `TestStore.swift:2367-2390` | `.receive` は state を `receivedActions` に積むだけ |
| バッファの反映 | `TestStore.swift:2038`, `:2097-2098` | `skipReceivedActions` が最後の state を反映 |
| 失敗の報告 | `TestStore.swift:2191-2220` | `.off` では報告しない |
| 明示アサートは `.on` 強制 | `TestStore.swift:1119-1124` | `.off` でも食い違えば報告される（実測と一致） |
| プロセスグローバル | `TestStore.swift:473-475, 552, 616` | `useMainSerialExecutor = true` を init で設定し deinit で戻す |
| `TestStoreTask.cancel` | `TestStore.swift:2277-2280` | `async`。`cancellableValue` を await する |
| TCA の re-export | `Internal/Exports.swift:1-13` | `IssueReporting` は**含まれない**（が P3 の理由で import 自体は可能） |
| `withIssueReporters` | `swift-issue-reporting/Sources/IssueReporting/IssueReporter.swift:223, 237` | 同期版/非同期版。`IssueReporters._current` は `@TaskLocal` |

### 2.5 最初の実行で落ちたテストと原因（記録）

初回の `xcrun swift test` は **25 テスト中 13 issue** で失敗した。落ちたのは 3 系統。

| # | 落ちたテスト | 実際の出力 | 原因 | 修正 |
| --- | --- | --- | --- | --- |
| 1 | `buggy feature applies the stale response (B then A)` ほか検索 3 件 | `pendingQueries → ["A"]`（B が無い）、`appliedQuery → nil` | `settle` の境界条件が「in-flight あり + 待機あり」で、**新しい effect の開始前**に返っていた（§2.3 項目 6） | `settle` を「待機数 >= in-flight 数」+ resume ハンドシェイクに変更 |
| 2 | `TestStore adapter reaches the same verdict ...` | `appliedQuery → nil` | TestStore は effect の Action を `receivedActions` に積むだけで `state` に反映しない（§2.3 項目 1） | `TestStoreSystem.settle` で `skipReceivedActions(strict: false)` を drain |
| 3 | `exhaustivity = .off suppresses a wrong state assertion` | `− 999 / + 1`（"A state change does not match expectation"） | **テストの前提が誤り**。TCA は明示アサートの食い違いを `.on` 強制で報告する（`TestStore.swift:1122`） | テストを 2 本に分割（アサート無しは抑止 / 明示アサートは `withKnownIssue`） |
| 4 | `withDependencies around Store creation ...`（2 件） | `.observationBoundaryNotReached(.timedOut(inFlight: ["searchQueryChanged(\"A\")"], labels: []))` | テストが `ControlledSearchClient()` を **tracker 無し**で作っており、制御待機が登録されない | `ControlledSearchClient(tracker:)` を渡す（＝ 制御 Dependency と tracker の共有は必須、という知見） |

この 4 系統は「テストが PoC の欠陥・前提誤りを見つけた」記録であり、隠していない。

---

## 3. 未検証・推測

1. **`.publisher` を前置した effect のキャンセル**。`.cancel(id:)`（`.publisher` を返す）については
   マーカーが走ることを実測したが、**publisher がまだ完了していない状態で StoreTask をキャンセル**した
   ときに `concatenate` の suffix が購読されるかは未検証（Combine の `Publishers.Concatenate` 経路）。
2. **long-living effect**（`AsyncStream` 購読・timer）。終了マーカーが来ないので in-flight に残り続ける
   という推測は、`Task.sleep(for: .seconds(60))` の effect で `.timedOut` になることから強く示唆されるが、
   `AsyncStream` 購読そのものは試していない。
3. **子 Feature のスコープ**。`body` ベースの合成 reducer をラップして子の effect が観測できることは
   実測（`effects of a body-based (composed) reducer are tracked at the root`）が、`Scope` / `ifLet` /
   `forEach` を使った実 Feature の入れ子と、`CancelID` の衝突・`Scope` 単位の識別は未検証。
4. **Effect 単位の帰属**（どの effect がどこで止まっているか）。公開 API では不可能、というのが
   現時点の結論だが「不可能であることの証明」ではない。`Scope` の `store.scope` で得た子 Store を
   別 tracker で包む、といった回避策は試していない。
5. **`.off(showSkippedAssertions: true)`** の挙動（`withExpectedIssue` 経由で「期待された失敗」に
   なる経路）は、自前 reporter を差すと `expectIssue` の既定実装が無視するため、収集と併用したときの
   意味が変わる可能性がある。未検証。
6. **`useMainSerialExecutor` のプロセスグローバル性**。TestStore を 2 つ同時に使う探索や、TestStore と
   通常の `Task` を並行させるケースは未検証（PoC では TestStore を使うスイートを `.serialized` にした）。
7. **Swift Testing の並列度**。`xcrun swift test` の既定並列度で 3 回連続パスしたが、
   `--no-parallel` や高負荷時の挙動、`@MainActor` テストの実行モデルは未検証。
8. **TCA 2 系での `_reduce` の存続**。ラップ実装は `public` な `_reduce` に依存している。
   `reduce(into:)` 直接呼び出し（deprecated）へのフォールバックは未実装。
9. **`IssueReporting` の未宣言 import が将来も通るか**（P3）。SwiftPM のバージョンや
   `-explicit-module-build` 等の設定で壊れうる。`Package.swift` に
   `.product(name: "IssueReporting", package: "swift-issue-reporting")` を足すのが正攻法（本タスクの制約外）。
10. **`snapshot()` の `Sendable` 要求**。PoC の State は `Sendable` を明示しているが、
    `@ObservableState` + 参照型 State（class）や non-Sendable な依存を持つ State で
    `TestSystem` の `State: Sendable` 制約を満たせるかは未検証。
11. **`withDependencies` の ambient 注入が「Store 生成時点」で固定される**ことは実測したが、
    生成後に ambient を変えた場合の影響（effect 実行時の再解決）は未検証。

---

## 4. 制約・既知の問題

### 4.1 `snapshot()` には `@ObservableState` が実質必須

`store.state` は `State: ObservableState` を要求する（P1 のエラー）。`withState` は deprecated（P2）、
`currentState` は `@_spi(Internals)` で使用禁止。したがって **`TestSystem` の State 要件に
「`@ObservableState` を付ける」ことを明記する必要がある**。

### 4.2 Reducer ラップは `_reduce`（公開だがアンダースコア）に依存

`TrackedReducer` は `public` なプロトコル要件 `_reduce` を実装する。`reduce(into:)` を直接呼ぶ方法は
deprecated 警告が出る（`Reducer.swift:22-34`）。TCA 2 系で `_reduce` が消える可能性は排除できない。
なお `body` ベースの reducer に対しても正しく委譲されることを実測済み（§3-3 のテスト）。

### 4.3 Effect の帰属は公開 API では不可能

effect の実行は Core が作る `Task` の中で起き（`Core.swift:77-196`）、外から TaskLocal を仕込む入口が無い。
そのため境界判定は「**待機数 >= in-flight 数**」という**数え上げの近似**であり、
「effect X が待機 Y で止まっている」ことの証明ではない（1 つの effect が 2 つの依存を同時に待つと数が合わなくなりうる）。
CONCEPT §9 の「Effect ごとに実行中の部分が残っていないことの判定」は、公開 API だけでは満たせない。

### 4.4 キャンセルは「キャンセル」として観測されないことがある

`.cancellable(id:)` + `cancel(id:)` は内側 Task だけを止めるので、終了マーカーは `.completed` を記録する
（実測）。キャンセルを正しく扱うには、アダプターが `StoreTask.cancel()` / `TestStoreTask.cancel()` を
**明示的に記録**し、マーカーの `Task.isCancelled` は補助情報に留める必要がある。

### 4.5 long-living effect と仮想 Clock は境界に到達しない

- `Task.sleep(for:)` や `AsyncStream` 購読は終了マーカーが来ないので in-flight に残る
  → `settle` は `.timedOut`。
- `TestClock` の待機は**依存の中で起きる**ので、トラッカーに登録されない。実測:
  仮想時間で停止中でも `.timedOut`、`advance` 後に `.quiescent`。
- したがって `.timedOut` を「違反なし」と混同してはいけない（`Settlement` を 3 値にした理由）。
- `settle` は**イベント（トラッカーの版更新）で待ち**、`Task.sleep` は時間予算にのみ使う。
  `Task.yield()` は「ゼロ観測後に 1 回だけ版を再確認する」ヒューリスティックで、保証ではない。

### 4.6 `TestStore` の副作用（プロセスグローバル・バッファリング・実時間）

- `init` で `useMainSerialExecutor = true`、`deinit` で戻す（`TestStore.swift:473-475, 552, 616`）。
  プロセス全体の MainActor 実行に影響する。
- effect の Action は `receivedActions` に積まれ、`skipReceivedActions` まで `state` に反映されない。
  次の `send` は `.off` だとキューを捨てる（`:927`）。
- `finish(timeout:)` は in-flight が空になるまで**実時間**で待つ（`TestStore.swift:566-613`）。
- `TestStoreTask.cancel()` は効果の完了まで await する（`StoreTask.cancel()` と非対称）。

### 4.7 `IssueReporting` は「未宣言の推移的依存」

P3 のとおり import でき、収集も動く。しかし `Package.swift` に無いモジュールへの依存は
SwiftPM の実装詳細に依存する。プロダクトで採用するなら依存を明示すべき（本タスクでは変更禁止）。

---

## 5. 設計上の推奨

### 5.1 アダプターは **Store ベース**を推奨（TestStore は回帰テスト生成と失敗収集に）

理由（すべて実測またはソース根拠つき）:

1. `Store` は状態が同期で読め（`@ObservableState` 前提）、`send` は reducer を同期実行する。
   `snapshot()` が「送信直後の値」を返すことを前提にできる。
2. `TestStore` は effect Action をバッファし（§4.6）、`state` が遅れる。探索の各ステップで
   drain が必要になり、「観測境界」の意味が二重になる。
3. `TestStore` は `.off` でも明示アサートの食い違いを `.on` 強制で報告する（`:1122`）ため、
   「失敗を抑止したまま探索」には使えない。収集は可能（§2.3 項目 5）だが、
   そのためにはプロセスグローバルとバッファリングを受け入れることになる。
4. 一方 `TestStore` の「受信 Action の網羅的アサーション」は回帰テストの生成先として価値がある。
   縮小済み反例から通常の `TestStore` テストを生成する用途（CONCEPT §10 の将来像）に残す。

### 5.2 観測境界（quiescence）の実装方針

- **開始**は reducer ラップで同期登録（確実）。
- **終了**は `Effect.concatenate` のマーカー + **制御 Dependency の待機登録**の二本立て。
- 境界条件は 3 つ全部:
  1. `pendingResumes == 0`（resume したが effect がまだ処理していない、を除外）、
  2. `waits >= inFlight`（全 in-flight が停止点を持つ）または `inFlight == 0 && waits == 0`、
  3. quiescent は版の一致で再確認。
- `settle` の戻り値は `quiescent` / `blockedOnControlled` / `timedOut` の 3 値以上にし、
  **`timedOut` を「違反なし」に丸めない**。
- 制御 Dependency は**必ず tracker を共有**する（§2.5 の失敗 #4）。resume は
  `beginResume` → 継続を resume → `await` から戻ったら `endResume` + 待機解除、の順で行う。
- キャンセルはアダプターが明示記録し、マーカーの `Task.isCancelled` は補助に留める（§4.4）。

### 5.3 CONCEPT §5 の `@MainActor protocol TestSystem` と `snapshot() -> State` の適合性

**形は適合する。ただし要件を 2 つ足すべき。**

- `Store` が `@MainActor` クラスなので `@MainActor` プロトコルは自然。`snapshot()` は同期読み出しでよい
  （`async throws` にしておけば TestStore 実装も同じ契約で包める）。
- **State の要件**: `@ObservableState`（Store の `state` に必須）+ `Equatable`（TestStore 用）+
  `Sendable`（探索器がスナップショットを別タスクへ渡すなら）。PoC は `State: Equatable, Sendable` を
  明示し、`@ObservableState` を付けた値型で満たした。**この 3 点を `StateCheckTCA` の前提条件として
  ドキュメント化する**のがよい。
- **`send` の意味**: TCA の `Store.send` は effect の完了を待たない。CONCEPT §5 の `send` が
  「観測境界まで進める」意味なら、`send` の戻り値に境界結果（`Settlement`）を含めるか、
  `settle()` を明示的な能力としてプロトコルに足すべき（PoC は `lastSettlement` / `settle()` を追加した）。
- `Sendable` を要求しない選択肢（コピーを返すだけ）もあるが、探索器がスナップショットを
  別タスクへ渡す設計なら要求した方が安全。

### 5.4 外部 Action と内部応答 Action の分離

TCA 公開 API に発生元は無い（`Origin` は internal）ので、**利用者に宣言させる**のが唯一の方法。

- PoC は 2 方式: (a) allowlist `SearchFeature.externalActions`、(b) 型付き述語
  `SearchFeature.Action.isExternal(_:)`。両方をテストで検証（内部 `.searchResponse` は除外される）。
- TCA の Action は 1 つの enum なので「ケースごとに protocol に準拠させる」ことはできない。
  現実解は「述語 or allowlist + **内部 Action を生成していないことの coverage 検証**」
  （Reducer ラップで観測した Action のうち、生成器が送っていないものが内部 Action である、という検査）。

---

## 6. 実行したテスト一覧と結果

コマンド: `cd Spikes/TCAAdapter && xcrun swift test --disable-automatic-resolution --disable-sandbox`
結果: **31 tests / 7 suites passed（3 回連続）**、失敗 0、既知の問題 1（意図的）。

| # | Suite | テスト | 検証内容 | 結果 |
| --- | --- | --- | --- | --- |
| 1 | （なし） | `placeholder()` | 既存プレースホルダ | ✅ 0.001s |
| 2 | Counter invariant (Store-based adapter) | buggy counter violates the invariant | 不変条件違反の検出 | ✅ |
| 3 | 同上 | buggy counter: .add(-1) also violates | 別経路の違反検出 | ✅ |
| 4 | 同上 | correct counter holds the invariant for every observation | 偽陽性なし（6 Action） | ✅ |
| 5 | 同上 | a pure action returns to quiescence without in-flight effects | `.none` でも追跡が閉じる（マーカー 1 個） | ✅ |
| 6 | Search stale response | buggy feature applies the stale response (B then A) | B→A 完了順で stale 上書きを検出 | ✅ |
| 7 | 同上 | guarded feature ignores the stale response | 修正版は検出しない | ✅ |
| 8 | 同上 | cancelInFlight feature cancels the older search and stays consistent | `cancelInFlight` で古い要求が消える | ✅ |
| 9 | 同上 | internal response actions are excluded from the explorable action set | 内部 Action の除外 | ✅ |
| 10 | 同上 | actions produced by effects are observable through the reducer wrapper | effect 発行 Action の観測 | ✅ |
| 11 | Effect tracking | start is registered synchronously when the reducer returns the effect | 開始の同期性 | ✅ |
| 12 | 同上 | cancelling StoreTask ends tracking as .cancelled (cancellation-aware effect) | `StoreTask.cancel()` → `.cancelled` | ✅ |
| 13 | 同上 | cancelling an effect parked on a non-cancellation-aware continuation leaks the marker | 非協調 continuation ではマーカーが来ない | ✅ |
| 14 | 同上 | releasing the store cancels its effects | Store 破棄で effect が止まる | ✅ |
| 15 | 同上 | Effect.cancel(id:) ends tracking, but end kind is not 'cancelled' | `cancel(id:)` は `.completed` と記録 | ✅ |
| 16 | 同上 | effects of a body-based (composed) reducer are tracked at the root | 合成 reducer の effect も観測 | ✅ |
| 17 | 同上 | StoreTask.finish() is a second observation primitive with its own limit | 停止中 effect では `finish()` が返らない | ✅ |
| 18 | 同上 | settle() reports a timeout instead of claiming quiescence | `timedOut` を境界と混同しない | ✅ |
| 19 | TestStore-based adapter | TestStore adapter reaches the same verdict as the Store adapter (buggy search) | TestStore でも同じ判定 | ✅ |
| 20 | 同上 | TestStore adapter: guarded search stays consistent | 同上（修正版） | ✅ |
| 21 | 同上 | TestStore adapter: counter fixture | カウンターの判定 | ✅ |
| 22 | 同上 | TestStore adapter: TestStoreTask.cancel() ends tracking as .cancelled | `TestStoreTask.cancel()` は await する | ✅ |
| 23 | TestStore issue reporting | exhaustivity = .off suppresses an unasserted state change | `.off` は未アサートの変化を抑止 | ✅ |
| 24 | 同上 | exhaustivity = .off does NOT suppress an explicit mismatched assertion | 明示アサートは `.on` 強制で報告 | ✅（known issue 1 件） |
| 25 | 同上 | exhaustivity = .off suppresses the deinit in-flight-effect report | deinit の in-flight 報告も抑止 | ✅ |
| 26 | Clock and dependency injection | TestClock keeps the effect parked until the clock is advanced | 仮想時間は追跡不能（`.timedOut` → advance 後 `.quiescent`） | ✅ |
| 27 | 同上 | withDependencies around Store creation injects the controlled client | ambient 注入が効く | ✅ |
| 28 | 同上 | Store initializer withDependencies: overrides the ambient dependency | 初期化時注入が ambient を上書き | ✅ |
| 29 | Issue collection | TestStore failures are collected, not reported, under withIssueReporters | 失敗の収集（1 件、メッセージ一致） | ✅ |
| 30 | 同上 | An empty reporter list silences TestStore entirely | 空 reporter で完全抑止 | ✅ |
| 31 | 同上 | Collected issues do not leak out of the withIssueReporters scope | task-local スコープ | ✅ |

所要時間: 合計 約 0.22s（テスト本体。実行ごとに 0.218〜0.229s）。時間のかかるテスト（0.15〜0.22s）は
「`.timedOut` を確認するために意図的に時間予算を 150〜200ms にしている」もので、
同期保証として sleep を使っているわけではない。

---

## 7. 次に必要な作業

1. **Clock をラップする `TrackedClock`** を実装し、仮想時間の待機を `.blockedOnControlled` として
   返せるようにする（CONCEPT §9 の必須項目。現状は `.timedOut`）。
2. `.publisher` を前置した effect のキャンセル時に `concatenate` のマーカーが走るかを検証（§3-1）。
3. `Scope` / `ifLet` / `forEach` を使った実 Feature の入れ子で追跡と `CancelID` の衝突を検証（§3-3）。
4. Effect 単位の帰属を諦めるか、`tracker.withEffectScope { }` を利用者に書かせるかを決定する。
5. `Package.swift` に `IssueReporting` を明示依存として追加できるか（本タスクの制約外）を判断する。
6. 縮小済み反例 → 通常の `TestStore` 回帰テスト生成の経路を設計する。
