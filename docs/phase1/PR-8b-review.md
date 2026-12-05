# PR-8b レビュー（再生・理由コード・出力方針・DeterminismProbe）

- レビュー担当: Claude Opus 5.5（実装は Codex）
- 対象: 未コミットの作業ツリーにある PR-8b の差分。`Replay/Replay.swift`、`Replay/ReplayRunner.swift`（新規）、`Output/Documents.swift`（`counterexampleTrace` と `Trace.init(document:codec:)`）、`Output/DocumentWriter.swift`（`result`）、`Output/OutputPolicy.swift`、`Output/ChoiceSequenceJSON.swift`（新規）、`Sources/DeterminismProbe/main.swift`、`Package.swift` の DeterminismProbe の依存 1 行、`ci.yml` の macOS のステップ、`Tests/StateCheckCoreTests/TraceTests.swift`（新規）
- 対象外: `Package.swift` の AcceptanceTests の `exclude`、`Tests/AcceptanceTests/ShrinkQuality*`、`docs/phase1/baseline.md`、`Sources/StateCheckCore/Shrinking/`、`Tests/StateCheckCoreTests/PR7ShrinkTests.swift`（PR-10 の並行作業）

## 総評

カード PR-8b のシグネチャ、振る舞いの規則、テスト 28 件の期待値と合っている。テストは期待値を 1 つも緩めておらず、多くはカードより厳しい（テスト 4 の入力の追加、テスト 14 で 3 件とも `stepIndex == 0` を確認、テスト 18 で `replay(choices:)` の構成エラーの順序、テスト 22 の `Duration` の上限、テスト 23 の `generate`、テスト 24 の `StateCodec` の失敗 2 種）。公開 API の追加はカード §3.1 の 2 つだけで、既存の公開シグネチャは変わっていない。

DESIGN §5.4 の検査の優先順位（構成エラー → 文書の構造 → 版 → 復号 → 厳密な読み取り → 実行 → 期待値）は 3 つの入口で設計どおりに実装されている。`choiceMetadataMismatch` への写しも PR-1 レビューの中程度 1 と DESIGN §5.4 の 2026-12-05 の追記どおり。出力方針は DESIGN §5.3 の表どおりで、`.redacted` のとき、自由文・選択列・状態・エラーの説明が結果の文書に出る経路は見つからなかった。新しい Core のファイルは何も import せず、標準ライブラリの API（`Duration.components` など）だけを使うので、Linux の FoundationEssentials の制約には触れない。DeterminismProbe は別プロセスの 2 回の実行で `cmp` が一致した（ロケールとタイムゾーンを変えても一致）。

重大な問題はない。中程度の問題が 2 件ある。1 件は Codex が報告した「カードとの差分」3 件目で、`stopReason` の意味が DESIGN の定義から外れるもの。もう 1 件は、PR-8a レビューの申し送りが解消されないまま残ったもので、StateCheck 自身が書いた結果の文書を `replay(json:)` で読めない場合がある。どちらもカードの規則どおりに実装した結果なので、実装の誤りではなく、カードの見直し点として扱うのがよい。

Codex の報告にある「カードとの差分」4 件の評価:

1. `decodeTraceDocument` を `Result<TraceDocument, InvalidTraceReason>` ではなく `throws(TraceDecodingFailure)` にした: **妥当**。`InvalidTraceReason` は `Error` に準拠しないので、カードのシグネチャはコンパイルできない。内部の関数なので PR-9 には影響しない。
2. ミリ秒への換算で、`Int64` の範囲を超える `Duration` を両端に丸める: **妥当**。カード §4.12 の式のままだと、`.seconds(Int64.max)` の予算で `seconds * 1_000` がオーバーフローしてトラップする。テスト 22 がこの境界を確認している。
3. キャンセルの後に `tearDown` が `.notConfirmed` を返すと、全ステップを送る前でも `stopReason == .completed` になる: **カードの表の文字どおりではあるが、DESIGN §5.4 の `completed` の定義（すべて送り、すべて観測し、違反なし）と食い違う**。中程度 1 に書く。
4. 文書全体を `TraceValue` として先に復号するので、範囲外の数値はその段階で `malformedDocument` になる: **カードどおり**。ただし PR-8a レビューの申し送り（必要なキーだけを読んで分類する）はカードに反映されていない。中程度 2 に書く。

## 重大な問題

なし。

## 中程度の問題

1. **キャンセルされた再生が `stopReason == .completed` を返す。** [ReplayRunner.swift:29–30](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L29-L30) は `.incomplete(isolationNotConfirmed)` を必ず `.completed` に写す。ところがコミット済みの `runTrial` は、試行がキャンセルされても、`tearDown` が `.notConfirmed` を返せば判定を `isolationNotConfirmed` に置き換える（[TrialRunner.swift:156–162](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L156-L162) の `case .passed, .incomplete:`）。このため、途中でキャンセルされた再生が、`sentStepCount < inputStepCount` のまま `stopReason == .completed` を返す。DESIGN §5.4 の手数の表は `completed` を「すべて送り、すべて観測し、違反なし」と定義しており、カード D-8b-11 の理由（全ステップは送って観測している）もこの場合には成り立たない。PR-9 などの利用者が `stopReason` だけを見ると、キャンセルされた再生を最後まで走ったものと読み違える。修正案: `sentStepCount == inputStepCount && observedStepCount == inputStepCount` のときだけ `.completed`、それ以外は `.cancelled` にし、カード §4.2 の表と D-8b-11 にこの条件を書き足す（判定はそのまま返す）。テストは、`Task` をキャンセルした状態で `.notConfirmed` を返すシステムを再生する 1 件でよい。

2. **文書全体を `TraceValue` として先に復号するので、StateCheck 自身が書いた結果の文書を `replay(json:)` で読めない場合がある。** [ReplayRunner.swift:100](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L100) と [ChoiceSequenceJSON.swift:8](../../Sources/StateCheckCore/Output/ChoiceSequenceJSON.swift#L8) は、カード §4.6・§4.8 のとおり文書の全体を `TraceValue` に復号してから `format` などを読む。PR-8a レビューで実測したとおり、`TraceValue` の読み手は、`Decimal` で表せず絶対値が 1 以上の小数（たとえば `1e300`。`Double.greatestFiniteMagnitude` を含む）を `malformedDocument` として拒否する。いっぽう `DocumentWriter` は、`StateCodec` が返した有限の値をそのまま `observed` に書く（[DocumentWriter.swift:55–65](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L55-L65)）。このため、観測した状態に大きな `Double` を含む結果の文書は、`trace` のメンバーに問題がなくても、`replay(json:)` で `malformedDocument` になる（この組み合わせは実行していない。PR-8a レビューの実測からの推測）。同じ理由で、PR-8a レビューの申し送り 3 点目（`metadata.version` が範囲外のときに `choiceMetadataMismatch` ではなく `malformedDocument` になる）も解消されていない。DESIGN §5.4 は「範囲外の整数」を `malformedDocument` の例に挙げているので後者は設計の範囲内だが、前者は再生に使わないフィールドが再生を妨げる点で DESIGN §5.1 の「未知のフィールドを無視する」方針と合わない。修正案: 先頭の検査は `format`・`schemaVersion`・`trace`（結果の文書なら）・`metadata`（選択列なら）だけを `Decodable` の構造体で読み（`JSONDecoder` は要求していないキーの値を数値に変換しない、と推測する。テストで確かめる）、残りは今の `ResultTraceMember` / `ChoiceSequence` の復号に任せるよう、カード §4.6 2.1 と §4.8 1 を改める。

## 軽微な問題

1. **`replay(choices:)` が実行の前に止まったとき、`coverage` に Action の種類の名前がない。** [ReplayRunner.swift:57](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L57) は `actionKindNames: []` で `Coverage` を作るが、同じ選択列の問題が実行中に見つかった場合は `runTrial` が生成器の種類の名前を入れる（[TrialRunner.swift:110–122](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L110-L122)）。同じ入口で `coverage` の形が検査の段階によって変わる。修正案: `invalidReplayResult` に `actionKindNames` の引数を足し、`replay(choices:)` からは `actions.kinds.map(\.name)` を渡す（カード §3.2 のシグネチャの変更になるので、カードの更新と合わせる）。

2. **秘匿とペイロードの両方を持つステップの `stepIndex` が入口によって違う。** `Trace.init(document:codec:)` は `stepIndex: i` を付けて `malformedDocument` を投げる（[Documents.swift:305–309](../../Sources/StateCheckCore/Output/Documents.swift#L305-L309)）が、`replay(json:)` では PR-8a の `TraceDocument.Step` の復号が先に拒否する（[Documents.swift:210–219](../../Sources/StateCheckCore/Output/Documents.swift#L210-L219)）ので `stepIndex == nil` になる。テスト 5 の 3 件目はこの `nil` を固定している。DESIGN §5.4 はこの段階の `stepIndex` を定めていないので不具合ではないが、カード §4.7 の 3. を読むと JSON の入口でも `stepIndex` が付くように見える。修正案: カード §4.7 に「JSON の入口では `TraceDocument` の復号が先に拒否するので `stepIndex` は付かない」と一文足す。

3. **`replay(_ trace:)` と `runTrial` で、`action == nil` のステップの理由コードが違う。** `replay(_ trace:)` は `kind == .action` で `action == nil` のステップを `unknownStepKind` にする（[Replay.swift:34–39](../../Sources/StateCheckCore/Replay/Replay.swift#L34-L39)。カード §4.4 どおり）が、`runTrial` の防御は同じ入力を `malformedDocument` にする（[TrialRunner.swift:173–174](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L173-L174)）。`TraceStep.kind` と `action` は公開の `var` なので、利用者はこの状態を作れる。修正案: どちらかに揃える（`kind` は正しいので `malformedDocument` の方が意味に合う）。カードの変更を伴うので、PR-6 の所有ファイルは触らずにカード §4.4 を直すのがよい。

4. **テスト 23 は、`systemError(generate)` の選択列を再生すると `passed` になることを固定している。** [TraceTests.swift:493–507](../../Tests/StateCheckCoreTests/TraceTests.swift#L493-L507)。実際の振る舞い（生成の失敗は選択列から再現できない。PR-6 レビュー中程度 2、D-8b-7）を記録するテストとしては有用だが、意図のコメントがないので、将来この再生が再現するようになったときに「退行」として扱われるおそれがある。修正案: 「生成の失敗は選択列からは再現できないことの記録」というコメントを付ける。

5. **結果の文書の再生で、`trace` 以外の既知のフィールドの型を調べない。** テスト 2 は `"status":false` を持つ結果の文書を受け付けることを固定している（[TraceTests.swift:102–105](../../Tests/StateCheckCoreTests/TraceTests.swift#L102-L105)）。カード §4.6 の 6.（`trace` だけを復号）どおりで、DESIGN §5.4 の「必須フィールドの欠落」を結果の文書の `trace` 以外に適用しない決定と読める。修正案: カード §4.14 にこの決定を 1 行足す（実装はこのまま）。

6. **DeterminismProbe が出力するのは違反の文書だけ。** [main.swift](../../Sources/DeterminismProbe/main.swift) の 2 つの探索はどちらも `violation` で終わる（実行して確認）。観測不能・システムエラーの文書の決定性は、プロセス内のテスト（テスト 28 は違反だけ）でも別プロセスでも確かめていない。T4 (b) の文言は満たしているので、修正は任意。修正案: 余裕があれば `ThrowingSystem` の探索を 3 行目に足す（`errorDescription` は既定で出ないので決定的）。

## 後続 PR への申し送り

- **PR-9**
  - カード PR-9 の文面の行 11a は、`.systemError` の試行の選択列を `Replay choices:` として出す。`phase == .generate` のときは、その選択列を再生すると失敗の前で止まり `passed` になる（テスト 23 で確認）ので、行 11a の条件から `generate` を外すか、文面で再現できないことを示す。`DocumentWriter` も `generate` の選択列を結果の文書に入れる（DESIGN §5.3 は禁じていない）。
  - PR-9 はこの PR のファイルを変えずに使える。`OutputPolicy.resolved(codecRedactsPayloads:)` は公開で、PR-9 のカードの `codec?.redactsPayloads ?? false` の呼び方と合う。`ChoiceSequence(jsonBytes:)` は `ChoiceSequence.jsonBytes()` の出力を読み戻せる（テスト 17 が往復を確かめている）。`replay(choices:)` の判定は、`runTrial` の `includeErrorDescriptions` を既定（`false`）のまま呼ぶので、PR-9 のテスト 10 の `verdict == result.verdict` は探索側も既定の方針なら成り立つ。探索側で `includeErrorDescriptions` を有効にした結果と比べると、`errorDescription` が違って一致しない点に注意する。
  - 中程度 1 を直すまでは、`stopReason == .completed` を「最後まで走った」の意味で使わず、`sentStepCount == inputStepCount` も合わせて見る。
- **カードの見直し（オーケストレーター）**
  - 中程度 1（D-8b-11 と §4.2 の表）、中程度 2（§4.6 2.1、§4.8 1、PR-8a レビューの申し送り 3 点目）、軽微 1〜3、5。
- **PR-12 以降**
  - `AcceptanceTests` の `DeterminismProbe` への依存は変えていない（カード §4.13、PR-0-review 軽微 3 のとおり）。Linux の `linux-integration` ジョブは、トップレベルに `try await` を持つ実行ターゲットにテストのターゲットが依存する形でビルドする。手元の macOS では問題ないが、Linux では実行していない。

## 確認できたこと（実行したコマンドと結果つき）

- `xcrun swift test --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-r8b --filter TraceTests`: 終了コード 0。「Test run with 28 tests in 1 suite passed」。出力に `warning:` は 0 行。
- `xcrun swift test --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-r8b`: 終了コード 1。StateCheckCoreTests ほかで 236 件中、失敗は `PR7ShrinkTests.seedNineShrinksByDeletingAndAdjusting()` の 2 件の期待値（`first.best.choices?.values`、`candidatesTried == 82`）だけ。`TraceTests` を含むほかのスイートは合格し、AcceptanceTests は 8 件合格。レビューの開始時には変更のなかった `Sources/StateCheckCore/Shrinking/ShrinkPass.swift` と `Tests/StateCheckCoreTests/PR7ShrinkTests.swift` が、実行の時点で変更済み（`git status --short` で確認）だったので、PR-10 の並行作業による失敗と判断した。PR-8b のファイルは縮小に触れていない。出力に `warning:` は 0 行。
- `xcrun swift build --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-r8b --product DeterminismProbe`: ビルド成功。
- スクラッチの `/private/tmp/claude-501/s/000150514649/scratchpad/probe.sh` で、ビルドした `DeterminismProbe` を別プロセスで 2 回実行した（2 回目は `LC_ALL=ja_JP.UTF-8 TZ=Asia/Tokyo`）。`cmp` の終了コード 0。出力は 2 行で、2 行とも `{"choices":` で始まる（カード §6 が許すキーの順序による違い）。各行の `status` は `violation`、`timings` と `errorDescription` は 0 件。
- `git diff`（PR-8b の 6 ファイル）と新規 3 ファイルを読み、カード §3〜§5 と 1 項目ずつ照合した。`Package.swift` の PR-8b の変更は DeterminismProbe の依存の 1 行だけ、`ci.yml` は macOS ジョブの最後の 1 ステップだけで、Linux の 2 つのジョブは変わっていない。GitHub Actions の `run` は `bash -e` で動くので、プローブが異常終了すればステップが失敗し、2 回とも空なら `test -s` で失敗する。
- 検査の優先順位: `validateReplayConfiguration` が 3 つの入口の最初にある（[Replay.swift:12, 33, 57](../../Sources/StateCheckCore/Replay/Replay.swift#L12)）。順序は ID の重複 → `actions.validate()` → 予算で、テスト 18 が 4 つの組み合わせで確かめている。`decodeTraceDocument` は JSON → `format` の有無と型 → `format` の値 → `schemaVersion` の有無と型 → 値 → 入れ子の `trace` に同じ検査 → 復号、の順（カード §4.6）。`Trace.init(document:codec:)` は版 → 期待値の矛盾 → 全ステップの構造 → 全ステップの復号の順で、codec の `TraceDecodingFailure` の `detail` を捨て、ほかのエラーは `actionDecodingFailed` にする（秘密を `detail` に入れない）。`replay(choices:)` は `ChoiceSource(strict:).invalidTraceReason` でシステムを作る前に止まる（テスト 13 の `makeSystem` が呼ばれないことで確認）。
- 期待値の照合: `matchExpectation` はカード §4.3 と DESIGN §5.4 の 1.〜4. の順で、`invalidTrace` のときは `expectation == nil`。`counterexampleTrace` は `systemError(generate)` と `passed`・`incomplete`・`invalidTrace` で `nil`（D-8b-7）。
- 出力方針: `resolved` はカード §4.9 の式どおり。`omittedItems` は解決後の方針から固定の順に並べ、項目が実際にあるかによらない。`DocumentWriter.result` は、仕様の `message` と各違反の `message`、`notQuiescent` と `invalidTrace` の `detail` を `includeFreeText` に、`errorDescription` を `includeErrorDescriptions` に、`choices`・`originalChoices` を `includeChoices` に、`observed` を `includeObservedStates` と `StateCodec` の両方に通す。トレースのペイロードは codec の秘匿に従う。ほかに文書に入る文字列（`SystemErrorInfo.errorType`、`Coverage` の名前、仕様 ID、理由コード）は DESIGN §5.3 の表で「載せる」側のもの。`counterexample` は違反のときだけ、`inconclusive` は観測不能・システムエラーのときだけ使う（[DocumentWriter.swift:13–14](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L13-L14)）。
- 強制アンラップは `step.name!`（[Documents.swift:322](../../Sources/StateCheckCore/Output/Documents.swift#L322)）だけで、直前の構造の検査で `kind == .action` のステップの `name` が非 `nil` であることが保証される。整数のオーバーフローは、ミリ秒の換算の範囲の検査で防いでいる。Swift 6 の並行性: `replay` と `Trace.init(document:codec:)` は `@MainActor`、`makeSystem` は非 escaping のまま `runTrial` に渡している。ビルドに並行性の警告はない。
- Linux: 変更した Core のファイル（`Replay.swift`、`ReplayRunner.swift`、`ChoiceSequenceJSON.swift`、`OutputPolicy.swift`、`DocumentWriter.swift`、`Documents.swift` の追加部分）に `import` はなく、Foundation にしかない API を使っていない（`grep -n "^import\|canImport"` で確認）。`TraceTests.swift` は `import Foundation` して `replacingOccurrences(of:with:)` を使うが、テストのターゲットであり、ほかの Core のテスト（`TraceWireTests.swift` など）も同じく Foundation を読む。Linux のジョブは実行していない。
