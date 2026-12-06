# PR-TCA1 カードレビュー（D45）

- 対象: `docs/phase2/cards/PR-TCA1.md`（Codex、Task X44、新規・未コミット）。実装はまだない。
- 照合: `docs/phase2/DESIGN.md` §1–8（とくに §3、§4、§5 の T04–T08・T11・T14、§6、§7.1 の U2.2/U2.5/U2.6、§8）、`docs/phase2/cards/PR-TCA0.md`・`PR-TCA0-impl-review.md`、`Package.swift`、`Sources/StateCheckTCA/`、`Tests/StateCheckTCATests/`、`Spikes/Phase2StoreProbe/`、`docs/phase1/connection-probes.md` の PR-P2、`docs/phase1/DESIGN.md` §3.1・§3.4、`docs/phase1/U2-review.md`、`Sources/StateCheckCore/System/TestSystem.swift` と `Exploration/TrialRunner.swift`・`Exploration/Exploration.swift`・`Output/`、`Spikes/TCAAdapter/`、`docs/phase0/tca.md`、`docs/phase0/tca-tasklocal.md`、TCA 1.26.0/1.26.2 の実チェックアウト（`/private/tmp/claude-501/s/737580278225/scratchpad/build-p2/checkouts/swift-composable-architecture` ほか）。
- 方法と制約: ビルド・テストは実行していない（指示どおり）。型・実行時挙動の結論は、TCA と Core の宣言・実装の読解による。型検査していない箇所は「推測」と明記する。TCA の行番号は 1.26.0 と 1.26.2 で同一と DESIGN §2.2.1 が確認したファイル（`Effect.swift`、`Store.swift`、`Core.swift`、`Reduce.swift`）については 1.26.2 のチェックアウトを指す。

## 総評

T14 → T11 → API 確定という順序、T04–T08 の受け入れ、U2.2/U2.5/U2.6 の決定への対応は、DESIGN の要求をほぼ漏れなく写している。とくに、境界を「通知」と「同期再判定」に分ける Core の契約、`observationBudgetExceeded` と `detail` の確定タイミング、違反を維持したまま `stoppedBy == .isolationNotConfirmed` で縮小しない流れ、T14 の `IssueReporting` の依存元の整理は、実装と矛盾しない。T14 の 1.26.0 の依存（`xctest-dynamic-overlay` 1.13.1 の product `IssueReporting` → target `_IssueReporting` → `swift-issue-reporting` の再エクスポート）も実チェックアウトで確認できた。

一方、公開 API の中心である `StoreEffect.asEffect()` の製品側の使い方が、カードの手順のままでは Swift 6 でコンパイルできない。T11 と T04 の「実コンパイル」がこの点を検出する前に、カードで isolation の橋渡しを明示する必要がある。加えて、`StoreDependencyScope` の返す閉包の型、T06 の時計の注入口、T07 の「複数待機」、T11 の `SearchFeature` だけでは U2.5 (b) を判断できない点、M を超える可能性が高い点を直すべきだ。

## 重大

### 重大 1. 製品側の `asEffect()` に isolation の橋渡しがなく、カードの移行手順のままではコンパイルできない

- 箇所: `docs/phase2/cards/PR-TCA1.md:74-75`（`@MainActor public struct StoreEffect`）、`:95`（`public func asEffect() -> Effect<Action>`）、`:42`（T11 の製品側 `asEffect()` 経路）、`:120`（製品側の説明）、`:56`（`reduce: @MainActor (inout State, Action) -> StoreEffect<Action>`）。`docs/phase2/DESIGN.md:184,186,200`。
- 根拠: TCA の `Reduce` の公開初期化子は `@escaping (inout State, Action) -> Effect<Action>` で、`@MainActor` も `@Sendable` も付かない（`swift-composable-architecture/Sources/ComposableArchitecture/Reducer/Reducers/Reduce.swift:5-22`）。`Reducer` プロトコル自体も `@MainActor` ではなく（`Reducer.swift:3-36`）、`body` は非 isolation。したがって、製品の `Reduce { state, action in transition(&state, action).asEffect() }` は、非 isolation の同期クロージャから MainActor 隔離の `transition` と `asEffect()` を呼ぶことになり、Swift 6 モードでコンパイルできない。`MainActor.assumeIsolated { transition(&state, action) }` で `StoreEffect` を橋の外へ出しても、`asEffect()` 自体が MainActor なので同じエラーになる。
- 影響: T11 の「製品ターゲットも `StateCheckTCA` を使う `asEffect()` 経路」と T04 の「`asEffect()` の共有本体と試行本体の MainActor 隔離を実コンパイルで確認」が、API の失敗ではなく呼び出し側の書き方の失敗で落ちる。カードの手順をそのまま実装すると、T04 のテストは `@MainActor` のテスト関数から `.asEffect()` を呼んで通ってしまい、製品の `Reduce` の形でのコンパイルを確かめないため、この差を見落とす。
- 修正案: 製品側の型をカード（と移行ガイド）に明記する。`Reduce { state, action in MainActor.assumeIsolated { transition(&state, action).asEffect() } }` のように、**`asEffect()` まで橋の内側で呼ぶ**。T04 と T11 では、テスト専用の `@MainActor` 関数ではなく、実際の製品 `Reduce` の閉包と同じ形（非 isolation の `(inout State, Action) -> Effect<Action>`）でコンパイルを確認する。別案として `StoreEffect` と共有遷移の isolation 自体を見直す余地はあるが、DESIGN の `reduce: @MainActor`（`DESIGN.md:184`）を保つなら、製品側の橋渡しは必須になる。

## 中程度

### 中程度 1. `StoreDependencyScope` の返す閉包の型が、通常の TCA の非 MainActor `@Sendable` キーにそのまま入らない

- 箇所: `docs/phase2/cards/PR-TCA1.md:102-115`（`wrap` は `@MainActor @Sendable (Input) throws -> Output`、`wrapAsync` は `@MainActor @Sendable (Input) async throws -> Output` を返す）、`:117`（「ラップした操作を TCA の各キーに注入する」）、`:132`（T08 のラッパー）、`:42`（T11 の `SearchFeature`）。
- 根拠: `SearchFeature` の `SearchClient.search` は `@Sendable (_ query: String) async throws -> [String]`（`Spikes/TCAAdapter/Sources/TCAAdapterSpike/Dependencies/SearchClient.swift:7,12`）で、MainActor 隔離を持たない。`@MainActor` の同期関数値を非 isolation の同期 `@Sendable` キーへ代入することはできないので、`wrap` はこの種のキーには使えない。`wrapAsync` も `@MainActor @Sendable` の暗黙変換に依存しており、暗黙変換が許されるのは `async` の場合でもツールチェーンの規則確認が要る（推測を含む）。少なくとも、カードの例のままでは利用者が追加のアダプタ閉包を書く必要があることが読み取れない。
- 影響: T08 の fixture を `@MainActor` の依存キーにすれば通るが、T11 の `SearchFeature` ではラッパーを直接注入できず、T08 の「実 Store の依存」と T11 の移行差分が、ラッパー契約の実用性を過大評価し得る。T08 の隔離の正例が、通常の TCA のキー型で成立した証拠にならない。
- 修正案: (a) `wrapAsync` に非 isolation 版（`@Sendable (Input) async throws -> Output` を返し、内部で MainActor へホップする）を追加し、同期キーは「キー自体を `@MainActor` にするか、利用側で `MainActor.assumeIsolated` を明示する」と書く。(b) `configureDependencies` の例に、`deps.searchClient.search = { query in try await wrapped(query) }` のような実例を載せる。(c) T08 の正例に、`@MainActor` のキーだけでなく `SearchClient` 型の非 isolation キーを 1 つ含める。

### 中程度 2. `.send` の同期性を前提にした境界で、MainActor が main queue でないホストの扱いが未定義

- 箇所: `docs/phase2/cards/PR-TCA1.md:126`（同期 `.send` をネイティブ `.send` に変換）、`:127`（未完了 ID も診断もなければ `.quiescent`）、`:142`（T04 の「同期 `.send` と直後の外部入力の順はネイティブ Store と一致」）。
- 根拠: TCA の `Effect.send` は `.publisher(Just(action))` で（`Effect.swift:147-149`）、Core は `.publisher` を `receive(on: UIScheduler.shared)` で購読する（`Core.swift:122-135`）。`UIScheduler` は main queue 上では即時実行するが、それ以外では `DispatchQueue.main.schedule` に回す（`combine-schedulers/Sources/CombineSchedulers/UIScheduler.swift:36-44,63-65`）。カードは `.send` を ID として登録しないため、MainActor が main queue 以外の executor で動くホスト（例: プロセス共通の `useMainSerialExecutor`）では、`Store.send` が返った時点で `.send` の内部 Action がまだ reducer に届いていない可能性がある。その場合、`currentBoundary()` は誤って `.quiescent` を返し、`.send` が作る次の Effect の登録も遅れる。ネイティブ `Store` も同じ UIScheduler なので T04 の比較は一致するが、境界観測の意味は「その時点で適用済み」ではなくなる。
- 影響: T04/T05/T08 は既定の MainActor（main queue）では通るが、D2.5 の「ホストの executor 設定で実行する」の範囲で境界の保証が崩れる。T12 は executor を変更しないので回帰では見つからない。
- 修正案: 境界の前提を「`.send` は UIScheduler が main queue 上で即時実行するため同期とみなす」と明記し、`useMainSerialExecutor` など main queue 以外のホストは未対応（または `.send` を in-flight ID として登録する）と書く。T04 の同期順の比較に、その前提を記録する。
- 推測: `useMainSerialExecutor` が MainActor を main queue から外すこと、その環境で UIScheduler が遅延することは、このレビューでは実行していない。

### 中程度 3. T06 の「内部時計か期限通知の制御点」が API にない

- 箇所: `docs/phase2/cards/PR-TCA1.md:144`（T06 の「内部時計か期限通知の制御点を使い、予算内の通知・再待機と本当の予算切れを区別する」）。
- 根拠: 公開 API の `ObservationBudget` は `wallClock: Duration` だけで（`Sources/StateCheckCore/System/TestSystem.swift` の `ObservationBudget`）、`StoreSystem` の公開初期化子にも時計の引数がない（`PR-TCA1.md:50-57`）。Core の `TrialClock` は公開されておらず、`TrialRunner.observe` の予算計算は `plan.clock` を使う（`TrialRunner.swift:362-383`）。アダプターの追跡器が `ContinuousClock` を直接使うと、T06 の「予算内の通知」と「本当の予算切れ」を実時間の sleep なしで区別できない。
- 影響: T06 が 2 秒の実時間テストになり、既定並列で遅く・不安定になる。T05/T06 の「実時間を使うのは予算の確認に限る」という方針とも合いにくい。
- 修正案: `EffectTracker` に内部の時計注入口（例: `init(clock: any Clock<Duration>)`）を設け、`StoreSystem` に `@testable` 用の internal 初期化子（公開 API には出さない）を追加する。T06 はそれを使い、予算内の通知と期限切れを決定的に切り替える。カードの T06 の手順に「どの型の internal init を使うか」を書く。

### 中程度 4. T07 の「複数待機の件数が実行中 ID 数と同数でも観測できない」が、新しい ID モデルに対応していない

- 箇所: `docs/phase2/cards/PR-TCA1.md:145`（T07）と `docs/phase2/DESIGN.md:256`。
- 根拠: Phase 0/PR-P2 の「待機（controlled wait）」は、1 つの Effect が複数の待機を持つ場合の件数判定の話（`docs/phase0/tca-tasklocal.md` の「Effect ごとの境界」、`docs/phase1/connection-probes.md` の I3–I6）。PR-TCA1 のモデルは `.run` ごとの ID と本体の終了通知だけで、`StoreEffect` に待機の概念はない（`PR-TCA1.md:124-127`）。「待機件数」を数える対象がカードに定義されていないため、実装者はこの合格条件をそのまま検査できない。
- 影響: T07 の受け入れのうち、この 1 文だけが検証不能になる。子 Task の限界のレビュー（同じ行の後半）は実施できる。
- 修正案: 「複数待機」を、新しいモデルで観測できないものの例に置き換える: (a) 本体が `async let` などで子 Task を起動して戻った場合、子 Task は ID の終了後も残り得る、(b) 本体が `store` の送信口を detached Task に逃がして本体終了後に送った場合、終了済み送信口の診断（名前は実装で決める）でだけ検出できる、(c) 1 つの `.run` の中で 2 つの独立した async 処理を待つ場合、本体が戻るまでが 1 ID で、途中の片方の完了は境界にならない。これらを「観測できない」証拠として記録する。

### 中程度 5. `tearDown` の隔離待機が、呼び出し元の探索 Task の取消に影響されないことを明記する必要がある

- 箇所: `docs/phase2/cards/PR-TCA1.md:134`（「探索 Task の取消と独立した終了確認を行い、…暫定最大 2 秒だけ待つ」）。
- 根拠: Core は探索 Task が取り消された後も `system.tearDown(end)` を同じ Task から await する（`TrialRunner.swift:150-155`）。`tearDown` の内部で `Task.sleep` や `withCheckedContinuation` をそのまま使うと、呼び出し元の Task がキャンセル済みなので待機が即座に終わり、`.isolated` を誤って返し得る。PR-P2 のプローブは `await Task { … }.value` で待機を独立させていた（`Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/StoreSystem.swift:71-78`）。
- 影響: T08 の「探索取消後も隔離確認は上限まで動く」が落ちる。あるいは上限まで動いたように見えても、実装がキャンセルを継承していると別の環境で偽の `.isolated` になる。
- 修正案: 「隔離確認の待機は、`Task { }` など呼び出し元の取消を継承しないタスクで起動し、その `.value` を待つ。`tearDown` 自身の `await` はキャンセルされても、待機の開始と上限は維持する」と手順に書く。T08 で `Task.isCancelled == true` の tearDown を明示的に作る。

### 中程度 6. `awaitBoundary` が探索 Task の取消で解けたときの戻り値が未定義

- 箇所: `docs/phase2/cards/PR-TCA1.md:127`（「確定前に探索 Task が取り消された場合は Core の C3 に委ね、`observerCancelled` はアダプター側の観測だけが取り消された場合に使う」）。
- 根拠: Core は `awaitBoundary` の戻り値の後、`currentBoundary()` を先に評価し、そこで `observationBudgetExceeded`（`isTimingDependent`）が返ると、探索 Task の取消より `notQuiescent` を優先する（`TrialRunner.swift:368-383`）。したがって、取消で待機が解けたときにアダプターが「予算切れ」として `observationBudgetExceeded` を返すと、キャンセルが `notQuiescent` に化ける。PR-P2 のプローブは `if Task.isCancelled { return currentBoundary() }` でこれを避けていた（`Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/StoreSystem.swift:47-51`）。
- 影響: T08 の探索取消の対照が、タイミング依存の `notQuiescent` になることがある。T09（実 Store 経由の取消）でも同じ。
- 修正案: 「待機が探索 Task の取消で解けた場合は、予算切れを確定せず、その時点の `currentBoundary()` をそのまま返す。`observationBudgetExceeded` は実際の期限に達したときだけ返す」と明記する。`observerCancelled` の使い方（アダプター内部の観測だけが取り消された場合）も、この規則と矛盾しないことを T08 で確認する。

### 中程度 7. T11 の `SearchFeature` だけでは U2.5 (b) を判断できない。`cancelInFlight` の扱いが未定義

- 箇所: `docs/phase2/cards/PR-TCA1.md:42`（`SearchFeature` と `cancelInFlight`）、`:141`（T11 の合格条件）、`:164`（停止条件）。
- 根拠: Phase 0 は `SearchFeature` の `.buggyStaleResponse` と `.guarded` を単一の `.run` として監査したが、`.cancelInFlight` は新しい境界で未検証と明記している（`docs/phase0/tca-tasklocal.md` の「未検証・推測」「Effect ごとの境界」）。U2.2 (a) は `.cancellable(id:)` / `.cancel(id:)` / `cancelInFlight` を初回対象外とし、U2.5 (b) の判断材料に「必須の合成・ID 取消を契約で表せるか」を挙げている（`DESIGN.md:303-311`）。`SearchFeature` の `cancelInFlight` はまさにこの分岐で、`.unobserved(.unsupportedEffect)` にするのか、(b) が必要と判断して停止するのかを、カードは「どう扱うか示す」とだけ書いている。
- 影響: T11 の結論が「単一の `.run` は移行できる」に偏り、(b) の要否が `SearchFeature` の都合で決まる。合成（`Scope` / `ifLet` / `forEach`）の実 Feature は未検証のまま（`DESIGN.md:311`）。
- 修正案: T11 に、(a) `SearchFeature` のどのモードを移行対象にし、`cancelInFlight` を `.unobserved(.unsupportedEffect)` にするか、それとも (b) の根拠にするかを明示させる。(b) `SearchFeature` に加えて、`Scope` か `ifLet` を 1 つだけ使う最小の合成 Feature（親 + 子 1 つ、有限の `.run`）を試作に入れる。これで「必須の合成・ID 取消」の有無を、単一 Feature の偶然ではなく契約の性質として判断できる。U2.5 (b) の判断はユーザーに諮る（カード `:164` の停止条件どおり）ことも明記する。

### 中程度 8. 既定の依存設定が「隔離確認済み」になる境界が、カードの契約として弱い

- 箇所: `docs/phase2/cards/PR-TCA1.md:132`（「依存なしの既定設定は、副作用経路がないという利用者の契約で使う」）、`:134`（`ゲート外に残る既知の依存がない` なら `.isolated`）。
- 根拠: DESIGN は「未登録の依存やゲートを経由しない可変状態・逃げたコールバックが残り得る場合は隔離未確認とする」としつつ、動的な列挙はできないとしている（`DESIGN.md:222`、`DESIGN.md:331`）。カードの実装では、利用者が `configureDependencies` でラップを忘れ、`markIsolationUnconfirmed` も呼ばなければ、既定の `{ _, _ in }` のまま `.isolated` になる。T08 の負例は「明示的に宣言したゲート外依存」だけを試すので、この「忘れた」ケースは検出されない。
- 影響: D2.5/D8 の隔離の保証が、利用者の申告に完全に依存する。T08 の正例（協力する終了）と負例（宣言した依存）は通るが、「未登録の副作用」に対する安全性の根拠にならない。
- 修正案: 既定を「副作用経路がないという明示の宣言」として扱う API にする（例: `configureDependencies` を省略した場合と、`scope.declareNoOutOfGateDependencies()` を呼んだ場合だけ `.isolated` を許す、あるいは既定を `.notConfirmed` にして T04/T05 の依存なし fixture だけが宣言する）。少なくとも、README/カードに「ラップを忘れた依存は検出できない。既定は利用者の契約であり、隔離の証明ではない」と明記し、T08 に「ラップ忘れの負例は `.isolated` になってしまう」という既知の限界を記録する。

### 中程度 9. M に収まる根拠がなく、§5 の分割を既定にした方がよい

- 箇所: `docs/phase2/cards/PR-TCA1.md:4`（規模 M）、`:17-35`（所有ファイル 11 行）、`:166`（M を超える場合）。
- 根拠: 新規 4 ソース（`StoreSystem`、`StoreEffect`、`EffectTracker`、`StoreDependencyScope`）と 4 テスト（`StoreEffectFixture`、`StoreEffectTests`、`StoreIsolationTests`、`StoreRuntimeIssueTests`）、既存 2 ファイルの書き換え、T14 の 2 版依存解決、T11 の製品/テスト 2 経路の試作、T04–T08 の 2 版 + iOS ビルドを含む。PR-TCA0 は 6 ファイル・同期 smoke 中心で M だった。T14/T11 は「独立したレビューになる規模」に該当する可能性が高く、TCA1b も T04–T08 の境界・隔離・キャンセルの実装で L になり得る。
- 影響: 1 本の PR でレビューが追いつかず、T14/T11 の結論と API の実装が同じ差分に混ざる。
- 修正案: 条件付きではなく、最初から 2 本に分ける。TCA1a: `Package.swift` の reporter 依存、`StoreRuntimeIssueTests`、T14 の記録、T11 の試作と記録（コードは一時コピー）。TCA1b: `StoreSystem`/`StoreEffect`/`StoreDependencyScope`/`EffectTracker`、`StoreSmokeTests` の移行、T01 の再実行、T04–T08。TCA1b がまだ M を超えるなら、T08 と隔離を TCA1c に分けるが、公開 API は TCA1b で固定せず、TCA1c で境界と隔離の受け入れを一緒に満たす（カード `:166` の最後の文と同じ）。TCA1b の見積もり（行数・テスト数・レビュー時間）をカードに書く。

### 中程度 10. `TCA_LOCAL` が他セッションの一時パスに固定されている

- 箇所: `docs/phase2/cards/PR-TCA1.md:233`。
- 根拠: `/private/tmp/claude-501/s/737580278225/scratchpad/build-p2/checkouts/swift-composable-architecture` は X35/X44 の作業領域で、実装者や CI には存在しない。§6.2 の依存解決・ビルドはこのパスに依存しないが、§6 の「X44 で確認済み」の再現手順としては動かない。
- 影響: 実装者が同じ比較を再実行できない。PR 説明の「コマンドと終了コード」の再現性が下がる。
- 修正案: パスを `TCA_LOCAL=${TCA_LOCAL:-…}` のように環境変数で受け、存在しない場合は「ローカルにタグ付き checkout がある場合のみ」と明記する。比較の必須条件は、§6.2 で解決したチェックアウト（`$AREA/build/checkouts/swift-composable-architecture`）から取る手順にする。

## 検証コマンドの確認

- **構文とサブコマンド。** `swift test list` は現行の Swift 6.4.2 で有効なサブコマンドで（`xcrun swift test --help` に `list` がある）、カードは `--only-use-versions-from-resolved-file` / `--traits` を `list` の前に置いているので、サブコマンドのオプション解釈で落ちない。`--filter`、`--skip`、`--sdk`、`--triple` も PR-TCA0 の実測で使われた形と同じ。§6.1 の `find`・`grep`・`git archive` は `set -euo pipefail` の下で失敗を検出できる。
- **無効側の検査。** `CoreDependencyTests` の一時コピー（`Package.swift`/`Sources`/`Tests` のみ）と `--disable-default-traits` の空グラフ、`--build-tests` の空モジュール、`test list` に `StateCheckTCATests` が出ないこと、`Package.resolved` に TCA/reporter の pin がないことの組み合わせは、PR-TCA0 の §6.1/§6.2 と同じで、追加の reporter 宣言にも適用できる。
- **全体テストのコピー。** `copy_root` が `README.md` と `docs/schemas` を含めるのは、`ExampleTests` と `TraceWireTests` の参照に対応していて正しい（PR-TCA0 実装レビューの逸脱 (a)）。
- **再現性の唯一の穴は `TCA_LOCAL`。** 中程度 10 のとおり、他セッションの一時パスを直接使う行だけは、実装者・CI で再実行できない。`$AREA/build/checkouts/...` から取るか、環境変数で受ける。

## 軽微

1. **`NonExternalActionError` のスケッチが構文的に不完全**（`PR-TCA1.md:70-72`）。`public var description: String { get }` はプロトコル要件の形で、struct の実装には本体が要る。実装時に `description` の文言（外部 Action として宣言されていない…）と、`systemError` の `errorType` に現れる型名を固定する。
2. **公開エラー型の `Sendable`**（`PR-TCA1.md:66,98`）。`StoreSystemError`、`NonExternalActionError`、`StoreDependencyError` は public なので暗黙の `Sendable` が付かない。Swift 6 の診断を避けるため、必要なら明示的に `Sendable` を付ける（少なくとも `wrapAsync` のエラー経路で警告が出ないことを確認する）。
3. **T05 の `.redacted` の表現**（`PR-TCA1.md:143`）。`OutputPolicy` の `mode` は `nil` のときコーデックが redact しなければ `.full` になる（`OutputPolicy.swift:47-55`）。「`.redacted` の既定設定」ではなく `OutputPolicy(mode: .redacted)` を明示し、`includeFreeText` の既定で `detail` が落ちることを確認する。
4. **T05 のコンパイル負例の陽性対照が弱い**（`PR-TCA1.md` §6.2）。`@MainActor func probe() -> StoreEffect<Int> { .none }` は `StoreEffect` の存在確認で、負例は `Effect<Int>` の代入失敗。契約の本丸は reducer の戻り値なので、`func reduce(_ s: inout Int, _ a: Int) -> StoreEffect<Int> { Effect<Int>.run { _ in } }` の形で失敗させ、診断が「`Effect<Int>` を `StoreEffect<Int>` に変換できない」であることをログに残す。
5. **CI が検出するスイート名を明記する**（`.github/workflows/ci.yml:229,232,244`）。`StateCheckTCATests.StoreSmokeTests` と `Suite StoreSmokeTests passed` が固定文字列なので、`StoreSmokeTests` の構造体名を変えない、とカードに書く（`PR-TCA1.md:27` の「スイート名を保つ」だけでは実装者が文字列を知らない）。
6. **Core の `tearDown` 一回の例外**（`PR-TCA1.md:131`）。`TrialRunner` はファクトリが同じインスタンスを返した場合、`tearDown` を呼ばずに `isolationNotConfirmed` を返す（`TrialRunner.swift:143-147`）。カードの「必ず一度」にこの例外を書き添える。アダプターは再利用されない前提をテストで確認する。
7. **TCA の `Send` の `Task.isCancelled` ガード**（`Effect.swift:191-193`）。アダプターの送信口が「配送した」と数えても、TCA の `Send` がタスク取消で落とすことがある。T04/T08 の「応答配送 0」はアダプターのゲートで閉じている間の話なので問題ないが、計測点の「許可した数」と「reducer に届いた数」を分けて記録する（T07 の診断の意味が変わるため）。
8. **`StoreDependencyScope` に public 初期化子がない**（`PR-TCA1.md:102-115`）。利用者は `configureDependencies` でしか受け取れない設計なら正しい。実装時に internal init を明示し、公開 API のシンボルグラフに init が出ないことを確認する（§6.1 の API 差分）。
9. **T04 の「テスト用の `TestSystem` ラッパーで次の処理を登録」**（`PR-TCA1.md:142`）の「次の処理」が具体的でない。`awaitBoundary` の戻り直後に別の Effect を起動する、ゲートを閉じる、などの候補を 1 つに固定する。
10. **T11 の製品ターゲットが `StateCheckTCA` に依存するコスト**（`PR-TCA1.md:42`）。利用側の製品ターゲットにアダプター（と Core）を入れる経路と、テストターゲットだけに入れる経路の配布物・ビルド時間・版の追随コストを T11 の記録に含める（U2.5 (b) の判断材料）。
11. **T05 の旧方式対照の範囲**（`PR-TCA1.md:143`）。購読解除と `AsyncStream` 中継の順序は Phase 0 の実測で、PR-TCA1 の新しい契約の受け入れではない。テストに残すなら「Phase 0 の再現」と明記し、CI の必須判定に含めない（サイズ削減にもなる）。

## 確認できたこと

1. **T14 の依存元の整理は正しい。** 1.26.0 のセルは `xctest-dynamic-overlay` 1.13.1 と `swift-issue-reporting` 2.1.2 を解決し（`/private/tmp/claude-501/s/737580278225/scratchpad/x41/macos-1.26.0/artifact/Package.resolved:86-92,131-137`）、`xctest-dynamic-overlay` 1.13.1 の product `IssueReporting` は target `_IssueReporting` に割り当てられ（同 `Package.swift:16,25-29`）、`Sources/_IssueReporting/Exports.swift:1` が `@_exported import IssueReporting` している。したがって、ルートから `swift-issue-reporting` の product `IssueReporting` を直接宣言しても、1.26.0 の `_IssueReporting` とモジュール名が衝突しない。カード `:40` の案は成立する。
2. **TCA の manifest 選択と `IssueReporting` の参照元**は DESIGN §2.2.1 と一致する。1.26.0 の `Package.swift`（tools 6.1）は `xctest-dynamic-overlay`、1.26.2 の `Package.swift`（tools 6.4）は `swift-issue-reporting`、`Package@swift-6.1.swift` は overlay を参照する。
3. **trait 無効側の既存検査と両立する。** `CoreDependencyTests.packageHasNoExternalDependencies` は `--disable-default-traits` の空グラフを要求し（`Tests/StateCheckCoreTests/CoreDependencyTests.swift:7-16`）、`existingTargetsDoNotDependOnTCA` は `StateCheckTCA`/`StateCheckTCATests` を除外して他のターゲットの依存辺を見る（同 `:18-31`）。ルートに reporter のパッケージ宣言を足しても、trait 条件付きの product 辺だけなら、PR-TCA0 の TCA と同じ枝刈りになる（無効側で pin/fetch がないことは §6.1 で確認する）。
4. **Core を変えずに `TestSystem` に適合できる。** `TestSystem` は `send`/`awaitBoundary`/`currentBoundary`/`snapshot`/`tearDown` の 5 つで、`@MainActor` のクラスがそのまま適合する（`Sources/StateCheckCore/System/TestSystem.swift:20-46`）。`tearDown` の `.notConfirmed` は Core が尊重し（`TrialRunner.swift:155-166`）、違反時は判定を維持して縮小を `stoppedBy: .isolationNotConfirmed` で打ち切る（`Exploration.swift:137-158`）。`passed` は `incomplete(isolationNotConfirmed)` になる（`TrialRunner.swift:156-164`）。カードの §3.4 の記述と一致する。
5. **U2.6 (a) の予算と `detail` の流れは正しい。** Core は再判定が観測不能のとき、`currentBoundary()` の timing-dependent な理由、待機ヒントの timing-dependent な理由、経過時間からの `observationBudgetExceeded` の順に採る（`TrialRunner.swift:368-383`）。したがって、アダプターが実際の期限で `observationBudgetExceeded` と `detail` を返し、`currentBoundary()` でも同じ理由を返す、というカード `:127` の指示は、`detail` を最終結果に残すために必要かつ十分な形になっている。`.full` では `includeFreeText` が既定で有効になり、`.redacted` では `detail` が落ちる（`Output/DocumentWriter.swift:28,36`、`Output/OutputPolicy.swift:47-50`）。
6. **U2 (b) の送信経路はカードの順序で成立する。** `send` は MainActor で `Task.checkCancellation()` → ゲートと述語 → `Store.send` → `StoreTask` 保存 → `Task.checkCancellation()` の順で、Core は `send` の例外が `CancellationError` で `Task.isCancelled` のときだけ中断として扱う（`TrialRunner.swift:345-357`）。手数は送信前に記録され、最後の観測済み手数は別に保たれる。U2 レビューの確認事項と一致する。
7. **T14 の `withIssueReporters` のスコープ設計は妥当。** Phase 0 は task-local な reporter が `TestStore`/`Store` の報告を捕捉し、スコープ外へ漏れないことを実測している（`docs/phase0/tca.md` §2.3 項目 5、§2.4 の `withIssueReporters`）。Store の生成からゲート解放・終了通知までをスコープに入れるカードの指示は、effect task の継承も含められる。
8. **`.send` のネイティブ変換は、main queue 上の MainActor では TCA の実装と一致する。** `Effect.send` は `.publisher(Just(action))` で（`Effect.swift:147-149`）、Core は `receive(on: UIScheduler.shared)` で購読し、UIScheduler は main queue 上では即時に実行する（`UIScheduler.swift:36-44`）。T04 の「同期 `.send` と直後の外部入力の順」の比較は、この前提でネイティブとアダプターが同じ経路になる。
9. **T04–T08・T11・T14 の DESIGN の合格条件は、カードの表にほぼ全部写されている。** とくに T04 の「再判定が観測不能の間は仕様評価をしない」、T05 の `detail`/`.redacted`、T06 の予算ゼロ、T07 の `externalActionFromEffect`、T08 の I3・ゲート外負例・縮小 0、T11 の macOS 14 / iOS 17 の配置先、T14 の陽性対照と D2.5 の扱い。T12/T03/T09/T10/T02/T13 を後続 PR に送る境界も DESIGN と一致する。
10. **T01 の移行は公開 API で実現できる。** `SynchronousStoreSystem` は internal のまま削除し、`StoreSystem` の `.none` 経路で T01 のバグ版・修正版を再実行する、という §3.2 の指示は、PR-TCA0 の `Reduce` の橋渡し（`MainActor.assumeIsolated`）と `Store.state` の同期読み取りの範囲で成立する。`StoreSmokeTests` のスイート名を保てば CI の検出も維持できる。
11. **T11 の配置先**はルートの `platforms`（macOS 14 / iOS 17）と一致し、TCA の manifest の最低 OS（macOS 13 / iOS 16）とも両立する（`Package.swift`、TCA の `Package.swift`）。
12. **依存ラッパーの正例・負例の考え方**は Phase 1 §3.1/§3.3 と一致する。既に開始した操作の可変状態を試行専用にし、await 復帰後の書き込み前に `checkOpen()` を要求し、コピーで閉鎖状態を共有し、ゲート外の既知の依存を `markIsolationUnconfirmed` で残す、という契約は、Core の `IsolationReport` と縮小停止の規則にそのまま乗る。

## 6 の意見

### (1) T11 の試作対象は Phase 0 の `SearchFeature` でよいか

**条件付きで賛成。** `SearchFeature` は内部応答 `.searchResponse` を持ち、`SearchClient` の非同期依存と `cancelInFlight` の分岐があり、U2.5 (a) の「Effect が外部 Action を送る Feature を内部応答に分ける」例として適切だ。Phase 0 でも `.buggyStaleResponse` と `.guarded` の単一 `.run` は監査済みで、差分の比較がしやすい。

ただし、`SearchFeature` だけでは U2.5 (b) の判断に足りない。理由は 3 つ。(a) 対象が単一の逐次 `.run` で、U2.5 (a) が得意な形に偏っている。(b) `cancelInFlight` は `.cancellable(id:)` を使い、U2.2 (a) の対象外で、Phase 0 でも新しい境界では未検証（`docs/phase0/tca-tasklocal.md` の「未検証・推測」）。(c) `Scope` / `ifLet` / `forEach` の合成は未検証で、U2.5 (b) の判断材料の「必須の合成・ID 取消」を `SearchFeature` だけでは測れない。

したがって、T11 では `SearchFeature` を基準にしつつ、(i) `cancelInFlight` を `.unobserved(.unsupportedEffect)` にするか、(b) の根拠にするかを明示し、(ii) 親 + 子 1 つの `ifLet` か `Scope` を使う最小の合成 Feature を 1 つ追加するのがよい。合成 Feature は「対象分岐だけ移行し、未対応は §4 に従う」という DESIGN の移行ガイドの例にもなる。T11 の結論は「SearchFeature は移行できる」ではなく「どの形が移行でき、どの形が (b) を要求するか」の表にする。U2.5 (b) の採否はカード `:164` の停止条件どおりユーザーに諮る。

### (2) ゲート外に残り得る依存を明示し、隔離未確認として扱う `StoreDependencyScope` の公開契約でよいか

**方向は賛成。ただし「既定 = 隔離確認済み」の扱いを明示の宣言に変えるべき。** 動的な列挙ができない以上、利用者が「この経路はゲート外だ」と宣言し、アダプターが最初の理由を保持して `.notConfirmed` を返す設計は、Phase 1 §3.1/§3.3 と Core の `IsolationReport` に整合する。コピーで閉鎖状態を共有し、`wrapAsync` の復帰後にも `checkOpen()` を要求する点もよい。

改善点は 4 つ。(a) 既定の `configureDependencies = { _, _ in }` を「副作用経路がない」という**利用者の契約**として明示し、カードと README に「ラップ忘れは検出できない。既定は隔離の証明ではない」と書く。できれば `scope.declareNoOutOfGateDependencies()` のような明示の宣言を 1 つ要求し、T04/T05 の依存なし fixture だけがそれを呼ぶ形にする。(b) `markIsolationUnconfirmed` は最初の理由を保持し、`tearDown` の報告後に呼ばれても報告を変えない（冪等）ことを書く。(c) `IsolationReport.notConfirmed(reason:)` に「本体が終わらなかった」のか「ゲート外依存がある」のかを区別できる接頭辞を付け、T08 の記録で読み分けられるようにする。(d) T08 に「ラップ忘れの負例は `.isolated` になってしまう」という既知の限界を記録し、将来の Phase で検出を強化する対象にする。

### (3) T05 のコンパイル負例を両版で実行し、PR 説明にログを残す運用でよいか（CI に入れない）

**賛成。** 期待されるコンパイル失敗を CI の通常の成功条件に混ぜるのは、失敗とビルド基盤の故障の区別が難しく、SwiftPM のキャッシュ・成果物・並列実行の扱いも複雑になる。PR 説明に両版のコマンド・終了コード・診断・lockfile/pin を残す運用は、T05 の「型で防ぐ」証拠として十分だ。

運用を強くするために 4 点を足す。(a) 負例は一時ファイルの手編集ではなく、正例と負例を 1 つの小さなソース（または 2 ファイル）に固定し、同じコピー・同じ lockfile・同じ `spm build --build-tests` で実行する。(b) 失敗の診断が「`Effect<Int>` を `StoreEffect<Int>` に変換できない」であることをログで確認し、依存解決・import・マクロの失敗と区別する。(c) 負例を reducer の戻り値の位置（`func reduce(_ s: inout Int, _ a: Int) -> StoreEffect<Int> { Effect<Int>.run { _ in } }`）で取る。(d) 両版（1.26.0 / 1.26.2）で、正例の成功と負例の失敗の両方を記録する。CI に入れない判断は妥当だが、将来、独立した fixture パッケージで「コンパイル失敗を期待するジョブ」を追加する余地は残しておく。

## 推測・未確認

- 重大 1 の「製品の `Reduce` の閉包でコンパイルできない」は、TCA の `Reduce` の初期化子と `Reducer` プロトコルの宣言、および Swift 6 の isolation 規則からの推論で、ビルドはしていない。`MainActor.assumeIsolated` で `asEffect()` まで内側に置く形は、型規則上は成立する（推測ではなく、`assumeIsolated` の戻り値を `Effect` にするだけ）。
- 中程度 1 の「`@MainActor @Sendable` の async 閉包を非 isolation の `@Sendable` キーへ暗黙変換できるか」は、ツールチェーンの規則を実行確認していない。同期の `wrap` が非 isolation キーに入らないことは型規則上ほぼ確実。async の暗黙変換に頼らず、明示のアダプタ閉包をカードに載せるのが安全。
- 中程度 2 の `useMainSerialExecutor` で MainActor が main queue から外れること、そのとき `UIScheduler` が遅延することは、このレビューでは実行していない。TCA の `TestStore` がプロセス共通の executor を切り替えることは Phase 0 §2.4 で確認済み。
- T14 の「通常の Store のキャンセル・deinit で issue が出るか」は未検証（T14 の目的そのもの）。`xctest-dynamic-overlay` 1.13.1 の product/target の対応は実チェックアウトで確認したが、1.26.0 の実行時の issue 経路は未実行。
- TCA 1.26.0 と 1.26.2 の実行時の `.send`・キャンセル・effect 終了の同等性は、DESIGN §2.2.1 がソース差分 0 を確認しているだけで、実行時は T08 で確かめる。Linux の実 TCA は既存行列の対象外（DESIGN §2.2、カード §5）。
- 行番号は 1.26.2 のチェックアウトを基準にした。1.26.0 で同じファイルは DESIGN §2.2.1 が差分 0 としているが、`Store.swift` の `deinit` のログや `Core.swift` の細部は、実装時に両版で再確認するのが安全。

## 受け入れへの影響の要約

- **T14**: 依存の宣言と陽性対照の設計は成立する。`withIssueReporters` のスコープ、1.26.0 の `_IssueReporting` の再エクスポート、1.26.2 の直接参照を確認済み。T14 の結果次第で D2.5 の `withKnownIssue` の範囲を決める。
- **T11**: `SearchFeature` の単一 `.run` は移行できる見込み。`cancelInFlight` と合成の扱いを明示しないと U2.5 (b) の判断ができない。製品側 `asEffect()` の isolation 橋渡しを先に示す必要がある。
- **T04–T07**: 境界・配送・観測の受け入れは、カードの記述と Core の再判定・保存の実装に整合する。T06 の時計、T07 の「複数待機」、`.send` の executor 前提を直せば、実装者が迷う箇所は減る。
- **T08**: tearDown の順序、ゲート外依存の負例、縮小停止の扱いは Core と整合する。隔離待機のキャンセル独立性と、`awaitBoundary` の取消時の戻り値を明記する必要がある。

## 対応（Codex）

| 指摘・決定 | カードでの対応 | 対応先 |
| --- | --- | --- |
| 重大 1・決定 1 | 採用。非隔離で checked `Sendable` の値型、非隔離の共有遷移と `asEffect()`、`@MainActor @Sendable` の本体。製品の `Reduce` は直接変換する。試行の橋はゲートと変換に限定し、TCA の Store・Core の実装を根拠にした。両版ともオブジェクト生成成功。直接保持する Action の `Sendable` 制約と橋全体の負例も記録した。 | [§3.3・§5.1](PR-TCA1.md#33-両版でコンパイルする-isolation-の形) |
| 中程度 1 | 非隔離の async キーに明示的に MainActor へ移るラッパーを返す。同期キーの要件と `SearchClient.search` の注入例を加え、T11・T08 で使う。 | [§4.1](PR-TCA1.md#41-公開-api-の案と再利用) |
| 中程度 2 | TCA の同期 `.send` に main queue の即時実行条件を明記。試行で条件を満たさない場合は観測不能の理由を記録し、T04 の比較で条件を確かめる。 | [§4.2・§4.4](PR-TCA1.md#42-生成配送観測) |
| 中程度 3 | `EffectTracker.ObservationClock` と `StoreSystem` の internal 初期化子を定め、T06 が時刻と期限通知を決定的に進める。 | [§4.2・§4.4](PR-TCA1.md#42-生成配送観測) |
| 中程度 4 | 1本体が直列に2つのゲートを await する対照に変更。片方の完了時は ID が残る。終了済み送信口と逃げた Task の限界を記す。 | [§4.4](PR-TCA1.md#44-テストと受け入れ) |
| 中程度 5 | 呼び出し元の取消を継承しないタスクの `.value` を待つ。取消済みの `tearDown` から期限前・上限までの両経路を検査する。 | [§4.3・§4.4](PR-TCA1.md#43-teardown-と隔離) |
| 中程度 6 | 探索取消で観測待機が解けたら現在の境界をそのまま返す。実際の期限と観測だけの取消を区別する対照を加えた。 | [§4.2・§4.4](PR-TCA1.md#42-生成配送観測) |
| 中程度 7・意見 (1) | `SearchFeature` の単一本体と `cancelInFlight` を分け、親子1組の `Scope` を試す。製品での取消を保持し、試行では対象分岐を観測不能にする。形ごとの移行可否と U2.5 (b) の要否を結果表に記録する。 | [§3.2・§5.2](PR-TCA1.md#32-t11-の移行試作) |
| 中程度 8・意見 (2) | 依存なし・全依存ラップ済みを明示宣言し、空の設定は未申告とする。最初のゲート外理由を保持し、未終了本体・ゲート外依存・未申告を読み分ける。冪等性とラップ忘れの限界も T08 に記した。 | [§4.1・§4.3–4.4](PR-TCA1.md#43-teardown-と隔離) |
| 中程度 9・決定 2 | 1ファイルのまま 1a と 1b に分割。1a は T14、reporter、T11 と両版の isolation。1b は公開 API と T04–T08。規模に応じて 1c で公開と隔離を揃える案を記した。 | [§3–4](PR-TCA1.md#3-pr-tca1a--t14t11isolation-の先行確認) |
| 中程度 10 | 任意の `TCA_LOCAL` と、各セルが解決した checkout の revision・pin 照合とソース比較に変更した。 | [§6.1–6.2](PR-TCA1.md#61-無効側公開-apiローカルタグネットワーク不要) |
| 軽微 1 | エラーの `description` に実装を記載し、再生時に残る型名と説明を定めた。 | [§4.1](PR-TCA1.md#41-公開-api-の案と再利用) |
| 軽微 2 | 公開エラー型に `Sendable` を明記した。 | [§4.1](PR-TCA1.md#41-公開-api-の案と再利用) |
| 軽微 3 | `OutputPolicy(mode: .redacted)` を明示し、`includeFreeText` は既定値の検査とした。 | [§4.4](PR-TCA1.md#44-テストと受け入れ) |
| 軽微 4・意見 (3) | 固定ソースの reducer 戻り値を切り替える正負対照にした。両版とも手元で成功・失敗・期待診断を確認し、このカードの結果欄に残す。 | [§5.2・§6.2](PR-TCA1.md#62-有効側-2-版クリーンな取得にはネットワークが必要) |
| 軽微 5 | `StoreSmokeTests` の構造体名と CI の検出文字列2つを明記した。 | [§2](PR-TCA1.md#2-所有ファイル) |
| 軽微 6 | Core が再利用を拒む場合の例外を記し、試行ごとのシステムと scope を T08 で確認する。 | [§4.3–4.4](PR-TCA1.md#43-teardown-と隔離) |
| 軽微 7 | 配送の許可と reducer への到着を別に数え、TCA 側の取消ガードを明記した。 | [§4.2・§4.4](PR-TCA1.md#42-生成配送観測) |
| 軽微 8 | scope を `internal init` とし、公開シンボルグラフで検証する。 | [§4.1・§5.2](PR-TCA1.md#41-公開-api-の案と再利用) |
| 軽微 9 | 最初の `.quiescent` を Core に返す直前に、ラッパーから別のゲート付き `.run` を一度開始する対照に固定した。 | [§4.4](PR-TCA1.md#44-テストと受け入れ) |
| 軽微 10 | 製品でも依存する経路とテスト限定経路を、配布物・ビルド時間・版追随コストで比較する。 | [§3.2・§5.2](PR-TCA1.md#32-t11-の移行試作) |
| 軽微 11 | 購読解除・中継順序は Phase 0 の実測を参照し、TCA1b の必須テストから外した。 | [§4.4](PR-TCA1.md#44-テストと受け入れ) |

## 修正の確認（Pi GLM）

- 対象: 修正後の `docs/phase2/cards/PR-TCA1.md`（未コミット）。
- 照合: D45 レビュー本文と「対応（Codex）」表、2026-12-06 の決定 1〜3、`docs/phase2/DESIGN.md` §3、`Spikes/TCAAdapter/.../SearchFeature.swift`、`Package.swift`、`Sources/StateCheckCore/`（`System/TestSystem.swift`、`Exploration/TrialRunner.swift`、`Output/OutputPolicy.swift`）、`.github/workflows/ci.yml`。
- TCA ソースの確認環境: 1.26.2 のチェックアウト `/private/tmp/statecheck-x27-spike.jAGVgJ/cached/checkouts/swift-composable-architecture`（`HEAD` = `377da406…`、`describe --tags` = 1.26.2、§5.1 の記載と一致）。1.26.0 の revision `e2fa1df6…` は bare repo `/private/tmp/statecheck-x21-cache.wXq13W/cache/repositories/swift-composable-architecture-0fbbcc21` に存在を確認。引用された 4 ファイル（`Effect.swift`・`Core.swift`・`Store.swift`・`Reducer/Reducers/Reduce.swift`）は両タグで blob hash が一致するため、以下の行番号は両版に共通して成立する。`combine-schedulers` は同チェックアウト内の 1.2.2 で確認した。ビルド・コンパイルは実行していない（指示どおり）。

### 4 点の判定

1. **対応表の修正は、重大 1・中程度 1〜10・軽微 1〜11 の全項目で対応先に実在し、内容も一致する。** 特に重大 1 は §3.3（非隔離の `StoreEffect`・`nonisolated` の `asEffect()`・非隔離の共有遷移・`@MainActor @Sendable` の本体・製品形 `Reduce { s, a in transition(&s, a).asEffect() }`・試行側の `MainActor.assumeIsolated` の橋）と §4.1・§5.1・§6.2（T05 fixture も同じ形）で一貫して直っており、旧形の `@MainActor` な `asEffect()` はカード内に残っていない。中程度 1〜10・軽微 1〜11 の各対応先の記述と D45 の修正案の突き合わせはすべて成立した（詳細は下の確認メモ）。ただし修正で新しく入った残留・曖昧さが中程度 3 件ある（下記）。
2. **決定の反映は原則一貫しているが、決定 1 と決定 2 に残留・不足がある。** 決定 1 は §3.3・§4.1 に正しく反映されているが、§3.2 項目 5 に決定 1 前の判断手順がそのまま残り、かつカードが根拠として挙げる `DESIGN.md` §3.1–3.2 が旧形のまま（下記 指摘 1・2）。決定 2 は 1a/1b 分割として §1・§2・§3・§4・§5.2・§6.2 に反映されているが、1a 自体の受け入れが定義されていない（指摘 3）。決定 3 は §3.2 項目 3・§4.1 `declareNoDependencies()`・§4.3 項目 2・§5.2・§6.2 の T05 手元実行と「CI の対象には加えない」で反映済み。
3. **§3.3・§5.1 の TCA ソース根拠は、引用された行番号がすべて実在する。** 確認結果: `Reduce.swift:5–22`（構造体宣言 5、非隔離の public init 21–22。クロージャ型に `@MainActor` も `@Sendable` も付かない）、`Store.swift:115–117`（`@preconcurrency @MainActor` 116、`final class Store` 117）、同 `411–418`（`RootCore` 初期化 411–419）、同 `188–190`（`send` → `StoreTask`）、同 `377–381`（`core.send` 380）、`Core.swift:9–14`（`@MainActor` protocol `Core` 9–10）、同 `42–48`（`RootCore`）、同 `68–77`（`send`/`_send`）、同 `112–119`（`reducer._reduce` 116）、同 `135–141`・`157–163`・`184–188`（publisher 応答の `self.send(origin: .effect)`、`.run` の `Task { @MainActor … }`、`Send` クロージャ内の `send`）、`Effect.swift:147–149`（`Just` 149）、同 `189–193`（`guard !Task.isCancelled` 192）、`Effect.swift:95`（`@Sendable (_ send: Send<Action>) async throws -> Void`、§4.1 の変換根拠）、`UIScheduler.swift:38–44`（`getSpecific` による main queue 即時実行）、同 `71–72`（`setSpecific`）はすべて実在し、記述と一致する。§5.1 の 2 revision も実在を確認した。**未確認**: X46 の対照実験の実行結果そのもの（「`case send(Action)` の関連値が非 Sendable」「`sending 'transition'/'state' risks causing data races`」の診断文、終了コード、`.o` 生成）。この環境でコンパイルを実行していないため、§5.1 の実験結果は X46 の記録として信頼するしかなく、1a 実装時に再現手順（`X46_TCA_MATRIX`・`compile.sh`）で追試するのが安全。ソースの構図からは、`StoreEffect<Action: Sendable>: Sendable` が `Action` を関連値に保持すること、非隔離の `Reduce` 初期化子が制約を付けないことはソースから確認でき、記録内容と矛盾しない。
4. **PR-TCA1a の範囲は明確、完了条件は実装面では明確だが受け入れ面が不明確。** 範囲は §2（`Package.swift` と `StoreRuntimeIssueTests.swift`、T14・T11・isolation の結果、試作は一時領域）と §3 で確定している。完了条件は §3.3 末尾の「両版でコンパイルし、T14 の結果と合わせて 1b の着手条件とする」だが、1a コミット時点でどの検証コマンドと CI が必須かが書かれていない（指摘 3）。

### 確認メモ（対応表の項目別）

- **重大 1** → §3.3・§4.1・§5.1・§6.2 で直っている。T05 の固定ソースも `Reduce { s, a in t05Reduce(&s, a).asEffect() }` の新形で、負例 grep の診断文言（`cannot convert return expression of type 'Effect<Int>' to return type 'StoreEffect<Int>'`）と整合する。
- **中程度 1** → §4.1 で `wrapAsync` が非隔離の `@Sendable (Input) async throws -> Output` を返し内部で MainActor へ移る。`SearchClient.search`（`@Sendable (String) async throws -> [String]`、SearchFeature 側と一致）の注入例が実型に合う。T08 に「非隔離の async キー」の検査がある。
- **中程度 2** → §4.2 項目 3 に main queue の queue-specific 条件、条件不成立時の診断と配送閉鎖、T04 に「main queue の条件を記録」がある。`UIScheduler.swift:38–44` と一致。
- **中程度 3** → §4.2 項目 4 の `EffectTracker.ObservationClock`（内部）と `observationClock:` 付き internal 初期化子（`@testable import`）。公開 init のシグネチャ案には時計引数がなく、矛盾しない。T06 の合格条件も一致する。
- **中程度 4** → T07 が「2 つの独立したゲートを順に await」の対照に置き換わり、終了済み送信口と逃げた Task の限界を記録する形になっている。
- **中程度 5** → §4.3 項目 4 が取消を継承しない `Task { @MainActor in … }` の `.value` 待ちと隔離期限（暫定 2 秒）を明記。T08 に取消済み（`Task.isCancelled == true`）の tearDown の両経路がある。
- **中程度 6** → §4.2 項目 4 が「探索取消で解けたら `currentBoundary()` をそのまま返す。実際の期限で確定した理由は維持」を明記。T08 に両対照がある。
- **中程度 7** → §3.2 項目 2（`cancelInFlight` の扱いと U2.5 (b) 候補の記録）と項目 3（親子 1 組の `Scope`）、§5.2 の T11 結論表 3 行。
- **中程度 8** → §4.3 項目 2（初期状態は未申告、`declareNoDependencies()` / `declareAllDependenciesWrapped()` の明示、冪等、最初の理由の保持）と T08（`dependenciesUndeclared`・ラップ忘れの限界）。
- **中程度 9** → 1a/1b 分割と 1c 条件を §4 に記載。1a 受け入れの曖昧さは指摘 3。
- **中程度 10** → §6.1 の任意の `TCA_LOCAL` と §6.2 の解決済み checkout からの revision・pin 照合・ソース比較に変わっている。
- **軽微 1〜11** → それぞれ §4.1（description 本体、`Sendable` 明記、`internal init()`）、§4.2（許可と到着の件数分離、`Effect.swift:189–193`）、§4.3（tearDown 一回の例外）、§4.4（`OutputPolicy(mode: .redacted)`、T04 対照の固定、旧方式の CI 外）、§2（CI 検出文字列。`ci.yml:229,232,244` の実在を確認）、§5.2（scope の公開 init 不在、T05 正負対照、T11 コスト）で直っている。

### 指摘

重大: なし。

**中程度 1. §3.2 項目 5 に決定 1 前の判断手順が残留し、§3.3 と矛盾する**

- 箇所: `docs/phase2/cards/PR-TCA1.md:52`（「共有本体の `@MainActor` はこの試作まで維持する。外す必要性が出た場合は…再判断し、契約変更が必要ならユーザーに相談する」）。
- 根拠: 決定 1（2026-12-06）は共有遷移と `asEffect()` から `@MainActor` を外すことを既に決めており、§3.3 はその形を「1a では T11 の製品・試行ターゲットでもこの形を両版でコンパイルし」と指示する。一方 §3.2 項目 5 は試作時点で `@MainActor` を維持し、「外す必要性が出た場合」に再判断するという旧手順のまま。1a の最初の作業である T11 試作で、どちらの形で試作するか実装者が迷う。
- 修正案: 「共有遷移と `asEffect()` は 2026-12-06 の決定 1 どおり非隔離。`.run` 本体の `@MainActor` は維持する。本体の隔離を外す必要性が出た場合は製品と試行の配送・隔離・観測への影響を示して再判断し…」に書き換える。

**中程度 2. 根拠として挙げる `DESIGN.md` §3.1–3.2 が決定 1 前の形のままで、カードが違いを明記していない**

- 箇所: `docs/phase2/DESIGN.md:184`（`reduce: @MainActor (inout State, Action) -> StoreEffect<Action>`）、`:200`（「製品側の `asEffect()` は reducer の MainActor 上で…変換」「`asEffect()` の変換ラッパーを `nonisolated` にしても、共有本体を呼ぶ時点で MainActor へのホップが要る」）。カード側は `PR-TCA1.md:6`（根拠に DESIGN §3–8）と `:170`（§4.1 の DESIGN §2.2.1・§3.1–3.2・§4 リンク）。
- 根拠: カードの §3.3 の形（非隔離の遷移・`nonisolated` の `asEffect()`・非隔離の `Reduce` 初期化子への直接変換）は DESIGN §3.1–3.2 の記述と正面から異なる。カード内では直っているが、根拠リンクを辿った実装者は 2 つの矛盾する仕様に出くわす。DESIGN 自体の改訂はこのカードの所有範囲外だが、カードが差異を声明していない。
- 修正案: §3.3 の冒頭か末尾に 1 文加える。「2026-12-06 の決定 1 により、DESIGN §3.1–3.2 の `reduce: @MainActor` と MainActor 上での変換の記述は本カードの形で置き換える。DESIGN の改訂は別途行う。」

**中程度 3. PR-TCA1a の受け入れ（検証コマンドと CI の段階割り当て）が未定義**

- 箇所: `docs/phase2/cards/PR-TCA1.md:74`（§3.3 末尾、1b の着手条件のみ）、`§4.4` 末尾段落（`:200`、T01・T04–T08 を含む 1b の全スイート前提）、`§5.2` の「1a・1b」統合行（`:236`、CI と API 差分）、`§6.1`（どの段階で実行するかの記載なし）。
- 根拠: 1a は `Package.swift`（reporter 依存の追加）と `StoreRuntimeIssueTests.swift` を直接コミットする。無効側ジョブが reporter 依存を引き込まないこと（§6.1 の検査群）や 1a 時点の全テスト合格は、1a のコミットを安全にする条件だが、§6.1 に「1a で実行」との割り当てがなく、§4.4 の CI 合格条件は 1b のテストファイルを前提にするため 1a 時点ではそのまま使えない。実装者が 1a をコミットする時点の必須検査をカードから読み取れない。
- 修正案: §3 の末尾に 1a の受け入れを 1 行で定める。例: 「1a では §6.1 の無効側検査全部、1a 時点の全テスト（Core グラフ検査除外を含む既存規則どおり）、§6.2 の `StoreRuntimeIssueTests` フィルタと T11・isolation ビルドを実行し、§5.2 の 1a 行と 1a・1b 行の該当欄を埋める。」

**軽微 1. T05 の「CI に入れない」の範囲が実行時検査とコンパイル対照で区切られていない**

- 箇所: `docs/phase2/cards/PR-TCA1.md` §4.4 の T05 行と §6.2 の「T05 のコンパイル負例と T11 試作は手元で実行し」。
- 根拠: 決定 3 は「T05 は CI に入れず」とするが、T05 行の合格条件には実行時の検査（`observationBudgetExceeded` と `detail`、未終了 ID）が含まれ、それらは `StoreEffectTests` として CI で走る構成（§2・§4.4 末尾の CI 合格条件）に見える。切分け（コンパイル対照のみ手元、実行時検査は CI）が明文でない。
- 修正案: T05 行または §6.2 に「T05 の実行時検査は `StoreEffectTests` として CI で実行する。CI 外は §6.2 の固定ソースによるコンパイル対照だけ」と明記する。

**軽微 2. 「共有本体」の語が決定 1 の後、指す対象が曖昧**

- 箇所: `docs/phase2/cards/PR-TCA1.md:52`（§3.2 項目 5）と T04 行の「製品の `Reduce` と試行の両方で共有本体の MainActor 隔離を実コンパイルと実行で確認する」。
- 根拠: 決定 1 以降は共有遷移（非隔離）と `.run` 本体（`@MainActor @Sendable`）で隔離が分かれた。「共有本体の MainActor 隔離」が遷移も含むのか（旧カードの意味）本体だけかで、T04 の合格条件の読み方が変わる。§3.3 の用語（「共有遷移」「共有本体」）と揃えるのが安全。
- 修正案: T04 行を「製品の `Reduce` と試行の両方で、共有遷移が非隔離のまま製品形でコンパイルされ、`.run` 共有本体が `@MainActor @Sendable` で実行されることを実コンパイルと実行で確認する」など、遷移と本体を分けた表現にする（指摘 1 と同じ書き換えで同時に直る）。

## 修正の確認への対応（Claude Opus 5.5）

| 指摘 | 対応 |
| --- | --- |
| 中程度 1 | §3.2 項目 5 を、共有遷移と `asEffect()` は非隔離、`.run` の本体だけ `@MainActor` を維持する、という決定 1 の形に書き換えた |
| 中程度 2 | §3 の末尾に「DESIGN との差」を足し、DESIGN §3.1–3.2 の改訂は PR-TCA1b のコミットと同時に行うと記した |
| 中程度 3 | §3 の末尾に「PR-TCA1a の受け入れ」を足した |
| 軽微 1 | T05 の行に、実行時の検査は CI、CI の外はコンパイルの対照だけ、と明記した |
| 軽微 2 | T04 の行で、共有遷移と `.run` の本体を分けて書いた |
