# PR-9（Swift Testing 連携）レビュー

## 総評

重大な問題は見つからなかった。公開シグネチャは PR-0 の宣言と同じで、カードの通常の文面、256 個の境界、呼び出し位置、構成エラー、codec が投げた場合の判定 issue 1 件と添付なしを確認した。カードのテストの期待値に緩和は見当たらず、文面 A の JSON はカードのリテラルでも検査している。マージ前に、複数行の自由文でも再生用の行を一意に取り出せるようにし、添付を保存できない場合の issue 件数の契約と T20 のテストを詰めたい。 [PR-9 カード](cards/PR-9.md) · [DESIGN §7.2](DESIGN.md#L900)

## 重大な問題

該当なし。

## 中程度の問題

1. **複数行の自由文から別の `Replay choices:` 行を拾える**
   `Message`、`Detail`、`Error description` の改行がそのまま出力されるため、実測では仕様のメッセージに別の有効な選択列を含めるとカード §5.2 の抽出方法で最初の行が `passed` を再生し、`includeChoices: false` でも接頭辞付きの行が残ったので、DESIGN §7.2 の一行形式を守るよう動的な文面の改行をエスケープし、この二条件をテストに加える。 [IssueText.swift:59–69](../../Sources/StateCheckTesting/IssueText.swift#L59-L69) · [IssueText.swift:88–109](../../Sources/StateCheckTesting/IssueText.swift#L88-L109) · [StateCheckTestingTests.swift:24–31](../../Tests/StateCheckTestingTests/StateCheckTestingTests.swift#L24-L31) · [DESIGN §7.2](DESIGN.md#L904)
2. **添付の保存に失敗すると Swift Testing が二件目の issue を記録する**
   書き込み不可の添付先で `Attachment.record` を呼ぶと判定の error と保存失敗の warning が捕捉されて smoke test の件数が 2 になったため、カード §4.1 の「1 件」を StateCheck が記録する判定 issue に限定し、公開 API のコメントに Swift Testing の保存時 warning を明記する。 [StateCheckTesting.swift:85–103](../../Sources/StateCheckTesting/StateCheckTesting.swift#L85-L103) · [AttachmentSmokeTests.swift:11–19](../../Tests/StateCheckTestingTests/AttachmentSmokeTests.swift#L11-L19) · [PR-9 カード §4.1](cards/PR-9.md#L73) · [Swift Testing の保存処理](https://github.com/swiftlang/swift-testing/blob/main/Sources/Testing/Attachments/Attachment.swift#L587-L598)
3. **T20 のテストが秘匿対象のペイロードや診断について退行を検出できない**
   seed 0 の添付対象は実測で縮小後の `.reveal` 1 手だけであり、現行テストでは添付に `choices`・`originalChoices`・`observed` のキーがないことや、`notQuiescent.detail` と `systemError.errorDescription` の秘匿も検査していないため、DESIGN §5.3 に沿って秘匿対象の Action が残る結果と秘密入りの各判定を作り、明示的な `.redacted` と秘匿 codec による既定の両方で文面と添付を検査する。 [StateCheckTestingTests.swift:209–225](../../Tests/StateCheckTestingTests/StateCheckTestingTests.swift#L209-L225) · [IssueTextTests.swift:120–133](../../Tests/StateCheckTestingTests/IssueTextTests.swift#L120-L133) · [DESIGN §5.3](DESIGN.md#L733-L747)
4. **Core で既知の深いペイロードによるクラッシュが判定の記録前に起きる**
   4096 重の有限な配列を返す codec を `issueReport(codec:)` に渡すと signal 11 で終了し、カード §4.2 の `catch` が扱う失敗値は返らなかったため、PR-9 では API の文書から Core の深さ制限を参照できるようにし、深さ超過を `TraceEncodingFailure` に変える対応は Core の後続変更に回す。 [IssueText.swift:13–20](../../Sources/StateCheckTesting/IssueText.swift#L13-L20) · [StateCheckTesting.swift:88–103](../../Sources/StateCheckTesting/StateCheckTesting.swift#L88-L103) · [JSON.swift:60–66](../../Sources/StateCheckCore/Output/JSON.swift#L60-L66) · [PR-8a レビューの再現結果](PR-8a-review.md#L89)

## 軽微な問題

1. **生成失敗の案内が出力方針で欠落し、専用テストもない**
   オーケストレーターの決定にある再現不能の案内は選択値を含まないが、実装では `includeChoices` が偽だと省かれるため、案内を選択列の表示条件から外し、生成失敗の既定・秘匿どちらでも案内が一行あり `Replay choices:` がないことを検査する。 [IssueText.swift:84–100](../../Sources/StateCheckTesting/IssueText.swift#L84-L100) · [IssueTextTests.swift:167–187](../../Tests/StateCheckTestingTests/IssueTextTests.swift#L167-L187) · [PR-6 レビューの申し送り](PR-6-review.md#L96-L98) · [PR-8b レビューの申し送り](PR-8b-review.md#L48-L51)
2. **観測不能の再生テストは判定の種類だけを検査する**
   カード §5.2 の期待値は満たすものの別の理由や早い境界で止まっても成功するため、DESIGN §5.4 の再現条件を参考に、理由コードと失敗境界の手数も照合する。 [StateCheckTestingTests.swift:182–206](../../Tests/StateCheckTestingTests/StateCheckTestingTests.swift#L182-L206) · [DESIGN §5.4](DESIGN.md#L790)
3. **違反の再生テストに強制アンラップが残る**
   `#expect` は不一致でも後続処理を止めないため、T16 の判定と Action 列の期待値を維持しつつ `try #require(result.counterexample)` で反例の欠落をテスト失敗として報告する。 [StateCheckTestingTests.swift:149–159](../../Tests/StateCheckTestingTests/StateCheckTestingTests.swift#L149-L159) · [PR-9 カード §5.2](cards/PR-9.md#L246)

## 後続 PR への申し送り

- **PR-11** は、仕様・生成器・codec・アダプターと `makeSystem` の中で `#expect` や `Issue.record` を呼ぶと試行や縮小候補の数だけ issue が出うるという §7.2 の制約と、代わりに `Evaluation`・`GenerationStop`・`throw` を使う方法を文書に入れる。再生例には観測予算も示し、`.generate` の添付 JSON に残りうる選択列は失敗前の列であることと、`includeErrorDescriptions` を有効にした探索の `Verdict` には再生側にない説明文が含まれることを明記する。 [DESIGN §7.2](DESIGN.md#L908) · [PR-8b レビューの申し送り](PR-8b-review.md#L48-L51)
- **PR-12** は `linux-integration` でバイト列の添付を確認し、T13 の全テスト反復と Thread Sanitizer を実行する。今回の macOS では添付名が衝突すると接尾辞付きで別ファイルに保存された。 [ci.yml:61–75](../../.github/workflows/ci.yml#L61-L75) · [DESIGN §8.2](DESIGN.md#L958)

## 確認できたこと（実行したコマンドと結果つき）

SwiftPM のビルドとテストには `--disable-sandbox` を付け、`$TMPDIR/statecheck-r9-rXgFEy` 配下の `build`（再ビルドは `build-clean`、追加検証は `probe-build`）、`cache`、`config`、`security` をそれぞれ `--scratch-path`、`--cache-path`、`--config-path`、`--security-path` に指定し、`CLANG_MODULE_CACHE_PATH` に同ディレクトリ配下の `clang` を指定した。

- `xcrun swift --version` は arm64 macOS の Apple Swift 6.4.2。`xcrun swift build --build-tests` は成功した。初回は SwiftPM のユーザー設定・セキュリティディレクトリに関する警告が 2 件あり、その両パスを専用ディレクトリに指定した再ビルドでは警告・エラーともに 0 件だった。
- `xcrun swift test --skip-build --filter StateCheckTestingTests` は 22 件合格（12 + 9 + 1、意図した known issue は 6 件）。`xcrun swift test --skip-build` は 22 件、Core 239 件、Acceptance 8 件の計 269 件が合格した。T1–T3、T16 の違反・send・観測不能の再生、文面 A、256／257 個の境界、PR-7 の `originalNotReproduced` と `originalChanged` の案内を確認した。 [PR-7 レビューの申し送り](PR-7-review.md#L68-L69)
- `xcrun swift test --skip-build --filter StateCheckTestingTests --parallel --maximum-repetitions 10` は 22 件が各 10 回合格した。`IssueLog` はテストごとのインスタンスで配列へのアクセスを `NSLock` で守り、`withKnownIssue` の範囲は対象呼び出しだけで `isIntermittent` は使っていない。実装は Swift 6 モードでビルドでき、`@MainActor` 上の同じテストタスクから渡された `SourceLocation` で `Issue.record` と `Attachment.record` を同期的に呼ぶ。Thread Sanitizer は未実行。 [StateCheckTestingTests.swift:7–19](../../Tests/StateCheckTestingTests/StateCheckTestingTests.swift#L7-L19) · [StateCheckTesting.swift:97–104](../../Sources/StateCheckTesting/StateCheckTesting.swift#L97-L104)
- `xcrun swift test --skip-build --filter AttachmentSmokeTests --attachments-path "$TMPDIR/statecheck-r9-rXgFEy/attachments"` は 1 件合格し、直下に `statecheck-result.json` を作成した。`python3` で JSON の `format == "statecheck.result"`、`status == "violation"`、`add` と `decrement` の 2 手、選択列 `["0", "0", "1", "0"]`、`observed` キーの欠落を確認した。同じ添付先に `--maximum-repetitions 2` で再実行すると接尾辞付きのファイルが 2 個増え、`shasum -a 256` は 3 個すべて一致した。
- `mkdir -m 500 "$TMPDIR/statecheck-r9-rXgFEy/attachments-readonly"` で作った添付先を `--attachments-path` に指定して同じ smoke test を実行すると、`log.issues.count == 1` が実測 2 で失敗し、ファイルは作られなかった。
- `xcrun swift test --package-path "$TMPDIR/statecheck-r9-rXgFEy/probe" --filter ReviewProbeTests --attachments-path "$TMPDIR/statecheck-r9-rXgFEy/attachments-readonly"` は一時コピーで 6 件合格した。複数行メッセージによる行の取り違え、保存失敗の warning、生成失敗の保存済み選択列が `passed` を返すこと、秘匿時の案内の欠落を再現した。観測不能では再生前後の `Verdict` が一致し、入力 1・送信 1・観測 0 だった。明示的な `.redacted` と秘匿 codec の既定で、秘密の自由文・説明文・状態と選択列が文面と添付から省かれること、および説明文の明示的な許可が両方の出力に反映されることも確認した。Action ペイロードは DESIGN §5.3 のとおり codec が秘匿を決める。 [DESIGN §5.3](DESIGN.md#L735-L746)
- `xcrun swift test --package-path "$TMPDIR/statecheck-r9-rXgFEy/probe" --filter ReviewDepthProbeTests` は一時コピーでの単独実行中に signal 11 で終了した。4096 重の配列を渡した `issueReport(codec:)` の戻り値は得られなかった。
- `docker ps` はローカルのデーモンに接続できず、実行検証は macOS のみ。ソース照合では、添付の呼び出しは標準の `[UInt8]` を渡す API を使っており、対象ファイルに Darwin 固有の依存は見当たらなかった。 [Swift Testing の添付 API](https://developer.apple.com/documentation/testing/attachments)
- `git status --short --untracked-files=all`、`git diff --check`、`git diff --cached --name-only` で作業範囲を確認した。リポジトリで追加したのはこのレビュー文書のみで、ステージ済み差分はない。
