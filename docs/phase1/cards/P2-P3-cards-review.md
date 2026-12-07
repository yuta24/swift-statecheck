# PR-P2・PR-P3 の仕様カードのレビュー

- 対象: `docs/phase1/cards/PR-P2.md`（以下 P2）、`docs/phase1/cards/PR-P3.md`（以下 P3）
- 方法: DESIGN.md §6.1、§9.1–9.2、§10（D1・D4）、§10.1、§11.1、§11.2、カード README、Core の現行実装、Phase 0 の TCA 資料、`Spikes/TCAAdapter/.build/checkouts/` の TCA 1.26.2 を読んで照合した。
- このレビューではビルド・テスト・シンボルグラフ抽出を実行していない。API の存在とシグネチャはソースで確認したが、コンパイル結果、実行時の待機、`dump-symbol-graph` の実際の出力は未確認であり、その旨を各所に書いた。

## PR-P2（Phase 2 の接続プローブ）

### 重大な問題

1. **`tearDown` の 2 秒待機が、探索タスクがキャンセルされた経路では実質 0 秒になる。**
   - カード: P2:322-330（`StoreSystem.tearDown`）、P2:159-174（`EffectTracker.waitUntilIdle(timeout:)`）、P2:138-157（`waitUntilIdle()`）、P2:385（D-P2-7 は「最大 2 秒待つ」としている）。
   - 根拠: `waitUntilIdle()` は `Task.isCancelled` が真なら continuation を登録せずに戻る（P2:146-153）。`waitUntilIdle(timeout:)` は `withTaskGroup` の子タスクでこれを呼ぶため、親の探索タスクがキャンセル済みなら子もキャンセルされ、タイムアウト側も即座に戻る。結果は `false` になり、`tearDown` は Effect の終了を待たずに `.notConfirmed` を返す。Core はキャンセル後も `tearDown` を呼び（`Sources/StateCheckCore/Exploration/TrialRunner.swift:155-162`）、`.notConfirmed` を `incomplete(isolationNotConfirmed)` に変換する。
   - 影響: D-P2-7 と DESIGN §3.1 の隔離確認が、キャンセルという最も必要な経路で働かない。実際には終了できる Effect でも「確認できない」と報告され、テストの期待値や Phase 2 の判定を誤らせる。
   - 修正案: `tearDown` の待機だけは親のキャンセルを継承しない独立した Task（例: `Task.detached`）で実行するか、キャンセルを無視して待つ専用の continuation 待機を `EffectTracker` に足し、キャンセル済みの探索からも 2 秒待てることをテストする。

### 中程度の問題

1. **`observerCancelled` の意味が Core と逆になっている。**
   - カード: P2:304-308（`awaitBoundary` が `Task.isCancelled` のとき `.observerCancelled`）、P2:384（D-P2-6）。
   - 根拠: Core の `observerCancelled` は「探索タスクはキャンセルされていないのに、アダプター内部の観測がキャンセルされた」場合だけに使う（`Sources/StateCheckCore/System/TestSystem.swift:162-165`、DESIGN.md:846、DESIGN.md:389）。探索タスク自体のキャンセルは `TrialEnd.Reason.cancelled` / `incomplete(cancelled)` で表す。`TrialRunner.observe` はキャンセル時に `observerCancelled` を無視する（`Sources/StateCheckCore/Exploration/TrialRunner.swift:297-309`）ため最終判定は壊れにくいが、アダプター単体の契約としては誤り。
   - 修正案: `Task.isCancelled` のときは `observerCancelled` を返さず、最後の観測不能理由（予算切れなど）を返すか、そのまま Core にキャンセル判定を任せる。

2. **`probe.effectInFlight` が探索の最終理由として現れないことを、カードが「時間に依存しない理由を返す」と読める形で書いている。**
   - カード: P2:313-315（`currentBoundary` が `probe.effectInFlight`）、P2:384（D-P2-6）、P2:473（テスト 5 は `observationBudgetExceeded` と `isTimingDependent == true` を期待）。
   - 根拠: `TrialRunner.observe` は `currentBoundary` の理由が timing 系でも `observerCancelled` でもなければ、予算を使い切るまで待ち直し、最後は `observationBudgetExceeded` に置き換える（`Sources/StateCheckCore/Exploration/TrialRunner.swift:297-304`、DESIGN.md:850 の「Phase 3 の課題」）。したがって `probe.effectInFlight` は直接 `currentBoundary()` を読むテスト 3 でしか観測できず、`explore` の判定には残らない。
   - 修正案: D-P2-6 を「`currentBoundary` は `probe.effectInFlight` を返すが、Core はそれを待ち直しの内部理由として消費し、最終的には `observationBudgetExceeded` になる」と明記する。時間に依存しない最終理由が必要なら、これは Phase 3 の Core 側の課題として切り分ける。

3. **テスト 3 の解放後の `.quiescent` 判定に、待つ場所が定義されていない。**
   - カード: P2:471。「`release.yield(())` と `release.finish()` の後、待機通知後は同期再判定が `.quiescent`」とだけ書く。
   - 根拠: `AsyncStream` に yield しただけでは Effect の Task がまだ動いていない可能性があり、`currentBoundary()` は `tracker.inFlightCount > 0` を返しうる。`StoreSystem.awaitBoundary` は待てるが、テストの入力欄はそれを明示していない。
   - 修正案: 解放後に `await system.awaitBoundary(budget: ...)` または公開された待機 API で idle を待ってから `currentBoundary()` を読む、と一文で固定する。

4. **テスト 5 の「終了確認できた場合」と「I3 で起動前キャンセル」の対応が一対一でない。**
   - カード: P2:473、P2:475。
   - 根拠: テスト 5 は閉じたゲートのため Effect は起動後に `AsyncStream.Iterator.next()` で停止している可能性が高い。I3 が扱う「Effect のタスクが走る前の `StoreTask.cancel()`」とは別の経路であり、`AsyncStream` のキャンセルが `next()` を終わらせるかで `.isolated` / `.notConfirmed` が変わる。関数の `defer` の `release.finish()` は `explore` の `tearDown` より後に実行されるため、ゲートを開けて終了を確認する経路にはならない。
   - 修正案: ゲートに到達したことを通知する一度だけの `AsyncStream` を足し、到達後に `release.finish()` して `tearDown` を呼ぶ経路と、起動前キャンセルの経路を別テストに分ける。テスト 5 の許容する期待値は、確認した経路ごとに固定する。

### 軽微な問題

1. **`Reducer.reduce(into:action:)` は TCA 1.26.2 で deprecated。**
   - カード: P2:197、P2:381（D-P2-3）、P2 の §3.3。
   - 根拠: `Spikes/TCAAdapter/.build/checkouts/swift-composable-architecture/Sources/ComposableArchitecture/Reducer.swift:21-34`。
   - 修正案: 実装時に警告が出ないことを確かめ、警告が出るなら `_reduce` を使うか `Reduce` で包む形に変え、カードの「警告 0」との関係を明記する。

2. **テスト 1 の反例 Action の比較型が省略されている。**
   - カード: P2:469。
   - 根拠: `TraceStep.action` は `Action?`（`Sources/StateCheckCore/Trace/Trace.swift:11-23`）。`[.decrement]` と直接比較するには `map(\.action)` の型を明示する必要がある。
   - 修正案: `counterexample.steps.map(\.action) == [.decrement]` のように、Optional の配列であることをカードに書く。

3. **§11.1 の「未対応・帰属不明・長寿命の Effect を `notQuiescent` にする」に対する I4 の位置づけを、期待値の表でもう少し明確にした方がよい。**
   - カード: P2:398（I4）、P2:448。
   - 根拠: 追跡していない `.run` は `currentBoundary` から見えず `.quiescent` になる（P2:313-315）。カードは「一部」としているが、テスト 5 の `.notQuiescent` と混同しないよう、I4 は「未対応 Effect は現状見えない」という否定的な実測であることを明記するのがよい。
   - 修正案: §4.3 の想定表の該当行に「I4 は未対応 Effect の見落とし例。テスト 5 は追跡済み Effect の未終了例」と一文を足す。

### 確認できたこと

- TCA 1.26.2 の API はカードの使い方と一致する。`Store.send(_:) -> StoreTask`（`Store.swift:188`）、`StoreTask.cancel()`（`Store.swift:575-598`）、`Store.state`（`Observation/Store+Observation.swift:29`）、`@ObservableState`（`Observation/ObservableState.swift`）、`Effect.run` の `@Sendable` operation と `Send<Action>` の `@MainActor`（`Effect.swift:92,181-217`）を確認した。
- Core の `TestSystem`、`ObservationBudget`、`BoundaryResult`、`NotQuiescentReason.Code`、`TrialEnd`、`IsolationReport` の型とシグネチャは P2 のコードと一致する（`Sources/StateCheckCore/System/TestSystem.swift:20-165`）。
- `ExplorationConfiguration`、`ShrinkConfiguration`、`Specification`、`Invariant`、`Contract`、`ActionGenerator`、`ActionKind` の初期化子と `runsExecuted`、`counterexample`、`inconclusive` も一致する（`Exploration/Exploration.swift:3-57,75`、`Specification/Specification.swift:23-132`、`Generation/ActionGenerator.swift:3-58`、`Exploration/Results.swift:136-181`）。
- P2 は「開始を reducer で同期登録し、終了を協力的な `.run` の最後で記録する」設計で、Phase 0 のマーカー方式（`docs/phase0/tca.md:156-175`）を使わないという D-P2-4 と整合する。`Effect.tracked` の開始が `Store.send` の同期区間に入ることも `tca.md:160-163` と合う。
- ルートの `Package.swift` を変えない、`Spikes/Phase2StoreProbe/` を別パッケージにする、`TestStore` と `useMainSerialExecutor` を使わない、という境界は守られている。ルートの product/target に追加する指示はない。
- P2 と P3 の間で直接衝突するファイルはない。`docs/phase1/connection-probes.md` は節単位で分けている（P2:37,39、P3:27,31）。

## PR-P3（Phase 3 の接続プローブ）

### 重大な問題

1. **`currentTaskMatchesItself` は macOS 15 の Task 照合 API を実際には使っておらず、D1 の可用性検証が空振りする。**
   - カード: P3:188-203（関数と `@available(macOS 15, ...)`）、P3:272（`taskIdentityMatchesInAnAsyncTask`）、P3:320-337（可用性の陰性・陽性対照）。
   - 根拠: カードの関数は同期の `withUnsafeCurrentTask` を入れ子で呼び、同じ同期スコープの現在 Task を自分自身と比較しているだけである（P3:193-197）。Xcode 27.2 の SDK の `_Concurrency.swiftinterface` でも、同期版の `withUnsafeCurrentTask` は macOS 10.15、非同期クロージャ版だけが macOS 15 以降である。macOS 15 が必要なのは **非同期クロージャ版の `withUnsafeCurrentTask`** であり、Phase 0 もそれを使って Effect 本体 Task と呼び出し元を照合している（`Spikes/TCAAdapter/Sources/TCAAdapterSpike/TaskLocal/EffectTaskLocal.swift:31-34`、`docs/phase0/tca-tasklocal.md:70`、`docs/phase0/SUMMARY.md:31`）。
   - 影響: `@available(macOS 15, ...)` を付けた関数は macOS 14 でコンパイルできないため可用性の陰性対照は通るが、それは注釈の効果を見ているだけで、「Task 照合に macOS 15 が必要」という D1 の前提を確かめていない。実装者が同期版のまま通しても、Core を macOS 14 に保てるという結論は得られるが、Task 照合 API の分離の検証にはならない。
   - 修正案: `currentTaskMatchesItself` を `async` にし、`await withUnsafeCurrentTask { owner in ... }` の中で `withUnsafeCurrentTask { $0 == owner }` を呼ぶ（Phase 0 と同じ形）に変え、テストと可用性対照を `await` 付きに更新する。

### 中程度の問題

1. **SPI 陽性対照が `SimulationProbeExploration` と `TraceStep(simulationEvent:)` を見ていない。**
   - カード: P3:415-423。`expected` は `SimulationEventSystem`、`SimulationProbeEvent`、`TraceStep.simulationEvent`、`Transition.simulationEvent`、`TraceStepKind.simulationCompletion` だけを要求する。
   - 根拠: 候補 API には戻り値の `SimulationProbeExploration`（P3:53-57）と、イベント用 `TraceStep` 初期化子（P3:74-79）も含まれる。現状のスクリプトは、これらが SPI グラフから抜けていても成功しうる。
   - 修正案: `expected` に `("SimulationProbeExploration",)` と `("TraceStep", "init(simulationEvent:)")`（実際の `pathComponents` に合わせる）を足し、`len(spi_entries) == 2` と併せて候補 API 一式を検査する。

2. **所有ファイルの表が、DESIGN §9.1 の所有者（PR-0・PR-2・PR-6・PR-8）との調整を「着手時」に丸投げしている。**
   - カード: P3:18-27（所有ファイル表）、P3:29（調整の一文）、P3:439-441（質問 1）。
   - 根拠: DESIGN.md:1002-1016 では `Package.swift`、`Internal/Boundaries.swift` は PR-0、`Specification/` は PR-2、`Exploration/` は PR-6、`Trace/` は PR-8 の所有。P3 はこれらを変更する。カードは「接続に必要な変更」と書くが、誰がいつ取り込むかの既定がない。
   - 修正案: 表に「変更するファイルの本来の所有 PR」と「P3 が追記する範囲」を列に分け、`Package.swift` と `TrialRunner.swift` の取り込み順をオーケストレーターの質問ではなくカードの決定として固定する（例: PR-0/2/6/8 のマージ後に P3 が追記する）。

3. **`connection-probes.md` の作成担当が両カードで決まっていない。**
   - カード: P2:37,39、P2:403-405、P3:27,31、P3:227-229。
   - 根拠: 現在 `docs/phase1/connection-probes.md` は存在しない。P2 も P3 も「なければ骨組みを作る」としているため、並行実行で後から作った側が先の結果を上書きしうる。
   - 修正案: DESIGN の波（PR-P2 が先）に合わせ、PR-P2 が骨組みを作り、PR-P3 は自分の節だけを編集する、とカードで固定する。

4. **`SimulationProbeExploration` に coverage がなく、探索側の「仕様評価を確認した」というテスト記述を直接支えられない。**
   - カード: P3:53-57、P3:267。
   - 根拠: `SimulationProbeExploration` は `verdict`・`trace`・`lastObservedState` だけを持ち、`Coverage` を持たない。テスト `explorationEnumeratesAndAppliesTypedCompletion` は「実際のイベント適用・仕様評価」を確認すると書くが、仕様評価の回数は結果から読めず、`.passed` と fixture の `appliedEvents` からの推測になる。
   - 修正案: `SimulationProbeExploration` に `coverage: Coverage` を足すか、探索テストの確認事項を「`.passed` と fixture の適用回数」に限定し、coverage の確認は再生テストだけに置く。

### 軽微な問題

1. **`replayAppliesTheRecordedCompletion` の「適用済みが 2」は、fixture の `appliedEvents` と読むと 1 になる。**
   - カード: P3:268、P3:141（`appliedEvents` はイベントだけ）。
   - 根拠: Action は `send`、イベントは `applySimulationEvent` で処理される。`appliedEvents` はイベント適用回数であり、Action を含む「入力・送信・観測」の 2 とは別物。
   - 修正案: 「入力・送信・観測が各 2、イベント適用が 1」のように、何を数えるかを分けて書く。

2. **`TraceStep` の新しい `simulationEvent` は `public private(set)` で、既存の `TraceStep(action:kindName:)` の外からイベントを設定できない。**
   - カード: P3:67-79。
   - 根拠: テストの `replayRejectsAMalformedCompletionBeforeFactory` は `kind` だけを変えるので問題ないが、将来 SPI 利用側が Action とイベントを同時に持つ不正ステップを作るには初期化子が必要になる。カードの初期化子はイベント専用なので、テスト用の不正入力の作り方が限られる。
   - 修正案: 現状のテストで足りるならその旨を明記し、必要なら `@_spi` の内部初期化子を一つにまとめる（Action とイベントの同時指定を検査できる形にする）。

3. **`ProbeSystem` の `.parkedOnControlledWaits` は実際の Task 停止の証明ではない。**
   - カード: P3:166-168、P3:434。
   - 根拠: fixture は `pendingInput != nil` をそのまま `.parkedOnControlledWaits` に写している。カード自身も「実際の Task の停止を証明することと区別する」と書いているが、テスト名・完了条件からは区別が読み取りにくい。
   - 修正案: テストの説明と §4.3 の表で「fixture の保留は観測境界の配線確認であり、実 Task の停止証明ではない」と一箇所に明記する。

### 確認できたこと

- Core の既存型と P3 の追加は、名前・シグネチャの面で整合する。`TraceStep`（`Trace/Trace.swift:11-23`）、`TraceStepKind`（同:29-33）、`Transition` の内部初期化子（`Specification/Specification.swift:47-60`）、`TrialPlan.Input`（`Internal/Boundaries.swift:18-35`）、`runTrial`（`Exploration/TrialRunner.swift:1-10`）、`runReplay` と `validateReplayConfiguration`（`Replay/ReplayRunner.swift:1-41,82-93`）、`InvalidTraceReason`（`Replay/InvalidTraceReason.swift`）を確認した。`validateReplayConfiguration(specification:actions:nil,observationBudget:)` は現行のシグネチャで呼べる。
- `TraceStep.action` は `Action?` のまま維持され、v1 の `TraceDocument` / `Trace.init(document:codec:)` は `kind == .action` 以外を `unknownStepKind` で拒否する（`Output/Documents.swift:311-325`、`Replay/Replay.swift:27-40`）。P3 のイベント種別はこの既存経路を変えず、既存 `replay` にイベントを渡すテストもその拒否を確認する形になっている。
- 追加する `simulationEvent` は Trace/Transition の SPI プロパティで、`TraceDocument` の JSON フィールドを増やさない。P3 の「v1 のワイヤ形式を変えない」という方針は、少なくとも既存の `DocumentWriter.trace` の経路では成り立つ（`Output/DocumentWriter.swift:108-141`）。
- Core の最低 OS は macOS 14 のままでよい。P3 の Core 側追加（`SimulationProbeSPI.swift`、`TraceStep`、`Transition`、`Boundaries`、`TrialRunner`）に macOS 15 の型・API はなく、`@available` は `StateCheckSimulationProbe` の関数だけに付く。`@_spi` と `@available` の組み合わせ自体は既存の Core/TCA でも使われている。
- `dump-symbol-graph` の `--include-spi-symbols` はこの環境の `xcrun swift package dump-symbol-graph --help` に存在する。P3 のスクリプトの「通常グラフは差分 0、SPI グラフで候補を陽性対照」という方向は妥当だが、上の中程度 1 の追加が必要。
- `Package.swift` への `StateCheckSimulationProbeTests` の追加は、product を増やさず、既存ターゲットの依存を変えない。`StateCheckSimulationProbe` は現在 product でないターゲットであり、P3 の前提と一致する（`Package.swift:13-25`）。
- P2 と P3 は `Spikes/Phase2StoreProbe/` と `Sources/StateCheckSimulationProbe/` を共有せず、直接のファイル衝突はない。共有する `connection-probes.md` は節を分けている（ただし作成担当は上記のとおり）。

## 総評

P2 は TCA 1.26.2 の公開 API と Core の `TestSystem` にほぼ正しく接続しており、マーカー方式を避けた設計も DESIGN §11.1 に沿っている。ただし、**キャンセル後の `tearDown` が待たない**点は隔離確認の要になるため、実装前に直すべきである。テスト 3・5 の同期点も、実装者によってフレークする書き方になる余地がある。

P3 は SPI の置き場所、`TraceStep.action` の維持、v1 の読み手の拒否、Core の macOS 14 維持という骨格はよい。ただし、**Task 照合の関数が macOS 15 の非同期 `withUnsafeCurrentTask` を使っていない**ため、D1 の可用性検証が目的を果たさない。SPI 陽性対照の対象追加と、所有ファイルの調整先の明記も必要である。

## 対応（Codex）

| 指摘 | 対応 |
| --- | --- |
| PR-P2 重大 1　探索キャンセル時に `tearDown` が待たない | 直した（§3.4、§4.1 D-P2-7、§5 テスト 6・7）。探索 Task のキャンセルを継承しない非構造化 Task で最大 2 秒待つ。終了できた場合は `.incomplete(cancelled)`、期限までに隔離を確認できない場合は `.incomplete(isolationNotConfirmed)` を検査する。 |
| PR-P2 中程度 1　`observerCancelled` の意味 | 直した（§3.4、§4.1 D-P2-6、§5 テスト 6・7）。探索 Task のキャンセル時は同期境界のヒントを返し、判定を Core に任せる。 |
| PR-P2 中程度 2　`probe.effectInFlight` と最終理由 | 直した（§4.1 D-P2-6、§5 テスト 3・5）。同期再判定の理由は待ち直しに使われ、予算が尽きた場合の最終理由は `observationBudgetExceeded` と明記した。 |
| PR-P2 中程度 3　テスト 3 の解放後の同期点 | 直した（§5 テスト 3）。ゲートを解放して `awaitBoundary` の完了を待ってから同期再判定する。 |
| PR-P2 中程度 4　起動前と起動後のキャンセル | 直した（§3.3〜3.5、§4.2 I3、§5 テスト 5〜8）。ゲート到達通知で起動後を固定し、テスト 5 では取り消し時にストリームを閉じて隔離を確認する。起動前の `StoreTask.cancel()` は TCA の Store を使う別テストにし、実測した開始・到達・終了各 1 回を期待値にした。 |
| PR-P2 軽微 1　`Reducer.reduce(into:action:)` の deprecation | 直した（§3.3、§4.1 D-P2-3）。TCA 1.26.2 の宣言を確認し、`body` を `Reduce` で定義した。 |
| PR-P2 軽微 2　反例 Action の比較 | 直した（§5 テスト 1）。比較式と配列の型 `[ProbeFeature.Action?]` を明記した。型注釈が必須という点は型検査で否定できたため、比較式には追加していない。 |
| PR-P2 軽微 3　I4 とテスト 5 の違い | 直した（§4.3）。I4 は未対応 Effect の見落とし、テスト 5 は追跡済み Effect が観測時に未終了の例とした。 |
| PR-P3 重大 1　非同期 Task 照合と可用性 | 直した（§3.3、§4.1 D-P3-4、§4.2 I2、§5、§6.1）。非同期版で所有 Task を借り、別の非同期関数から照合する。関数の注釈を外した一時コピーで非同期 API 自体の可用性を検査する。 |
| PR-P3 中程度 1　SPI 陽性対照から漏れた宣言 | 直した（§6.2）。`SimulationProbeExploration` と `TraceStep.init(simulationEvent:)` を追加し、抽出した `pathComponents` で確認した。 |
| PR-P3 中程度 2　既存担当との取り込み順 | 直した（§2、§6、§8）。既存の担当と変更範囲を併記し、PR-0〜PR-12 を含む `main` に追記するため取り込み順の調整は不要とした。 |
| PR-P3 中程度 3　結果文書の作成担当 | 直した（両カードの §2・§4.3）。PR-P2 が共有文書を作り、PR-P3 は並行作業用に `connection-probes-P3.md` に自分の節を書く。オーケストレーターが共有文書に統合する。 |
| PR-P3 中程度 4　探索結果の coverage | 直した（§5）。探索は `.passed`、イベント適用と終了処理などを確認し、仕様評価の回数は再生結果の coverage で検査する。 |
| PR-P3 軽微 1　再生の手数とイベント適用回数 | 直した（§5）。入力・送信・観測が各 2 手、fixture のイベント適用は 1 回と明記した。 |
| PR-P3 軽微 2　不正入力を作る初期化子 | 直した（§3.1）。種別だけを書き換えれば、必須 payload を欠く完了ステップを作って factory 前の拒否を確認できる。両方の payload を同時に設定する初期化子を追加する提案は、このテストに不要な SPI が増えるため採用しない。 |
| PR-P3 軽微 3　fixture と実 Task の停止 | 直した（§4.3・§5）。fixture の `.parkedOnControlledWaits` で観測境界の配線を確かめ、実 Task の停止の証明は Phase 3 に残す。 |

Xcode 27.2（SDK 27.2、Swift 6.4.2）で、両カードのコード例を一時モジュールに取り出し、`-swift-version 6 -warnings-as-errors -target arm64-apple-macosx14.0` で確認した。PR-P2 は既存の TCA 1.26.2 ビルドと `main` の Core で、予算 0・探索キャンセル後の隔離成功・約 2 秒での隔離未確認・起動前キャンセルを macOS 27.2.1 上で実行した。

PR-P3 は注釈なしの実装とガードなしの呼び出しが、macOS 14 配置先でそれぞれ非同期 `withUnsafeCurrentTask(body:)` と `currentTaskMatchesItself()` の可用性診断で終了コード 1、macOS 15 配置先で終了コード 0。macOS 14 配置先でのガード付き呼び出しも終了コード 0。Task 照合は macOS 27.2.1 上で `true` を返した。SPI のパスは候補宣言を加えた一時モジュールで抽出した。カードに沿った実装 PR 全体のビルドやテストは今後の検証に含む。

## 修正の確認（Pi DeepSeek）

- 対象: Codex が修正した `docs/phase1/cards/PR-P2.md`（以下 P2）と `docs/phase1/cards/PR-P3.md`（以下 P3）、および上の「## 対応（Codex）」。
- 方法: 対応表の節番号からカードの該当箇所を読み、`Sources/StateCheckCore`（`Exploration/TrialRunner.swift`、`Exploration/Exploration.swift`、`Exploration/Results.swift`、`System/TestSystem.swift`、`Coverage/Coverage.swift`、`Replay/Replay.swift`、`Replay/ReplayRunner.swift`、`Specification/Specification.swift`、`Trace/Trace.swift`、`Internal/Boundaries.swift`）と TCA 1.26.2（`Store.swift`、`Effect.swift`、`Reducer/Reducers/Reduce.swift`）で照合した。ビルド、テスト、シンボルグラフ抽出は実行していない。したがって、コンパイル結果、実行時間、可用性診断の実際の出力、SPI の `pathComponents` は未確認で、Codex の実測記録に依存する。確かめられない箇所は「未確認」「型検査は未実施」などと書いた。
- 結果: 16 件すべて解消。重大 2 件（P2 重大 1、P3 重大 1）も、カードの記述と Core の現行実装の範囲で目的を満たす。新しい問題として、P3 の完了イベント不一致時の `sentStepCount` と実装順序に、決めておかないとテストと食い違う曖昧さが 1 件残った（末尾「新しい問題」）。

### PR-P2

| 指摘 | 判定 | 根拠・残る確認 |
| --- | --- | --- |
| 重大 1: 探索キャンセル時に `tearDown` が待たない | 解消（コード上） | P2:331-345 の `tearDown` は、`stopDelivery` → `store = nil` → `StoreTask.cancel()` の後、`Task { [tracker] in await tracker.waitUntilIdle(timeout: .seconds(2)) }.value` で待つ。非構造化 `Task {}`（`Task.init`）は作成元タスクのキャンセルを継承しない（優先度と task-local は継承する）ため、キャンセル済みの探索 Task から呼んでも子は取り消されない。子の中で走る `withTaskGroup` の `waitUntilIdle()` も非キャンセルのままなので、2 秒の待機が成立する。`tearDown` は `@MainActor` だが `waitUntilIdle` は nonisolated async なので、待機中は MainActor が解放され、Effect の `defer { tracker.end(id) }` とキャンセルハンドラーが走れる。`EffectTracker` は `@unchecked Sendable`、捕獲は `[tracker]`、戻り値は `Bool` で、Swift 6 の Sendable 条件も満たす（型検査は未実施）。判定は、隔離成功なら `TrialRunner.swift:155-162` の `.notConfirmed` 分岐に入らず `.incomplete(cancelled)`（テスト 6）、`.notConfirmed` なら同箇所で `.incomplete(isolationNotConfirmed)` になり、`end.reason` は元の `.cancelled` のまま（テスト 7）。期待どおり。残る確認: 実際のコンパイルと 2 秒の実測（Codex は macOS 27.2.1 で実行したと記録）。 |
| 中程度 1: `observerCancelled` の意味 | 解消 | P2:312-320 はキャンセル時に `.observerCancelled` を返さず `currentBoundary()` の同期ヒントを返す。Core は非 timing のヒントを待ち直しに使い、C3 の `interruption` で `.cancelled` にする（`TrialRunner.swift:297-314`）。D-P2-6（P2:396）が、`observerCancelled` は探索 Task が生きている間のアダプター自身の観測キャンセル用で、このアダプターにはその経路がないと明記した。Core の `NotQuiescentReason.Code` の意味（`TestSystem.swift:157-165`）と一致する。 |
| 中程度 2: `probe.effectInFlight` と最終理由 | 解消 | P2:396 が「同期再判定の理由は待ち直しに使われ、予算が尽きた場合の最終理由は `observationBudgetExceeded`（`isTimingDependent == true`）」と明記。テスト 5（P2:485）もその期待に変わった。テスト 3（P2:483）は同期再判定で `probeEffectInFlight` を直接見るので、Core の観測分岐（`TrialRunner.swift:296-309`）でこの理由が最終判定に残らないことと整合する。 |
| 中程度 3: テスト 3 の解放後の同期点 | 解消 | P2:483 は、`release.yield(())` と `release.finish()` の後に `await system.awaitBoundary(budget: .default)` が `.quiescent` を返してから同期再判定する形に固定した。`AsyncStream` に yield した直後に読む競合を避けている。 |
| 中程度 4: 起動前と起動後のキャンセル | 解消 | テスト 5 は、ゲート到達（キャンセルハンドラー設置後）を待ってから観測予算 0 で観測し、あとで `tearDown` の cancel によりハンドラーが `release.finish()` して終了する経路にした（P2:485, 490）。起動前キャンセルはテスト 8 に分離し、TCA の `Store` を直接使って同じ同期区間で `send` → 到達 0 → `cancel()` → `await finish()` とした（P2:488）。I3（P2:410）の期待（開始 1・到達 1・終了 1）は、キャンセル済みでも Task 本体が実行されることと `StoreTask.finish()`（`Store.swift:588-590`）に合う。テスト 5 の `.isolated` も、cancel 後のハンドラーと `.run` の `defer` で成立する。固定 sleep を使わない方針も保たれている。 |
| 軽微 1: `Reducer.reduce(into:action:)` の deprecation | 解消 | P2:199 と P2:393 のとおり `body` を `Reduce` で定義し、deprecated の `reduce(into:action:)` を呼ばない。TCA 1.26.2 の `Reduce`（`Reducer/Reducers/Reduce.swift:5-25`）は deprecated ではなく、`ReducerOf<Self>` に返せる（型検査は未実施）。 |
| 軽微 2: 反例 Action の比較 | 解消 | P2:481 に比較式と配列の型 `[ProbeFeature.Action?]` を明記した。`[.decrement]` は `Action?` へ昇格して `==` が成立するので、比較式に明示的な型注釈を足さないという Codex の判断は妥当（型検査は未実施）。 |
| 軽微 3: I4 とテスト 5 の違い | 解消 | P2:460 の §4.3 の行で、I4 を未対応 Effect の見落とし例、テスト 5 を追跡済み Effect が観測時に未終了の例と分けた。 |

### PR-P3

| 指摘 | 判定 | 根拠・残る確認 |
| --- | --- | --- |
| 重大 1: 非同期 Task 照合と可用性 | 解消（形式） | P3:191-210 は、非同期版 `withUnsafeCurrentTask` で `owner` を借り、借用が有効な間に別の非同期関数 `checkTaskIdentity` を `await` し、その中の同期版で現在 Task を取得して照合する。Phase 0 の `Spikes/TCAAdapter/Sources/TCAAdapterSpike/TaskLocal/EffectTaskLocal.swift:32-36` と `Spikes/Quiescence/Sources/Quiescence/SimulationRuntime.swift:126-132` と同じ形で、借用が await をまたぐ点が非同期版を必要とする。`@available` は外側の関数だけに付き、`checkTaskIdentity` は macOS 14 で使える。§6.1（P3:303-359）の陰性対照は、`sed '/^@available(/d'` で関数の注釈を外した実装を macOS 14 で型検査するので、関数の注釈ではなく非同期 API 自体の可用性を見る（以前は同期版だけだったため空振りだった）。残る確認: 実際の診断文と macOS 15 の成功は Codex の記録に依存。 |
| 中程度 1: SPI 陽性対照から漏れた宣言 | 解消 | P3:430-434 の `expected` に `SimulationProbeExploration`、`TraceStep.simulationEvent`、`TraceStep.init(simulationEvent:)`、`Transition.simulationEvent`、`TraceStepKind.simulationCompletion` を追加し、`spi_entries` で SPI オーバーロード 2 件も確認する。実際の `pathComponents` の形は未確認（カードに調整手順がある）。 |
| 中程度 2: 既存担当との取り込み順 | 解消 | P3:16-32 で「既存の担当（DESIGN §9.1）」「PR-P3 の変更」を列に分けた。PR-0〜PR-12 は git log で確認できる範囲でコミット済み（PR-0 `0701041`（旧 `9d4a1f9`）、PR-6 `996362a`（旧 `32d2a8d`）、PR-8a `9a59361`（旧 `663ddc7`）、PR-8b `a153c5e`（旧 `0e79a8d`）など）なので、コミット済みの `main` に追記するという判断は妥当。P2 と P3 の変更ファイルにも重なりはない。 |
| 中程度 3: 結果文書の作成担当 | 解消 | P2:37-39 が共有の `docs/phase1/connection-probes.md` を作り、P3:27-32, 236-238 が `docs/phase1/connection-probes-P3.md` に自分の節だけを書いてオーケストレーターが統合する。両カードで一致し、並行実行の上書き競合はない。 |
| 中程度 4: 探索結果の coverage | 解消 | P3:269-270 のとおり、探索は `.passed`・`appliedEvents` 1 件・`tearDownCount` 1・`.parkedOnControlledWaits` で配線を確認し、仕様評価の回数は再生の `coverage.specifications` で確認する形に限定した。`Coverage.specifications` は `SpecificationCounts`（`Coverage.swift:3-31,54`）で `satisfied` / `notApplicable` を読める。再生の 2 境界（Action、イベント）に対して、一般形は Action で `notApplicable`・イベントで `satisfied`、Action 専用のパターン形は Action で `satisfied`・イベントで `notApplicable` となり、要求された内訳と整合する。 |
| 軽微 1: 再生の手数とイベント適用回数 | 解消 | P3:270-271 で `inputStepCount`・`sentStepCount`・`observedStepCount` が各 2、fixture のイベント適用は 1 回と分けて明記した。 |
| 軽微 2: 不正入力を作る初期化子 | 解消（判断は妥当） | P3:83 と P3:272 のとおり、Action 用ステップの `kind` だけを `.simulationCompletion` に変えれば、必須 payload を欠く完了ステップを作って factory 前の `.malformedDocument` を確認できる。将来の SPI 利用者のために両 payload を同時に設定する初期化子を足す必要は、このプローブの目的にはなく、SPI を増やさない判断は妥当。 |
| 軽微 3: fixture と実 Task の停止 | 解消 | P3:251、P3:451、P3:269 で、fixture の `pendingInput != nil` → `.parkedOnControlledWaits` は観測境界の配線確認であり、実 Task の停止証明ではないと明記し、後者を Phase 3 に残した。 |

### 新しい問題

1. **P3 の完了イベント不一致時の `sentStepCount` と実装順序（軽微・要明記）。**
   - 箇所: P3:116-117（§3.2 の 3・4）と P3:271（`replayRejectsAMismatchedCompletion` の `sentStepCount == 1`）。
   - 内容: §3.2 の 4 は共通ヘルパーの順序を「C2 の中断確認、ステップの追加、送信または適用、観測」としている。この順でイベントの不一致を「適用」の中で見つけると、イベントのステップは既に `steps` に追加されており、`TrialOutcome.sentStepCount` は `steps.count`（`TrialRunner.swift:382`）なので 2 になる。テストは 1 を要求している。不一致をステップ追加の前に判定して `invalidTrace` を返すならテストは通るが、カードはその順を明記していない。
   - 修正案: 「再生のイベントは、ステップを追加する前に列挙候補と照合し、不一致なら追加せずに `invalidTrace` を返す」と §3.2 の 3 か 4 に一文で固定する。共通ヘルパーが先に追加する設計を保つなら、不一致時に追加を取り消すか、テストの `sentStepCount` を 2 に変える。実装者に選択の余地を残さない方がよい。
2. **`ReplayResult.sentStepCount` の公開コメントとのずれ（軽微・記録）。**
   - 箇所: `Sources/StateCheckCore/Exploration/Results.swift:188` は「Steps whose `send` was called」と説明する。P3 のイベント経路は `applySimulationEvent` を呼ぶステップも `steps` に積むため、SPI 再生では `sentStepCount` が「送信または適用したステップ数」になる。
   - 影響: 既存の Action 専用経路と `matchExpectation` は変わらない。SPI 利用者にだけ意味が広がる。P3 は `Results.swift` を所有ファイルに挙げていないので、カードのどれかの節にこの読み替えを書くか、Phase 3 の仕様として説明を更新する。修正案: P3 の §3.2 か §5 に「イベントステップも `steps` と `sentStepCount` に数える」と一文を足す（`Results.swift` を変えないなら、カード内の注記だけでよい）。

### 修正の確認のまとめ

16 件すべて解消。P2 の重大 1 は、非構造化 `Task` がキャンセルを継承しないことと、`waitUntilIdle` が nonisolated async で MainActor を解放することの 2 点で成立し、テスト 6・7 の期待は現行 `TrialRunner.swift:155-162` の分岐と合う。P3 の重大 1 は、非同期版 `withUnsafeCurrentTask` の借用中に別の非同期関数から同期版で照合する形になり、macOS 14 の陰性対照も非同期 API 自体の可用性を見る。カードの判断（P2 軽微 2 の型注釈を足さない、P3 軽微 2 の初期化子を増やさない）はどちらも妥当。残るのは、上の 1 件の順序の明記と、ビルド・実行・可用性・SPI 抽出の実測（Codex の記録の再現）である。
