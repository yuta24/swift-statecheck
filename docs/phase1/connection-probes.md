# Phase 1 の接続プローブの結果

DESIGN.md §9.2 の PR-P2・PR-P3 の結果。§11.1・§11.2 の受け入れ条件のうち、プローブで確かめた項目と残った項目を示す。

## PR-P2（Phase 2: TCA `Store`）

### 環境と実行したコマンド

macOS 27.2.1（26B131、arm64）、Xcode 27.2（27B52）、`xcrun swift --version` は Apple Swift 6.4.2（`swiftlang-6.4.2.1.9`）。作業ツリーの基点は `63ca61a`。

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
- U2 の `send` からの `CancellationError` はこの経路で発生しなかった。判断は DESIGN §10.1 のとおり Phase 2 の開始前に残す。

## PR-P3（Phase 3: Simulation の SPI）

未実施。
