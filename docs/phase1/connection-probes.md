# Phase 1 の接続プローブの結果

DESIGN.md §9.2 の PR-P2・PR-P3 の結果。§11.1・§11.2 の受け入れ条件のうち、プローブで確かめた項目と残った項目を示す。

## PR-P2（Phase 2: TCA `Store`）

### 環境と実行したコマンド

macOS 27.2.1（26B131、arm64）、Xcode 27.2（27B52）、`xcrun swift --version` は Apple Swift 6.4.2（`swiftlang-6.4.2.1.9`）。作業ツリーの基点は `b7047f3`（旧 `63ca61a`）。

既定設定での `resolve` はユーザーキャッシュへの書き込み不可の警告 3 件と `sandbox_apply: Operation not permitted` で終了コード 1。以降は監査の設定を使い、下表の各コマンド末尾に `"${flags[@]}"` を付けて実行した。初回の設定でも同じ `--scratch-path` を指定した。[監査の検証結果](phase1-audit.md#検証の結果)

```sh
cache_dir=/private/tmp/statecheck-x21-cache.wXq13W
export CLANG_MODULE_CACHE_PATH="$cache_dir/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$cache_dir/swift"
export XDG_CACHE_HOME="$cache_dir/cache"
flags=(--disable-sandbox
       --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-p2
       --cache-path "$cache_dir/cache" --config-path "$cache_dir/config"
       --security-path "$cache_dir/security")
```

一時キャッシュのディレクトリが消えていても、`--disable-sandbox` と `--scratch-path` だけでプローブを実行できる。

| コマンド | 終了コード | 結果 |
| --- | --- | --- |
| `xcrun swift package --package-path Spikes/Phase2StoreProbe resolve` | 1 → 0 | カードの manifest ではルート依存が `wt-p2` と認識され、`swift-statecheck` が不明というエラーが 2 件。ローカル依存の名前を明示して再実行し、ネットワークから 14 pin を解決した。 |
| `xcrun swift build --package-path Spikes/Phase2StoreProbe --build-tests` | 0（初回・再ビルド） | 所有ソース・テストに `warning:`・`error:` 0 行。初回ログは `/tmp/pr-p2-build.log`。時間と環境診断は I2。 |
| `xcrun swift test --package-path Spikes/Phase2StoreProbe --filter StoreProbeTests` | 0 | 8 件合格。 |
| `xcrun swift test --package-path Spikes/Phase2StoreProbe --filter untrackedEffectIsMissedByTheBoundary` | 0 | I4 の一時テスト 1 件合格。確認後に一時コードを取り除いた。 |
| `xcrun swift test --package-path Spikes/Phase2StoreProbe`（既定並列、2 回） | 両回 0 | 各回 8 件合格。 |
| `xcrun swift build --build-tests`（ルート） | 0 | ビルド成功、警告 0。 |
| `xcrun swift test`（ルート） | 0 | Swift Testing 279 件（Core 240、Testing 25、Acceptance 14）。計測専用の skip 5 件、予期しない失敗 0、既知の issue 6 件、警告 0。 |
| `git status --porcelain=v1 --untracked-files=all --ignored=matching -- Package.resolved` | 0 | 出力なし。ルートに `Package.resolved` は存在しなかった。 |

### 解決した版

全 14 pin の版と revision が Phase 0 の結果と一致した。SwiftPM は Swift 6.4.2 用の SwiftSyntax の MacroSupport をダウンロードした。[PR-P2 の lockfile](../../Spikes/Phase2StoreProbe/Package.resolved) ・ [Phase 0 の lockfile](../../Spikes/TCAAdapter/Package.resolved)

| identity | 版・revision | `Spikes/TCAAdapter` での版・revision |
| --- | --- | --- |
| `combine-schedulers` | 1.2.2 · `114354e8c1667a2edc4993700fb9fa4f90157b56` | 1.2.2 · `114354e8c1667a2edc4993700fb9fa4f90157b56` |
| `swift-case-paths` | 1.10.0 · `cb4cba6a8a46a86db0d37dbe09935ead6b24c91a` | 1.10.0 · `cb4cba6a8a46a86db0d37dbe09935ead6b24c91a` |
| `swift-clocks` | 1.1.1 · `82440fa0a8b1c381a6d1e8e0fc7bbba53ec63204` | 1.1.1 · `82440fa0a8b1c381a6d1e8e0fc7bbba53ec63204` |
| `swift-collections` | 1.7.7 · `1fafba0208bc3daf47ecd707fc41d2f40c4337e7` | 1.7.7 · `1fafba0208bc3daf47ecd707fc41d2f40c4337e7` |
| `swift-composable-architecture` | 1.26.2 · `377da4061db10d26337a71bb279c506bb951f50f` | 1.26.2 · `377da4061db10d26337a71bb279c506bb951f50f` |
| `swift-concurrency-extras` | 1.4.3 · `8a4260f7373493435bd21194585c95b72bfdd401` | 1.4.3 · `8a4260f7373493435bd21194585c95b72bfdd401` |
| `swift-custom-dump` | 1.7.3 · `4fb9e7cbb4b8f5a7354005db39447f570d6b3e19` | 1.7.3 · `4fb9e7cbb4b8f5a7354005db39447f570d6b3e19` |
| `swift-dependencies` | 1.17.2 · `2f83b70a6fbf45795dd40ccaa907bad3c8d93fe1` | 1.17.2 · `2f83b70a6fbf45795dd40ccaa907bad3c8d93fe1` |
| `swift-identified-collections` | 1.1.1 · `322d9ffeeba85c9f7c4984b39422ec7cc3c56597` | 1.1.1 · `322d9ffeeba85c9f7c4984b39422ec7cc3c56597` |
| `swift-issue-reporting` | 2.1.2 · `b23bb4493c439d3e05152bc167014235ba3d47fc` | 2.1.2 · `b23bb4493c439d3e05152bc167014235ba3d47fc` |
| `swift-navigation` | 2.11.2 · `7e95e5e9ff0a64f6ad8bca59083f8d6ba381b6ff` | 2.11.2 · `7e95e5e9ff0a64f6ad8bca59083f8d6ba381b6ff` |
| `swift-perception` | 2.0.12 · `597afd46249f4a71885b95d26b26cc5b893daf32` | 2.0.12 · `597afd46249f4a71885b95d26b26cc5b893daf32` |
| `swift-sharing` | 2.10.1 · `3552faf8a6c18ce896ec5a72bd8c34755f0f03e0` | 2.10.1 · `3552faf8a6c18ce896ec5a72bd8c34755f0f03e0` |
| `swift-syntax` | 604.0.0 · `050f1a346fbbac0ca2cfb15a95274f7bd1cf0ccf` | 604.0.0 · `050f1a346fbbac0ca2cfb15a95274f7bd1cf0ccf` |

### §11.1 との照合

| §11.1 の項目 | 状態（確かめた／一部／残った／該当なし） | 根拠（テスト名、ファイル:行） | Phase 2 に残すこと |
| --- | --- | --- | --- |
| `Store.state` の同期読み取りと送信、`@ObservableState` | 確かめた | `effectFreeActionExercisesCore`、`effectResponseIsObservedButNeverGenerated`、`boundaryWaitsForTheTrackedEffect`、`effectResponseBugIsFound`。[StoreSystem.swift:36](../../Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/StoreSystem.swift#L36) ・ [ProbeFeature.swift:4](../../Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/ProbeFeature.swift#L4) | Phase 2 のアダプターに反映する。 |
| 対応 Effect の明示と開始・終了・アダプター経由のキャンセル | 一部 | 協力的な単一の `.run` で開始を同期登録し、応答またはキャンセル後の終了を追った。テスト 2・3・5〜8。[EffectTracker.swift:93](../../Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/EffectTracker.swift#L93) ・ [StoreSystem.swift:62](../../Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/StoreSystem.swift#L62) | `.cancellable(id:)` と `.cancel(id:)`、`.merge`、`.publisher`、長寿命 Effect の対応範囲と終了確認を決める。 |
| 汎用ラップの問題、未対応・帰属不明・長寿命 Effect、終了が分からないキャンセルの観測不能報告 | 一部 | `blockedEffectIsNotQuiescentAndIsCancelled` は追跡済み Effect の未終了を `observationBudgetExceeded` とした。テスト 7 は終了確認ができず `.notConfirmed` となった。I4 では追跡外の稼働中 Effect に誤って `.quiescent` を返した。 | 未対応・帰属不明・長寿命の稼働とキャンセル完了不明を検出して `notQuiescent` で報告する。購読解除時の終了確認と中継による順序変化の扱いを決める。 |
| 計測点の前の子 Task | 残った | 今回の計測対象は reducer が生成する単一の `.run`。 | 協力的 Effect を生成時に計測する Phase 3 の接続条件で検証する。 |
| 内部応答 Action を生成しない実例 | 確かめた | `effectResponseIsObservedButNeverGenerated` の 3 試行で外部送信は毎回 `.startWork` のみ。完了後の状態で仕様が成立した。[ProbeSpecification.swift:23](../../Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/ProbeSpecification.swift#L23) | 生成対象の列挙に反映する。 |
| Core だけを宣言する外部の利用側パッケージ | 残った | このパッケージの依存には Core と TCA がある。[Package.swift:8](../../Spikes/Phase2StoreProbe/Package.swift#L8) | Core だけを宣言する外部パッケージで依存解決とビルドを確かめる。 |
| Phase 2 の実施前に PR-P2 の結果を読む | 該当なし | この文書が引き継ぎ資料。 | Phase 2 の担当者が着手前に読む。 |

### 調査（I1〜I6）

| # | 手順・根拠 | 実測結果 |
| --- | --- | --- |
| I1 | 上の表で両 lockfile の全 pin を比較。 | 14 件すべて版・revision 一致。 |
| I2 | 空の scratch への初回ビルドと、その直後の無変更ビルド。 | SwiftPM 表示は 19.38 秒 → 0.63 秒。コマンド全体は 24.199 秒 → 6.005 秒。初回・再ビルドともに所有コードと依存／SwiftPM の `warning:` は各 0 件。別に SwiftPM のキャッシュ DB に対する `Error: stepSQLStatement:toCompletionWithRetry - stepping returned unhandled result=8` が各 4 行出たが、コンパイルに成功した。 |
| I3 | `storeTaskCancelledBeforeEffectStartsStillRecordsEnd`。同じ MainActor 区間で `send`、到達 0 の確認、`cancel()` を行い、その後 `finish()` を待つ。 | 3 回とも `I3 start/arrival/end: 1/1/1`。TCA 1.26.2 ではキャンセル後に `.run` 本体が起動し、終了が記録された。 |
| I4 | 一時 Action の plain `.run` を閉じたゲートに到達させ、同期境界・観測待ちとスナップショットを読む。下にコードの要点を記載。 | `I4 current=quiescent awaited=quiescent pending=1 finished=false started=0 ended=0`。未対応の Effect を誤って観測可能とした。 |
| I5 | `Store.state` を読むスナップショットを含むプローブ 3 回および I4 のテスト出力を確認。 | Perception／Observation の実行時の警告は出なかった。 |
| I6 | TCA 1.26.2 の `Store.swift:188`・`:583`・`:588`、`Core.swift:201`、テスト 5〜8。 | `Store.send` は非 throwing。アダプターの `send` が投げるのは切り離し後の `tornDown` のみ。プローブ本体の明示的なキャンセルは `tearDown` に集約され、テスト 8 は TCA に直接 `cancel()` を呼ぶ。TCA の `finish()` は `cancellableValue` を使うが、アダプターはこの経路を使わない。 |

I4 では reducer に次の分岐を一時的に置いた。ゲート内で到達を通知してから値のない `AsyncStream` の `next()` を待ち、テスト側は到達を受け取って `currentBoundary()` と予算 0 の `awaitBoundary` を呼んだ。

```swift
case .startUntrackedWork:
    state.pending += 1
    return .run { [workGate] _ in
        if let workGate { _ = await workGate() }
    }
```

### Phase 2 への申し送り

- テスト 6 では探索キャンセル後に Effect が終了し、`.isolated` と `.incomplete(cancelled)` が成立した。テスト 7 は終了を保留し、`tearDown` の所要時間が 3 回とも 2 秒以上で、`.notConfirmed` と `.incomplete(isolationNotConfirmed)` が成立した。`tearDown` の実測は順に 2.119269792 秒、2.129871708 秒、2.074418167 秒で、レビュー時の再実行では 2.045056541 秒だった。
- I4 の plain `.run` では reducer が Effect を返した時点の追跡登録がない。Phase 2 は未対応や帰属不明の Effect を検出できる情報を reducer 側との協力契約で定め、`notQuiescent` への経路を検証する。購読解除が本体終了を意味しないこと、`AsyncStream` 中継が Action 順を変え得ることは Phase 0 の実測に残っている。[Phase 0 の TCA TaskLocal 調査](../phase0/tca-tasklocal.md)
- この範囲は Core の公開 API で接続できた。同期境界の `probe.effectInFlight` は待ち直しのヒントになり、予算を使い切った場合は `observationBudgetExceeded` になる。
- この経路では `send` からの `CancellationError` は発生しなかった。U2 は決定済み (b)（2026-12-06）。`send` が `CancellationError` を投げた時点で `Task.isCancelled` が真なら、探索タスクのキャンセルとして扱う（DESIGN §3.4、§10.1）。

## PR-P3（Phase 3: Simulation の SPI）

### 環境と実行したコマンド

基点は `main` の `b7047f301527f1f333633a05b0740e59690476d3`（旧 `63ca61a7418ef8cc0f5efe08278256fa3df269d51376ad9dd643a03723f3099a`）。`sw_vers`、`xcodebuild -version`、`xcrun swift --version`、`xcrun --sdk macosx --show-sdk-version`、`xcrun --sdk macosx --show-sdk-path` はすべて終了 0。ホストは arm64 の macOS 27.2.1（26B131）、Xcode 27.2（27B52）、Apple Swift 6.4.2（`swiftlang-6.4.2.1.9`）、SDK は `MacOSX27.2.sdk`。Core・プローブ・プローブテストの Swift コンパイラ引数は `-target arm64-apple-macos14.0`、`-swift-version 6`。型検査とグラフ抽出では同じ配置先を `arm64-apple-macosx14.0` と指定した。

最初の `xcrun swift build --build-tests` は終了 1。既定の SwiftPM の設定・セキュリティ・キャッシュに環境警告が 3 件出て、Clang のモジュールキャッシュの書き込みを拒否された。以下は監査と同じ一時キャッシュ設定での再実行。ログと実引数は `/private/tmp/statecheck-p3.WvLWqh` の `commands.log` と個別ログに保存した。

```sh
PROBE_CHECK=/private/tmp/statecheck-p3.WvLWqh
PROBE_BUILD=/private/tmp/claude-501/s/737580278225/scratchpad/build-p3
export CLANG_MODULE_CACHE_PATH="$PROBE_CHECK/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$PROBE_CHECK/swift"
export XDG_CACHE_HOME="$PROBE_CHECK/cache"
probe_flags=(--disable-sandbox --cache-path "$PROBE_CHECK/cache"
             --config-path "$PROBE_CHECK/config" --security-path "$PROBE_CHECK/security")
build_flags=("${probe_flags[@]}" --scratch-path "$PROBE_BUILD")
```

| 初回実装時のコマンド（SwiftPM に上記のフラグを追加） | 終了 | 実測 |
| --- | --- | --- |
| `git archive <基点SHA> \| tar -x -C "$PROBE_CHECK/base"` | 0 | 変更前の比較元を展開 |
| `xcrun swift package dump-package`（基点と作業ツリー） | 両方 0 | products は `StateCheckCore`、`StateCheckTesting`。platforms は macOS 14、iOS 17、tvOS 17、watchOS 10、visionOS 1 で一致。外部依存 0、追加はプローブテストターゲット 1 件 |
| `xcrun swift build --target StateCheckCore -v`、`--target StateCheckSimulationProbe -v` | 両方 0 | ソースの警告 0。初回の Core の `-v` 出力で SwiftPM が manifest のコンパイラ起動情報を `warning:` で表示 |
| `xcrun swift build --build-tests -v`、`xcrun swift build --build-tests` | 両方 0 | 警告 0。前者のログと `xcrun vtool -show-build`（終了 0）でプローブテストの配置先が macOS 14.0 と確認 |
| `xcrun swift test --filter SimulationProbeTests` | 0 | 6 テスト。ID と入力の不一致は独立した 2 引数ケース |
| `xcrun swift test --filter TraceTests` | 0 | 32 テスト |
| `xcrun swift test --filter TraceWireTests` | 0 | 33 テスト。v1 の JSON バイト列との比較を含む |
| `xcrun swift test` | 0 | Swift Testing の集計 285 件（Core 240、Testing 25、Acceptance 14、プローブ 6）。測定用 skip 5 件、既知の意図的な issues 6 件、予期しない失敗 0、警告 0 |

レビュー対応後の再検証結果は、[PR-P3 レビューの「対応（Codex）」](PR-P3-review.md#対応codex)に記録した。

### §11.2 との照合

| §11.2 の項目 | 状態 | 根拠 | Phase 3 に残すこと |
| --- | --- | --- | --- |
| Core が所有する能力・入口・型付きイベントの公開 API への昇格 | 一部 | `SimulationProbeSPI.swift:2` のイベント型と `SimulationProbeSPI.swift:8` の能力を使い、`replayAppliesTheRecordedCompletion` で別モジュールから SPI を往復。Core・Testing の通常の公開 API 差分 0 | SPI 候補の正式決定と公開 API への昇格 |
| イベントの必須フィールド | 一部 | `SimulationProbeSPI.swift:3` の必須の整数 ID・入力と `replayRejectsAMalformedCompletionBeforeFactory` の payload 欠落拒否 | 実イベントで必要なフィールドと表現 |
| 入力の照合 | 一部 | `replayRejectsAMismatchedCompletion` で ID・入力それぞれの不一致を `probe.eventMismatch` と位置 1 で拒否 | 実データでの秘匿・正規化・ダイジェストと正式な理由コード |
| 同時刻の待機の解除順 | 残った | fixture の候補は高々 1 件 | 複数待機の解除順と記録・再現 |
| 途中の境界の扱い | 一部 | `explorationEnumeratesAndAppliesTypedCompletion` が保留での `.parkedOnControlledWaits` と完了後の `.quiescent` を観測 | 多重待機や子 Task を含む実 Task の停止の証明 |
| Task 照合 API の可用性分離 | 確かめた | I2 の macOS 14/15 型検査と macOS 27.2.1 での実行。Core と Testing の配置先・最低 OS 宣言は基点と一致 | D1 の最低 OS 上での実行は未確認のまま受け入れた（DESIGN §10 D1、2026-12-06） |
| 拒否した待機の協力契約 | 残った | fixture は整数の保留状態を使う | ゲートの遮断と一度だけの解放 |
| Phase 3 固有の正式な観測不能コード | 残った | `probe.eventMismatch` は再生時の `invalidTrace` の実験用コード | 観測不能の理由コードと受け入れテスト |

### 調査（I1〜I4）

| # | 手順・根拠 | 実測結果 |
| --- | --- | --- |
| I1 | `SimulationProbeSPI.swift:8` の `SimulationEventSystem<State, Action>: TestSystem`、`TrialRunner.swift:203` の制約付き existential、別モジュールの `ProbeSystem`、テスト側からの `TraceStep` と `Transition` の SPI アクセス | カードの候補宣言は Swift 6 でそのままコンパイル。SPI 宣言の修正は不要だった。初回のテストビルドは単独の `let .complete(…)` に `expected pattern` を出して終了 1。Optional に対する `guard case let .complete(…)?` で解消 |
| I2 | SDK 27.2 で下表の型検査。プローブテストは macOS 14 向けビルドを macOS 27.2.1 で実行 | 非同期版を呼ぶ `currentTaskMatchesItself()` に `@available` を付けた。ホストでは `taskIdentityMatchesInAnAsyncTask` のガードを通過して照合が `true` |
| I3 | 基点と現在の `xcrun swift package dump-symbol-graph --minimum-access-level public` で比較。SwiftPM の `--include-spi-symbols` 付きグラフには候補が現れなかったため、ビルド済み Core からの直接抽出を陽性対照に使用 | 公開差分 0。Core はシンボル 663、関係 985、Testing はシンボル 10、関係 11 で前後一致。Testing は拡張グラフも含む。直接抽出で対象 9 パスを確認。products と platforms は上表のとおり |
| I4 | 上の §11.2 の 8 行と `SimulationProbe.swift:30` の候補列挙、`SimulationProbe.swift:45` の境界 | 整数と固定 ID の fixture で型付きイベントを往復し、境界の通知列も記録。実際の Effect と待機の管理、照合材料、正式な観測不能コードは Phase 3 の所有範囲で設計する |

I2 の型検査には `xcrun swiftc -typecheck -swift-version 6 -warnings-as-errors -target <triple> -sdk <SDK>` を使った。利用側の 3 件には `xcrun swift build --show-bin-path`（終了 0）のディレクトリを `-I` で指定した。

| 入力 | 配置先 | 終了 | 診断 |
| --- | --- | --- | --- |
| `sed '/^@available(/d'` で注釈を外した関数 | `arm64-apple-macosx14.0` | 1 | `'withUnsafeCurrentTask(body:)' is only available in macOS 15.0 or newer` |
| 同じ注釈なしの関数 | `arm64-apple-macosx15.0` | 0 | なし |
| ビルド済みモジュールを import、ガードなし | `arm64-apple-macosx14.0` | 1 | `'currentTaskMatchesItself()' is only available in macOS 15 or newer` |
| 同じガードなしの呼び出し | `arm64-apple-macosx15.0` | 0 | なし |
| 全対象 OS の `if #available` でガードした呼び出し | `arm64-apple-macosx14.0` | 0 | なし |

I3 の SwiftPM による 3 抽出はすべて終了 0。基点のソースは `--package-path "$PROBE_CHECK/base"`、各抽出は `--scratch-path "$PROBE_CHECK/api-before"`、`api-after`、`api-spi` をそれぞれ使用。通常の 2 グラフはカードの Python スクリプトで、ドキュメントとソース位置だけを除いたシンボルと全関係が同一だった。既定バックエンドでは `--include-spi-symbols` を付けた出力にも候補が現れず、スクリプトの陽性対照は終了 1。そこで同じ SwiftPM 実行でビルドした Core モジュールから、陽性対照のグラフだけを同じツールチェーンで抽出した。

SwiftPM の SPI グラフを渡したときの比較スクリプトの出力。

```text
StateCheckCore: (663, 985) -> (663, 985) (symbols, relationships)
StateCheckTesting: (10, 11) -> (10, 11) (symbols, relationships)
SPI control failed (check the pathComponents emitted by this toolchain)
```

```sh
xcrun swift-symbolgraph-extract -module-name StateCheckCore -minimum-access-level public \
  -include-spi-symbols -target arm64-apple-macosx14.0 \
  -sdk "$(xcrun --sdk macosx --show-sdk-path)" -I "$PROBE_CHECK/api-spi/out/Products/Debug" \
  -output-dir "$PROBE_CHECK/spi-direct"
```

直接抽出は終了 0（Core 679 シンボル、1002 関係）。同じ通常グラフ 2 つとこの陽性対照をカードのスクリプトへ渡すと終了 0。候補型とプロパティ・初期化子・種別の 7 パスとオーバーロード 2 パスは SPI グラフにだけ現れ、スクリプトの `pathComponents` は修正不要だった。

直接抽出で確認した `pathComponents` の 9 パス。

```json
[
  ["SimulationEventSystem"],
  ["SimulationProbeEvent"],
  ["SimulationProbeExploration"],
  ["TraceStep", "init(simulationEvent:)"],
  ["TraceStep", "simulationEvent"],
  ["TraceStepKind", "simulationCompletion"],
  ["Transition", "simulationEvent"],
  ["explore(_:simulationActions:maxSteps:observationBudget:makeSystem:)"],
  ["replay(simulationTrace:specification:observationBudget:makeSystem:)"]
]
```

### Phase 3 への申し送り

SPI 再生の `sentStepCount` は `send` または `applySimulationEvent` を呼んだ手数。完了イベントは C2 の中断確認の後、候補の ID・入力を照合してから記録するため、取り消しや不一致で止まった手を数えない。適用を呼んで例外を受けた手は既存の `.send` フェーズで数える。v1 の JSON ワイヤ経路のテストは合格し、従来の Action 専用再生は完了イベントを位置 1 の `.unknownStepKind` で拒否した。

Phase 1 で v1 JSON に書き出すのは Action 専用のトレースに限る。`DocumentWriter` は現行実装を使い、イベントのステップを含むトレースを書き出した場合は v1 の読み手が `unknownStepKind` で拒否する。

この fixture の通知列は保留から完了までの観測経路を示す。実 Task の停止、多重待機、仮想時間と同時刻解除、子 Task と長寿命 Effect、待機拒否の協力契約、照合材料の設計は §11.2 の対応箇所に残した。D1 の最低 OS 上での実行は、DESIGN §10 D1 の受け入れ記録（2026-12-06）のとおり未確認のまま受け入れた。
