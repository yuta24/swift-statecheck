# T11 で未検証だった 4 形（`ifLet` / `forEach` / `.merge` / 明示的な `.cancel(id:)`）

カード [PR-TCA1 §5.2](../../../docs/phase2/cards/PR-TCA1.md#52-実装時の記録欄) の T11 の結論表で「試作の実行範囲外」とした 4 形を、同じ独立パッケージに最小の Feature として追加し、両版の TCA（1.26.0、1.26.2）で実行した記録。ホストは macOS、Swift 6.4.2。各版 11 テスト・4 スイートが通る（既存 7 テストを含む）。

対象は次のとおり。`Sources/StateCheckTCA/MigrationEffect.swift` の橋は変更していない。

| 形 | 従来の reducer（`Sources/MigrationBaseline`） | 共有遷移（`Sources/MigrationFeature`） | 試行の入口 |
| --- | --- | --- | --- |
| (a) `ifLet` | `BaselineIfLetFeature`（Optional の子を `ifLet` で合成） | `IfLetFeature` | `ifLetTrialTransition` |
| (b) `forEach` | `BaselineRowListFeature`（`IdentifiedArray` の子を `forEach` で合成） | `RowListFeature` | `rowListTrialTransition` |
| (c) `.merge` | `BaselineMergeFeature`（2 本の有限 `.run` を `.merge`） | `MergeFeature` | `typedMergeTransition` |
| (d) 明示的な `.cancel(id:)` | `BaselineCancellationFeature`（`.cancellable(id:)` を `.cancel(id:)` で取消） | `CancellationFeature` | `typedCancellationTransition` |

製品は `Sources/MigrationNativeProduct/NativeComposedProduct.swift`（TCA ネイティブ Effect）と `Sources/MigrationTypedProduct/TypedComposedProduct.swift`（型付き Effect）に置いた。試行は `Tests/MigrationTests/ComposedFormTests.swift` の 4 テストで、従来・ネイティブ製品・型付き製品・試行の状態を比べ、`TrialGate` の `events` / `pending` / `diagnostic` を記録する。

## 結果

| 形 | 移行できるか | 試行で生成時登録・送信・終了を追えるか | U2.5 (b) の要否 | 根拠のテスト |
| --- | --- | --- | --- | --- |
| (a) `ifLet` | 可。製品は `ifLet` の内側の子 `Reduce` を共有遷移から組み立てる。従来・ネイティブ製品・型付き製品・試行で `child.steps == 2` とイベント列（`parent present` → `parent start, child steps=1` → `parent response, child steps=2`）が一致。子が先、親ローカルが後。 | 追える（テストで走らせたのは present と子アクションのみ。dismiss は未走行）。ただし試行は `ifLet` を使わず、ルート遷移で `.child` 分岐を経由して子 Effect を親 Action へ写す（`lift`）。`register 0` → `start 0` → `send 0` → `end 0` を観測。 | 対象分岐を書き直す範囲では不要（`Scope` と同じ）。既存合成を無改修で透過追跡する要件なら (b) と U2.2 の拡張が要る。 | `ifLetKeepsChildFirstOrderAndTracksTheChildEffect` |
| (b) `forEach` | 可。製品は `forEach` の内側の要素 `Reduce` を共有遷移から組み立てる。両要素で `steps == 2`、イベント順も一致。**ただし `forEach` は `CaseKeyPath<Action, IdentifiedAction<ID, ElementAction>>` を要求するので、`case row(id:action:)` 形式の Action は `case rows(IdentifiedAction<…>)` へ変える必要がある**（今回の試作で実際に必要になった移行差分。`ForEachReducer.swift:120-130`。この `forEach` を使う限り。要素の合成を手書きするなど `forEach` 以外で組み直す場合は当てはまらない）。 | 追える（テストで走らせたのは要素の追加と要素アクションのみ。要素の削除は未走行）。試行はルート遷移で `.rows(.element(id:action:))` を ID ごとに分岐し、2 要素で `register`/`start`/`send`/`end` を各 2 回観測。 | (a) と同じ。 | `forEachTracksEachElementEffect` |
| (c) `.merge` | 製品は可。型付き製品は `.unobserved(.unsupportedEffect)` の遅延生成で `.merge(...)` をそのまま作る（生成時評価の規則を守る）。従来・ネイティブ製品・型付き製品で `["A:A-result", "B:B-result"]` が一致し、2 本が同時に走ることを確認（A・B の両方が開始してから解放）。 | **追えない。** 試行は `.unobserved` になり、`gate.events == ["unobserved"]`、登録 0・本体 0・`pending` 空・依存の開始 0 件。状態は従来と一致しない（`applied` が空）。 | 追跡まで求めるなら (b) と U2.2 の拡張が必要。橋の `Storage` に join がなく、`.run` は 1 本の逐次本体しか表せない。1 本に畳むと同時性が失われ、2 本体が 1 ID に潰れて個別の終了を追えない。 | `mergeRunsInBothProductsButIsUnobservedInTheTrial` |
| (d) 明示的な `.cancel(id:)` | 製品は可。型付き製品は `.cancellable(id:)` を張る走行側と `.cancel(id:)` の両方を `.unobserved` の遅延生成で作る（`.cancel(id:)` は両版とも Effect の生成時点で取消を実行する。`Effects/Cancellation.swift:106-117`）。従来・ネイティブ製品・型付き製品で、本体がキャンセルを観測（`finishes == ["A:true"]`）、`status == "cancelled"`、応答は適用されない。 | **追えない。** 試行は `.unobserved` が 2 回（`["unobserved", "unobserved"]`）、依存の開始 0 件・本体 0 本。状態は従来と一致するが本体が走っていないので観測の証拠にならない。 | (c) と同じ。走行中の ID 登録は TCA の `.cancellable(id:)` が持つため、試行の ID とは対応しない。追跡には ID のスコープ、取消通知、本体終了の対応付けが要る。 | `explicitCancelRunsInBothProductsButIsUnobservedInTheTrial` |

**iOS Simulator 向けビルド（2026-12-07）。** 11 テストの現行ソースに対して、README の iOS 手順（`xcrun swift build --sdk iphonesimulator --triple arm64-apple-ios-simulator --build-tests --only-use-versions-from-resolved-file`）を両版で実行した。1.26.0・1.26.2 ともビルド成功（警告 0・エラー 0）。iPhoneSimulator 27.2 SDK、Xcode 27.2、Swift 6.4.2。lockfile は両版とも実行前後で `cmp` 一致。README の手順の記述は、既存 7 テストの 1a 時点だけでなく、追補の 4 テストを含む現行ソースにもそのまま当てはまる。

## 試行の橋に足りないもの（記録）

行番号は TCA 1.26.2 のソース。

1. **join（`.merge`／`.concatenate`）の型付き表現がない。** `MigrationEffect.Storage` は `.none` / `.send` / `.run` / `.unobserved` だけで、複数本体を並行に持ち、それぞれの登録・終了を別 ID で追う形がない。`.merge` を探索対象にするには U2.2 (b) の再判断が要る。
2. **ID 取消の型付き表現がない。** `.cancellable(id:)` / `.cancel(id:)` / `cancelInFlight` は `.unobserved` にするしかない。`.cancel(id:)` は生成時取消なので、製品側は raw Effect を Action 処理中（`asEffect()`）に作らないと取消のタイミングが変わる。試作の製品はこの規則を守っている。
3. **TCA 合成が自動で行う子・要素単位の登録と取消を再現できない。** `ifLet` は子 Effect を `._cancellable(id: NavigationID)` で包み（`IfLetReducer.swift:228-229`）、子が nil になったとき・要素が消えたときに `._cancel(id: NavigationID)` を返す（`IfLetReducer.swift:169-186`、`ForEachReducer.swift:199-213`）。試行が合成を使わずルート遷移で書き直す限り、これらの自動取消は起きない（本試作では未実行。ソース上の観察）。探索の意味を保証するには (b) でこの対応を表すか、差を許容する契約が要る。**加えて、子の状態が nil のまま子アクションが来る経路の扱いが製品と試行で異なる。** TCA の `ifLet` は子状態が nil の子アクションで `reportIssue` する（`IfLetReducer.swift:193-222`）が、試行の `ifLetTrialTransition` は子遷移を飛ばして親遷移だけを実行する（`TypedComposedProduct.swift:63-77`）。テストはこの経路を走らせていない。透過追跡の契約では、この差（診断を出すか、黙って親だけ進めるか）を決める必要がある。
4. **子 Effect を親 Action へ写す関数が要る。** 試作では製品側に `lift(_:embed:)` を置いた（`.none`/`.send`/`.run`/`.unobserved` を写す）。`UnobservedReason` は `MigrationEffect<Action>` の入れ子型なので、Action が変わると同じ値を渡せない（橋の理由は `.unsupportedEffect` だけなので実害はない）。公開 API にするなら `StoreEffect` 側に写像を持つことになる。
5. **`forEach` は Action の形に制約を課す。** `IdentifiedAction` を associated value に持つ case が要るため、`case row(id:action:)` の既存 Feature は Action の形を変える必要がある（製品・試行の両方に影響する移行差分）。この制約は `forEach` を使う限り生じる。要素の合成を手書きするなど `forEach` 以外で組み直す場合は当てはまらない。

## 実装上の注記（D59）

- **fixture の型の不統一。** `MergeFeature` と `CancellationFeature` は遷移に `@Dependency(\.searchClient)` を要するためインスタンスを持つ `package struct`、依存を持たない `IfLetFeature`・`RowListFeature` は `package enum`。`@Dependency` はインスタンスで読むので、enum へ揃えると依存の取得経路（テストの `withDependencies`）が変わり、比較条件を変えずに済む差ではない。動作への影響はないので、型の種類は制約に従わせ、この差をここに記録する。
- **テスト内の `print` は削除した。** 各テストが記録していたスナップショットとイベント列は本表に写したので、`ComposedFormTests` の 4 つの `print` は残さない。
- **D59 のテスト変更は両版で再検証済み。** `pending` 空の直接検査の追加と `print` の削除の後も、1.26.0・1.26.2 とも 11 テスト・4 スイートが合格し、ビルド警告 0、lockfile は不変（2026-12-07）。

## 結論

`ifLet` と `forEach` は、対象分岐を共有遷移へ移し、試行側で合成をルート遷移として書き直せば、`Scope` と同じ扱いで生成時登録・送信・終了を追える。`U2.5 (b)` はこの 2 形の移行だけでは不要。

`.merge` と明示的な `.cancel(id:)` は製品の意味を保ったまま移行できるが、試行では `.unobserved`（観測不能）になる。この 2 形を探索対象に含めるなら、U2.2 (b)（join・ID 取消の型付き API）と、それに伴う登録・起動・join・取消通知と本体終了の対応付けの検証が必要になる。カード §5.2 の結論（調べた 3 形の範囲では (b) の根拠は生じない）は、この 4 形を加えても変わらない。ただし「既存合成を無改修で透過追跡する」要件には (b) が要る。

## 再現

`README.md` の「Swift 6.4.2 で両版を再現する」の手順で、`Spikes/Phase2T11Migration` の `Package.swift`・`Sources`・`Tests` と版に対応する lockfile を一時コピーへ置き、`PHASE2_T11_TCA_VERSION` を切り替えて `xcrun swift test --only-use-versions-from-resolved-file` を実行する。SwiftPM のサンドボックスが使えない環境では `--disable-sandbox` を足す。

- 1.26.0: `Test run with 11 tests in 4 suites passed`（`ComposedFormTests` の 4 テストを含む）
- 1.26.2: 同上

iOS Simulator 向けビルドは、同じ一時コピーで README の iOS 手順（`--sdk iphonesimulator`、`--triple arm64-apple-ios-simulator`、`--build-tests`、`--scratch-path`）を両版に実行する。2026-12-07 の実行では両版とも成功し、警告 0・エラー 0、lockfile は実行前後で不変だった。

D59 で追加した `pending` 空の直接検査と `print` の削除の後も、両版で同じ 11 テスト・4 スイートが合格した（`.build/agent-reports/D54-build.txt`、2026-12-07）。

既存の `MigrationTests`／`IsolationTests`／`ExecutorTests` の 7 テストは両版で通る。
