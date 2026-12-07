# Phase 1 監査の修正レビュー（Task X15）

## 総評

監査で再現した 0 手再生の停止理由と、257 個の選択値を codec なしで報告したときの案内は、どちらも修正を確認した。対応する回帰テストは現行ツリーで通り、修正前の `86632d2`（旧 `351386b`）では指摘どおりに失敗した。1 手以上の停止理由、T16・T20、README のスニペット 5 個も確認した。残件は、codec 自体が失敗した場合の案内と、文書に残る実装との差分。Linux Core ジョブの制限を Phase 1 で受け入れる決定は、現行の workflow と整合している。

## 重大な問題

該当なし。

## 中程度の問題

1. **257 個以上で、codec が失敗すると同じ操作を促す。** 257 手目で違反する探索結果に、符号化時に投げる codec を渡した。`attachment == nil`、`attachmentFailure?.code == .codecThrew` であり、文面には `pass a codec to include "choices" in the result JSON.` と `The result JSON attachment could not be created (codecThrew, step index 0).` が続けて出た。§7.2 にもこの条件の案内がない。添付ができた場合、codec 未指定の場合、符号化に失敗した場合を区別する。失敗時の上限行は選択列を省いた理由までとし、添付の失敗は既存の行で伝える方法がある。257 個の回帰テストにこの分岐も加え、§7.2 を合わせる。 [IssueText.swift:29–37](../../Sources/StateCheckTesting/IssueText.swift#L29-L37) · [IssueText.swift:107–125](../../Sources/StateCheckTesting/IssueText.swift#L107-L125) · [IssueTextTests.swift:108–128](../../Tests/StateCheckTestingTests/IssueTextTests.swift#L108-L128) · [DESIGN.md:905](DESIGN.md#L905)

2. **再生の取消時に返る判定と停止理由の区別が文書に残っていない。** DESIGN §5.4 は取消時の判定を `incomplete(cancelled)` とし、新しい 0 手の説明では停止理由だけを補っている。初期境界の観測前に取り消し、`tearDown` が `.notConfirmed` を返すと、実測では判定が `incomplete(isolationNotConfirmed)`、停止理由が `.cancelled`。PR-8b §4.2 は全ステップを観測した場合に触れているが、それより前に止まった場合を規定せず、D-8b-11 の決定欄は `.notConfirmed` と `.completed` を無条件に結び付けている。§5.4 とカードの両方に、上記の判定と停止理由の組み合わせを明記する。最後まで送信・観測した後の隔離未確認は `.completed` とし、0 手の入力では初期境界の観測を条件にする。 [DESIGN.md:765](DESIGN.md#L765) · [DESIGN.md:782](DESIGN.md#L782) · [PR-8b.md:134](cards/PR-8b.md#L134) · [PR-8b.md:331](cards/PR-8b.md#L331) · [TrialRunner.swift:149–164](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L149-L164) · [ReplayRunner.swift:30–35](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L30-L35)

3. **生成失敗の添付と、探索・再生間のエラー説明文の差は README に追記が必要。** README と §7.2 の追記で issue の例外が分かり、README では観測予算の渡し方も分かる。添付に失敗前の選択値が 1 個残る例を公開 API で作ったところ、結果 JSON に `choices` があり `trace` はなく、`choices` の再生は `.passed` だった。別に、`includeErrorDescriptions: true` で作った送信エラーを再生すると、`expectation` は `.reproduced` でも、探索の判定にあった `errorDescription` は再生で `nil` になった。README の生成失敗の段落に添付上の確定済みの列の意味を、予算の段落付近に説明文の差を追記する。 [README.md:183–191](../../README.md#L183-L191) · [DESIGN.md:907](DESIGN.md#L907) · [Documents.swift:266–284](../../Sources/StateCheckCore/Output/Documents.swift#L266-L284) · [DocumentWriter.swift:73–82](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L73-L82) · [Exploration.swift:119–123](../../Sources/StateCheckCore/Exploration/Exploration.swift#L119-L123) · [ReplayRunner.swift:11–14](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L11-L14) · [TrialRunner.swift:2–10](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L2-L10)

## 軽微な問題

1. **結果 JSON のフィールド一覧に `replay` が残る。** DESIGN §5.1 の公開入口の説明は現行 API に合っている。直後の §5.2 には `"replay": null` と再生時のフィールドである旨のコメントがあり、`ResultDocument` のフィールドと食い違う。§5.2 からこの行を削除し、§5.1 の埋め込みの説明では `trace` と `choices` が結果や出力方針によって省略されることも示す。 [DESIGN.md:613](DESIGN.md#L613) · [DESIGN.md:681–684](DESIGN.md#L681-L684) · [Documents.swift:20–32](../../Sources/StateCheckCore/Output/Documents.swift#L20-L32)

2. **baseline の新しい注記が時間の表を分断し、旧既定の説明も現在形のまま残る。** §6 の注記が表の 1 行目と 2 行目の間にあり、後続の 2 行が表から外れる。§2 の「実際に測る集合」は旧既定を指し、§8 のコマンド直後には現行の除外測定が 4 通りとも読める。§2 の元の文を測定時点が分かる形で注記に統合し、§6 の注記は表の前に置く。§8 の 138 秒は 4 通りを測った当時の時間と明記する。 [baseline.md:19–25](baseline.md#L19-L25) · [baseline.md:121–134](baseline.md#L121-L134) · [baseline.md:155–164](baseline.md#L155-L164) · [ShrinkQualityMeasurements.swift:14–29](../../Tests/AcceptanceTests/ShrinkQualityMeasurements.swift#L14-L29)

3. **§7.2 の `.redacted` の説明は明示的な上書きを含まない。** 現行の §5.3 と実装では、`.redacted` を選んでも `includeChoices: true` で選択列の出力を許可できる。257 個でこの組み合わせを実行すると、添付の `choices` への案内が出た。§7.2 の条件を「解決後の `includeChoices` が `true`」とし、`.redacted` では既定で `false` と補足する。 [DESIGN.md:744](DESIGN.md#L744) · [DESIGN.md:905](DESIGN.md#L905) · [OutputPolicy.swift:44–56](../../Sources/StateCheckCore/Output/OutputPolicy.swift#L44-L56) · [IssueText.swift:39–43](../../Sources/StateCheckTesting/IssueText.swift#L39-L43)

4. **README の整数精度の注意が一律に読める。** 文字列で ID を保存する案内は §5.3 の意図に合う。JavaScript の `JSON.parse` では `2^53 + 1` は丸められ、`2^53 + 2` は正確に読めることを確認した。README の `lose precision` を `can lose precision` にし、§5.3 も同じ表現に揃える。 [README.md:193](../../README.md#L193) · [DESIGN.md:729](DESIGN.md#L729)

5. **§8.3 の分離手段の断定は確認範囲を超える。** workflow は文書どおり、Core を単独でビルドしてから Core テストだけを実行する。現行構成で後者が統合側もビルドすることは、macOS で native ビルドを指定して確認した。「別パッケージにする必要がある」は分離手段を一つに限定している。現行の `Package.swift` と workflow では分離できないこと、別パッケージ化が構成変更の一案であることまでを記すと、受け入れた制限を確認範囲に即して示せる。 [DESIGN.md:978–979](DESIGN.md#L978-L979) · [ci.yml:43–59](../../.github/workflows/ci.yml#L43-L59) · [Package.swift:24–31](../../Package.swift#L24-L31)

## 確認できたこと

- **0 手再生と 1 手以上の対照。** 空の `Trace<Int>` で `awaitBoundary` 内から取り消し、`tearDown` が `.notConfirmed` を返す監査条件を公開 API で再現した。`TrialEnd.reason == .cancelled`、`lastObservedStepCount == nil`、再生の `verdict == .incomplete(.init(code: .isolationNotConfirmed))`、`stopReason == .cancelled`、入力・送信・観測の件数はすべて 0 だった。空の選択列でも `.cancelled`。空のトレースで初期境界を観測してから隔離未確認になった場合は `.completed`。1 手・2 手ではいずれも、最終手を送信して観測前に取り消すと `.cancelled`、最後の境界まで観測した後の隔離未確認は `.completed`。正の入力手数に対して、旧コードの観測数の既定値 0 と新コードの `nil` はどちらも完了条件を満たさない。 [ReplayRunner.swift:14–35](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L14-L35) · [TraceTests.swift:297–322](../../Tests/StateCheckCoreTests/TraceTests.swift#L297-L322)
- **257 個の実結果と T16・T20。** 1 手 1 値の探索を縮小なしで 257 手目に違反させた。codec 未指定では添付は `nil` で、codec を案内する文が 1 行出た。符号化に成功すると添付の `choices.values` に 257 個あり、添付の案内も 1 行だった。両方で `Replay choices:` の行は出ない。256 個では `Replay choices:` が 1 行あり、違反・観測不能・送信エラーの選択列再生、自由文の改行による行の偽造防止、issue の件数・呼出元、codec 例外時の issue 保持の各テストが通った。257 個でも `.redacted` の既定設定と `includeChoices: false` では上限の案内を含む選択列関連の行と添付の選択列が省かれた。T20 の文面・添付・Core の秘匿テストは合格。別実行の添付 smoke test では `statecheck-result.json` の `status`、2 手のトレース、選択値 4 個と `observed` の省略を検査した。 [IssueTextTests.swift:108–143](../../Tests/StateCheckTestingTests/IssueTextTests.swift#L108-L143) · [StateCheckTestingTests.swift:72–220](../../Tests/StateCheckTestingTests/StateCheckTestingTests.swift#L72-L220) · [StateCheckTestingTests.swift:315–359](../../Tests/StateCheckTestingTests/StateCheckTestingTests.swift#L315-L359) · [TraceTests.swift:598–665](../../Tests/StateCheckCoreTests/TraceTests.swift#L598-L665) · [AttachmentSmokeTests.swift:6–21](../../Tests/StateCheckTestingTests/AttachmentSmokeTests.swift#L6-L21)
- **修正前の回帰テスト。** `.git/worktrees` への書き込みが拒否されたため、scratchpad に `git archive 86632d2`（旧 `351386b`）を展開し、変更後の `TraceTests.swift` と `IssueTextTests.swift` だけをコピーして各テストを個別に実行した。いずれもビルド成功後に終了コード 1。`cancellationBeforeInitialObservationOfEmptyTraceIsCancelled` は実値 `.completed` で停止理由の期待が 1 件失敗。`limitIs256Values` は codec なしで従来の添付案内が出て 2 件失敗し、codec ありの対照は通った。一時コピーは削除済み。 [TraceTests.swift:321](../../Tests/StateCheckCoreTests/TraceTests.swift#L321) · [IssueTextTests.swift:108–128](../../Tests/StateCheckTestingTests/IssueTextTests.swift#L108-L128)

監査の「文書と実装の食い違い」は、§4.7 と §10.1 を最後の行にまとめて照合した。

| 監査項目 | 照合結果 |
| --- | --- |
| 再生の停止理由 | 実装修正済み。判定と停止理由の記述は中程度 2。 [DESIGN.md:765](DESIGN.md#L765) · [PR-8b.md:331](cards/PR-8b.md#L331) |
| 再生結果の JSON | §5.1 の公開入口と、探索結果に含まれる `trace` の再生経路は一致。§5.2 の残件は軽微 1。 [DESIGN.md:613](DESIGN.md#L613) · [Replay.swift:49–78](../../Sources/StateCheckCore/Replay/Replay.swift#L49-L78) |
| 生成失敗と再生の予算 | issue の例外と観測予算は反映済み。添付と説明文の残件は中程度 3。 [README.md:185–191](../../README.md#L185-L191) · [DESIGN.md:907](DESIGN.md#L907) |
| README の導入例と規則 2 | `CartExample` は同梱ターゲットで公開 product は 2 個。再利用検出は同じ探索内の class インスタンスの再登録時。マーカー間 5 個を HEAD とバイト比較し、T17 も 5 個とも合格。 [README.md:41](../../README.md#L41) · [README.md:240](../../README.md#L240) · [Package.swift:13–24](../../Package.swift#L13-L24) · [TrialRunner.swift:15–41](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L15-L41) · [ExampleTests.swift:84–98](../../Tests/AcceptanceTests/ExampleTests.swift#L84-L98) |
| README のワイヤ表現 | 移植性が要る ID の文字列化を反映。精度の表現は軽微 4。 [README.md:193](../../README.md#L193) |
| PR-8b の旧記述 | 具体 Action の欠落の理由コード、文書ヘッダーと `metadata` の先読み、プローブの 3 文書を確認。`DeterminismProbe` の別プロセス 2 回の出力は 3 行 7,059 バイトで一致。 [PR-8b.md:159](cards/PR-8b.md#L159) · [PR-8b.md:182](cards/PR-8b.md#L182) · [PR-8b.md:209](cards/PR-8b.md#L209) · [PR-8b.md:269](cards/PR-8b.md#L269) |
| PR-10 と baseline | カードの 4 通りは採否時の測定で、現在の `passSets` は `default` と `withoutP5`。現行基準値の表は末尾の「反映」。古い記述と表組みは軽微 2。 [PR-10.md:167](cards/PR-10.md#L167) · [ShrinkQualityMeasurements.swift:14–29](../../Tests/AcceptanceTests/ShrinkQualityMeasurements.swift#L14-L29) · [baseline.md:160–175](baseline.md#L160-L175) |
| DESIGN §4.7 と §10.1 | 第 3 手だけを削った選択列を再生すると、縮んだ列の第 3 手・第 4 手で保留の先頭を順に配送し、結果は `.passed`。最初の配送添字を 1 にすると 4 手目で違反し、T21 も合格。U1 は決定済み、U2 は未決定と見出し直下で分かる。 [DESIGN.md:579–594](DESIGN.md#L579-L594) · [PR7ShrinkTests.swift:122–139](../../Tests/StateCheckCoreTests/PR7ShrinkTests.swift#L122-L139) · [DESIGN.md:1085–1092](DESIGN.md#L1085-L1092) |

- **指定ビルドと全テスト。** Swift 6.4.2 の `xcrun swift build --build-tests --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-x15` は終了コード 0、警告 0。指定どおりの `xcrun swift test` は最初に既定キャッシュへの書き込みを拒否され、キャッシュと設定先を scratchpad に移しただけの試行では `sandbox_apply: Operation not permitted` となった。同じ `--scratch-path` で一時領域のキャッシュ・設定先と `--disable-sandbox` を指定すると終了コード 0、警告 0。集計は Core 240 件、Testing 25 件、Acceptance 14 件の計 279 件。測定専用の 5 件はスキップ、予期しない失敗は 0 件、意図した known issue は 6 件。
- **Linux Core ジョブの制限。** macOS の native ビルドでは `--target StateCheckCore` で Core を単独ビルドでき、続く `swift test --filter StateCheckCoreTests` は Testing と Acceptance もビルドした上で Core 240 件を実行した。記載の CI run `47522026388` は GitHub API が 404 を返し、Linux 上のログを独立に確認できていない。 [DESIGN.md:978–979](DESIGN.md#L978-L979) · [ci.yml:43–59](../../.github/workflows/ci.yml#L43-L59)

## 修正の確認（X19）

HEAD `86632d2`（旧 `351386b`）に対する作業ツリーの差分で、G17 が報告した 8 件を確認した。

| 指摘 | 判定 | 確認結果・修正案 |
| --- | --- | --- |
| 中程度 1　257 個以上で codec が失敗したときの案内 | 解消 | 257 手目に違反する探索結果で 3 分岐を実測した。codec 未指定時は codec を案内し、成功時は 257 個を含む添付の `choices` を案内する。符号化失敗時は上限行が省略理由で終わり、添付の失敗を別の 1 行で報告する。回帰テストと §7.2 も一致する。 [IssueText.swift:107](../../Sources/StateCheckTesting/IssueText.swift#L107) · [IssueTextTests.swift:108](../../Tests/StateCheckTestingTests/IssueTextTests.swift#L108) · [DESIGN.md:906](DESIGN.md#L906) |
| 中程度 2　取り消し時の判定と停止理由 | 解消 | 指摘した組み合わせは DESIGN §5.4、PR-8b §4.2、D-8b-11 に反映された。空のトレースで初期境界の観測前に取り消した場合と観測後に完了した場合を再実測した。どちらも判定は `.incomplete(isolationNotConfirmed)` で、停止理由は順に `.cancelled`、`.completed`。文書の適用範囲に関する別の問題を下に記す。 [DESIGN.md:764](DESIGN.md#L764) · [PR-8b.md:134](cards/PR-8b.md#L134) · [PR-8b.md:331](cards/PR-8b.md#L331) · [ReplayRunner.swift:30](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L30) |
| 中程度 3　生成失敗の添付とエラー説明文 | 未解消 | 2 手目の生成を失敗させると、既定の添付には `choices.values == [0]` と `stepEnds == [1]` が入り、`trace` は省略された。選択列の再生は 1 手で `.passed`。一方、`.redacted` の既定では添付があっても `choices` は省略される。同じファクトリで常に隔離未確認を返す例では、探索が `.systemError(phase: .generate)`、選択列の再生が `.incomplete(isolationNotConfirmed)`・`.completed` だった。添付の `choices` は出力方針が許す場合に含まれ、再生は確定済みの手だけを実行し、観測・検査・隔離確認が正常に終われば `.passed` と明記する。説明文の追記は実装と一致する。送信エラーの探索結果と添付に説明文があり、保存した結果 JSON の再生は `expectation == .reproduced`、再生の `SystemErrorInfo.errorDescription == nil` だった。 [README.md:185](../../README.md#L185) · [README.md:191](../../README.md#L191) · [DocumentWriter.swift:79](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L79) · [TrialRunner.swift:155](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L155) · [TrialRunner.swift:203](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L203) · [ReplayRunner.swift:14](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L14) |
| 軽微 1　結果 JSON のフィールド一覧 | 解消 | §5.2 から `replay` 行が削除され、§5.1 に `trace` と `choices` を省略する条件が加わった。公開型のフィールドと実測した添付に一致する。 [DESIGN.md:613](DESIGN.md#L613) · [DESIGN.md:678](DESIGN.md#L678) · [Documents.swift:20](../../Sources/StateCheckCore/Output/Documents.swift#L20) |
| 軽微 2　baseline の表と測定時点 | 解消 | §2 は採否前の値と現行の基準値を区別している。§6 の注記は表の前にあり、表の 3 行は連続している。§8 の 138 秒は当時の 4 通りの測定値で、現行の 2 通りは測定コードと一致する。 [baseline.md:23](baseline.md#L23) · [baseline.md:123](baseline.md#L123) · [baseline.md:156](baseline.md#L156) · [ShrinkQualityMeasurements.swift:14](../../Tests/AcceptanceTests/ShrinkQualityMeasurements.swift#L14) |
| 軽微 3　`.redacted` での `includeChoices` の上書き | 解消 | §7.2 は解決後の値を条件とし、`.redacted` の既定と明示的な上書きを説明する。257 手の探索に `.redacted` と `includeChoices: true` を指定し、添付に 257 個の値が入り文面も添付へ案内することを再確認した。 [DESIGN.md:906](DESIGN.md#L906) · [OutputPolicy.swift:44](../../Sources/StateCheckCore/Output/OutputPolicy.swift#L44) |
| 軽微 4　整数精度の注意 | 解消 | README と §5.3 は精度を失うことがあると記す。JavaScript の `JSON.parse` で `9007199254740993` は `9007199254740992` に丸められ、`9007199254740994` はそのまま読めた。 [README.md:193](../../README.md#L193) · [DESIGN.md:728](DESIGN.md#L728) |
| 軽微 5　Linux Core ジョブの分離手段 | 解消 | §8.3 は現行構成での制限を記し、別パッケージ化を一案としている。macOS の native ビルドで Core の単独ビルドと、Core テストのビルドに Testing と Acceptance が含まれることを再確認した。 [DESIGN.md:980](DESIGN.md#L980) · [ci.yml:43](../../.github/workflows/ci.yml#L43) |

**追加で見つかった文書の問題。** DESIGN §5.4 と PR-8b の D-8b-11 は、`tearDown == .notConfirmed` だけで判定が `.incomplete(isolationNotConfirmed)` になると読める。初手の `send` が投げ、`tearDown` が `.notConfirmed` を返す再生を実測すると、判定と停止理由はいずれも `.systemError` だった。両箇所とも、隔離未確認を判定に反映するのは試行の判定が `.passed` または `.incomplete` の場合と明記し、送信数と最終観測で停止理由を分けるのは最終判定が `.incomplete(isolationNotConfirmed)` の場合に限定する。PR-8b §4.2 の分岐はすでにその条件で記述されている。 [DESIGN.md:764](DESIGN.md#L764) · [PR-8b.md:134](cards/PR-8b.md#L134) · [PR-8b.md:331](cards/PR-8b.md#L331) · [TrialRunner.swift:149](../../Sources/StateCheckCore/Exploration/TrialRunner.swift#L149) · [ReplayRunner.swift:18](../../Sources/StateCheckCore/Replay/ReplayRunner.swift#L18)

**257 手目での文面の実測。** 縮小を無効にし、1 手につき 1 値を確定する探索を 257 手目で違反させた。最初の Action の符号化で投げる codec を渡すと `attachment == nil`、`attachmentFailure?.code == .codecThrew` で、該当箇所は次の 2 行だった。

```text
The choice sequence has 257 values (more than 256), so it is not shown here.
The result JSON attachment could not be created (codecThrew, step index 0).
```

**ビルドとテスト。** Swift 6.4.2 と指定の `--scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-x15` で `xcrun swift build --build-tests` が成功した。通常の `swift test` は既定のモジュールキャッシュへの書き込みを拒否されたため、キャッシュ・設定の保存先を一時領域に指定し、`--disable-sandbox` を付けて再実行した。Core 240 件、Testing 25 件、Acceptance 14 件の計 279 件の集計で予期しない失敗は 0 件。既知の issue は 6 件で、測定専用テスト 5 件はスキップされた。同じ scratch path での macOS native ビルドによる Core 限定実行も 240 件が合格した。native 指定には非推奨の警告が出た。Linux ジョブのログは今回の確認範囲外。
