# TCA アダプターの精査（Task C77）

> C90 の再現と G91 の検証で、通常の `explore { StoreSystem(...) }` では最後の観測から配送閉鎖まで、および観測から次の `send` までに送信口の使用が割り込まないことを確認し、中程度 2 件を軽微に引き下げた。PR-TCA2c では、配送閉鎖後も本体終了後の送信口使用を記録し、隔離判定までに検出した場合は `effectSenderOutlivedBody` を隔離未確認の理由に加える。手と手の間で閉じた場合の `.deliveryClosed` の扱いと検出の限界は DESIGN に追記した。 [再現（C90）](TCA-adapter-deep-review-reproduction.md) · [検証（G91）](TCA-adapter-deep-review-verification.md)

対象は HEAD `836d6ea`（旧 `6ef87ac`）の `Sources/StateCheckTCA/{StoreSystem,StoreEffect,EffectTracker,StoreDependencyScope}.swift`。並行性と正しさを中心に、Core の `TestSystem` 契約（`Sources/StateCheckCore/System/TestSystem.swift`）、`TrialRunner`（`Sources/StateCheckCore/Exploration/TrialRunner.swift`）、TCA 1.26.2 の `Core.swift`・`Effect.swift`・`Store.swift`（SwiftPM キャッシュの git から `git show 1.26.2:<path>` で読んだ）と突き合わせた。ビルド・テストは実行していない。結論はすべてコードを読んで出したもので、推測は推測と明記する。

行番号は HEAD のもの。TCA の行番号は 1.26.2 タグのもの。

## 総評

**重大 0、中程度 2、軽微 7。**

MainActor の橋、観測者の継続、終了待機の状態機械は堅い。読んだ範囲では、二重再開、取りこぼし、無限待機、`assumeIsolated` の前提崩れのどれにも至る経路は見つからなかった（根拠は §3）。

見落としていたのは「本体の終了**後**に検出した診断」の扱い。T07 の終了済み送信口（`invalidEffectSender`）は、アダプター自身が「検出して観測不能にする」と約束している契約違反である。ところが、最後に観測した境界より後でこれが起きると、試行は `passed` かつ `.isolated` で終わり、証拠が消える（中程度 1）。手と手の間で起きると、`notQuiescent` ではなく `systemError(phase: .send)` に分類される（中程度 2）。どちらも単体テスト `t07UnattributedDeclarationAndExpiredSendHaveDifferentDiagnostics` では見えない。このテストは Core を通さず、`awaitBoundary` を直接呼んでいるため。

## 1. 重大

なし。

## 2. 中程度

### 中程度 1 — 最後の観測の後に起きた終了済み送信口の使用が、隔離判定に使われず消える

**根拠**
- 終了済み送信口が使われると、`permitDelivery(from:)` が `stopDelivery(reason: "invalidEffectSender")` で診断を残す（`EffectTracker.swift:91–93`）。
- `tearDown` が隔離判定に使うのは、未終了 ID（`StoreSystem.swift:95–97`）と依存 scope の結果（`StoreSystem.swift:87, 98`）だけ。`tracker` の診断は見ていない。
- `stopDelivery(reason: "trialTearDown")` は `if diagnostic == nil` で最初の理由を残す（`EffectTracker.swift:84–87`）。ただし、その理由はどこからも報告されない。
- Core は最後の境界を観測した後、`.maxSteps`／`.completed` で `passed` を返し（`TrialRunner.swift:262–271`）、そのまま `tearDown` を呼ぶ（同 `155`）。
- 送信口が本体の外へ逃げたということは、本体の外で非構造化の処理（`Task {}` やコールバック）が生き残っていることの直接の証拠になる。DESIGN §3.2 の表（「帰属・観測に失敗する」行）と §3.3 の手順 4 は、これを観測不能か隔離未確認として扱う前提で書かれている。

**再現の筋道**（Core を通す。`maxSteps: 1`）

```swift
@MainActor final class Escape { var send: StoreEffect<Act>.Send? }
let escape = Escape()

let system = StoreSystem<S, Act>(
    initialState: .init(),
    isExternalAction: { $0 == .start },
    configureDependencies: { _, scope in scope.declareNoDependencies() }
) { state, action in
    switch action {
    case .start: return .run { send in escape.send = send }  // 本体はすぐ戻る
    case .late:  state.count += 1; return .none
    }
}
// 1. 初期境界 quiescent → send(.start) → 本体 start/end → quiescent → 仕様評価 → .maxSteps（passed）
// 2. Core が tearDown を呼ぶ前に MainActor 上で escape.send?(.late) が走る
//    （テスト用の TestSystem ラッパーが、境界の観測直後に呼べば決定的に再現できる。
//     t04CoreRechecks… の afterFirstQuiescent と同じ作り）
// 3. permitDelivery が invalidEffectSender を記録して false を返す
// 4. tearDown(.completed): bodies は空、scope は宣言済み → .isolated
//    → 最終 verdict は passed、isolation も .isolated。逃げた処理の証拠が残らない
```

Core を通さない最小版も作れる。`send(.start)` → `awaitBoundary == .quiescent` → `escape.send!(.late)` → `tearDown(completed)` が、現状では `.isolated` を返す。

`tearDown` の後（2 秒の確認窓の最中）に逃げた送信口が呼ばれると、さらに悪い。`permitDelivery` の `guard isOpen` が送信元の検査より先にあるため（`EffectTracker.swift:90–91`）、証拠そのものが記録されない。

**修正案**
1. `EffectTracker` に、配送閉鎖とは別の「本体の寿命を超えた送信口の使用」の記録を持たせる。`permitDelivery` では送信元 ID の検査を `isOpen` の検査より先に行い、閉鎖後でも記録だけは残す（配送はしない）。
2. `tearDown` の確認タスクで、この記録があれば `failures` に `effectSenderOutlivedBody`（名前は案）を加え、`.notConfirmed` にする。順序は `effectBodiesUnfinished` → 本件 → 依存の理由、とする。
3. DESIGN §3.3 手順 3 の「本体と依存」の理由一覧に追記する。

### 中程度 2 — 手と手の間で起きた送信口の違反が、`notQuiescent` ではなく `systemError(phase: .send)` になる

**根拠**
- 中程度 1 と同じ経路で、診断が「ある境界を観測した後、次の `send` の前」に入った場合の話。`StoreSystem.send` は `tracker.isOpen` が偽だと `StoreSystemError.deliveryClosed` を投げる（`StoreSystem.swift:65`）。
- Core はこれを `systemError(error, phase: .send, …)` にする（`TrialRunner.swift:349–357`）。理由（`invalidEffectSender`）は error に載らない。`includeErrorDescriptions` を有効にしても、`deliveryClosed` としか出ない。
- DESIGN §3.2 の表は、帰属・観測の失敗を「最初の診断を保持し、観測可能へ遷移させない」と定めている。U2.6 (a) は、その結果を `observationBudgetExceeded` と `detail` で返すと決めている。`deliveryClosed` が想定しているのは、DESIGN §3.3 手順 3 にあるとおり tearDown 後の `send` である。

**再現の筋道**：中程度 1 のテスト用ラッパーで `maxSteps: 2` にし、1 手目の境界の直後に `escape.send?(.late)` を呼ぶ。Core の 2 手目の `send` が `deliveryClosed` を投げ、最終 verdict は `systemError(phase: .send, stepIndex: 1, errorType: "StoreSystemError")` になる。

**修正案**（どちらかを選ぶ）
- (a) **推奨**：`send` で、閉鎖理由が `trialTearDown` 以外なら投げずに入力を捨てて戻る。続く `observe` が U2.6 (a) の経路で `observationBudgetExceeded` と `detail`（`invalidEffectSender, unfinishedEffectIDs=[]`）を返す。tearDown 後は従来どおり `.deliveryClosed` を投げる。この場合、DESIGN §3.3 手順 3 の文言を「tearDown 後の send」に限定する必要がある。
- (b) `StoreSystemError` に理由付きのケースを足す。ただしこれは公開 API の変更で、分類としては `systemError` のまま残る。

## 3. 問題なしと判断した点と根拠

### 3.1 MainActor と非隔離境界
- **`assumeIsolated`**（`StoreSystem.swift:54, 56`）：試行の reducer を呼ぶのは `RootCore._send` だけ（TCA `Core.swift:116`）。`RootCore` は `@MainActor` の `Core` に適合する（同 `9–10`）。Store は外へ公開しない（`StoreSystem.swift:22`）。Effect 応答の入り口は二つ。一つは `.run` の `Task { @MainActor … }` から呼ばれる `Send`（同 `159, 184–186`）。もう一つは `.send` の `Just` を `UIScheduler` で受ける経路（同 `125–142`）で、これはメインキュー上でだけ即時に配送される。アダプターは後者を `isOnStoreMainQueue()` で確かめ、メインキュー外なら診断を残して `.none` を返す（`StoreSystem.swift:128–131`）。そのため、試行の reducer が MainActor の外で呼ばれる経路はない。
- **Sendable**：`StoreEffect.Operation` の関連値はすべて `Sendable`（`StoreEffect.swift:21–26`）。`StoreDelivery.run` の送信口のクロージャが捕捉するのは、MainActor のクラス、`Int`、TCA の `Send`（`Sendable`、TCA `Effect.swift:181`）だけ（`StoreSystem.swift:152–155`）。`wrapAsync` は `Input/Output: Sendable` を要求し、MainActor の `callAsync` へ移る（`StoreDependencyScope.swift:26–40`）。抜けは見当たらない。
- **配送ゲートの TOCTOU**：閉鎖（`stopDelivery`）、入り口（`acceptArrival`）、変換（`adapt`）、送信（`permitDelivery`）はすべて MainActor の同期区間で動く。`reduce` の前後で `isOpen` を二度見ている（`StoreSystem.swift:117, 123`）。

### 3.2 観測者の継続（二重再開・取りこぼし・無限待機）
- **再開は一度だけ**：再開の経路は `finishObserver` の一か所だけで、辞書から `removeValue` してから `resume` する（`EffectTracker.swift:232–236`）。そのため、タイマー、取消、状態変化、tearDown が重なっても、再開は一度しか起きない。
- **取消が登録より先に来る場合**：`Task.isCancelled` の検査（`:116`）から `withTaskCancellationHandler` に入るまでの間に取消が届くと、`onCancel` は登録前に走り、MainActor の Task は後回しになる。その後、継続の本体で登録した直後の `resolveObservers()`（`:156`）が `cancelled` フラグを見て、その場で解放する（`:215–217`）。後から来る Task は ID が見つからず何もしない。取りこぼしはない。
- **タイマーとの順序**：タイマーは `Task { @MainActor }` なので、継続の本体がこの同期区間で `observers[id]` を設定し終えるまで実行されない（`:132–155`）。
- **無限待機**：本番の時計は `ContinuousClock` で、期限は必ず来る。期限の判定は、`register`、`end` の前後、`stopDelivery` の各時点でも行う（`:61, 75–81, 85`）。MainActor が混んでタイマーが遅れても、遅れて届いた終了が予算切れの証拠を消すことはない（`:74–76`）。tearDown の待機も、`bufferingNewest(1)` のストリームとタイマーで期限が上限になる（`:168–202`）。待ち始める前に全本体が終わっていても、バッファに入った値が返る。
- **探索 Task の取消との独立**：tearDown の待機は、取消を引き継がない非構造化の `Task { @MainActor }` で行う（`StoreSystem.swift:94`）。

### 3.3 EffectTracker の状態機械
遷移は `registered → running → (除去)` の一方向だけ（`:63, 68–69, 77–78`）。TCA 1.26.x では、`.run` の Effect は `_send` の中で必ず `Task` 化され（TCA `Core.swift:157–197`）、取消済みでも本体は起動する（PR-P2 I3、T08）。`defer` は終了を一度だけ記録する（`StoreSystem.swift:151`）。したがって、`start`/`end` の `precondition` に到達する経路は TCA 1.26.x にはない。予算切れ（`budgetFailure`）と診断は一度入ると消えず、`currentBoundary()` はまず予算切れを返す（`:107–112`）。この 2 点は DESIGN §3.2 と一致している。

### 3.4 StoreDependencyScope
同期の `wrap` は MainActor 上で `checkOpen` から実体の呼び出しまでを行い、閉鎖も MainActor 上で起きる（`StoreDependencyScope.swift:15–22, 60–61`）。そのため、閉鎖後に実体へ届く経路はない。`wrapAsync` は入り口と戻り値の前で検査する（`:36–39`）。suspend 中に閉鎖された場合は利用者の `checkOpen()` に委ねる、という設計どおりの限界は文書にある（DESIGN §3.3 手順 1）。依存は Store 初期化時に一度だけ `withDependencies` で設定され（TCA `Store.swift:145–155`）、`Effect.run` が生成時の値を `withEscapedDependencies` で持ち出す（TCA `Effect.swift:102–105`）。そのため、本体からも試行の依存が見える。

### 3.5 Core の契約との整合
- 境界のヒントと同期の再判定：`currentBoundary()` と `snapshot()` は同期で、MainActor の中だけで読む（`StoreSystem.swift:75–80`）。
- tearDown は一度だけ評価され、二回目以降は保存した Task の値を返す（`:83, 101`）。閉鎖 → scope の切断 → 取消の記録 → `StoreTask.cancel()` → Store の解放、という順序は `TestSystem.swift:41–43` と DESIGN §3.3 手順 2 に一致する。
- 観測者の取消：探索 Task の取消では、現在の境界を返すだけで予算切れを新しく作らない（`:116, 158–162`）。これは `TrialRunner.swift:371–386` が求める優先順位と一致する。

## 4. 軽微

### 軽微 1 — `markIsolationUnconfirmed` が凍結されるのは「報告の確定後」ではなく「tearDown の開始時」
`close()` は tearDown の入り口で理由を確定し（`StoreSystem.swift:87`、`StoreDependencyScope.swift:60–64`）、それ以後の申告は `isOpen` の検査で無視される（`:57`）。カード §4.3 手順 2（`PR-TCA1.md:186`）は「終了報告を確定した後は申告によって結果を変更しない」と書いている。実際には、2 秒の確認窓の中で、まだ動いている本体が自分の逃げた経路を申告しても反映されない。**修正案**：文書を実装に合わせるか、確認タスクの終わりで `outsideGateReason` を読み直す。後者の場合、閉鎖後の申告を受け付ける専用の窓が要る。

### 軽微 2 — 取消を要求した ID を記録しているが、報告にも診断にも出ない
`cancellationRequestedIDs` は記録されているが（`EffectTracker.swift:50, 169`）、使われるのは `awaitBoundary` が即座に戻るかの判定（`:116`）だけ。カード §4.2 手順 4（`PR-TCA1.md:181`）は「未終了が制御外待機で続く場合と取消要求済みの ID は区別する」と書いている。いまは `detail` の理由 `trialTearDown` から間接的に分かるだけ。**修正案**：文書をそう書き直すか、`effectBodiesUnfinished` に「取消要求済み」を添える。

### 軽微 3 — 探索 Task が取り消されると、同期の `.send` が診断なしで捨てられる
同期の `.send` の `permitDelivery`（`StoreSystem.swift:132`）が見る `Task.isCancelled`（`EffectTracker.swift:90`）は、`StoreSystem.send` を呼んだ探索 Task のもの。T09 の形（reducer の中で探索 Task が取り消される）では、内部応答が黙って落ち、本番の Store と状態がずれる。この直後に `send` が `CancellationError` を投げて試行は `cancelled` で終わるため（`StoreSystem.swift:68`、`TrialRunner.swift:351–355`）、判定には影響しない。ただし `lastObservedState` を使う縮小や再生の診断で混乱の種になり得る（推測）。**修正案**：同期の `.send` では `Task.isCancelled` を見ないか、見て捨てる場合は理由を記録する。

### 軽微 4 — tearDown の後に起動した本体も、利用者の `operation` に入る
`StoreDelivery.run` は、`start` の後に無条件で `operation` を呼ぶ（`StoreSystem.swift:150–155`）。起動前に取り消された本体（I3）も、利用者コードに入って依存のラッパーまで到達する。T08 はこれを「ラッパーの入口 1」として意図的に固定しており、カード §4.3 手順 3 は「運よく飛ばされることに依存しない」方針をとっている。ただし、`start` の直後に `guard tracker.isOpen, !Task.isCancelled else { return }` を置けば、試行の外で利用者コードを走らせる面を決定的に減らせる。本体の終了は `defer` で記録されるので、隔離の証拠も変わらない。**判断が要る**：採るなら T08 の期待値（ラッパーの入口 1 → 0）とカード §4.3 手順 3 を改める。

### 軽微 5 — `import os`／`OSAllocatedUnfairLock` は Darwin 専用
`EffectTracker.swift:2, 25, 128` は Linux でコンパイルできない。trait が無効ならモジュールは空なので、現行の CI には影響しない。DESIGN §8 は Linux のアダプター対応を「未検証」としている。どちらの選択肢でも書く場所は §8 になる。対応する前提なら `Synchronization.Mutex`（macOS 15 以上）か、`NSLock` を包むものに置き換える。対応しないなら「Linux は対象外」と明記する。

### 軽微 6 — 二つの肯定宣言が区別できず、矛盾も検出しない
`declareNoDependencies()` と `declareAllDependenciesWrapped()` は同じフラグを立てる（`StoreDependencyScope.swift:47–54`）。「依存なし」と宣言しておきながら `wrap`／`wrapAsync` を作る、という矛盾も黙って `.isolated` になる。宣言はいつでも呼べる（例：本体の中）。**修正案**：宣言の種類を保持し、`declareNoDependencies` の後にラッパーが作られたら `dependencyOutsideGate`（または専用の理由）にする。ラッパーは `configureDependencies` の中で作るので、この検出は誤検知を生まない。

### 軽微 7 — `wrap` の戻り値が `@MainActor` なので、非隔離の同期キーに `assumeIsolated` で橋を架ける誤用が起きやすい
`wrap` の戻り値は `@MainActor @Sendable (Input) throws -> Output`（`StoreDependencyScope.swift:15–17`）。TCA の依存クライアントの多くは非隔離の同期クロージャなので、利用者はつい `{ MainActor.assumeIsolated { try wrapped($0) } }` と書く。本体の中の非隔離 async ヘルパーや子 Task から呼ばれると、これはクラッシュする。カード §4.1（`PR-TCA1.md:163`）は「全呼び出しが MainActor 上と確認できる箇所に限り」と注意している。PR-TCA3 の導入ガイドでは、この書き方を例に出さず、キーを async にする案を先に示すべき。

## 5. テストの提案

| 提案 | 目的 | 置き場所の案 |
| --- | --- | --- |
| 逃げた送信口を最後の境界の後に呼び、Core の結果と tearDown を検査する | 中程度 1。修正後は `.notConfirmed(effectSenderOutlivedBody…)`、`stoppedBy == .isolationNotConfirmed` になることを確認する | `StoreIsolationTests`（t04 と同じラッパーで決定的に呼ぶ） |
| 手と手の間で逃げた送信口を呼び、2 手目の分類を固定する | 中程度 2。修正 (a) なら `notQuiescent(observationBudgetExceeded, detail: "invalidEffectSender, …")` | `StoreEffectTests`（T07 の拡張） |
| tearDown の確認窓の中で逃げた送信口を呼ぶ | 中程度 1 の修正 1（閉鎖後も証拠を記録する）を確認する | `StoreIsolationTests` |
| 注入時計の `now` の中で `withUnsafeCurrentTask { $0?.cancel() }` を呼び、`awaitBoundary` の早期の検査と取消ハンドラの間で取消を起こす | §3.2 の「取消が登録より先」の経路を決定的に固定する。継続が一度だけ再開され、予算切れを新しく作らないことを確認する | `StoreEffectTests`（T06） |
| 期限を過ぎた観測者のタイマーを止めたまま `register()` を起こす | `register` の中の `resolveObservers()`（`EffectTracker.swift:61`）が、新しい ID を追加する前の未終了 ID で予算切れを確定することを確認する（`t06BodyEndingAtDeadline…` の `end` 版に対応する `register` 版） | `StoreEffectTests`（T06） |
| `tearDown` を並行して 2 回呼ぶ | 2 回目が同じ Task の値を返し、scope の閉鎖が一度だけであることを確認する（`StoreSystem.swift:83, 101`） | `StoreIsolationTests` |
| tearDown 後の `awaitBoundary` | `cancellationRequestedIDs` による即時の戻り（`EffectTracker.swift:116`）と、`trialTearDown` の `detail` を確認する | `StoreIsolationTests` |
| `synchronousEffectOffMainQueue` | いまは到達するテストがない。`isOnStoreMainQueue` を内部で差し替えられるようにし、閉鎖と `.none` を確認する | `StoreEffectTests`（T04） |
| `declareNoDependencies` とラッパーの併用 | 軽微 6 の修正を採るなら、その回帰テストとして置く | `StoreIsolationTests`（T08） |

## 6. まとめ

公開済みのアダプターの中核（橋、追跡器、終了待機、依存ゲート）に、正しさを損なう競合は見つからなかった。中程度の 2 件は、逃げた送信口の検出を「観測を待っている間」しか結果に反映しない、という同じ根から出ている。手当ては二つ。`tearDown` で隔離の証拠として扱うこと（中程度 1）と、手と手の間の診断を `systemError` ではなく観測不能の経路に乗せること（中程度 2）。どちらも Core を変えずにアダプターと文書だけで直せる。ただし、中程度 2 の (a) は DESIGN §3.3 手順 3 の `.deliveryClosed` の意味を狭めるので、文書の改訂と合わせて判断する。
