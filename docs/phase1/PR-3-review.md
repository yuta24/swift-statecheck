# PR-3 レビュー

## 総評

**重大 1 件、中程度 4 件、軽微 3 件。** Core の型と既定実装は設計 §3.1・§6 と Phase 1 API スケッチに沿っている。待機は非同期、再判定とスナップショットは同期で、いずれも MainActor に隔離される。`.quiescent` と `.isolated` の既定実装は `SynchronousTestSystem` に限られる。`ReducerSystem` は同期で reducer を実行し、throw を伝播して throw 前の変更を保持する。［[Core 契約](../../Sources/StateCheckCore/System/TestSystem.swift#L19-L57)、[reducer](../../Sources/StateCheckCore/System/TestSystem.swift#L170-L193)、[API スケッチ](../../Spikes/Phase1APISketch/Sources/StateCheckCore/TestSystem.swift#L19-L57)］

`TrialEnd` は終了理由・中断した操作・最後の観測手数を表現し、`IsolationReport` は隔離の成否を返せる。境界の 3 値と開いた理由コードを備え、Core は `observationBudgetExceeded` を実時間依存と判定する。§6.4 の拒否済み待機の解放は Phase 3 の契約で、今回の中断順序の評価は §3.1 に基づく。［[終了文脈と境界型](../../Sources/StateCheckCore/System/TestSystem.swift#L61-L165)、[§6](DESIGN.md#L791-L838)］

§9.2 が PR-3 に求める `SystemTests` の合格と `classifiedAt=0 snapshot=1` の再現を確認した。T18 の三経路と、T19 の終了通知・隔離失敗・同一インスタンス再利用を駆動する入口は揃っている。T19 の中断順序を検証するには、fixture の `tearDown` が待機の解放と実際の隔離結果を表せるよう、PR-3 で修正が必要。［[完了条件](DESIGN.md#L985-L992)、[T18・T19](DESIGN.md#L929-L930)、[再現テスト](../../Tests/StateCheckCoreTests/SystemTests.swift#L193-L220)］

## 重大な問題

- **中断した試行で `.isolated` を返した後も処理が動ける。** `ScriptedSystem.swift:293–299, 409–413` の `tearDown` は配送フラグを立てて保留数を記録するだけで待機や依存を切り離さず、`.wait(gate, then: .custom { … })` で止めた `send` は `.isolated` の返却後にゲートを開くと捕捉先を書き換え、`SystemTests.swift:381–402` もゲートを手動で開いて配送が落ちることだけを確認しているため、§3.1 の順序どおり配送停止・試行依存の切り離し・所有する待機のキャンセルを行って順に記録し、隔離を確認できない処理が残る場合は `.notConfirmed` を返すようにして、手動でゲートを開かずに中断経路を検証できるようにする。［[終了処理](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L291-L299)、[send の待機](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L400-L414)、[現テスト](../../Tests/StateCheckCoreTests/SystemTests.swift#L381-L402)、[§3.1](DESIGN.md#L196-L201)、[設計レビュー重大 2](DESIGN-review.md#L16)］

## 中程度の問題

- **キャンセルされた観測が状態を進める。** `ScriptedSystem.swift:76–83, 94–124, 375–394` では `.classifyThenApply` が `gate.pass()` の `false` を捨てるため、閉じたゲートでキャンセルしても Action が適用され、`.settle` も中断後にキャンセルを調べず、さらに同じ MainActor の区間で `cancel()` の直後に `open()` すると開放が先に処理されるため、ゲートでキャンセルを優先する範囲を明示し、両境界動作が中断から戻った時点でキャンセルなら配送前に戻るようにして、既存の `.wait` とは別に回帰を検証する。［[ゲート](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L76-L124)、[境界動作](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L371-L397)、[現テスト](../../Tests/StateCheckCoreTests/SystemTests.swift#L280-L295)、[T18](DESIGN.md#L929)］
- **`observations` が前の手の再判定を使っても同時点と判定する。** `ScriptedSystem.swift:333–354, 462–466` は再判定の手数を保持せず次の待機まで再利用するため、初期境界を読んだ後に状態を変えない `send` を挟み、再判定せずスナップショットを読んでも手数 1 で `isSameInstantAsRecheck == true` になり、T18 の欠落をテストが見逃し得るので、少なくとも同じ手数の再判定をスナップショットごとに一度だけ対応付け、PR-6 の検証では生のイベント順と仕様が受け取った状態も照合する。［[イベントの集約](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L333-L354)、[同時点の判定](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L455-L467)、[§3.1](DESIGN.md#L181-L188)］
- **テストが想定したゲートに到達しないと待ち続ける。** `ScriptedSystem.swift:86–91, 127–133` の `arrived(count:)` は到着したときだけ continuation を再開するため、推測として、PR-6 の回帰で探索が対象操作を飛ばして終了するとテストは失敗を記録できず停止し得るので、到着待ちをキャンセルで解除できるようにし、統合テストでは探索が先に終了した場合も失敗として回収する。［[到着待ち](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L86-L91)、[再開処理](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L127-L133)、[制御ゲートの設計](DESIGN.md#L382-L391)］
- **reducer 内から同じシステムを読むと排他的アクセス違反で終了する。** `TestSystem.swift:178–192` は `state` を `inout` で貸したまま利用者のクロージャを実行するため、捕捉した同じ `ReducerSystem` の `snapshot()` をクロージャ内で呼ぶと MainActor 上でも実行時に abort し、同じシステムの読み取りを許すならローカルの値を `inout` に渡して `defer` で書き戻し、読み取りは直前に確定した状態を返すことと throw 時の変更保持をテストする。［[ReducerSystem](../../Sources/StateCheckCore/System/TestSystem.swift#L174-L193)、[部分変更のテスト](../../Tests/StateCheckCoreTests/SystemTests.swift#L137-L145)］

## 軽微な問題

- **fixture に渡せる整数の端点でプロセスが落ちる。** `ScriptedSystem.swift:26–29, 306–330` は任意の `Int` を初期値・加算値として受け取り、`value: Int.max` に `.increment` を送ると SIGTRAP になり、同様に `Int.min` の減算、保留数・revision・Effect 出力にも演算上の端点があるので、初期値と Effect 出力の許容範囲を明示し、状態更新をまとめて検査して範囲外はテストが検出できる失敗として返す。［[初期化](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L17-L30)、[状態更新](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L304-L330)］
- **521 行のうち操作の入口が重複している。** `ScriptedSystem.swift:183–228, 333–355, 443–475` の `pendingReason` は `boundaryOverride` と用途が重なり、`observations` の照合は PR-6 で必要な箇所に限れるため、T18/T19/T23 に用途がある明示ゲート・手数別の待機列・`.custom`・生のログ・隔離報告を軸に、`pendingReason` と観測の二重表現を整理し、スクリプトの公開可変性も統合テストが途中で変える設定に絞る。［[設定](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L183-L228)、[イベントの集約](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L333-L355)、[fixture の目的](DESIGN.md#L894-L905)］
- **送信失敗時の境界キーと終了ログの期待がテストでつながっていない。** `SystemTests.swift:246–255, 324–333, 369–379` は成功送信後の境界キーと失敗送信後の `sentCount` を別々に確認し、終了通知の重複を意図的に記録するため、失敗した `send` 直後に該当キーの待機が消費される例を fixture の単体テストに加え、各経路で作成済みインスタンスごとに `tearDownEnds == [expectedEnd]` を確認する検証は PR-6/7 に置く。［[境界キー](../../Tests/StateCheckCoreTests/SystemTests.swift#L246-L255)、[送信失敗](../../Tests/StateCheckCoreTests/SystemTests.swift#L324-L333)、[終了ログ](../../Tests/StateCheckCoreTests/SystemTests.swift#L369-L379)、[T19](DESIGN.md#L930)］

## 後続 PR への申し送り

- **PR-4・PR-5。** PR-4 の生成単体テストは固定状態で実行でき、PR-5 は現在の `ReducerSystem(initialState:reduce:)` を使える。PR-5 の `Scripted/` 以外の fixture、PR-6 のランナー、PR-7 の縮小、PR-8 の再生・出力は既存の所有区分に収まる見込み（推測）。上記の fixture 修正は §9.1 の所有どおり PR-3 側で行う。［[所有と完了条件](DESIGN.md#L963-L993)］
- **PR-6 の T18・T23。** `boundary[0]` は初期境界で、キーは `awaitBoundary` 開始時の `sentCount`（throw した `send` も数える）、配列は同じ手数で待機するたびに 1 要素消費する。`.classifyThenApply(.increment, suspendingAt: gate)` で古い通知と revision 1 の読み取りを、`.startEffect` で古い `.quiescent` と観測不能な再判定を再現できる。`.custom` から PR-0 の `TrialClock` が読む値を進め、次の `.awaitBoundaryStarted` の予算が減ることと、再判定が観測不能な間に仕様を評価しないことを確認する。予算切れを作る場合は、固定の `.report` に加えて同期再判定も観測不能に保つ。待機中に探索タスクをキャンセルした場合は C3 で `.observerCancelled` より `incomplete(cancelled)` を優先する。［[境界キュー](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L247-L279)、[制御時計](../../Sources/StateCheckCore/Internal/Boundaries.swift#L3-L16)、[チェック点と優先順位](DESIGN.md#L382-L391)］
- **PR-6・PR-7 の T19。** `snapshotFailures`、`.applyThenFail`、ゲート付き待機、生成・factory の失敗、制御時計を使って、中断箇所・終了理由・最後の観測手数を個別に照合する。factory 成功後の初期未観測では `lastObservedStepCount == nil`、最後に観測できたのが初期境界なら 0 を期待する。`Script.isolation` で `.notConfirmed` を返し、次の factory 呼出しがないことを確認する。`reusesInstanceFromCall: 1` を使った別のテストで、ランナーの重複検出と二重終了の防止を確認できる。`callCount` は失敗と再利用を含む呼出し数、`created` と `tearDownCounts` は生成したインスタンス順。縮小では元試行が `.isolated` を返した後に最初の候補が作られることと、候補での隔離失敗で次の候補へ進まず違反を保持することを確認する。［[fixture の factory](../../Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift#L477-L521)、[隔離契約](DESIGN.md#L196-L201)、[T19](DESIGN.md#L930)］
- **PR-8。** `runTrial` の既存の `TrialOutcome` に終了文脈と隔離報告があり、`NotQuiescentReason.Code` は未知のコードも保持できるため、再生と出力にこれらを利用できる見込み（推測）。今回確認した Codable は Core の理由型単体で、文書全体のワイヤ表現は PR-8 の検証対象。［[TrialOutcome](../../Sources/StateCheckCore/Internal/Boundaries.swift#L59-L75)、[理由コード](../../Sources/StateCheckCore/System/TestSystem.swift#L141-L165)、[PR-8 の完了条件](DESIGN.md#L993)］

## 確認できたこと（実行したコマンドと結果つき）

指示どおり `xcrun` を使用。共有作業ツリーの `main` には PR-1/2 の未コミット変更もあり、全テストはその状態で実行した。

```sh
xcrun swift --version
export CLANG_MODULE_CACHE_PATH="$TMPDIR/statecheck-r3-build/clang-module-cache"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
xcrun swift test --scratch-path "$TMPDIR/statecheck-r3-build" --disable-sandbox \
  --cache-path "$TMPDIR/statecheck-r3-build/cache" --config-path "$TMPDIR/statecheck-r3-build/config" \
  --security-path "$TMPDIR/statecheck-r3-build/security" --filter SystemTests
xcrun swift test --scratch-path "$TMPDIR/statecheck-r3-build" --disable-sandbox \
  --cache-path "$TMPDIR/statecheck-r3-build/cache" --config-path "$TMPDIR/statecheck-r3-build/config" \
  --security-path "$TMPDIR/statecheck-r3-build/security"
```

- `--version` は Apple Swift 6.4.2（`arm64-apple-macosx27.2.0`）。パッケージは Swift 6 言語モード。［[Package.swift](../../Package.swift#L1)、[言語モード](../../Package.swift#L29)］
- `--filter SystemTests` は終了コード 0、Swift Testing で **30 件・1 スイート合格**。ログは `$TMPDIR/statecheck-r3-build/system-tests.log`。
- 全テストは終了コード 0、Swift Testing で **61 件・4 スイート合格**。XCTest は 0 件。両ビルドのログにコンパイラの警告・エラーはなかった。ログは `$TMPDIR/statecheck-r3-build/all-tests.log`。
- 直接適合する型に `send` と `snapshot` だけを実装して標準入力から型検査したところ、終了コード 1 で `awaitBoundary`・`currentBoundary`・`tearDown` がすべて要求された。同期型の既定値と reducer の通常動作・部分変更は `SystemTests` で確認した。［[適合のテスト](../../Tests/StateCheckCoreTests/SystemTests.swift#L75-L155)］

```sh
# 標準入力には send と snapshot だけを持つ @MainActor final class を渡した
xcrun swiftc -swift-version 6 -strict-concurrency=complete \
  -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  -I "$TMPDIR/statecheck-r3-build/out/Products/Debug" -typecheck -

r3_build="$TMPDIR/statecheck-r3-build"
r3_products="$r3_build/out/Products/Debug"
xcrun swiftc -swift-version 6 -strict-concurrency=complete \
  -module-cache-path "$CLANG_MODULE_CACHE_PATH" -I "$r3_products" -parse-as-library \
  "$r3_build/review-probe.swift" "$r3_products/StateCheckFixtures.o" \
  "$r3_products/libStateCheckCore.a" -o "$r3_build/review-probe"
(cd "$r3_build" && for r3_case in stale-cancel open-cancel teardown pairing contracts overflow reducer; do
  ./review-probe "$r3_case"
done)
```

| 補助検証 | 結果 |
| --- | --- |
| `stale-cancel` | ゲートを開けずキャンセルした後に `cancelled=true hint=quiescent value=1 revision=1`。 |
| `open-cancel` | 到着後、同じ MainActor の区間で `cancel()` → `open()` と実行し、`cancelThenOpen=true`。 |
| `teardown` | 中断終了の `tearDown` が `.isolated` を返した時点で `waiters=1`。開放後は `dependencyWritesAfterTearDown=1`。 |
| `pairing` | 初期境界の後、状態を変えない `send` を挟んで再判定なしで読み、`step=1 sameInstant=true`。 |
| `contracts` | 非 `Sendable` の `State` と `Action` を MainActor 上の汎用 `TestSystem` 呼出しで使用可能。同期 factory メソッドを `@MainActor () async throws -> ScriptedSystem` に代入でき、同じ参照を再利用。未知のコードは `{"code":"future.unknown"}` で往復できた。 |
| `overflow` / `reducer` | `Int.max` からの加算で SIGTRAP（シグナル 5）、reducer 内の `snapshot()` で排他的アクセス違反の SIGABRT（シグナル 6）。 |

対象コードには `fatalError`、強制アンラップ、重複入力から辞書を一括構築する処理は見当たらなかった。到着回数、送信回数、factory 呼出し回数にも通常の整数加算があり、いずれも初期値は 0。今回オーバーフローを再現したのは初期値を指定できる fixture の状態更新。T18・T19 の探索・縮小までの統合動作は、現時点でランナーと縮小器の実装がスタブのため未検証。既存のテスト用 `observe` は毎回同一の予算を渡す簡易手順で、残り予算や判定の優先順位は PR-6 の実装で検証する。［[`observe`](../../Tests/StateCheckCoreTests/SystemTests.swift#L20-L34)、[試行ランナー](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L1-L8)、[縮小](../../Sources/StateCheckCore/Shrinking/Shrink.swift#L1)］
