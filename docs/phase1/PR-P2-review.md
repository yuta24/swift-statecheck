# PR-P2（Phase 2 の接続プローブ）の実装レビュー

- 対象: `Spikes/Phase2StoreProbe/` の全ファイル、`docs/phase1/connection-probes.md` の PR-P2 の節。実装は未コミット（基点 `b7047f3`（旧 `63ca61a`）、未追跡ファイル 8 件のみ）。
- 方法: カード `docs/phase1/cards/PR-P2.md` と修正後レビュー `docs/phase1/cards/P2-P3-cards-review.md`、実装者の報告 `logs/X21-report.md`、Core の実装（`TestSystem.swift`、`TrialRunner.swift`、`Exploration.swift`、`Results.swift`）を読んで照合した。`Spikes/Phase2StoreProbe` に対して `xcrun swift build --build-tests`（17.24 秒、成功）と `xcrun swift test`（8 件合格）を `--disable-sandbox --scratch-path …/build-p2` で実行した。ルートのビルド・テストは再実行していない（実装者の記録に依存）。

## 総評

カード §3 の 4 つのソースは、コメントを含めて diff 0 でカードのコード例と完全に一致する。カードのレビュー（P2-P3-cards-review.md）で直すとされた重大 1 件（`tearDown` の待機が探索のキャンセルを引き継がない）と中程度 1〜4 は、すべて実装に入っており、D-P2-6〜D-P2-7 の文面も修正後の形になっている。テスト 8 件はカード §5 の期待値どおりで、固定 sleep や `Task.yield` の反復による同期はテストに 1 つもなく、到達・キャンセル通知を `AsyncStream` と継続で取っている。私の再実行でも 8 件すべて合格し、テスト 7 の `tearDown` 実測は 2.045 秒、I3 は `1/1/1` だった。`connection-probes.md` の記録はカード §4.3 の骨組みどおりで、§11.1 の 7 行の照合、I1〜I6、申し送りの判断に誤りは見つからなかった。重大・中程度の問題は見つからなかった。軽微 3 件を下に挙げる。

## 重大な問題

見つからなかった。

## 中程度の問題

見つからなかった。カードのレビューで指摘された 5 件（重大 1、中程度 4）は、いずれも次のとおり解消していることを確認した。

- カード P2 重大 1（`tearDown` が探索キャンセルを引き継がない）: `StoreSystem.swift:69-71` が非構造化 `Task { [tracker] in … }.value` で最大 2 秒待つ。非構造化 Task は作成元のキャンセルを継承しないため、テスト 6・7 がキャンセル済みの探索からこの経路を通る。私の実行でテスト 6 は `.isolated` と `.incomplete(cancelled)`、テスト 7 は実測 2.045 秒で `.notConfirmed` と `.incomplete(isolationNotConfirmed)` を確認した。
- カード P2 中程度 1（`observerCancelled` の意味が逆）: `StoreSystem.swift:43-51` はキャンセル時に `.observerCancelled` を返さず `currentBoundary()` の同期ヒントを返す。`NotQuiescentReason.Code.observerCancelled` の Core の定義（`TestSystem.swift:162-165`）と一致する。
- カード P2 中程度 2（`probe.effectInFlight` が最終理由に残る読み方）: `D-P2-6`（PR-P2.md §4.1）と `probeEffectInFlight` の doc コメント（`StoreSystem.swift:9-10`）が「待ち直しのヒント、予算切れの最終理由は `observationBudgetExceeded`」の形になり、`TrialRunner.observe`（`TrialRunner.swift:285-314`）の理由置換の挙動と合う。テスト 5 が `.observationBudgetExceeded` と `isTimingDependent == true` を期待している。
- カード P2 中程度 3（テスト 3 の解放後の同期点）: `StoreProbeTests.swift:60-63` が `release.yield` と `release.finish()` の後に `awaitBoundary(budget: .default)` の `.quiescent` を待ってから `currentBoundary()` を読む。
- カード P2 中程度 4（起動前と起動後のキャンセルの分離）: テスト 5 は到達通知後の観測と `tearDown` のキャンセル（`StoreProbeTests.swift:89-129`）、テスト 8 は起動前の `StoreTask.cancel()`（`StoreProbeTests.swift:174-193`）に分かれている。I3 の記録（`1/1/1`、3 回）はテスト 8 と一致する。

## 軽微な問題

1. **テスト 2 が最終状態を直接読んでいない。**
   - 箇所: `Spikes/Phase2StoreProbe/Tests/Phase2StoreProbeTests/StoreProbeTests.swift:26-45`。
   - 根拠: カード §5 のテスト 2 の行は「応答状態は `pending == 0` と完了数の仕様の通過でも確かめる」と読める。実装は `sentActions`・開始・終了・`tearDownReport` は確認するが、`snapshot()` の `pending == 0` と `completed` は直接断言せず、`.passed`（`noPendingAtBoundary` と契約が全境界で成立）の間接確認に任せている。検証として不足ではないが、カードの文言と実装の対応が 1 対 1 でない。
   - 修正案: テストに `try system.snapshot()` の `pending == 0`（と `completed == 1`）の断言を足すか、カード §5 の文言を「仕様の通過で確かめる」に限定する。

2. **テスト 7 とテスト 8 に診断用の `print` が残っている。**
   - 箇所: `StoreProbeTests.swift:156-157`（`print("Cancelled exploration tearDown: …")`）、`StoreProbeTests.swift:192`（`print("I3 start/arrival/end: …")`）。
   - 根拠: I3 とテスト 7 の所要時間の記録の根拠として有用だが、Swift Testing の出力に毎回ノイズを残す。テストの合否には影響しない。
   - 修正案: 出力を別の記録（報告や `connection-probes.md`）に移して `print` を除くか、残す旨をテストのコメントに一言書く。

3. **`connection-probes.md` の環境節の `cache_dir` が一時ディレクトリを指す。**
   - 箇所: `docs/phase1/connection-probes.md` の「環境と実行したコマンド」の flags ブロック（`/private/tmp/statecheck-x21-cache.wXq13W`）。
   - 根拠: 実測の再現手順としては正しいが、そのディレクトリは OS 再起動や `/tmp` の掃除で消える。私の再実行では `--disable-sandbox --scratch-path` だけでも解決・ビルド・テストが終了コード 0 で通った（ユーザーキャッシュ無効化の警告 2 行のみ）。
   - 修正案: 同節に「一時ディレクトリが消えている場合は `--disable-sandbox` と `--scratch-path` だけでも動く」旨を 1 文足す。

## 確認できたこと

- **カードとの一致。** `EffectTracker.swift`・`ProbeFeature.swift`・`StoreSystem.swift`・`ProbeSpecification.swift` の 4 ファイルは、カード §3.2〜§3.5 のコード例と diff 0（コメントを含む）。`Package.swift` は `.package(name: "swift-statecheck", path: "../..")` の 1 点だけカードと違うが、実装者の報告（X21-report.md）に理由（worktree 名 `wt-p2` が identity に推論され `unknown package 'swift-statecheck'` になった。カード §3.1 の備忘が予告していた事象）が書かれている。ルート `Package.swift` のマニフェスト名は `swift-statecheck` なので、明示名は通常の checkout とも整合する。推測ではないが、この identity 推論の内側の仕様（manifest 名とディレクトリ名のどちらを使うか）は実測のみで確認されており、別の SwiftPM 版で変わる可能性には注意。
- **Package.resolved。** `Spikes/Phase2StoreProbe/Package.resolved` と `Spikes/TCAAdapter/Package.resolved` の pin 14 件は版・revision とも一致（TCA 1.26.2 · `377da4061db10d26337a71bb279c506bb951f50f` を含む）。差分は manifest 依存の `originHash` のみで、この差異は manifest が違う以上、当然発生する。
- **テストが名前のとおりのことを確かめている。** テスト 1〜8 はカード §5 の期待値の列と一致する。`sleep` と `Task.yield` はテストに 0 件（`yield` は通知ストリームへの値供給のみ）。同期点はすべて `AsyncStream` の到達・キャンセル通知、`CheckedContinuation` の解放、`awaitBoundary` の完了待ち、`StoreTask.finish()` で、並列実行で共有状態を持たない（各テストが専用の `StoreSystem` と tracker を持つ）。テスト 5 の `.notQuiescent(.observationBudgetExceeded)` と `isTimingDependent`、テスト 6 の `.incomplete(cancelled)`、テスト 7 の `.notConfirmed` と 2 秒以上、テスト 8 の `1/1/1` は私の実行でも再現した。
- **Swift 6 の並行性。** `EffectTracker` は全状態を `NSLock` で守るので `@unchecked Sendable` の根拠がある（カードの注意 5 どおり、この型だけに付いている）。`end()` の waiter 再開はロック内で配列を取り出し、ロック外で resume し、先に `waiters.removeAll()` するため二重 resume も lost wakeup もない。`tearDown` の待機は非構造化 Task（MainActor を継承するが、`waitUntilIdle` の継続待機中に MainActor は解放され、Effect 終了の `defer` はロックだけで完結する）でデッドロックしない。ゲートの `@MainActor @Sendable` クロージャでの `canDeliverResponse` 確認と `send` が同じ同期区間にあること（カード §3.5 の注記）も確認した。
- **`connection-probes.md` の記録と実測の整合。** §4.3 の骨組みどおりの節構成、§11.1 の照合 7 行（順序も §11.1 どおり）、I1〜I6 の表、申し送り。I4 の記録「`current=quiescent awaited=quiescent pending=1 finished=false started=0 ended=0`」は「追跡外の `.run` が観測境界から見えず、誤って quiescent になる」ことを意味しており、§11.1 の 3 行目と申し送りの 2 点めにその意味が正しく書かれている（一時コードは取り除かれており、この実測は再現できないが、i4.log の記録と報告の整合で裏付けになっている）。I2・I3・I5・I6 の記載は報告書と矛盾しない。I5 の「Perception／Observation の警告なし」は私のテスト実行の出力でも裏付けられた。ルートのテスト 279 件とルート `Package.resolved` 非生成は再実行していない（実装者の記録に依存）。
- **コマンドの再実行。** `xcrun swift build --package-path Spikes/Phase2StoreProbe --build-tests --disable-sandbox --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-p2` → 終了コード 0、所有コードの警告・エラー 0。`xcrun swift test --package-path Spikes/Phase2StoreProbe --disable-sandbox --scratch-path …/build-p2` → 8 件合格、`tearDown` 実測 2.045056541 秒、`I3 start/arrival/end: 1/1/1`。

## 対応（Codex）

1. テスト 2 では、各試行で Core が最後に読んだスナップショットの `pending == 0` と `completed == 1` を直接断言するようにした。
2. テスト 7・8 の診断用 `print` を削除した。`connection-probes.md` に `tearDown` の実測値を追記し、既存の I3 の `1/1/1` の記録を残した。
3. `connection-probes.md` の環境節に、一時キャッシュのディレクトリが消えていても `--disable-sandbox` と `--scratch-path` だけで実行できる旨を追記した。

`xcrun swift test --package-path Spikes/Phase2StoreProbe --disable-sandbox --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-p2` を 2 回実行し、どちらも 8 件合格した（終了コード 0）。
