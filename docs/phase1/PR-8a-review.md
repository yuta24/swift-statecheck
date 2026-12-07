# PR-8a レビュー

## 総評

修正後に再レビュー。カード §5 の19件は、指定の入力と期待値を保ったまますべて合格した。`runSeed` を省いた結果文書は自身の出力を復号できず、数値の境界では正しい値の拒否と小数の整数化が起きる。この2件は v1 の保存形式として公開する前に修正が必要。 [PR-8a カード §5](cards/PR-8a.md#L331-L373)

## 重大な問題

1. **`runSeed` を省いた結果文書が往復できない。** カード §4.4・D-8a-1 はキーの欠落と明示的な `null` を受理するが、`decodeNil(forKey:)` が `contains` より先に評価されるため `runSeed == nil` の結果を `jsonBytes()` から読み戻すと `keyNotFound` になるので、欠落を先に確認し、欠落・`null`・10進文字列の各経路をテストする。 [Documents.swift:84–96](../../Sources/StateCheckCore/Output/Documents.swift#L84-L96) · [同:99–109](../../Sources/StateCheckCore/Output/Documents.swift#L99-L109) · [PR-8a カード:278](cards/PR-8a.md#L278)
2. **数値の復号で有効な境界値を拒否し、小数を整数として受理する。** カード §4.1・D-8a-2 は整数値を `Int64` / `UInt64` に正規化するが、実測では `-9223372036854775808.0` と `18446744073709551615.0` を拒否し、`9007199254740992.5` を先行する `Int64` の復号で `.int(9007199254740992)` に変えてしまうため、丸める前の10進値で整数性と範囲を判定し、これらの表記と範囲外の両隣を回帰テストに加える。 [Trace.swift:85–111](../../Sources/StateCheckCore/Trace/Trace.swift#L85-L111) · [PR-8a カード:239–255](cards/PR-8a.md#L239-L255) · [DESIGN.md:722–730](DESIGN.md#L722-L730)

## 中程度の問題

1. **公開の文書型から、秘匿フラグと一緒にペイロードを書き出せる。** 公開の `Step.init` で `isRedacted: true` とペイロードを同時に渡すと `jsonBytes()` は値を出力し、復号器とスキーマがその出力を拒否するため、カード §4.3 の符号化規則を同節の受理条件と揃え、秘匿時は `Step.encode(to:)` でもペイロードを省く。 [Documents.swift:180–186](../../Sources/StateCheckCore/Output/Documents.swift#L180-L186) · [同:222–230](../../Sources/StateCheckCore/Output/Documents.swift#L222-L230) · [DocumentWriter.swift:35–41](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L35-L41) · [PR-8a カード:261–274](cards/PR-8a.md#L261-L274)
2. **深い配列を含む文書の符号化でプロセスが停止する。** Swift 6 のデバッグビルドでは有限値だけの509重の配列で `.nonFiniteNumber` が返り、4096重では呼び出しを `do/catch` で囲んでも符号化中に `SIGSEGV` が起きたため（スタック枯渇は推測）、エンコーダーに渡す前に入れ子の深さを反復処理で検査し、深さ超過をエラーとして返せるようカードの失敗契約も更新する。 [Trace.swift:123–140](../../Sources/StateCheckCore/Trace/Trace.swift#L123-L140) · [JSON.swift:32–48](../../Sources/StateCheckCore/Output/JSON.swift#L32-L48) · [PR-8a カード:69–81](cards/PR-8a.md#L69-L81)
3. **任意の `Codable` が投げたエラーまで `.nonFiniteNumber` に変わる。** `encode(to:)` から独自のエラーを投げる Action で `Trace.document(codec:)` を呼ぶと `.nonFiniteNumber` と添字 0 が返るが、カード §4.5 が写像するのは `EncodingError` で §4.7 はその他の codec エラーを `.codecThrew` にするため、`encodeToValue` の型付き throws を外して捕捉対象を絞り、独自エラーと `TraceValue` への復号エラーは呼び出し元に伝える。 [Trace.swift:273–279](../../Sources/StateCheckCore/Trace/Trace.swift#L273-L279) · [JSON.swift:21–25](../../Sources/StateCheckCore/Output/JSON.swift#L21-L25) · [DocumentWriter.swift:24–30](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L24-L30) · [PR-8a カード:281–290](cards/PR-8a.md#L281-L290)
4. **未知のステップ種別ではスキーマが不正な `redacted` を通す。** スキーマの `const` と排他制約が `action` の `then` 内に限られ、Swift が `dataCorrupted` とする `event.future` の `"redacted": false` と `"redacted": true, "payload": null` を受理するため、両制約を `steps.items` の共通規則へ移し、`name` の必須化は `action` の条件内に置く。 [trace/v1.json:20–36](../schemas/trace/v1.json#L20-L36) · [Documents.swift:197–213](../../Sources/StateCheckCore/Output/Documents.swift#L197-L213) · [PR-8a カード:267–271](cards/PR-8a.md#L267-L271) · [同:314](cards/PR-8a.md#L314)

## 軽微な問題

1. **`codable(name:)` の秘匿入力で失敗理由がカードと異なる。** `EncodedAction.redacted(name:)` のペイロードは `nil` なので §4.5 の名前付き codec の規則では `.actionDecodingFailed` になるが、現在の内部クロージャは先に `.redactedPayload` を返すため、名前付き codec はペイロードの検査を先に行い、PR-8b の再生入口で秘匿ステップを `.redactedPayload` に写す。 [Trace.swift:251–257](../../Sources/StateCheckCore/Trace/Trace.swift#L251-L257) · [PR-8a カード:285–290](cards/PR-8a.md#L285-L290) · [PR-8b カード:187–190](cards/PR-8b.md#L187-L190)
2. **数値型の seed に対する復号エラーがカードの指定と異なる。** カード §4.4 は10進文字列の条件に合わない値に `dataCorrupted` を求めるが、`decimal` は数値型を読むと最初の `decode(String.self, forKey:)` から `typeMismatch` を返すため、必須キーの欠落と値の形式違反を区別し、数値入力のテストでエラー種別も確認する。 [Documents.swift:73–81](../../Sources/StateCheckCore/Output/Documents.swift#L73-L81) · [TraceWireTests.swift:247–252](../../Tests/StateCheckCoreTests/TraceWireTests.swift#L247-L252) · [PR-8a カード:276–279](cards/PR-8a.md#L276-L279)

## PR-8b への申し送り

- 既存の `StateCheckJSON.decode`、`TraceValue.decode(as:)`、codec の内部クロージャ、結果型の内部初期化子で実装できる。`replay(json:)` は `TraceDocument` の復号失敗を `.malformedDocument` に写し、結果文書からの再生はカードどおり `trace` メンバーを読む。公開の `Trace(document:codec:)` は文書を直接組み立てた呼び出し元にも対応するため、期待値と全ステップの構造を検証してから codec を呼ぶ。 [JSON.swift:16–29](../../Sources/StateCheckCore/Output/JSON.swift#L16-L29) · [Documents.swift:58–70](../../Sources/StateCheckCore/Output/Documents.swift#L58-L70) · [PR-8b カード:165–192](cards/PR-8b.md#L165-L192)
- 選択列は `metadata` の欠落が `.malformedDocument`、`metadata` 単体の型やポリシーの復号失敗が `.choiceMetadataMismatch`、未知の PRNG 文字列は復号後の再生時に `.choiceMetadataMismatch`。実測でも `wrap` は `ChoiceMetadata` の復号に失敗し、`xorshift/1` は復号できた。 [Choices.swift:60–92](../../Sources/StateCheckCore/Choices/Choices.swift#L60-L92) · [PR-8b カード:196–202](cards/PR-8b.md#L196-L202) · [同:370](cards/PR-8b.md#L370)
- PR-8b の事前検査で文書全体を `TraceValue` にすると、たとえば `metadata.version: 18446744073709551616` は `metadata` 単体の検査前に失敗し、§4.8 の手順では `.malformedDocument` になる。再生対象外の結果フィールドに同じ数値があっても §4.6 の手順では `trace` に到達できないので、DESIGN §5.1 の未知フィールドの無視とメタデータの理由コードを両立するには、PR-8b の事前検査で必要なキーだけを読んで失敗を分類できるようカードを確認する。 [Trace.swift:85–120](../../Sources/StateCheckCore/Trace/Trace.swift#L85-L120) · [DESIGN.md:607–619](DESIGN.md#L607-L619) · [PR-8b カード:165–175](cards/PR-8b.md#L165-L175) · [同:196–202](cards/PR-8b.md#L196-L202)

## 確認できたこと（実行したコマンドと結果つき）

- `git status --short --untracked-files=all`、`git diff --name-only`、`git diff --cached --name-only`。開始時は PR-8a の追跡済み3ファイルと新規5ファイルが対象で、ステージ済みの差分はなかった。途中から `Exploration/`、`Internal/Boundaries.swift`、`Shrinking/` の並行差分が現れたため、所有範囲は開始時の一覧と対象ファイルの差分で確認した。公開 API はカード §3.2–3.5 と Codable の適合に必要な宣言の範囲で、既存シグネチャ、PR-8b が実装するスタブ、`replay` フィールドを持たない決定も確認した。対象の追跡済みファイルへの `git diff --check -- <対象3ファイル>` は指摘なし。 [PR-8a カード:15–30](cards/PR-8a.md#L15-L30) · [同:388–396](cards/PR-8a.md#L388-L396)
- `xcrun swift --version` は Apple Swift 6.4.2。SwiftPM の各コマンドに `--disable-sandbox` と `$TMPDIR/statecheck-r8a-EQhnGA` 以下の `--scratch-path`、`--cache-path`、`--config-path`、`--security-path`、`CLANG_MODULE_CACHE_PATH` を指定した。 `xcrun swift build --build-tests` は終了コード 0、ビルドログの `warning:` と `error:` は各0行。`xcrun swift test --filter TraceWireTests` は19件、`xcrun swift test` は173件・9スイートが合格。Swift 6 モードで codec のクロージャが `@MainActor @Sendable` として宣言・格納され、共有の encoder / decoder を持たないことも確認した。 [Package.swift](../../Package.swift) · [Trace.swift:167–204](../../Sources/StateCheckCore/Trace/Trace.swift#L167-L204) · [同:306–322](../../Sources/StateCheckCore/Trace/Trace.swift#L306-L322) · [JSON.swift:8–18](../../Sources/StateCheckCore/Output/JSON.swift#L8-L18)
- `$TMPDIR/statecheck-r8a-EQhnGA/WireProbe` を別プロセス12回（`LC_ALL=C`、`en_US.UTF-8`、`ja_JP.UTF-8` 各4回）実行。辞書を毎回異なる挿入順で構築するプローブで、文書3種と辞書の出力はそれぞれ全回バイト一致した。この環境の `.sortedKeys` はサンプルを `A, Z, _a, a, k10, k2, nested, z, é, 値`、結果の該当キーを `runSeed, runsConfigured, runsExecuted` の順で出力した。コンパクトな1行で末尾改行がなく、`a/b` のスラッシュもエスケープされなかった。 [JSON.swift:8–14](../../Sources/StateCheckCore/Output/JSON.swift#L8-L14) · [TraceWireTests.swift:111–128](../../Tests/StateCheckCoreTests/TraceWireTests.swift#L111-L128) · [同:233–243](../../Tests/StateCheckCoreTests/TraceWireTests.swift#L233-L243)
- 同じプローブで `2.0` と `1e3` は `.int(2)` と `.int(1000)`、`9007199254740992`・`9007199254740993` と対応する `.0` 表記は正確に復号できた。 `18446744073709551616` と `-9223372036854775809` は拒否された。絶対値が 2^53 以上の整数値を拒否するガードは `Double` に到達した場合にかかる。`Double.greatestFiniteMagnitude` は `1.7976931348623157e+308` に符号化されたが、整数範囲外として読み戻せなかった。`payload` と `observed.before` の欠落・明示的な `null` は区別され、`runSeed: null` は出力で省略され、`"runSeed":"0007"` は `"7"` に正規化された。 [Trace.swift:85–111](../../Sources/StateCheckCore/Trace/Trace.swift#L85-L111) · [Documents.swift:84–109](../../Sources/StateCheckCore/Output/Documents.swift#L84-L109) · [同:127–137](../../Sources/StateCheckCore/Output/Documents.swift#L127-L137) · [TraceWireTests.swift:17–35](../../Tests/StateCheckCoreTests/TraceWireTests.swift#L17-L35)
- `python3 "$TMPDIR/statecheck-r8a-EQhnGA/check_wire_schema.py" . "$TMPDIR/statecheck-r8a-EQhnGA/wire.log"`。外部ツールを追加せず、Python 標準ライブラリで3スキーマの主要な制約とローカルの `$ref` を評価した。Swift が実際に生成した trace・choices・result は3種とも適合し、埋め込んだ choices の値を数値に変えると拒否された。上記の未知種別での差も再現した。この検査はファイル内で使うキーワードに限定した。 `$id` 3件と `producer` の `swift-statecheck` / `0.1.0` は命名決定とカードに一致した。 [naming.md:103–112](naming.md#L103-L112) · [Documents.swift:146–154](../../Sources/StateCheckCore/Output/Documents.swift#L146-L154) · [result/v1.json:50–56](../schemas/result/v1.json#L50-L56)
- 一時プローブを `xcrun swift build --package-path "$TMPDIR/statecheck-r8a-EQhnGA/probe-package"`（上記の隔離オプションつき）でビルドし、各深さを別プロセスで実行した。深さ508で符号化成功、509で捕捉可能な `.nonFiniteNumber`、4096で符号化中に `SIGSEGV`。 `ChoiceSequence.jsonBytes()` の `preconditionFailure` はカード指定で、現行の文字列・整数・固定形の文書からその catch に入る経路は見つからなかった。 [JSON.swift:64–73](../../Sources/StateCheckCore/Output/JSON.swift#L64-L73) · [Choices.swift:48–55](../../Sources/StateCheckCore/Choices/Choices.swift#L48-L55)

## 再レビュー（修正後）

**最終判定：マージ不可。修正後に再レビュー。** 前回の8件のうち6件は解消、2件は一部解消した。重大 2 で長い小数を整数に分類する問題が残り、今回の修正で小さな有限値を含む文書が往復できなくなった。入れ子の深さはユーザー決定に従い、文書化の十分さだけを判定した。

### 前回の指摘ごとの判定

| 指摘 | 判定 | 確認結果 |
| --- | --- | --- |
| 重大 1：`runSeed` の欠落 | 解消 | `runSeed == nil` の結果文書を `jsonBytes()` から読み戻すと元と一致した。明示的な `null` も `nil` になって再出力で省略され、`"0007"` は `"7"` に正規化された。 [Documents.swift:93–118](../../Sources/StateCheckCore/Output/Documents.swift#L93-L118) |
| 重大 2：整数の境界と小数の分類 | 一部 | `-9223372036854775808.0` は `.int(Int64.min)`、`18446744073709551615.0` は `.uint(UInt64.max)`、`9007199254740992.5` は `.double(9007199254740992.0)` になった。範囲外の両隣は整数表記と `.0` 表記の両方で拒否した。一方、`Decimal` の復号時点で精度を失う入力がある。`1.00000000000000000000000000000000000000000001` は修正前後とも `.int(1)` になり、`18446744073709551615.0000000000000000000000000000000001` は修正前の拒否から `.uint(UInt64.max)` に変わった。整数性は元の10進値で判定し、小数は `Double` に変換する段階で丸める必要がある。 [Trace.swift:87–116](../../Sources/StateCheckCore/Trace/Trace.swift#L87-L116) · [DESIGN §5.3](DESIGN.md#L722-L730) |
| 中程度 1：秘匿ステップのペイロード漏出 | 解消 | 公開の `Step.init` にペイロードと `isRedacted: true` を同時に渡すと、出力には `"redacted":true` が残り、ペイロードは省略された。Swift で読み戻せて、スキーマにも適合した。非秘匿時はペイロードの欠落と `null` を引き続き区別した。 [Documents.swift:203–243](../../Sources/StateCheckCore/Output/Documents.swift#L203-L243) |
| 中程度 2：深い入れ子の制限の文書化 | 一部 | `TraceValue` のコメントは浅い入れ子が前提で、符号化中にプロセスが停止しうると明記している。公開の `TraceDocument.jsonBytes()` には「非有限の `.double` でのみ失敗する」と残っており、有限値だけの509重で `.nonFiniteNumber` が返る実測と食い違う。API のコメントからも制限を参照できるようにし、深い文書ではそのエラーやプロセス停止が起こりうると記すと十分。508重は成功し、4096重は符号化中に `SIGSEGV` を再現した。 [Trace.swift:69–77](../../Sources/StateCheckCore/Trace/Trace.swift#L69-L77) · [JSON.swift:43–61](../../Sources/StateCheckCore/Output/JSON.swift#L43-L61) |
| 中程度 3：独自の符号化エラーの分類 | 解消 | 名前付き codec は独自エラーをそのまま伝え、`Trace.document(codec:)` は両方の組み込み codec で `.codecThrew` と添字 0 を返した。無限大は両方で `.nonFiniteNumber` と添字 1 を返し、JSON から `TraceValue` への復号エラーは `.codecThrew` に分類された。 [Trace.swift:217–229](../../Sources/StateCheckCore/Trace/Trace.swift#L217-L229) · [同:250–289](../../Sources/StateCheckCore/Trace/Trace.swift#L250-L289) · [DocumentWriter.swift:24–33](../../Sources/StateCheckCore/Output/DocumentWriter.swift#L24-L33) |
| 中程度 4：未知種別の秘匿規則 | 解消 | `event.future` の `"redacted":false` と `"redacted":true,"payload":null` を Swift とスキーマの両方が拒否した。ペイロードを省いた `"redacted":true` は両方が受理し、`name` の必須化は `action` に限られる。型制約を共通化した影響は下記の軽微な指摘に記載した。 [trace/v1.json:20–35](../schemas/trace/v1.json#L20-L35) · [Documents.swift:203–229](../../Sources/StateCheckCore/Output/Documents.swift#L203-L229) |
| 軽微 1：名前付き codec の秘匿入力 | 解消 | `EncodedAction.redacted(name:)` を名前付き codec に渡すと `.actionDecodingFailed` が返った。 [Trace.swift:250–273](../../Sources/StateCheckCore/Trace/Trace.swift#L250-L273) |
| 軽微 2：seed のエラー種別 | 解消 | 数値の `seed`・`runSeed` と必須の `seed: null` は `dataCorrupted`、`seed` の欠落は `keyNotFound`。任意の `runSeed: null` は受理した。 [Documents.swift:73–105](../../Sources/StateCheckCore/Output/Documents.swift#L73-L105) |

### 新しい指摘

1. **重大：小さな有限の小数を含むトレースが往復できず、組み込み codec でも文書を作れない。** `.double(1e-200)` を含む `TraceDocument.jsonBytes()` は `"payload":1e-200` を出力するが、読み戻すと `steps[0].payload` で `dataCorrupted`（`Unsupported number.`）になる。`Decimal` が表現できない数値を、`Double` が有限の小数として読めても拒否している。`1e-130`・`Double.leastNormalMagnitude`・`Double.leastNonzeroMagnitude` でも同じ結果になった。また `1e-200` を持つ `Codable` Action で `Trace.document(codec:)` を呼ぶと、両方の組み込み codec が `.codecThrew` と添字 1 を返した。同じプローブを前回のライブラリにリンクすると、文書の往復と Action の書き出しはすべて成功した。有限の小数を受理しつつ整数の範囲外は拒否するよう数値の判定を直し、少なくとも `1e-200` の往復を回帰テストに加える。 [Trace.swift:93–116](../../Sources/StateCheckCore/Trace/Trace.swift#L93-L116) · [JSON.swift:21–29](../../Sources/StateCheckCore/Output/JSON.swift#L21-L29) · [DESIGN §5.3](DESIGN.md#L722-L730)
2. **軽微：未知種別の任意フィールドでスキーマの受理範囲が狭まった。** `{"kind":"event.future","actionKind":null}` と `{"kind":"event.future","name":null}` を Swift は `nil` として受理する。修正前のスキーマではこれらの型制約は `action` の条件内にあり、修正後は共通の文字列制約が両方を拒否する。今回共通化した秘匿規則を保ちつつ、`name` と `actionKind` の型制約にも未知種別と明示的な `null` の受理条件を反映する。 [trace/v1.json:23–34](../schemas/trace/v1.json#L23-L34) · [Documents.swift:203–209](../../Sources/StateCheckCore/Output/Documents.swift#L203-L209) · [PR-8a カード D-8a-1](cards/PR-8a.md#L322)

### 確認したコマンドと結果

- `xcrun swift --version` は Apple Swift 6.4.2。`xcrun swift build --build-tests` は終了コード 0、警告・エラーともに0件。`xcrun swift test --filter TraceWireTests` は27件、`xcrun swift test` は202件・10スイートが合格した。全体テストは同じ作業ツリーで実行し、レビューは PR-8a の所有範囲に限った。SwiftPM にはすべて `--disable-sandbox` を付け、`$TMPDIR/statecheck-r8a2-5QNMH5` 配下を `--scratch-path`、`--cache-path`、`--config-path`、`--security-path`、`CLANG_MODULE_CACHE_PATH` に指定した。
- `xcrun swift build --package-path "$TMPDIR/statecheck-r8a2-5QNMH5/probe-package"` を同じ隔離指定で実行し、前回の `WireProbe` と `Depth` を修正後のライブラリで再ビルドした。`WireProbe` はロケール `C`・`en_US.UTF-8`・`ja_JP.UTF-8` で各4回実行し、辞書と3文書の出力はそれぞれ全12回でバイト一致した。結果文書の往復、秘匿、codec、数値、ペイロードと `observed.before` の欠落・`null` の違いも再確認した。
- `Depth 508`・`Depth 509`・`Depth 4096` を別プロセスで実行し、順に符号化成功、捕捉可能な `.nonFiniteNumber`、符号化中の `SIGSEGV` を観測した。`EdgeProbe` は上の一時パッケージと `--package-path "$TMPDIR/statecheck-r8a2-5QNMH5/baseline-package"` でそれぞれビルドし、修正後と前回のレビューで使ったライブラリに対して同じ入力を比較した。
- `python3 "$TMPDIR/statecheck-r8a2-5QNMH5/check_wire_schema.py" . "$TMPDIR/statecheck-r8a2-5QNMH5/wire.log"` で、Swift が出力した3文書と直接組み立てた秘匿ステップが適合し、不正な秘匿フラグ、秘匿とペイロードの併記、埋め込んだ choices の数値型の値が拒否されることを確認した。追加の `null` 入力も同じ検証器で評価した。検証器はスキーマで使用しているキーワードとローカルの `$ref` を評価する前回のスクリプト。
- `git status --short --untracked-files=all`、`git diff --cached --name-only`、`git diff --check -- <PR-8a 所有パス>` で対象と差分を確認した。ステージ済みの差分と追跡対象の空白エラーは0件。

## 再々レビュー（2 回目の修正後）

**最終判定はマージ不可。** 前回の未解消点4件は解消した。今回追加された復号経路では、指数の大きさによって同じゼロの型が変わり、受理したトレース文書の再読込で型が変わる。範囲外の指数で書かれたゼロも v1 の整数規則に従って正規化してからマージする。

### 指摘ごとの判定

| 指摘 | 判定 | 確認結果 |
| --- | --- | --- |
| 重大 2 の残り（小数の整数性判定） | 解消 | 合意した DESIGN §5.3 の精度を基準に確認した。38桁の 1 に近い小数は、`Double` の値が 1.0 に丸まっても `.double` になり、合意例の45桁の小数は `.int(1)` になった。9007199254740992.5 も `.double` のまま。整数の境界は下記の全表記で期待どおりだった。 [DESIGN §5.3](DESIGN.md#L723-L731) · [Trace.swift:94–127](../../Sources/StateCheckCore/Trace/Trace.swift#L94-L127) |
| 中程度 2 の残り（深い入れ子の文書化） | 解消 | `TraceDocument` と `ResultDocument` の `jsonBytes()` の両方に、深い入れ子で `.nonFiniteNumber` または符号化中のプロセス停止が起こりうる旨と `TraceValue` への参照がある。両文書で注記どおりの挙動を再現した。 [JSON.swift:51–66](../../Sources/StateCheckCore/Output/JSON.swift#L51-L66) · [Trace.swift:82–83](../../Sources/StateCheckCore/Trace/Trace.swift#L82-L83) |
| 前回の新しい指摘 1（小さな有限値の往復） | 解消 | 1e-130・1e-200・`Double.leastNormalMagnitude`・`Double.leastNonzeroMagnitude` は `TraceDocument` で値と型を保って往復した。`ResultDocument` の `observed.before` と `observed.after` でも確認し、1e-200 を含む Action は両方の組み込み codec で文書を作れた。 [Trace.swift:121–127](../../Sources/StateCheckCore/Trace/Trace.swift#L121-L127) · [TraceWireTests.swift:341–360](../../Tests/StateCheckCoreTests/TraceWireTests.swift#L341-L360) |
| 前回の新しい指摘 2（未知種別の任意フィールド） | 解消 | 未知種別の `name` と `actionKind` は、片方または両方が明示的な `null` でも Swift とスキーマが受理した。`action` は `name` の欠落と `null` を両方が拒否し、`actionKind` の `null` は受理した。`redacted` が false、または true で `payload` が明示的な `null` の入力は、`action` と未知種別の両方で拒否した。 [trace/v1.json:23–40](../schemas/trace/v1.json#L23-L40) · [Documents.swift:203–229](../../Sources/StateCheckCore/Output/Documents.swift#L203-L229) |

### 新しい指摘

1. **中程度。指数付きのゼロを受理した後、再読込で型が変わる。** 前回版が拒否した `-0.0e-200` と `0e200` は、今回の実装でそれぞれ `.double(-0.0)` と `.double(0.0)` になる。Swift の `JSONDecoder` はこの表記を `Decimal` では復号できず、`Double` ではゼロを返す。ゼロ自体は `Int64` に収まる。これらを `payload` に持つ `TraceDocument` を書き出すと `-0` と `0` になり、再読込ではいずれも `.int(0)` になって文書の等価比較が失敗する。`-0.0` と `-0.0e0` は初回から `.int(0)` になる。同じ正規化を `Double` の経路でもゼロに適用し、符号付き・符号なしの指数付きゼロと、`Double` の範囲を下回る非ゼロの棄却を回帰テストで確認する。 [Trace.swift:100–127](../../Sources/StateCheckCore/Trace/Trace.swift#L100-L127) · [DESIGN §5.3](DESIGN.md#L725-L728)

### 確認したコマンドと結果

- `git archive HEAD` で作った一時コピーに PR-8a の所有8ファイルを重ねた。`xcrun swift --version` は Apple Swift 6.4.2。`xcrun swift build --build-tests` は終了コード 0、警告・エラー各0件。`xcrun swift test --filter TraceWireTests` は32件、`xcrun swift test` は186件・9スイートが合格。件数は PR-7 の差分を除いた一時コピーでの結果。SwiftPM には `--disable-sandbox` を付け、`--scratch-path`、`--cache-path`、`--config-path`、`--security-path` と `CLANG_MODULE_CACHE_PATH` をすべて `$TMPDIR/statecheck-r8a3-SoHOzk` 配下に指定した。
- `xcrun swift build --package-path "$TMPDIR/statecheck-r8a3-SoHOzk/probe-package"` を同じ隔離指定で実行し、前回の WireProbe・EdgeProbe・Depth を再ビルドした。WireProbe は C・en_US.UTF-8・ja_JP.UTF-8 各4回で辞書と3文書の出力がバイト一致。EdgeProbe による組み込み codec と小さな有限値の確認に加え、Depth 508・509・4096 は順に成功、`.nonFiniteNumber`、符号化中の `SIGSEGV` だった。追加の ResultDepth では同じ結果を深さ507・508・4096で確認した。深さごとに別プロセスで実行した。
- 追加した NumberProbe で、`Int64.min` と `Int64.max`、`Int64.max + 1`、`UInt64.max`、範囲外の両隣を整数・.0・指数表記で照合し、すべて期待どおりの型と値または `dataCorrupted` を確認した。1e3 は `.int(1000)`、2e-1 は `.double(0.2)`。±1e-128、±1e-129、±5e-324 は `.double`。±1e200 と 1e309 は拒否、1e-324 と 1e-500 も拒否。`NaN` と `±∞` は文書の符号化で `.nonFiniteNumber` になった。`xcrun swift build --package-path "$TMPDIR/statecheck-r8a3-SoHOzk/previous-probe"` で前回版のライブラリに同じプローブをリンクし、指数付きゼロの挙動を比較した。`0.`、140個の `0`、`1e141` を連結した表記も調べた。数値は 1 で、この表記の `Decimal` 復号は失敗した。前回版と今回版の両方で `dataCorrupted` を確認した。
- `python3 "$TMPDIR/statecheck-r8a3-SoHOzk/check_wire_schema.py" "$TMPDIR/statecheck-r8a3-SoHOzk/pr8a" "$TMPDIR/statecheck-r8a3-SoHOzk/wire.log"` で、Swift の出力3文書が適合し、結果文書の `choices` に埋め込んだ数値型の値は拒否された。前回の検証器に型の配列と `allOf` の評価を加え、使用キーワードとローカルの `$ref` の範囲で15件のステップの受理・拒否が Swift と一致することを確認した。結果文書に埋め込んだ `trace` も同じ判定になった。
- `git status --short --untracked-files=all`、`git diff --cached --name-only`、`git diff --check -- <PR-8a 所有パス>` を実行した。ステージ済みの差分と追跡済みの対象ファイルの空白エラーは0件。

## オーケストレーターによる対応（再々レビュー後）

- 中程度 1（指数付きのゼロ）: `Trace.swift` の `Double` の経路で、値が 0 なら `.int(0)` にした（`0`、`-0.0` と同じ整数の規則）。`Double` の範囲を下回る非ゼロ（`1e-400`、`-2e-324`）は、`JSONDecoder` が `Double` として復号できないので、もともと拒否される（プローブで確認）。回帰テスト `zerosWithAnyExponentDecodeAsIntegerZero`（`0`、`-0.0`、`-0.0e0`、`0e200`、`-0.0e-200`、`0e-500` が `.int(0)`、`1e-400` と `-2e-324` は拒否）を追加。`TraceWireTests` 33 件、全 208 件合格、警告 0。
- 修正は 1 分岐の追加で、再々レビューが「マージ前に必要」とした唯一の点だったため、追加の再レビューは行わずにマージ可と判断した。
