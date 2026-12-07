# PR-5a レビュー

## 総評

**重大 0 件、中程度 3 件、軽微 3 件。** Cart はバグ版と修正版で同じ仕様を使い、同じ具体列とカタログの網羅検査で、数量違反 2 手、削除契約違反 3 手、初期違反 0 手、および修正版の違反 0 件を確認した。Cart の仕様と最小手数は §8.1 の表に一致する。［[Cart.swift:58–109](../../Sources/StateCheckFixtures/Cart.swift#L58-L109)、[PR5aFixtureTests.swift:46–100](../../Tests/StateCheckCoreTests/PR5aFixtureTests.swift#L46-L100)、[DESIGN.md:894–908](DESIGN.md#L894-L908)］

SyncSearch は添字と序数の両 Action 形式を持ち、各バリアントが同じ仕様 A・B を使う。仕様 A は両形式で 3 手以下の 99 列（長さ別に 3、15、81）に違反がなく、具体列を `send` すると 4 手で初めて違反する。仕様 B は両形式のバグ版で最小 3 手で、序数形式では同じ 3 手でクエリ修正版にも違反し、序数修正版では違反しない。修正版の網羅検査でも、クエリ修正版の A と序数修正版の A・B は各検査範囲で違反 0 件だった。［[SyncSearch.swift:137–218](../../Sources/StateCheckFixtures/SyncSearch.swift#L137-L218)、[PR5aFixtureTests.swift:104–274](../../Tests/StateCheckCoreTests/PR5aFixtureTests.swift#L104-L274)、[DESIGN.md:528–555](DESIGN.md#L528-L555)］

バグ版とクエリ修正版の状態遷移は Phase 0 の表示、同一クエリの照合、失敗時の処理に一致する。3 手の `a → ab → #1 成功` ではバグ版が古い応答を内部に保持し、`isLoading` が真なので表示しない。4 手の下限を巡る設計レビュー中程度 4 の指摘は、両形式の網羅と具体列で解消されている。序数修正版のローディングと失敗時の処理には、下記の修正が必要。［[Search.swift:6–13](../../Spikes/VerticalSlice/Sources/VerticalSlice/Search.swift#L6-L13)、[Search.swift:43–71](../../Spikes/VerticalSlice/Sources/VerticalSlice/Search.swift#L43-L71)、[Specification.swift:37–43](../../Spikes/VerticalSlice/Sources/VerticalSlice/Specification.swift#L37-L43)、[DESIGN-review.md:26](DESIGN-review.md#L26)］

## 重大な問題

該当なし。

## 中程度の問題

- **序数修正版で古い応答がローディングを終え、最新結果も消せる。** `SyncSearch.swift:117–133` は成功時の上書きだけを序数で判定するため、`a → a → #1 成功/失敗` では #2 が保留中のまま `isLoading` が偽になり、`a → a → #2 成功 → #1 失敗` では表示済みの #2 が消えて §4.6 の待機規則から外れるので、`fixedByOrdinal` ではローディングの解除・結果の更新と消去をすべて最新序数の応答に限定し、再発行後の状態をテストする。［[SyncSearch.swift:117–133](../../Sources/StateCheckFixtures/SyncSearch.swift#L117-L133)、[PR5aFixtureTests.swift:223–240](../../Tests/StateCheckCoreTests/PR5aFixtureTests.swift#L223-L240)、[DESIGN.md:532–537](DESIGN.md#L532-L537)、[DESIGN.md:551–555](DESIGN.md#L551-L555)］
- **SlowSystem が制御時計を進めずに予算切れを報告する。** `SlowSystem.swift:55–65` は受け取った予算を捨て、制御時間 0・予算 60 秒でも最初の遅い待機で `observationBudgetExceeded` を返しており、T7 の結果だけを照合するとランナーの残り予算の計算を検証できない可能性がある（推測）ため、テストから渡す待機フックで各回の残り予算を記録し、未到達の再判定を経て制御時計が期限に達したことを確認してから最終判定を照合する。［[SlowSystem.swift:32–33](../../Sources/StateCheckFixtures/SlowSystem.swift#L32-L33)、[SlowSystem.swift:55–65](../../Sources/StateCheckFixtures/SlowSystem.swift#L55-L65)、[PR5aFixtureTests.swift:303–319](../../Tests/StateCheckCoreTests/PR5aFixtureTests.swift#L303-L319)、[DESIGN.md:181–184](DESIGN.md#L181-L184)、[DESIGN.md:914–918](DESIGN.md#L914-L918)］
- **Secrets の初期パスワードが漏えい検査の一覧から漏れている。** `Secrets.swift:34–45` の `secretMarkers` は初期パスワードを含まず、初期状態から `.reveal` 1 手でその値が状態と違反メッセージに現れるため、全マーカーに初期値を加え、T20 のトレースでは先に `.setPassword` と `.note` を送って Action のペイロードも実際に通るようにする。［[Secrets.swift:34–60](../../Sources/StateCheckFixtures/Secrets.swift#L34-L60)、[PR5aFixtureTests.swift:364–381](../../Tests/StateCheckCoreTests/PR5aFixtureTests.swift#L364-L381)、[DESIGN.md:706–720](DESIGN.md#L706-L720)］

## 軽微な問題

- **添字形式の仕様 B の具体列を `send` する検査がない。** `PR5aFixtureTests.swift:223–254` は添字形式ではバグ版の最小手数だけを reducer の網羅で確認しているので、§4.6 の両形式での検査を対称にするため、`a → a → deliver(position: 0, success)` を直接送ってバグ版とクエリ修正版の 3 手目の違反、および序数修正版の違反なしを同じ仕様 B で確認する。［[PR5aFixtureTests.swift:223–254](../../Tests/StateCheckCoreTests/PR5aFixtureTests.swift#L223-L254)、[DESIGN.md:551–555](DESIGN.md#L551-L555)］
- **Secrets に比較用の修正版がなく、最小手数のコメントも実際と異なる。** `Secrets.swift:10, 39–52` は最小 2 手と記すが `.reveal` だけで違反し、意図的なバグに対して §8.1 の同じ仕様を使う対がないため、1 手を最小列、`setPassword → reveal` をペイロード付きの検査列として記し、`.reveal` がパスワードを転記しない版に同じ列と仕様を適用する。［[Secrets.swift:3–10](../../Sources/StateCheckFixtures/Secrets.swift#L3-L10)、[Secrets.swift:39–62](../../Sources/StateCheckFixtures/Secrets.swift#L39-L62)、[DESIGN.md:894–908](DESIGN.md#L894-L908)］
- **指定できる初期値で整数加算がトラップする。** `Cart.swift:71`、`SyncSearch.swift:109`、`SlowSystem.swift:51`、`ThrowingSystem.swift:43–45`、`CoverageGaps.swift:35, 53` は公開の状態初期化経路から `Int.max` を渡すと SIGTRAP で終了し、特に `.explode` では意図した `ThrowingError` に届かないため、fixture が受ける状態の範囲を絞るか、`addingReportingOverflow` で reducer と契約の上限時の挙動を定める。［[Cart.swift:71](../../Sources/StateCheckFixtures/Cart.swift#L71)、[SyncSearch.swift:109](../../Sources/StateCheckFixtures/SyncSearch.swift#L109)、[SlowSystem.swift:51](../../Sources/StateCheckFixtures/SlowSystem.swift#L51)、[ThrowingSystem.swift:43–45](../../Sources/StateCheckFixtures/ThrowingSystem.swift#L43-L45)、[CoverageGaps.swift:33–55](../../Sources/StateCheckFixtures/CoverageGaps.swift#L33-L55)］

## 後続 PR への申し送り

- **PR-5b・PR-7。** 添字版では種類を `queryChanged = 0`・`deliver = 1` に固定し、配送は保留位置、成否の順で読む。ID ごとの種類の版では `deliver#k` を序数 `k` が保留中のときだけ有効にし、成否だけを読む。5 手と 4 手の選択列、および第 3 手を削除しただけの列を回帰に使える。削除だけの場合、§4.7 の説明文（`DESIGN.md:569`）の「4 手目」は実測では #2 `a` を配送してローディングを終えるため、「3 手目は #1 `ab` で未表示、4 手目は #2 `a` で一致する結果を表示し、違反なし」と直す。［[DESIGN.md:546–574](DESIGN.md#L546-L574)、[DESIGN.md:989–992](DESIGN.md#L989-L992)］
- **PR-5b・PR-6 の T10。** `CoverageGaps` は `.neverOn` でだけ適用される契約と、`.tick`・`.neverOn`・`.rare` の各 Action を持ち、`.tick` で「成立・成立・適用対象外」となる既存テストも通った。生成器で `.neverOn` を常時無効、`.rare` を常時有効にし、`.rare` の選択回数がゼロになる seed と予算を固定して 3 警告を照合する。正の重みは選ばれにくさを指定するため、選択回数ゼロはテストで確認する。成立・違反・適用対象外の集計は PR-2 の単体テストにある。［[CoverageGaps.swift:6–14](../../Sources/StateCheckFixtures/CoverageGaps.swift#L6-L14)、[CoverageGaps.swift:24–58](../../Sources/StateCheckFixtures/CoverageGaps.swift#L24-L58)、[PR5aFixtureTests.swift:348–361](../../Tests/StateCheckCoreTests/PR5aFixtureTests.swift#L348-L361)、[SpecificationTests.swift:105–106](../../Tests/StateCheckCoreTests/SpecificationTests/SpecificationTests.swift#L105-L106)、[DESIGN.md:921](DESIGN.md#L921)］
- **PR-6 の T7・T19。** `SlowSystem(slowAfter: 1)` で初期境界だけ観測し、最初の `send` 後は `snapshotCount` と仕様呼出し回数が初期境界の分から増えないことを検査できる。`ThrowingSystem` は `.explode` の部分更新と 0 始まりの送信インデックスを保持するので、`systemError(phase: .send)`、部分更新後の状態を観測しないこと、直前の観測手数、および `tearDown` が 1 回であることを照合する。［[SlowSystem.swift:23–75](../../Sources/StateCheckFixtures/SlowSystem.swift#L23-L75)、[ThrowingSystem.swift:27–54](../../Sources/StateCheckFixtures/ThrowingSystem.swift#L27-L54)、[PR5aFixtureTests.swift:323–343](../../Tests/StateCheckCoreTests/PR5aFixtureTests.swift#L323-L343)、[DESIGN.md:918](DESIGN.md#L918)、[DESIGN.md:930](DESIGN.md#L930)］
- **PR-8・PR-9 の T20。** `SecretsAction` の合成 `Codable`、状態、違反メッセージで既知の文字列を出せる。`.full` で各経路にマーカーが出る対照を置き、秘匿対象のペイロードを codec で指定した上で `.redacted` の結果 JSON、トレース JSON、issue 文面と添付を調べる。理由の `detail`、エラー説明、固定カタログの選択列にもテスト側で秘密を仕込み、両出力モードで §5.3 の項目別の扱いを照合する。［[Secrets.swift:12–62](../../Sources/StateCheckFixtures/Secrets.swift#L12-L62)、[DESIGN.md:684–693](DESIGN.md#L684-L693)、[DESIGN.md:706–720](DESIGN.md#L706-L720)］

## 確認できたこと（実行したコマンドと結果つき）

`main` の作業ツリーには対象外の PR-4 の未コミット変更もあったため、全テストの件数にはその変更を含む。ツールチェーンは `xcrun` が選んだ Apple Swift 6.4.2（`arm64-apple-macosx27.2.0`）で、パッケージは Swift 6 言語モード。［[Package.swift:29](../../Package.swift#L29)］

```sh
xcrun swift --version
export CLANG_MODULE_CACHE_PATH="$TMPDIR/statecheck-r5a-clang-module-cache"
xcrun swift test --disable-sandbox --scratch-path "$TMPDIR/statecheck-r5a-scratch" \
  --cache-path "$TMPDIR/statecheck-r5a-cache" --config-path "$TMPDIR/statecheck-r5a-config" \
  --security-path "$TMPDIR/statecheck-r5a-security" --filter FixtureTests \
  > "$TMPDIR/statecheck-r5a-fixture-tests.log" 2>&1
xcrun swift test --disable-sandbox --scratch-path "$TMPDIR/statecheck-r5a-scratch" \
  --cache-path "$TMPDIR/statecheck-r5a-cache" --config-path "$TMPDIR/statecheck-r5a-config" \
  --security-path "$TMPDIR/statecheck-r5a-security" \
  > "$TMPDIR/statecheck-r5a-all-tests.log" 2>&1
```

- `--filter FixtureTests` は終了コード 0、Swift Testing で **17 件・1 スイート合格**。全テストは終了コード 0、Swift Testing で **106 件・6 スイート合格**（XCTest 0 件）。両ログにコンパイラの警告・エラーはなかった。
- システムとテストスイートは `@MainActor` に隔離され、状態・Action は値型、共有 fixture データは不変で、テストの待機フックも MainActor 上にある。Swift 6 のビルドで並行性の診断は出なかった。範囲外の保留位置・保留にない序数を送る既存テストも合格した。［[SlowSystem.swift:23–34](../../Sources/StateCheckFixtures/SlowSystem.swift#L23-L34)、[ThrowingSystem.swift:26–32](../../Sources/StateCheckFixtures/ThrowingSystem.swift#L26-L32)、[SyncSearch.swift:137–170](../../Sources/StateCheckFixtures/SyncSearch.swift#L137-L170)、[PR5aFixtureTests.swift:11–13](../../Tests/StateCheckCoreTests/PR5aFixtureTests.swift#L11-L13)、[PR5aFixtureTests.swift:293–298](../../Tests/StateCheckCoreTests/PR5aFixtureTests.swift#L293-L298)］

Phase 0 の元のソースで seed 9 を再実行した。現行 fixture では §4.6 の生成器を一時ファイルで組み、Core の `ActionGenerator` と厳密な `ChoiceSource` で復号して各 Action を `send` した。整数の境界値は各ケースを別プロセスで実行した。

```zsh
phase0_sources=(Spikes/VerticalSlice/Sources/VerticalSlice/*.swift)
phase0_sources=( "${(@)phase0_sources:#*/Demo.swift}" )
xcrun swiftc -disable-sandbox -swift-version 6 -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  -parse-as-library "${phase0_sources[@]}" "$TMPDIR/statecheck-r5a-phase0.swift" \
  -o "$TMPDIR/statecheck-r5a-phase0"
"$TMPDIR/statecheck-r5a-phase0"

r5a_products="$TMPDIR/statecheck-r5a-scratch/out/Products/Debug"
xcrun swiftc -swift-version 6 -warnings-as-errors -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  -parse-as-library -I "$r5a_products" \
  "$r5a_products/StateCheckCore.o" "$r5a_products/StateCheckFixtures.o" \
  "$TMPDIR/statecheck-r5a-probe.swift" -o "$TMPDIR/statecheck-r5a-probe"
"$TMPDIR/statecheck-r5a-probe"
ulimit -c 0
# Python の検証コマンドはパスを引数化して再掲。
python3 - "$TMPDIR/statecheck-r5a-probe" <<'PY'
import subprocess
import sys
for case in ("cart-overflow", "search-overflow", "slow-overflow", "throw-overflow",
             "gaps-overflow", "gaps-contract-overflow"):
    result = subprocess.run([sys.argv[1], case], capture_output=True, text=True)
    print(f"{case}: {result.returncode}")
    assert result.returncode == -5, result.stderr
PY
```

| 検証 | 結果 |
| --- | --- |
| Phase 0 の seed 9 | 49 候補で §4.7 の 5 手に収束。バグ版は表の 5 手・4 手とも仕様 A 違反、クエリ修正版は両方で `passed`。削除だけの列と読み込み中の古い応答の 3 手はバグ版も `passed`。 |
| `[0,1,0,0,0,1,1,0,0,1,0,0]` | 現行の添字版で `ab → a → ab → #1 成功（位置 0）→ #2 成功（位置 0）`。バグ版は 4 手目で `ab` を表示し、5 手目で `a` を表示して仕様 A に初めて違反。両修正版は全境界で仕様 A に違反しなかった。 |
| `[0,1,0,0,1,1,0,1,0,0]` | `ab → a → #2 成功（位置 1）→ #1 成功（位置 0）`。バグ版は 3 手目で `a` を表示し、4 手目で `ab` を表示して仕様 A に初めて違反。両修正版は全境界で仕様 A に違反しなかった。 |
| 削除だけの `[0,1,0,0,1,0,0,1,0,0]` | `ab → a → #1 成功（位置 0）→ #2 成功（位置 0）`。バグ版の 3 手目は未表示、4 手目は `a` を表示して仕様 A 違反なし。 |
| 指摘の再現 | 序数修正版で古い成功・失敗によるローディング解除と最新結果の消去、SlowSystem の期限前の予算切れ、Secrets の未登録マーカーを伴う 1 手の違反を再現。整数の境界値は 6 ケースすべて SIGTRAP（シグナル 5）。 |

補助検証のログは `$TMPDIR/statecheck-r5a-phase0.log` と `$TMPDIR/statecheck-r5a-probe.log`。PR-5b の実生成器、PR-6 の試行ランナー、PR-7 の縮小器と PR-8 の文書出力の統合検査は各 PR の対象。
