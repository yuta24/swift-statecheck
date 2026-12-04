# Phase 0 Task F — 検索の stale response を自動検出・縮小・再生

## 結論

Plain Swift の検索 Feature で、依存リクエストの完了順序を探索すると stale response を自動検出し、4 手に縮小して具体トレースだけで再現できたため、差別化の仮説はこの最小構成で成り立った。

## 検証できた事実（実行したコマンドと結果つき）

macOS 27.2.1、Xcode 27.2 (27B52)、`xcrun swift` 6.4.2 で検証した。新パッケージは Swift tools-version 6.2、Swift 6 language mode、macOS 15 以降、外部依存なし。Quiescence のランタイムと Store をコピーし、ランタイムの変更は診断・リクエスト ID 等の `Codable` 準拠に限った。

探索設定は、両版とも seed 42、最大 100 試行、試行あたり最大 20 手、各観測境界に 2 秒、縮小候補は最大 200 回とした。手順数には初期観測を含めない。

| コマンドの操作 | 実行回数 | 結果 |
| --- | ---: | --- |
| `explore buggy` | 探索 7 試行、縮小 83 試行 | 7 試行目の 14 手目で `search.displayed-result-matches-query` の違反。14 手から 4 手へ縮小 |
| `explore fixed` | 探索 100 試行、縮小 0 試行 | 2,000 手で違反なし。外部 Action 756 回、成功完了 252 回、失敗完了 237 回、仮想時間の進行 755 回 |
| `replay buggy trace.json` | 再生 1 試行 | seed と選択列を含まない JSON で同じ仕様 ID、同じ 4 手、同じ観測状態を再現 |
| `replay fixed trace.json` | 再生 1 試行 | 同じ 4 手で違反なし。最新クエリの表示結果を維持 |

`/usr/bin/time -p` の実測は、バグ版の探索と縮小が計 90 試行で 0.02 秒、修正版の探索が 0.04 秒、バグ版の再生が計測の表示精度で 0.00 秒だった。ビルド済みバイナリを使い、起動と JSON 出力を含めて各 1 回計測した。

実際の反例は `queryChanged("ab")` → `queryChanged("a")` → `search#2` の成功 → `search#1` の成功だった。最後に最新クエリ `a` に対して `ab` の結果が表示される。バグ版でも、このトレースの二つの完了を発行順に入れ替えると違反せず、`a` の結果が表示された。探索が送る外部 Action はクエリ変更だけで、応答 Action は Effect が依存リクエストの完了後に送る。

リポジトリルートでテストをビルドした後、以下を実行した。

```sh
slice_dir=/private/tmp/swift-statecheck-vertical-slice
slice_bin="$slice_dir/debug/VerticalSlice"
/usr/bin/time -p "$slice_bin" explore buggy > "$slice_dir/buggy.json"
/usr/bin/time -p "$slice_bin" explore fixed > "$slice_dir/fixed.json"
jq '{schemaVersion, trace}' "$slice_dir/buggy.json" > "$slice_dir/trace.json"
/usr/bin/time -p "$slice_bin" replay buggy "$slice_dir/trace.json" > "$slice_dir/replay.json"
"$slice_bin" replay fixed "$slice_dir/trace.json" > "$slice_dir/replay-fixed.json"
jq -e -s '.[0].specificationID == .[1].specificationID and .[0].trace == .[1].trace and .[1].seed == null' \
  "$slice_dir/buggy.json" "$slice_dir/replay.json"
```

以下は `jq 'del(.trialChoices)' "$slice_dir/buggy.json"` で、生成した試行ごとの選択列だけを省いた実出力。coverage は探索 7 試行の集計で、縮小候補の評価回数は含めない。初期境界では Invariant のみを評価する。

```json
{
  "choiceReplayPolicy": "clampToRange",
  "coverage": {
    "actionCounts": {"queryChanged": 50},
    "eventCounts": {"advanceTime": 49, "requestFailed": 19, "requestSucceeded": 16},
    "specifications": {
      "search.current-failure-clears-loading": {"applied": 9, "evaluated": 134, "notApplicable": 125},
      "search.displayed-result-matches-query": {"applied": 141, "evaluated": 141, "notApplicable": 0},
      "search.query-change-starts-search": {"applied": 50, "evaluated": 134, "notApplicable": 84}
    },
    "warnings": []
  },
  "observed": {"isLoading": false, "query": "a", "result": {"query": "ab", "text": "Results for ab"}},
  "originalStepCount": 14,
  "runsExecuted": 7,
  "schemaVersion": 1,
  "seed": 42,
  "shrinkRunsExecuted": 83,
  "shrunkChoices": [0, 1, 0, 0, 1, 1, 0, 1, 0, 0],
  "shrunkStepCount": 4,
  "specificationID": "search.displayed-result-matches-query",
  "status": "violation",
  "trace": [
    {"kind": "action", "name": "queryChanged", "payload": {"query": "ab"}, "virtualTimeMilliseconds": 0},
    {"kind": "action", "name": "queryChanged", "payload": {"query": "a"}, "virtualTimeMilliseconds": 0},
    {"kind": "completion", "requestID": {"endpoint": "search", "ordinal": 2}, "response": {"query": "a", "text": "Results for a"}, "result": "success", "virtualTimeMilliseconds": 0},
    {"kind": "completion", "requestID": {"endpoint": "search", "ordinal": 1}, "response": {"query": "ab", "text": "Results for ab"}, "result": "success", "virtualTimeMilliseconds": 0}
  ]
}
```

観測予算ゼロでは、検索 Effect の起動直後に `notQuiescent` と `budgetExceeded` を返し、その操作の後に仕様を評価しなかった。子 Task が親の Effect コンテキストを継承して依存を待つケースも `notQuiescent` とし、待機所有者の不一致を診断に残した。別のテストでは、制御 Clock を 2 ms、1 ms と進めると期限 3 ms でリクエストが保留一覧に現れ、その失敗完了を具体トレースから再生できた。

## 未検証・推測

- 検証対象は Plain Swift の検索 Feature と協力的な Effect。TCA アダプターや複数のエンドポイント、複数の時計待機が同時に解除される場合の順序は未検証。
- 固定 seed と有限の予算で得た検出結果であり、一般的な検出率、任意の seed の縮小品質、性能上限は未測定。
- 具体トレースの再生は同じ Feature と互換な依存実装で確認した。Action のペイロードやリクエストの発行方法を変えた版への移行は未検証。
- 実行ホストは macOS 27.2.1。macOS 15 実機での動作は未検証。

## 制約・既知の問題

- 選択列は SplitMix64 から生成した整数列。再生時の範囲外の値はその時点の候補範囲の端に丸める。保留リクエストは発行順で並べるため、削除後の同じ添字が別の ID を指す場合がある。列が操作の途中で尽きた場合は、その操作の開始前で試行を終える。
- 縮小は操作に対応する選択区間と整数列上の区間を削除し、整数値を 0 方向に試す。毎回システムを作り直し、最初に報告された仕様 ID が一致し、手順数、選択数、辞書順のいずれかで改善する候補を採用する。大域的な最短性の保証はない。
- 修正版はクエリ文字列で照合する。同じクエリを再発行したときにリクエストの世代まで区別したい要件には、別の識別子と仕様が必要になる。
- 観測不能時は、最後に安定して読めた状態と、観測できなかった操作までのトレースを残す。試行終了時は Effect をキャンセルし、安定境界からの終了時には完了を待つ。観測不能時はキャンセルに協力しない Effect が試行の返却後も残り得る。
- トレースの適用段階で保留 ID または仮想時刻が合わない場合は `invalidTrace`。未対応のスキーマや壊れた JSON は CLI が標準エラーに出し、終了コードを非ゼロにする。探索・再生の判定は JSON の `status` に出力する。
- このスパイクの JSON には検索文字列と応答ペイロードが入る。一般の Feature を接続する際の秘匿化は未実装。
- 初回のビルド試行では、SwiftPM のユーザー領域の設定・セキュリティ・キャッシュに警告が出て、Clang のモジュールキャッシュへの書き込みが拒否された。テストソースを置く前のビルドでは空のテストターゲットの警告も出た。下記の最終検証では書き込み先を `/private/tmp` に置き、警告は出なかった。

## 設計上の推奨

- **選択列の表現**。Core は生成と再生に共通の整数カーソルを持ち、選択値の有効範囲を毎回ジェネレーターから受け取る。操作ごとの選択範囲も保持すると、可変長の操作を区切りごと削除できる。この seed では、整数列の区間探索だけで残った 5 手の反例が、操作単位の区間も試すことで 4 手になった。生成器・PRNG の版と範囲外ポリシーを選択列のメタデータに入れ、具体トレースのスキーマとは別に版管理する。
- **仕様 API**。安定した一意 ID を使い、Invariant は初期状態と各安定境界で、Transition contract は `before`・型付き操作またはイベント・`after` で評価する。`notApplicable`・`satisfied`・`violated` を明示して集計する。同一境界で複数の仕様が違反したときは、縮小対象に採用する ID の優先順を定める。状態に依存する生成の入力には、値セマンティクスのスナップショットとアダプターが列挙した選択可能イベントを渡す。
- **結果スキーマ**。`schemaVersion`、結果種別、仕様 ID、元と縮小後の手順数、探索と縮小の試行数を独立のフィールドにする。観測不能の理由と再生失敗の理由には機械判定できるコードを設ける。具体トレースは型付き codec で保存し、再生に必要なスキーマ版と操作列だけの文書も扱う。coverage には集計元を明記し、全試行の選択列やペイロードは保持範囲と秘匿化を設定できるようにする。

## 実行したテスト一覧と結果

既定の並列実行で 11 件を 10 回連続で実行し、全 110 件が成功した。Thread Sanitizer でも 11 件すべてが成功し、データ競合の報告はなかった。最終の 11 実行にコンパイラーおよび SwiftPM の警告はなかった。

```sh
set -e
slice_test() {
    local slice_scratch=$1
    shift
    CLANG_MODULE_CACHE_PATH="$slice_scratch-clang" xcrun swift test \
        --package-path Spikes/VerticalSlice --disable-sandbox \
        --scratch-path "$slice_scratch" --cache-path "$slice_scratch-cache" \
        --config-path "$slice_scratch-config" --security-path "$slice_scratch-security" "$@"
}
for slice_run in {1..10}; do
    slice_log="/private/tmp/swift-statecheck-vertical-slice-test-$slice_run.log"
    slice_test /private/tmp/swift-statecheck-vertical-slice > "$slice_log" 2>&1
    rg 'Test run with' "$slice_log"
done
slice_test /private/tmp/swift-statecheck-vertical-slice-tsan --sanitize=thread \
    > /private/tmp/swift-statecheck-vertical-slice-tsan.log 2>&1
```

| Swift Testing テスト | 確認した結果 |
| --- | --- |
| `findsStaleOverwriteAndShrinksToTwoQueriesAndTwoSuccesses` | 14 → 4 手。完了順を発行順にするとバグ版でも違反なし |
| `fixedSearchPassesTheSameBudgetUsingAllEventKinds` | 同じ予算で違反なし。全イベント種別を生成 |
| `sameSeedRepeatsChoicesVerdictAndShrink` | 基準と追加 5 実行の結果全体が一致。元と縮小済みの選択列からも同じ判定 |
| `replaysSavedJSONUsingOnlyTheConcreteTrace` | JSON ファイルから seed なしで同じ違反と状態を再現。修正版は同じトレースで通過 |
| `shrinkingRejectsADifferentSpecificationViolationAndHonorsItsBudget` | 別の仕様 ID の違反が生じる候補を棄却。候補 1 回の予算を順守 |
| `exhaustedTapeStopsBeforeAPartialOperationAndClampsValues` | 上下限外の整数を丸め、未完の操作を実行せず終了 |
| `expiredObservationBudgetKeepsTheExplorationInconclusive` | 観測予算ゼロで `notQuiescent(budgetExceeded)` |
| `anUnobservableChildWaitReportsItsReason` | 子 Task の待機を `notQuiescent(unsupportedWait)` と診断 |
| `coverageDistinguishesSkippedContractsAndUngeneratedActions` | 適用ゼロの仕様と生成ゼロの Action に警告 |
| `advancingVirtualTimeReleasesARequestAndReplaysItsFailure` | 仮想 Clock で待機から再開し、失敗完了まで JSON 再生。時刻不一致と発行前の完了を棄却 |
| `testingHelperReportsOnlyTheFinalOutcome` | 探索・縮小の途中で issue を出さず、最終違反を 1 件に集約。通過時は 0 件 |
