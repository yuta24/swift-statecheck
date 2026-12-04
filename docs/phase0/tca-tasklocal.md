# Phase 0 Task E — TCA 1.26.2 の Effect と TaskLocal

## 結論

SUMMARY.md の TaskLocal 伝播仮説は検証した Store 経路で成立し、公開の `_EffectPublisher` で reducer が返す Effect ごとに ID を渡せたが、任意の Effect の実行意味と待機元 Task の証明を保つ汎用ラップには至らず、TCA の境界を厳密にできる範囲は実行と待機を追跡できる Effect に限られる。

## 検証できた事実（実行したコマンドと結果つき）

### 実行環境

macOS 27.2.1、Xcode 27.2 (27B52)、Apple Swift 6.4.2。`Package.resolved:41–47` と `.build/checkouts/swift-composable-architecture` の `git rev-parse HEAD` は TCA 1.26.2 の `377da4061db10d26337a71bb279c506bb951f50f` で一致した。ビルドとテストは `Spikes/TCAAdapter` でローカルのチェックアウトを使用した。

| コマンド | 結果 |
| --- | --- |
| `xcrun swift --version`、`xcodebuild -version`、`sw_vers` | 上記のツールチェーンと OS を確認 |
| `CLANG_MODULE_CACHE_PATH=/private/tmp/tca-tasklocal-module-cache xcrun swift build --disable-automatic-resolution --disable-sandbox` | 終了コード 0 |
| `CLANG_MODULE_CACHE_PATH=/private/tmp/tca-tasklocal-module-cache xcrun swift test --disable-automatic-resolution --disable-sandbox` | 修正後は既定の並列実行で 10/10 回成功。毎回 43 件中 42 件を実行し、切り替えテスト 1 件をスキップ。既存の既知 issue 1 件。 |
| 下記の executor 切り替えテスト単独実行 | 1/1 テスト成功。`false` と `true` の両設定を確認。 |

モジュールキャッシュ未指定のフィルター付き実行は、`~/.cache/clang/ModuleCache` への書き込みが拒否されてマニフェストのコンパイルで失敗した。上の成功実行では一時領域へ変更した。SwiftPM はユーザーキャッシュの権限に関する警告を出した。

### `Store.send` から制御 Dependency への伝播

`@MainActor` 上で通常の `Store` を使い、外部の `store.send` だけを `$label.withValue` で囲った。通常の伝播テストは executor 設定を変更せず、以下の各ケースを確認する。専用テストでは TCA の `TestStore.useMainSerialExecutor` が参照する `uncheckedUseMainSerialExecutor` を `false` と `true` に切り替え、同じ検証を単独で実行した。

| Effect の形 | SearchClient から読めた値 |
| --- | --- |
| 単純な `.run` | 外部 Action の値 |
| `.run` から `send` した Action が起動する `.run` | 親 Effect と同じ外部 Action の値 |
| `.merge` と `.concatenate` | `.run` 同士、`.send` と `.run` の混合とも、各 Dependency に同じ外部 Action の値 |
| `.cancellable(id:)` と `.cancel(id:)` | `.cancellable` の内側と、`.cancel` の後に連結した `.run` でそれぞれの外部 Action の値 |
| スコープ外の次の `store.send` | `nil` |

### main serial executor の設定範囲

`useMainSerialExecutor` はプロセス全体に作用する。切り替えテストが既定の並列実行に含まれていた修正前は、オーケストレーターの環境で既存の `buggy feature applies the stale response (B then A)` が 5 回中 2 回失敗した。既存テストのみと、全体を `--no-parallel` で実行した場合は、それぞれ 6/6 回成功した。スイートの `.serialized` で直列化できる範囲はそのスイート内なので、他のスイートの実行中にもフラグが変わりうる。

切り替えテストは既定でスキップする。両設定を比較する場合は `Spikes/TCAAdapter` で以下のコマンドを使い、環境変数をこの 1 テストの実行に限って設定する。

```sh
CLANG_MODULE_CACHE_PATH=/private/tmp/tca-tasklocal-module-cache \
  STATECHECK_RUN_ISOLATED_EXECUTOR_TEST=1 \
  xcrun swift test --disable-automatic-resolution --disable-sandbox \
  --filter storeSendContextReachesDependenciesWithBothExecutorSettings --no-parallel
```

### 公開 API での実行、帰属、意味の保存

以下のファイル名と行番号は `.build/checkouts/swift-composable-architecture/Sources/ComposableArchitecture/` を起点とする。

| ソース | 根拠 |
| --- | --- |
| `Store.swift:116–118,188–190`、`Core.swift:112–162,184–215` | Store は MainActor に置かれ、Core が reducer の戻り値を実行する。`.run` は `Task` を作り、内部 Action を Core に戻す。`.publisher` は購読し、未完了の購読を保持する別の Task を使う。 |
| `Effect.swift:5–23,92–108,180–194,248–279,383–417,455–485` | `Effect.operation` とその初期化子はモジュール内部。公開の `.run` は生成 API。`map` は Action の変換で、Effect 本体にスコープを挿入する入口にはならない。`.merge` の `.run` 同士は TaskGroup、`.concatenate` の `.run` 同士は逐次呼び出しで、優先度指定がある枝には別 Task を作る。 |
| `Internal/EffectActions.swift:3–24`、`Effects/Publisher.swift:3–9,13–41` | インスタンスの `actions` は `@_spi(Internals)`。`Effect.publisher { … }` は生成 API。アンダースコア付きの `_EffectPublisher`、その初期化子と `receive(subscriber:)` は通常の `public` で、SPI import なしでコンパイルできる。`.run` の購読では Task を作り、購読解除はその Task に `cancel()` を要求する。 |
| `Effects/Cancellation.swift:36–42,86–116,163–188` | `.run.cancellable` は ID を付けた内側 Task の完了を待つ。この版の `.cancel(id:)` は Effect 生成時に ID キャンセルを実行する。 |
| `Reducer.swift:3–36`、`Store.swift:575–598`、`TestStore.swift:472–477,552,615–617` | スパイクが使った `_reduce` はアンダースコア付きの公開プロトコル要件。`StoreTask` の公開操作は `cancel`、`finish`、`isCancelled`。`useMainSerialExecutor` はプロセス共通の設定を操作する。 |

新しい reducer ラップは、戻り値ごとに ID を採番し、`_EffectPublisher` の**購読呼び出し全体**を TaskLocal の `withValue` で囲う。これを `Effect.publisher` で Store に返す方式と、外側の `.run` から同じ購読を始めて `AsyncStream` で Action を中継する方式を試した。両方式で、内部 Action から起動した Effect には親と別の ID が届いた。`.merge` の二枝には同じ ID が届いた。採番の単位は reducer が返した合成後の Effect 一つである。

| 比較項目 | ネイティブとラップ方式の実測 |
| --- | --- |
| `.cancellable(id:)` と `.cancel(id:)` | 各方式で、開始を確認した処理に ID キャンセルが届き、遅れて `Send` を呼んでも Action は届かなかった。 |
| `StoreTask.cancel()` | 各方式で本体のキャンセルハンドラに到達。両ラップ方式では、キャンセルを無視するゲートを保持したまま `StoreTask.finish()` が返った。ネイティブの `.run` では Core が本体側の Task を `await` する。 |
| `.concatenate` の Action 順 | `.run` 同士の `1 → 2` は各方式で維持。同期 `.send` 同士を返して直後に外部 Action を送ると、ネイティブと Publisher ラップは `1 → 2 → 外部`、`AsyncStream` 中継は `外部 → 1 → 2`。 |
| Publisher の外部コールバック | `PassthroughSubject` を購読のスコープ外から完了させると、後続の `.run` は購読時に設定した ID を読めなかった。 |

### Effect ごとの境界

試作の `TaskLocalBoundary` は、reducer が Effect を返した時点で走行中として登録する。検証用の `.run` は実行入口で `withUnsafeCurrentTask` を使って本体 Task との照合をスコープ化する。制御 Dependency は同じ Task の待機だけを登録する。再開時は待機トークンを取り出し、走行中へ戻してから continuation を resume する。観測は MainActor 上で行い、保留中の観測者を登録・再開・終了イベントで起こす。実時間は観測予算の通知に使用した。新規コードでは `Task.yield` を使用していない。

- 旧 `EffectTracker` で、一つの Effect が `async let` 二本で計二件を待ち、別 Effect が制御外ゲートにいる状態を作った。in-flight と制御待機がともに 2 となり、`settle(timeout: .zero)` は `.blockedOnControlled` を返した。新しい判定では両方の子待機を拒否し、別 Effect が走行中のまま `.notQuiescent(.inheritedScope(...))` を返した。診断は試行に残る。
- キャンセルを Effect ID に明示記録した直後、待機中でも `.notQuiescent` になり、その待機への通常応答を拒否した。続く `.cancel(id:)` で本体が抜けると `.quiescent` になった。`StoreTask.cancel()` による購読解除では本体終了を確認できないため `.notQuiescent(.subscriptionCancelled(...))` を維持した。
- 既存の `SearchFeature.swift:43–80` は、バグ版と guarded 版について単一の `.run` で直接一件だけ待つことを確認し、監査済みとして指定した。元の Feature と Dependency の署名を使い、A と B に別 ID を割り当てた。応答の再開直後に予算ゼロで観測すると、再開した Effect は走行中だった。二件完了後の既存 invariant は、バグ版 B→A だけ違反した。バグ版 A→B も A が先に適用された途中の境界では違反し、最後の B で解消した。guarded 版は両順序の途中と最後で違反しなかった。

## 未検証・推測

- 任意の Combine operator、優先度・Task 名、アニメーションや transaction の伝播、スコープ付き Store、iOS 実機での動作は未検証。Publisher 経由でタイミングが変わる理由は上記ソースで確認した範囲に限る。
- `.merge` の子枝に個別 ID を付け、親の join まで追跡する方式や、TCA に Effect の実行を直接差し込む公開フックを追加する場合の設計は未検証。
- 検索の検証は二つの応答順を比較した。今回の適用範囲は `.buggyStaleResponse` と `.guarded` で、既存の `.cancelInFlight` 検索モードを新しい境界で動かすことは未検証。ID によるキャンセルは別の fixture で検証した。

## 制約・既知の問題

- TCA の internal と SPI はソース確認に限った。実装で使うアンダースコア付きの TCA API は `_EffectPublisher` と `_reduce`。executor 比較では TCA が再公開する ConcurrencyExtras の `uncheckedUseMainSerialExecutor` を使った。既存のソース、テスト、依存宣言は編集していない。
- TaskLocal は値を継承した Task と発行元 Task を区別しない。`.verifiedLeaf` は単一の協力的な `.run` を対象とし、Task 照合は macOS 15／iOS 18 以上を条件にしている。`.auditedSequentialLeaf` には呼び出し側のコード監査が必要。帰属や Task の証明がない待機は `.notQuiescent` にする。
- 未登録の子 Task は、制御 Dependency を呼んだ時点で検出できる。親が先に停止した場合や子が計測経路を通らない場合に備え、状態へ影響する子の起動から追跡するか、対象の Effect を逐次実行に制限する必要がある。アダプター外から直接行うキャンセルでも、追跡経路へ通知が届くまでの空白がある。
- 旧テストの既知 issue は `AdapterComparisonTests.swift:120–129` の意図的な TestStore assertion 不一致である。

## 設計上の推奨

- Swift Testing が同一プロセスでテストを並列実行する間、StateCheck の TCA アダプターは試行ごとに `useMainSerialExecutor` を切り替えられない。通常の Store ベースのアダプターはホストの executor 設定を使い、観測境界の正しさは Effect と制御 Dependency の計測で保証する。executor 設定を比較する検証は、設定ごとに専用プロセスを使うか、他のテストと重ならない単独実行にする。
- Phase 1 で厳密な境界を提供する対象は、開始・終了を追跡でき、本体 Task から制御 Dependency を直接使う協力的な Effect に限定する。ID を reducer の戻り値単位で使い、Task 照合か監査済みの逐次実行を根拠に待機を登録する。将来の本実装では Effect の生成時に本体を計測する API を検討し、汎用 Publisher 変換による Store のキャンセル意味の変化を避ける。
- 旧方式を残す場合、待機の所有者が不明・同一 Effect から複数件・開始登録のない待機、または制御範囲外の子 Task を検出した試行は `.notQuiescent` にする。1 Effect につき最大 1 待機の契約では、`waits > inFlight` は契約違反、`waits < inFlight` は走行中が残る。`waits == inFlight` でも、今回の 2 対 2 のように所有者の重複を隠せる。集計値だけの構成で安全側に倒すなら、逐次実行の保証または全 ID の被覆が得られるまで境界を確定しない。
- 再開予約とキャンセル要求は continuation を動かす前に記録する。キャンセル入力、応答入力、境界判定、スナップショットは同じ actor で直列化する。購読解除で本体の終了が見えなくなった試行は `.notQuiescent` とし、違反の有無の集計から区別する。

## 実行したテスト一覧と結果

| 新規 Swift Testing テスト | 結果 |
| --- | --- |
| `storeSendContextReachesDependencies` | 既定の並列実行で成功。executor 設定を変更せず、単純、親子、合成、ID キャンセル関連、スコープ外を確認。 |
| `storeSendContextReachesDependenciesWithBothExecutorSettings` | 既定ではスキップ。単独実行では `false` と `true` の両設定で同じ伝播検証に成功。 |
| `subscriptionContextSeparatesParentChildAndBranches` | 2 ケース成功。Publisher と外側 `.run` で親子の ID を分離し、合成 Effect の枝は ID を共有。 |
| `concatenateOrdering` | 3 ケース成功。同期 Effect と外部 Action の相対順に中継方式で差。 |
| `anExternalPublisherCompletionDoesNotCarryTheSubscriptionContext` | 成功。スコープ外の Publisher 完了から起動した後続 `.run` は ID が `nil`。 |
| `cancelIDReachesTheOperation` | 3 ケース成功。ネイティブと両ラップ方式で ID キャンセルが届き、遅い Action を抑止。 |
| `storeTaskCancellationAndFinish` | 3 ケース成功。キャンセル通知と、両ラップ方式での本体終了前の `finish` を確認。 |
| `duplicateWaitsFoolTheCountButAnInheritedScopeIsRejected` | 成功。旧判定で `.blockedOnControlled`、新判定で `.notQuiescent(.inheritedScope(...))`。 |
| `anOpaqueEffectCannotProveThatItsTaskOwnsAWait` | 成功。所有 Task を保証しない Effect の待機を拒否。 |
| `explicitIDCancellationLeavesTheBoundaryBeforeItResumes` | 成功。キャンセルの明示記録直後から境界を保留し、ID キャンセル終了後に `.quiescent`。 |
| `storeTaskCancellationDoesNotProveTheOperationExited` | 成功。購読解除後、本体が残っている間は `.notQuiescent`。 |
| `existingSearchFindsTheStaleOverwrite` | 2 順序 × 2 モード成功。二件完了後の違反はバグ版 B→A のみ。 |
| 既存の全 31 テスト | 成功。既知 issue 1 件。 |
