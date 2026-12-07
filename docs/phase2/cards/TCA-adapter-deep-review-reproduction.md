# C90 — TCA アダプター精査（C77）の中程度 2 件の再現

対象は HEAD `ff47666`（旧 `2e7c69a`）。作業中に main は `a304367`（旧 `1481a72`）に進んだが、これはカードと調査文書だけのコミットで、`Sources/` と `docs/phase2/DESIGN.md` は変わっていない。C77 が読んだ `836d6ea`（旧 `6ef87ac`）とも、`Sources/` と DESIGN に差分はない。TCA は 1.26.2（`package/Package.resolved` の pin。依存はキャッシュから解決し、ネットワークは使っていない）。テストは `/private/tmp/claude-501/s/737580278225/scratchpad/x83/package/` のコピーにだけ置いた。リポジトリは変更していない（`git status` は実行前と同じ。直下に `Package.resolved` はない）。

## 0. 結論

| 件 | C77 の主張する値 | 実測（Probe ラッパー経由） | 素の `StoreSystem` で到達するか |
| --- | --- | --- | --- |
| 中程度 1（最後の観測の後） | `passed`・`.isolated` | **一致**：`passed`、`.isolated`、`end=completed`。診断 `invalidEffectSender` は tracker に残るが、どこにも報告されない | **到達しない**。Core の再判定から `tearDown` の `stopDelivery` までに中断点がない |
| 中程度 1（確認窓の中） | 記録が残らない | **一致**：`passed`、`.isolated`。`detail` は `trialTearDown` のままで、`invalidEffectSender` は記録されない | 到達する。ただし、別の本体が tearDown 時点で未終了のとき（つまり `passed` 以外の試行）に限られる |
| 中程度 2（手と手の間） | `systemError(phase: .send, stepIndex: 1, errorType: "StoreSystemError")` | **一致**：同じ値。`errorDescription = "deliveryClosed"`、`end=systemError`、`isolation=.isolated` | **到達しない**。中断点がないのは中程度 1 と同じ |

- C77 の再現の筋道は正しい。根拠のファイル:行も、軽微 7 の 1 か所を除いて正しい（§3）。
- ただし、C77 が示した窓（「Core が tearDown を呼ぶ前」「1 手目の境界の直後、2 手目の `send` の前」）は、`explore` に `StoreSystem` をそのまま渡す通常の使い方では、MainActor 上の別の処理が割り込めない。Core は `@MainActor` で、`awaitBoundary` から戻った後、再判定・`snapshot`・仕様評価・次の `send`（または `tearDown`）までを中断なしに進む。そのため、`StoreSystem.send` の `isOpen` 検査や `tearDown` の `stopDelivery` より先に、逃げた Task が走ることはない。ラッパーを挟まない自然な逃走でスイープしたところ（§2.2、24 通り）、結果は二つに分かれた。
  - 配送が開いている間に呼ばれた場合：設計どおりの `notQuiescent(observationBudgetExceeded, "invalidEffectSender, …")` になる。
  - tearDown 後に呼ばれた場合：`passed`・`.isolated` で、記録は残らない。
  - `systemError` や「最後の観測の後で、`passed` かつ診断あり」には一度もならなかった。
- 結論として、2 件とも「再現は C77 の言うとおり」だが、通常の使い方では到達しない。到達しうるのは次の三つ。
  1. 利用者や将来の Core が、`TestSystem` のラッパーで `send`・`tearDown` の前に中断点を入れた場合。
  2. tearDown の確認窓（別の本体が未終了のとき）。
  3. tearDown が返った後。現実に起きるのは主にこれで、どの修正案でも報告には反映できない。

  重大度は「中程度 → 軽微（防御の穴と文書の欠落）」に下げるのが妥当と考える。§4 に理由を書いた。

## 1. 再現テスト

### 1.1 Codex X83 版の修正点
- `@ObservableState` の展開が `Observation.Observable` を `StateCheckCore.Observation` と解決する問題：`State` と `Action` を、`StateCheckCore` を import しない別ファイル `X83ExpiredSenderFixture.swift` に移した。既存の `StoreEffectFixture.swift` も、`StateCheckCore` を import しないファイルで `@ObservableState` を使っている。
- 149 行の circular reference：型推論中に自分の `store` を参照していた。`lazy var store: StoreSystem<State, Action> = …` と型を明示して解消した。
- 期待値は Codex 版のまま変えていない。3 件ともそのまま通った。

### 1.2 追加したテスト
`X83NaturalEscapeTests.swift`：ラッパーを使わず、`explore` に `StoreSystem` をそのまま渡す。1 手目の本体が非構造化の `Task { @MainActor }` を残し、それが `yields` 回 `Task.yield()` した後に、終了済みの送信口を呼ぶ。`maxSteps` と後続の本体の有無を変えて、到達性を調べる。

コードは §6 に全文を載せた。

## 2. 実行コマンドと出力

```bash
cd /private/tmp/claude-501/s/737580278225/scratchpad/x83
bash verify.sh test --filter 'X83'      # verify.sh に実行権がないので bash で起動
# = xcrun swift test --package-path package --disable-sandbox --scratch-path run/build \
#     --cache-path run/cache --config-path run/config --security-path run/security \
#     --only-use-versions-from-resolved-file --traits TCA --filter X83
```
ログ：`/private/tmp/claude-501/s/737580278225/scratchpad/x83/c90-test.log`（Probe の 3 件のみ）、`c90-test2.log`、`c90-test3.log`（全部入り。exit 0、`Test run with 5 tests in 2 suites passed`）。

### 2.1 Probe 版（C77 の筋道どおり）
表示を短くするため、型名の接頭辞は省いた。

```
X83 afterFinalObservation verdict=passed isolation=isolated end=completed lastObservedStepCount=1 stepAttempts=1 isTimingDependent=false
X83 afterFinalObservation beforeLate=quiescent afterLate=notQuiescent(tcaBoundaryPending, "invalidEffectSender, unfinishedEffectIDs=[]") afterTearDown=notQuiescent(tcaBoundaryPending, "invalidEffectSender, unfinishedEffectIDs=[]")

X83 betweenSteps verdict=systemError(phase: send, stepIndex: 1, errorType: "StoreSystemError", errorDescription: "deliveryClosed") isolation=isolated end=systemError lastObservedStepCount=1 stepAttempts=2 isTimingDependent=false
X83 betweenSteps beforeLate=quiescent afterLate=notQuiescent(tcaBoundaryPending, "invalidEffectSender, unfinishedEffectIDs=[]") afterTearDown=(同上)

X83 duringIsolationConfirmation verdict=passed isolation=isolated end=completed lastObservedStepCount=1 stepAttempts=1 isTimingDependent=false
X83 duringIsolationConfirmation beforeLate=notQuiescent(tcaBoundaryPending, "trialTearDown, unfinishedEffectIDs=[2]") afterLate=(同じ: invalidEffectSender は記録されない) afterTearDown=notQuiescent(tcaBoundaryPending, "trialTearDown, unfinishedEffectIDs=[]")
```
3 件とも、`permittedDeliveries == 0`、`reducerArrivals == 0`、`snapshots == [0, 1]` も満たした。`.late` は reducer に届いていない。

- **中程度 1**：C77 の主張する `passed`・`.isolated` が出た。最初の診断 `invalidEffectSender` は tearDown 後も tracker に残っている（`trialTearDown` で上書きされない）。それでも隔離判定には使われない。
- **中程度 1（確認窓）**：`permitDelivery` の `guard isOpen` が先に効き、何も記録されない。C77 の記述どおり。
- **中程度 2**：C77 の主張する `systemError(send, 1, StoreSystemError)` がそのまま出た。`includeErrorDescriptions` を有効にしても `deliveryClosed` としか出ず、理由は載らない。これも C77 どおり。

### 2.2 ラッパーなしの自然な逃走（24 通り。結果を要約）

| 条件 | yields | verdict | isolation | 送信口を呼んだ時点 |
| --- | --- | --- | --- | --- |
| maxSteps 1・2、後続の本体なし | 0 | `notQuiescent(observationBudgetExceeded, "invalidEffectSender, unfinishedEffectIDs=[]")`、実時間依存 | `.isolated` | 配送が開いていて境界は `quiescent`。Core の継続が再開する前 |
| 同上 | 1, 2, 3, 4, 6, 10, 50 | `passed` | `.isolated` | tearDown の後（`trialTearDown`）。記録なし |
| maxSteps 3、後続の手も空の本体を起動 | 0–4 | `notQuiescent(observationBudgetExceeded, "invalidEffectSender, …")` | `.isolated` | 2・3 手目の観測待ちの最中（配送は開いている） |
| 同上 | 6, 10, 50 | `passed` | `.isolated` | tearDown の後。記録なし |

`systemError` も、「Core が観測を終えた後、tearDown より前」の呼び出しも、一度も起きなかった。`yields=1` で、もう tearDown の後になる。これは、Core の再判定から次の `send`／`tearDown` の閉鎖までが一つの MainActor ジョブで進むことと一致する。根拠はコードの読みと実測で、Swift の言語仕様としての保証までは確かめていない。

## 3. C77 の根拠（ファイル:行）の確認

いずれも `ff47666`（旧 `2e7c69a`）（= `836d6ea`（旧 `6ef87ac`）と同じ内容）で確認した。

| 根拠 | 判定 |
| --- | --- |
| `EffectTracker.swift:91–93`（`invalidEffectSender`） | 正しい |
| `StoreSystem.swift:95–98`（隔離判定は未終了 ID と scope だけ）、`:87` | 正しい |
| `EffectTracker.swift:84–87`（最初の理由を保持） | 正しい。実測でも `afterTearDown` に `invalidEffectSender` が残った |
| `TrialRunner.swift:262–271`（`.completed`／`.maxSteps`）、`:155`（tearDown） | 正しい |
| `EffectTracker.swift:90–91`（`guard isOpen` が送信元の検査より先） | 正しい。実測で確認 |
| `StoreSystem.swift:65`（`deliveryClosed`）、`TrialRunner.swift:349–357` | 正しい |
| 軽微 1：`StoreSystem.swift:87`、`StoreDependencyScope.swift:57, 60–64`、`PR-TCA1.md:186` | 正しい |
| 軽微 2：`EffectTracker.swift:50, 169, 116`、`PR-TCA1.md:181` | 正しい |
| 軽微 3：`StoreSystem.swift:132, 68`、`EffectTracker.swift:90`、`TrialRunner.swift:351–355` | 正しい |
| 軽微 4：`StoreSystem.swift:150–155` | 正しい |
| 軽微 5：`EffectTracker.swift:2, 25, 128` | 正しい |
| 軽微 6：`StoreDependencyScope.swift:47–54` | 正しい |
| 軽微 7：`StoreDependencyScope.swift:15–17`、`PR-TCA1.md:163` | 正しい |

**根拠の解釈で言い過ぎの点**
- 中程度 1 の「DESIGN §3.2 の表（帰属・観測に失敗する行）と §3.3 の手順 4 は、これを観測不能か隔離未確認として扱う前提で書かれている」について。
  - §3.2 の表が定めているのは「最初の診断を保持し、配送を閉じ、**観測可能へ遷移させない**」ことで、観測の側の規則である。隔離判定への反映は書かれていない。
  - §3.3 手順 3 の `.isolated` の条件は「全登録の本体終了と依存の隔離」。Probe 版の中程度 1 は、文字どおりにはこの条件を満たしている。
  - 手順 4 が扱うのは、入口で `.unobserved` に分類する経路と、観測予算を超えて残る追跡済みの本体である。逃げた送信口には触れていない。
  - したがって「契約違反」ではなく、**DESIGN が定めていない穴**と言うのが正確である。ただし趣旨の面では、§3.2「Phase 3 への接続」が「別 Task・購読・コールバックを本体の外へ逃がさない契約」としている。逃げた送信口の使用はその違反の直接の証拠で、報告から落ちるのは趣旨に反する。
- 中程度 2 の「`deliveryClosed` が想定しているのは tearDown 後の `send`」について。§3.3 手順 3 の文言は「配送を閉じた後の `send` は `.deliveryClosed`」である。§3.2 の表は「診断が入ると配送ゲートは閉じる」と書いている。文字どおり読めば、手と手の間の閉鎖でも `deliveryClosed` は**仕様どおり**になる。U2.6 (a) は観測待ちで不能が確定したときの返し方を定めたもので、`send` での扱いは書いていない。つまり「分類の一貫性の穴」であり、契約違反ではない。

## 4. 判定と意見

### 4.1 重大度
2 件とも、症状は C77 の言うとおりに再現する。ただし通常の構成（`explore { StoreSystem(...) }`）では、C77 が想定した窓に到達しない（§2.2）。到達しうる経路は次の三つ。
1. **ラッパー**：利用者が `TestSystem` を自作して `StoreSystem` を包み、`send` や `tearDown` の手前で await する場合。Core が将来、観測と `send` の間に中断点を入れた場合も同じ。
2. **確認窓**：tearDown 時に別の本体が未終了で、逃げた Task がその間に呼ぶ場合。未終了の本体が残るのは `notQuiescent`・中断・取消などで、すでに `passed` ではない試行である。影響は、`.notConfirmed` になるべきものが `.isolated` になること。その結果、縮小や後続の試行が止まらない。
3. **tearDown が返った後**：自然な逃走で最もよく起きる。報告はすでに確定しているので、アダプターのどの修正でも結果には反映できない。tracker は試行ごとに別なので配送は無害だが、逃げた Task が依存の外の共有状態に触る可能性は残る。これは DESIGN §3.3 手順 1 の「包み忘れは自動検出できない」と同じ類の、協力契約の限界である。

以上から、**中程度 1・2 とも「軽微（防御の穴と文書の欠落）」に下げてよい**と考える。ただし 3 の限界は文書に書くべきで、DESIGN §8 のリスクに「逃げた非構造化 Task は、観測待ちの最中に送信口を使ったときだけ検出される」と明記したい。

### 4.2 修正案への意見

**中程度 1 の修正案**
- **修正 1（閉鎖後も送信元の検査を先に行い、記録を残す）**：妥当。害もない。効くのは経路 2（確認窓）とラッパー経由だけで、経路 3 には効かない。「本体の寿命を超えた送信口の使用」の記録は、`diagnostic` と分けて持つのがよい。`diagnostic` は「最初の理由」の意味を保つべきで、`trialTearDown` の後に上書きすべきではないため。
- **修正 2（tearDown で `.notConfirmed(effectSenderOutlivedBody)`）**：妥当。ただし影響範囲に注意が要る。この記録は、§2.2 の `yields=0`（設計どおり観測不能になる経路）でも立つ。修正後は、そこで `isolation` も `.notConfirmed` になる。
  - verdict は `notQuiescent` のまま（`TrialRunner.swift:156–158` で維持される）なので、最終結果は変わらない。
  - 一方、縮小中の候補でこれが起きると、`isolationNotConfirmed` で縮小が止まる。安全側の変化で、筋は通る。
  - 既存の T07（`StoreEffectTests.swift:311–332`）は tearDown を検査していないので、壊れない。
  - 公開 API：`IsolationReport.notConfirmed(reason:)` の文字列が増えるだけ。Core とワイヤは変わらない。停止条件：`passed`／`incomplete` → `incomplete(isolationNotConfirmed)`、探索と縮小は停止。
- **修正 3（DESIGN §3.3 手順 3 への追記）**：必要。理由の順序（本体 → 送信口 → 依存）は妥当。

**中程度 2 の修正案**
- **(a) 閉鎖理由が `trialTearDown` 以外なら、`send` は入力を捨てて戻る**：Core もワイヤも変えずに分類を揃えられる。ただし代償が三つある。
  1. 続く `observe` は、すでに確定している診断のために観測予算をまるごと待つ（既定 2 秒）。U2.6 (a) の決定と整合はするが、無駄な待ちになる。
  2. Core は `send` の前にトレースへ手を記録する（`TrialRunner.swift:345`）。適用されなかった手がトレースに残り、`inconclusive` の選択列に「効いていない手」が入る。
  3. `isTimingDependent` が真になる。

  通常の構成では到達しないので、**いま (a) を入れる利点は小さい**と考える。
- **(b) `StoreSystemError` に理由付きのケースを足す**：公開 API の変更で、分類は `systemError` のまま。採る理由は薄い。
- **私の推奨**：コードはまず修正 1・2 だけにする。中程度 2 は次のように扱う。
  - DESIGN §3.3 手順 3 に「手と手の間に入った診断で配送が閉じている場合も `.deliveryClosed`。通常の `explore` では、観測から次の `send` までに中断点がないので起きない」と明記する。
  - 必要なら `deliveryClosed` を `CustomStringConvertible` にして、`includeErrorDescriptions` のときに閉鎖理由を出す。理由は `Error` の description に載るだけなので、enum のケースは増やさず、公開 API の破壊的変更にもならない。
  - §2.2 の自然逃走テストのうち、`yields=0` と `yields=1` の 2 点を回帰テストとして入れる。Core に中断点が入ったら気づけるようにするため。

### 4.3 軽微 7 件
一読して明らかな誤りはない。行番号もすべて正しい（§3）。補足は次の 2 点。
- **軽微 6**：「この検出は誤検知を生まない」は言い過ぎ。「依存なし」と宣言したうえで、使わないラッパーを念のため作るだけの利用者も、矛盾として検出される。誤検知と言うかは方針次第なので、「宣言と矛盾する作成を拒む」という仕様にするなら問題ない。
- **軽微 4**：`start` の直後に置く `guard tracker.isOpen` は、tearDown 後だけでなく、試行中に診断で閉じた後の本体も飛ばす。これは望ましい振る舞いだが、T08 に加えて、T05・T07 の「本体入口」計数にも影響しうる。確認が要る。

## 5. 守ったこと
- リポジトリのファイルは変更していない。`git add`・`commit` もしていない。テストは x83 のコピーにだけ置いた（`X83ExpiredSenderTests.swift` の修正、`X83ExpiredSenderFixture.swift` と `X83NaturalEscapeTests.swift` の新規追加）。
- ネットワークは使っていない（`--only-use-versions-from-resolved-file`、x83/run 下のキャッシュとチェックアウトを使用）。
- 中断点がないという判断は、Core のコード（全体が `@MainActor`、`TrialRunner.swift:362–390`）と §2.2 の実測に基づく。Swift の実行器の仕様として保証されているかまでは確かめていない。

## 6. テストコード全文

### X83ExpiredSenderFixture.swift

```swift
#if TCA
// Do not import StateCheckCore here: its `Observation` type would capture the
// `Observation.Observable` name emitted by the `@ObservableState` expansion.
import ComposableArchitecture

enum X83Action: Sendable {
    case start, late, hold
}

@ObservableState
struct X83State: Equatable {
    var starts = 0
    var late = 0
}
#endif
```

### X83ExpiredSenderTests.swift

```swift
#if TCA
import ComposableArchitecture
import StateCheckCore
@testable import StateCheckTCA
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct X83ExpiredSenderTests {
    @Test func afterFinalObservation() async throws {
        try await reproduce(.afterFinalObservation, maxSteps: 1)
    }

    @Test func betweenSteps() async throws {
        try await reproduce(.betweenSteps, maxSteps: 2)
    }

    @Test func duringIsolationConfirmation() async throws {
        try await reproduce(.duringIsolationConfirmation, maxSteps: 1)
    }

    private func reproduce(_ timing: Timing, maxSteps: Int) async throws {
        let probe = Probe(timing)
        let specification = Specification<State, Action> {
            Invariant("late-never-reaches-reducer") { $0.late == 0 }
        }
        let actions = ActionGenerator<State, Action> {
            ActionKind("start", action: .start)
        }
        let result = try await explore(specification, actions: actions, configuration: .init(
            seed: 0, runs: 1, maxSteps: maxSteps,
            observationBudget: .init(wallClock: .seconds(30)),
            output: .init(includeErrorDescriptions: true)
        )) { probe }

        let isolation = try #require(probe.isolation)
        let end = try #require(probe.end)
        let before = try #require(probe.beforeLate)
        let after = try #require(probe.afterLate)
        let final = probe.store.currentBoundary()
        print("X83 \(timing.rawValue) verdict=\(result.verdict) isolation=\(isolation) end=\(end.reason.rawValue) lastObservedStepCount=\(String(describing: end.lastObservedStepCount)) stepAttempts=\(result.coverage.exploration.steps) isTimingDependent=\(result.isTimingDependent)")
        print("X83 \(timing.rawValue) beforeLate=\(before) afterLate=\(after) afterTearDown=\(final)")

        let closed = NotQuiescentReason.Code(rawValue: "tcaBoundaryPending")
        let invalid = BoundaryResult.notQuiescent(.init(
            code: closed, detail: "invalidEffectSender, unfinishedEffectIDs=[]"
        ))
        let teardown = BoundaryResult.notQuiescent(.init(
            code: closed, detail: "trialTearDown, unfinishedEffectIDs=[]"
        ))
        #expect(isolation == .isolated)
        #expect(end.lastObservedStepCount == 1)
        #expect(result.coverage.exploration.steps == maxSteps)
        #expect(!result.isTimingDependent)
        #expect(probe.snapshots == [0, 1])
        #expect(probe.store.tracker.permittedDeliveries == 0)
        #expect(probe.store.tracker.reducerArrivals == 0)

        switch timing {
        case .afterFinalObservation:
            #expect(result.verdict == .passed)
            #expect(end.reason == .completed)
            #expect(before == .quiescent)
            #expect(after == invalid)
            #expect(final == invalid)
        case .betweenSteps:
            guard case .systemError(let failure) = result.verdict else {
                Issue.record("Expected a system error, got \(result.verdict)")
                return
            }
            #expect(failure.phase == .send)
            #expect(failure.stepIndex == 1)
            #expect(failure.errorType == "StoreSystemError")
            #expect(failure.errorDescription == "deliveryClosed")
            #expect(end.reason == .systemError)
            #expect(end.interruptedOperation == .send(stepIndex: 1))
            #expect(result.inconclusive?.lastObservedState?.starts == 1)
            #expect(before == .quiescent)
            #expect(after == invalid)
            #expect(final == invalid)
        case .duringIsolationConfirmation:
            let waiting = BoundaryResult.notQuiescent(.init(
                code: closed, detail: "trialTearDown, unfinishedEffectIDs=[2]"
            ))
            #expect(result.verdict == .passed)
            #expect(end.reason == .completed)
            #expect(before == waiting)
            #expect(after == waiting)
            #expect(final == teardown)
            #expect(probe.store.tracker.cancellationRequestedIDs == [2])
            #expect(probe.store.tracker.endedCount == 2)
        }
    }
}

private enum Timing: String {
    case afterFinalObservation, betweenSteps, duringIsolationConfirmation
}

private typealias Action = X83Action
private typealias State = X83State

@MainActor
private final class Hold {
    private let arrival = AsyncStream<Void>.makeStream()
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            arrival.continuation.finish()
        }
    }

    func waitForArrival() async {
        for await _ in arrival.stream {}
    }

    func release() {
        guard let continuation else {
            Issue.record("The second body did not reach its hold")
            return
        }
        self.continuation = nil
        continuation.resume()
    }
}

@MainActor
private final class Probe: TestSystem {
    let timing: Timing
    private let hold = Hold()
    private var expired: StoreEffect<Action>.Send?
    private(set) var beforeLate: BoundaryResult?
    private(set) var afterLate: BoundaryResult?
    private(set) var snapshots: [Int] = []
    private(set) var end: TrialEnd?
    private(set) var isolation: IsolationReport?

    init(_ timing: Timing) { self.timing = timing }

    private(set) lazy var store: StoreSystem<State, Action> = StoreSystem<State, Action>(
        initialState: State(),
        isExternalAction: { $0 != .late },
        observationClock: .init(now: { .zero }, sleep: { [unowned self] deadline in
            if deadline == .seconds(2) {
                #expect(!self.store.tracker.isOpen)
                #expect(self.store.tracker.pendingIDs == [2])
                self.callExpired()
                self.hold.release()
            }
            // Wait for cancellation. The held body, not wall time, ends confirmation.
            await StoreEffectFixture.Gate().wait()
            try Task.checkCancellation()
        }),
        configureDependencies: { _, scope in scope.declareNoDependencies() }
    ) { [unowned self] state, action in
        switch action {
        case .start:
            state.starts += 1
            return .run { send in self.expired = send }
        case .late:
            state.late += 1
            return .none
        case .hold:
            return .run { _ in await self.hold.wait() }
        }
    }

    func send(_ action: Action) async throws {
        if timing == .betweenSteps, snapshots == [0, 1] { callExpired() }
        try await store.send(action)
    }

    func awaitBoundary(budget: ObservationBudget) async -> BoundaryResult {
        await store.awaitBoundary(budget: budget)
    }

    func currentBoundary() -> BoundaryResult { store.currentBoundary() }

    func snapshot() throws -> State {
        let state = try store.snapshot()
        snapshots.append(state.starts)
        return state
    }

    func tearDown(_ end: TrialEnd) async -> IsolationReport {
        self.end = end
        switch timing {
        case .afterFinalObservation:
            callExpired()
        case .betweenSteps:
            break
        case .duringIsolationConfirmation:
            // Add a body after Core's final observation to keep the real confirmation window open.
            do {
                try await store.send(.hold)
                await hold.waitForArrival()
            } catch {
                Issue.record(error)
            }
        }
        let report = await store.tearDown(end)
        isolation = report
        return report
    }

    private func callExpired() {
        #expect(!Task.isCancelled)
        #expect(store.tracker.endedCount == 1)
        guard let expired else {
            Issue.record("The finished body did not leave a sender")
            return
        }
        beforeLate = store.currentBoundary()
        expired(.late)
        afterLate = store.currentBoundary()
        self.expired = nil
    }
}
#endif
```

### X83NaturalEscapeTests.swift

```swift
#if TCA
import ComposableArchitecture
import StateCheckCore
@testable import StateCheckTCA
import Testing

/// No forwarding wrapper: the real StoreSystem goes straight to Core. The finished body leaves an
/// unstructured MainActor Task that uses its sender after `yields` scheduler turns.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct X83NaturalEscapeTests {
    @Test(arguments: [1, 2], [0, 1, 2, 3, 4, 6, 10, 50])
    func naturalEscape(maxSteps: Int, yields: Int) async throws {
        try await run(maxSteps: maxSteps, yields: yields, laterBody: false)
    }

    /// Later steps start their own (empty) body, so Core suspends in every observation.
    @Test(arguments: [0, 1, 2, 3, 4, 6, 10, 50])
    func naturalEscapeWithLaterBodies(yields: Int) async throws {
        try await run(maxSteps: 3, yields: yields, laterBody: true)
    }

    private func run(maxSteps: Int, yields: Int, laterBody: Bool) async throws {
        let box = NaturalBox()
        let specification = Specification<X83State, X83Action> {
            Invariant("late-never-reaches-reducer") { $0.late == 0 }
        }
        let actions = ActionGenerator<X83State, X83Action> {
            ActionKind("start", action: .start)
        }
        let result = try await explore(specification, actions: actions, configuration: .init(
            seed: 0, runs: 1, maxSteps: maxSteps,
            observationBudget: .init(wallClock: .milliseconds(200)),
            output: .init(includeErrorDescriptions: true)
        )) {
            let system = StoreSystem<X83State, X83Action>(
                initialState: X83State(),
                isExternalAction: { $0 != .late },
                configureDependencies: { _, scope in scope.declareNoDependencies() }
            ) { state, action in
                switch action {
                case .start:
                    state.starts += 1
                    // Only the first body escapes.
                    guard state.starts == 1 else { return laterBody ? .run { _ in } : .none }
                    return .run { send in
                        box.escapes.append(Task { @MainActor in
                            for _ in 0..<yields { await Task.yield() }
                            box.trackerOpenAtCall = box.systems.last?.tracker.isOpen
                            box.boundaryBeforeCall = box.systems.last?.currentBoundary()
                            send(.late)
                            box.boundaryAfterCall = box.systems.last?.currentBoundary()
                        })
                    }
                case .late:
                    state.late += 1
                    return .none
                case .hold:
                    return .none
                }
            }
            box.systems.append(system)
            return system
        }
        for escape in box.escapes { await escape.value }
        let system = try #require(box.systems.first)
        // tearDown is idempotent and returns the saved report.
        let isolation = await system.tearDown(TrialEnd(reason: .completed, interruptedOperation: nil, lastObservedStepCount: nil))
        print("X83N laterBody=\(laterBody) maxSteps=\(maxSteps) yields=\(yields) verdict=\(result.verdict) isolation=\(isolation) timing=\(result.isTimingDependent) openAtCall=\(String(describing: box.trackerOpenAtCall)) before=\(String(describing: box.boundaryBeforeCall)) after=\(String(describing: box.boundaryAfterCall))")
        #expect(box.systems.count == 1)
    }
}

@MainActor
private final class NaturalBox {
    var systems: [StoreSystem<X83State, X83Action>] = []
    var escapes: [Task<Void, Never>] = []
    var trackerOpenAtCall: Bool?
    var boundaryBeforeCall: BoundaryResult?
    var boundaryAfterCall: BoundaryResult?
}
#endif
```
