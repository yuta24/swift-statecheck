# Phase 0 Task A — 観測境界と A/B 完了順序

## 検証できた事実（実行したコマンドと結果つき）

CONCEPT.md §9 の暫定定義は、**状態に影響する処理の起動・終了・待機・再開をすべて計測できる範囲では、Swift Concurrency の公開 API で実装できる**。PoC では Plain Swift の Store とランタイムを `@MainActor` に置き、各 Effect は自身の Task から制御 Dependency と仮想 Clock を逐次呼ぶ。探索側も同じ actor を使い、入力または完了を一つ適用し、境界を待ってから状態を読む。Effect 内の Action 送信は同期的に reducer に届く。Effect ID を引数から外した今回の実装は、呼び出し元の Task を照合するため macOS 15 以降の公開 API を使う。

### 走行中セグメントの追跡

1. Effect の Task を生成する前に、その Effect を `.running` として登録する。起動待ちの Task も走行中に含まれる。
2. Dependency または Clock の continuation を登録する同期区間で `.parked` に更新する。この区間から先は、再開されるまでアプリの処理が進まない。保留イベントの登録と通知の間に actor が切り替わる箇所はない。
3. 完了・失敗・キャンセル・仮想時間の進行は、同じ actor 上で保留イベントを取り出す。Effect を `.running` に戻してから `resume` を呼ぶため、再開の予約から実際に次の処理が走るまでの間も観測境界は成立しない。
4. 再開した Effect が Action を送ると、reducer が返す新しい Effect はその場で走行中に登録される。元の Effect は `defer` まで登録が残る。新しい Effect が初回の待機点に着くか終了して初めて、他の走行中セグメントもなければ境界になる。

走行中の Effect と未処理のキャンセルがなく、待機の所有者を照合できた場合に `.quiescent` を返す。待機中の観測者には、待機登録または Effect 終了を契機に continuation で通知する。`Task.yield`、固定時間の待機、ポーリングは同期に使っていない。実時間の `ContinuousClock` は観測予算の計測とタイムアウト通知に使う。制御外の `Task.sleep` は、観測不能を再現するテストにだけ含め、予算切れの確認後にキャンセルする。

### キャンセルと観測境界

修正前の回帰テストでは、A が Dependency 待機中に `queryChanged("ab")` を送った直後、予算ゼロの観測で B だけが走行中として報告された。旧実装の `Task.cancel()` はキャンセルハンドラから actor に処理を依頼していたため、A の continuation がまもなく再開される時点で A は `.parked` のままだった。

修正後、reducer が前回分を置き換える Effect を返すと、Store は同じ actor 上で `runtime.cancel(effectID)` を呼ぶ。待機中の A を `.running` に戻し、保留イベントを一度だけ取り出して `CancellationError` で再開し、Task もキャンセルする。B の起動直後の診断には A と B が両方含まれる。その後の最初の境界では A がキャンセル Action を送り終え、B だけが保留に残る。

追跡済み Task に対して外部から直接 `Task.cancel()` を呼んだ場合も、ランタイムが保持するハンドルの `isCancelled` を境界判定時に読むことで、キャンセルハンドラが actor に届くまでの間は走行中として扱える。予算ゼロの観測で、A の待機がまだ一覧に残る状態でも `.notQuiescent` を返した。外部キャンセルが判定の途中や判定後に発生する場合、スナップショットまでの安定性には入力の直列化が必要になる。

結果は actor 上で最初にイベントを取り出した操作で確定する。直接の `Task.cancel()` では、ハンドラの actor 到着前に完了が勝つことがある。検索 Effect は応答を送る直前に `Task.checkCancellation()` を行うため、この場合も置き換え後の応答を抑止する。同じ actor ターンで A の continuation を再開してから置き換えるテストで確認した。二重再開は、保留エントリを取り出せた操作だけが再開することで防ぐ。

### Dependency の署名と TaskLocal

`runtime.start` は TaskLocal に Effect のコンテキストを設定する。検索の Dependency は `(String) async throws -> SearchResult` のまま注入し、制御実装が TaskLocal を読む。同じ Effect の中で続けて二件のリクエストを完了し、両方の再開が同じ Effect に計上されることを確認した。仮想 Clock の呼び出しにも Effect ID は要らない。

`async let` と `TaskGroup` の子はいずれも親のコンテキストを継承する。子が最初に待機を登録する時点で親はまだ `.running` になり得るため、親がすでに `.parked` かどうかだけでは見分けられない。今回の PoC では、`withUnsafeCurrentTask` の非同期クロージャの実行期間内で、actor 上から Effect 本体と呼び出し元の Task の同一性を比較する。呼び出し元の参照は同期クロージャの中でだけ使い、Effect 本体の参照を使う照合関数は非同期クロージャを抜ける前に破棄する。

各方式で子二本が継承した親 ID を検出し、二件とも待機登録前に拒否した。観測は `.unsupportedWait(.inheritedEffectContext(...))` を理由に `.notQuiescent` を返し、子と親の終了後も試行に診断を残す。所有者を確認する API が利用できない macOS 14 では、制御待機を `.taskIdentityUnavailable` で拒否する実装とした。

### 検索デモ

`queryChanged("a")`、`queryChanged("ab")` を順に送り、各境界でリクエストを列挙した。A は `search#1`、B は `search#2`。候補一覧に対する添字列 `[0, 0]` と `[1, 0]` が二つの完了順序に対応する。最新の検索が処理中の間は結果を非表示にする仕様とし、初期状態と各操作後の境界で、表示結果があればそのクエリを最新クエリと比較した。

| 完了順序 | バグ版 | クエリ照合による修正版 | キャンセルによる修正版 |
| --- | --- | --- | --- |
| A → B | 違反なし。A の完了時は非表示、B の完了時に `ab` を表示 | 違反なし | A の完了を観測してから `queryChanged("ab")` を送り、B が `ab` を表示 |
| B → A | 違反あり。B が表示した `ab` を A の `a` が上書き | 違反なし。`ab` の表示を維持 | `queryChanged("ab")` で A をキャンセル。B の後に届く A の完了は `false` となり、表示は `ab` |

バグ版とクエリ照合版の計4通りで、同じ選択列を各1,000回再実行した。初期状態、操作、完了 ID と結果、保留リクエスト一覧、状態を含むトレースと違反判定が、各ベースラインと全回一致した。キャンセル版では A が先に完了する場合と A の完了が遅れて届く場合を個別に検証した。観測予算切れは `SearchRunError.notQuiescent` として扱う。

### 実行環境とコマンド

一時ディレクトリの表記は [検証記録のパス表記](../README.md) を参照。

`Spikes/Quiescence/` で実行。ホストは macOS 27.2.1、`xcodebuild -version` は Xcode 27.2 (27B52)、`xcrun swift --version` は Apple Swift 6.4.2。パッケージは tools-version 6.2、配置先 macOS 14.0、Swift 6 language mode、外部依存なし。今回のビルド出力は `$TMPDIR` に置いた。

| コマンド | 結果 |
| --- | --- |
| `xcrun swift test --scratch-path "$TMPDIR/quiescence-followup-normal" --filter replacingSearchKeepsCancelledEffectRunningUntilItExits` | 修正前は終了コード1。走行中の一覧に A が欠落。キャンセル経路の変更後は終了コード0 |
| `xcrun swift build --scratch-path "$TMPDIR/quiescence-followup-normal"` | 終了コード0、警告なし |
| `xcrun swift test --scratch-path "$TMPDIR/quiescence-followup-normal"` | 終了コード0、警告なし。Swift Testing 13テスト（引数展開後21ケース）成功 |
| `xcrun swift test --scratch-path "$TMPDIR/quiescence-followup-tsan" --sanitize=thread -Xswiftc -sanitize=thread` | 終了コード0、警告なし。13テスト成功、Thread Sanitizer の報告なし |

初回 PoC で試したサンドボックスと Thread Sanitizer のオプションは次のとおり。

| コマンド | 初回 PoC の結果 |
| --- | --- |
| `xcrun swift test --scratch-path .build/tsan-flags -Xswiftc -sanitize=thread` | ビルド成功。テスト起動時に `Interceptors are not working` と signal 6 で終了。テスト未実行 |
| `xcrun swift test --scratch-path .build/tsan --sanitize=thread` | 終了コード0。8テスト成功、Thread Sanitizer の報告なし。`nm -u` でテストバンドルの `__tsan_init` と読み書きの計測用シンボルを確認 |
| `xcrun swift test --scratch-path .build/tsan-combined --sanitize=thread -Xswiftc -sanitize=thread` | 終了コード0、警告なし。8テスト成功、Thread Sanitizer の報告なし |
| `CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache" xcrun swift build --disable-sandbox --scratch-path .build --cache-path .swiftpm-cache` | 終了コード0。ユーザー領域の SwiftPM `configuration` と `security` にアクセスできず、ユーザー単位のキャッシュ機能を無効化したという警告あり |

初回の `-Xswiftc` 単独実行で表示された案内に従い、`DYLD_INSERT_LIBRARIES` で TSan dylib を先行ロードし、`TSAN_OPTIONS=halt_on_error=1` を設定した再試行では、`~/.cache/clang/ModuleCache` への書き込みが拒否され、マニフェストのコンパイルで失敗した。

## 未検証・推測

- TCA の具体的な Store、Reducer、Effect、TestStore のラップ方法と公開 API での実現性は、この PoC では検証していない。
- 子 Task ごとの起動・待機・再開・終了と、親の join を明示する `runtime.spawn` / `join` は未実装。子に独立したセグメントを割り当て、親の join も管理下の待機点にできれば、対象を広げられる可能性がある。
- macOS 14.0 向けのビルドは成功した。macOS 14 の実機での拒否経路と、プロセス全体のヒープリークは未検証。競合テストでは各 Effect の終了と保留エントリの解消を確認した。

## 制約・既知の問題

- 子 Task を検出できるのは、子が制御 Dependency または仮想 Clock の待機を試みた時点。親が先に制御下で停止し、子がまだ計測点に達していない場合、その子の存在は把握できない。試行内で状態に影響する子 Task は起動時点から追跡する必要がある。
- 追跡済み Effect が実時間 sleep、制御外の I/O、または未計測の Task の join に入ると、その Effect は走行中のまま残る。計測経路を一切通らず独立して動く Task の存在や、そのキャンセルは観測できない。予算の通知にも actor が必要なので、actor を占有する同期ループはこのタイムアウトで中断できない。
- ID の連番は、同一ランタイムで実際に登録された順序に従う。検索デモでは入力ごとの境界で順番を固定した。ネイティブの並行 Task の登録順や、同一の仮想時刻で再開した複数 Task の実行順には決定性を保証しない。

## 設計上の推奨

- Phase 3 の最初の対象は、ランタイム経由で起動・終了・キャンセルし、制御 Dependency と仮想 Clock を Effect 内で逐次使う構成とする。探索側は一度に一つの入力・完了を適用し、境界の判定からスナップショット取得まで外部入力を直列化する。観測予算切れと未対応の待機は、仕様違反や違反なしと区別する。
- TCA アダプターでは、Effect の開始・終了・キャンセルを公開 API で観測できることと、Effect が送る内部 Action から次の Effect が登録されるまで境界が成立しないことを接続条件とする。Dependency と Clock を注入し、外部 Action と内部応答を区別して、試行終了時のキャンセルと新しい Store への隔離も確認する。
- 並行子 Task を扱う段階では、子ごとの起動登録に加えて、親が join に入る条件と子の完了で親を走行中に戻す条件を定義する。これらの計測点を備えた構成で、子の開始順とイベント選択順の両方を検証する。

## 実行したテスト一覧と結果

以下は今回の通常実行と Thread Sanitizer 実行で成功した。

| Swift Testing | 確認内容 | 結果 |
| --- | --- | --- |
| `searchFindsOnlyTheStaleOverwrite` | バグ版と修正版、各2順序の不変条件と実際の完了 ID | 4ケース成功。バグ版 B → A の最終境界だけ違反 |
| `sameChoicesReplayIdenticallyOneThousandTimes` | 各ケースをベースラインと比較 | 4ケース成功、計4,000回の再実行が一致 |
| `replacingSearchKeepsCancelledEffectRunningUntilItExits` | B の入力直後と最初の観測境界 | 修正前は A の欠落で失敗。修正後は A のキャンセル Action が境界までに到達 |
| `cancellationBasedSearchHandlesBothResponseOrders` | A の完了が先に確定する場合と遅れて届く場合 | 2ケース成功。遅れて届いた A は拒否し、結果は `ab` |
| `replacementSuppressesAnAlreadyResumedResponse` | 同じ actor ターンで A を再開した直後に置き換え | 成功。A の成功結果を反映せず、キャンセル Action を受領 |
| `resumptionAndReducerSpawnAreAccountedForBeforeTheNextBoundary` | Task 起動待ち、再開直後、内部 Action が生成した次の Effect | 成功。次の Effect の待機または終了まで観測を保留 |
| `sequentialDependencyCallsUseTheSameEffectWithoutPassingAnID` | 同一 Effect の二件の Dependency 呼び出し | 成功。再開を同じ Effect に計上 |
| `virtualSleepWakesOnlyAtItsDeadlineAndSupportsCancellation` | 仮想時刻の期限前・到達時と、次の sleep のキャンセル | 成功。期限で再開し、キャンセルしたタイマーは保留一覧から消えた |
| `uncontrolledRealSleepExceedsTheObservationBudget` | 実時間 sleep を含む Effect を25 ms の予算で観測 | 成功。走行中 Effect 付きの `.notQuiescent` |
| `dependencySupportsFailureAndBothCancellationOrderings` | 事前キャンセル、キャンセル先着、完了先着、型付き失敗 | 成功。最初に確定した結果を一度だけ受領 |
| `racingCancellationAndCompletionResumeExactlyOnce` | 別 Task からのキャンセルと完了を500回競合 | 成功。全回で結果は一件、保留は空、Task は終了 |
| `rawCancellationIsVisibleBeforeTheHandlerRuns` | 追跡済み Task への直接の `cancel()` | 成功。待機が残る時点で `.notQuiescent`、終了後は `.quiescent` |
| `structuredChildrenCannotParkTheirParent` | `async let` と `TaskGroup` で親コンテキストを継承した子各二本 | 2ケース成功。全件を拒否し、試行終了まで `.unsupportedWait` の診断を保持 |
