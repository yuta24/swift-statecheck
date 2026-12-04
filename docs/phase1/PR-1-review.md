# R1 — PR-1（選択列・PRNG・`Gen`）のレビュー

対象: `Sources/StateCheckCore/Choices/`（`Choices.swift`、`ChoiceSource.swift`、`SplitMix64.swift`）、`Sources/StateCheckCore/Generation/Gen.swift`、`Tests/StateCheckCoreTests/PR1ChoicesTests.swift`（未コミットの作業ツリー）。根拠: DESIGN.md §3.3、§4.1、§5.3、§5.4、§8.2、§9.1、§9.2、DESIGN-review.md 中程度 2、PR-0-review.md の申し送り、prior-art.md の提案。行番号はレビュー時点の作業ツリーのもの。

## 総評

**マージしてよい。重大な問題はない。中程度は 4 件で、どれも後続 PR が着手する前に直すか、決めておけばよい。**

- §4.1 の厳密な読み取りと寛容な読み取りは、表のとおりに実装されている。事前検査の順序（メタデータ → フィンガープリント → `stepEnds`）、実行中の検査（範囲外、種類の範囲、無効な種類、途中で尽きた列、ステップ境界の越境、消費数の不一致）、`stepIndex` の付け方は、いずれも設計と一致する。失敗を `failure` に残し、以降の読み取りと `finishStep()` も同じ理由で止める作りなので、利用者の `try?` で停止を握りつぶされても、壊れた列が正常終了として扱われることはない。DESIGN-review.md 重大 3 で求めた区別（値 1 個に終端 `[2]` なら `choiceBoundaryMismatch`、途中で切れた列なら `choicesExhausted`）もテストで固定されている。
- SplitMix64 は VerticalSlice の実装と出力が一致する。2,006 個の seed で 200 個ずつ出力を比べ、不一致は 0 件だった。`multiplyHigh/1` は `UInt128` で計算した参照値と一致し、範囲を超える値は出なかった。
- `Gen.int(in:)` のジグザグ写像は、-8…8 の中のすべての範囲（153 通り）で全単射になり、`t` からの距離の順に並ぶ。`Int.min...Int.max` の端でもオーバーフローしない。縮小で値を 0 に近づけると、生成される値も「単純な」値に近づく（bool は `false`、element と oneOf は先頭、array は最短、int は `t`）。
- 中程度の 4 件: 未知のポリシーが設計の理由コードにならない、seed 生成時の種類の添字を検査していない、配列の長さに上限がない、T14 の往復テストが 1 ステップの例しかない。

## 重大な問題

なし。

## 中程度の問題

1. **未知の `outOfRangePolicy` / `disabledKindPolicy` が `choiceMetadataMismatch` にならず、復号エラーになる。**
   - 場所: `Choices.swift:82-92`（1 ケースだけの `enum`）、`Choices.swift:44`（`ChoiceMetadata` の合成 `Codable` による復号）。
   - 根拠: DESIGN.md §4.1 の厳密な読み取りの表は「2 つのポリシーが既知（違えば `choiceMetadataMismatch`）」と定めている。ところが、JSON に `"outOfRangePolicy": "foo"` があると、合成の `Decodable` が `DecodingError.dataCorrupted` を投げる。この値は `ChoiceSource.validate`（`ChoiceSource.swift:144-154`）まで届かない。結果として、ポリシーの検査は実行時には到達できない分岐になる。テスト（`PR1ChoicesTests.swift:59-61`）も、`format` / `version` / `prng` / `drawMapping` の 4 項目しか変えていない（ポリシーは型の上で変えられない）。これはコードを読んで判断した。実行による確認はしていない。
   - 修正案: ポリシーを `InvalidTraceReason.Code` と同じ開いた `RawRepresentable` の struct にするか、そうしない場合は「選択列の JSON の復号で起きたメタデータのエラーを `choiceMetadataMismatch` に写す」ことを PR-8 の責務として DESIGN.md §5.4 に書く。前者は PR-0 で固定した公開型の変更なので、オーケストレーターの判断が要る。

2. **seed 生成の `drawKind` が、`select` の返す添字を検査せずに記録する。**
   - 場所: `ChoiceSource.swift:78-82`。
   - 根拠: `select` が負の値を返すと、`UInt64(index)` がトラップしてプロセスが落ちる。`count` 以上の値や無効な種類の添字を返した場合は、そのまま記録される。探索はそれを正常に記録し、反例として報告する。しかし、その列を `replay(choices:)` すると `choiceOutOfRange` / `choiceRejected` で失敗し、探索の結果を再生できない。PR-4 の重み付き選択に誤りがあると、テストではなく再生のときに初めて分かる。
   - 修正案: seed の経路でも `index >= 0 && index < count && isEnabled(index)` を確かめ、満たさなければ `precondition` で落とすか `GenerationStop.generatorFailure` を投げる。内部の契約違反なので `precondition` で十分。

3. **`Gen.array(of:count:)` の長さに上限がなく、生成するだけでハングしたりメモリを使い果たしたりしうる。**
   - 場所: `Gen.swift:67-79`。
   - 根拠: 下限が負の場合は `invalidCount` で検査している（DESIGN-review.md 中程度 2 の一部）。しかし `count: 0...Int.max` のような広い範囲では、seed 生成で長さを一様に引くので、平均で 2^62 個の要素を作ろうとする。寛容な読み取りでも、丸めた後の長さが巨大になりうる。DESIGN.md §3.3 の「生成器の失敗」の表にも上限の規定がない。長さの分布（一様なので平均は範囲の中央）も、利用者には自明でない。
   - 修正案: `count.upperBound - count.lowerBound` に上限（例: 10,000。暫定）を設けて超えたら `invalidCount` にするか、上限を設けないなら利用者向けの文書に「長さは一様に引く」「広い範囲は避ける」と書く。どちらにするかを DESIGN.md §3.3 の表に足す。

4. **T14 の中心である「seed で記録 → 厳密に再生 → 同じ値と同じ列」を、生成器を組み合わせた複数ステップで検証していない。**
   - 場所: `PR1ChoicesTests.swift:35-55`（種類 1 つと `draw` 1 回の 1 ステップだけ）、`PR1ChoicesTests.swift:178-188`（組み合わせを確かめているのは寛容な読み取りの固定列だけ）。
   - 根拠: §9.2 の PR-1 の完了条件は「T14 の一部」。PR-6 と PR-7 は冪等性（正規形をもう一度実行すると同じ正規形）に依存している。`array` / `oneOf` / `flatMap` / `int(in:)` で値の数が変わる場合も、seed と厳密な読み取りで消費が一致することは、現状テストで固定されていない。実装を読む限り成り立つ（推測ではなく読解による判断）。ただし回帰を防ぐテストがない。
   - 修正案: 複数の seed（例: 0..<200）について、`drawKind` と組み合わせた `Gen` で 3〜5 ステップを生成し、`recordedSequence` を厳密に再生して値の列と `recordedSequence` が一致すること、寛容な読み取りでも一致することを確かめるテストを 1 件足す。

## 軽微な問題

1. **`multiplyHigh/1` の写像が `next(upTo:)` の中に埋め込まれていて、`x = 0`、`x = UInt64.max` などの境界を単体テストで確かめられない。**
   - 場所: `SplitMix64.swift:17-23`。
   - 根拠: 現在のテスト（`PR1ChoicesTests.swift:21-33`）は seed 0 の出力に依存している。境界値はレビューのスクリプトで確かめた（下記）。また、剰余を使わない代わりに、`m + 1` が 2 の冪でない巨大な幅（例: `3·2^62`）では、出力ごとの原像の数が 1 個と 2 個に分かれ、出現率に最大 2 倍の偏りが出る。`m = 9` の 100 万回では各値が 99,491〜100,389 回で、実用上の偏りはない。設計（§3.3）は棄却法を使わないと決めているので、欠陥ではない。
   - 修正案: `static func multiplyHigh(_ x: UInt64, upTo m: UInt64) -> UInt64` に切り出して境界値をテストし、巨大な幅での偏りを doc コメントに一文書く。

2. **10 進文字列の復号が、先頭の 0（`"007"`）を受け付ける。**
   - 場所: `Choices.swift:34-35`。
   - 根拠: 再び符号化すると `"7"` になるので往復は壊れない。ただし、正規形でない入力を黙って受け付ける。§5.3 は正規形を明示していない。
   - 修正案: `digits.count > 1 && digits.first == "0"` を拒否するか、受け付けることを §5.3 に書く。あわせて、要素ごとの `superDecoder()` は `decode([String].self, forKey: .values)` で置き換えられる（エラーの位置の精度は少し落ちる）。

3. **寛容な読み取りで、範囲外の種類の添字を丸めずに棄却している。設計の表と文言がずれている。**
   - 場所: `ChoiceSource.swift:85-88`、テスト `PR1ChoicesTests.swift:122-138`。
   - 根拠: §4.1 の寛容な読み取りの行には「範囲外は丸める。無効な種類は棄却する」とある。一方で D6 と「範囲外の値」の段落は、丸めの対象を「種類の添字以外の値」に限っている。実装は D6 の趣旨（削除の後に別の種類へ変わらない）に沿っているので、実装が正しい（判断）。
   - 修正案: DESIGN.md §4.1 の寛容な読み取りの行を「種類の添字は範囲外も棄却」と明記する。

4. **`finishStep()` の `precondition` がプロセスを落としうる。**
   - 場所: `ChoiceSource.swift:104`。
   - 根拠: ステップで値を 1 つも記録していないときに落ちる。PR-6 が種類を引かずに `finishStep()` を呼ぶと、利用者のテストプロセスが落ちる。内部の不変条件としては妥当。ただし Phase 3 でイベントのステップを足すときに、この前提が変わりうる。
   - 修正案: doc コメントに「必ず `drawKind` の後に呼ぶ」と書く。

5. **テストのファイル名が規約と違う。**
   - 場所: `Tests/StateCheckCoreTests/PR1ChoicesTests.swift`。
   - 根拠: PR-0-review.md の申し送りでは `Tests/StateCheckCoreTests/<Suite名>.swift`（ここでは `ChoicesTests.swift`）としていた。`--filter ChoicesTests` は型名で一致するので、動作には影響しない。
   - 修正案: `ChoicesTests.swift` に改名する。

6. **文書全体の検査の失敗で `stepIndex == nil` を返すことが、設計に書かれていない。**
   - 場所: `ChoiceSource.swift:149-154`、テスト `PR1ChoicesTests.swift:69,76`。
   - 根拠: 実装とテストは一貫していて妥当。PR-8 の具体トレースの理由コード（`malformedDocument` など）と揃えるために、規則として残したい。
   - 修正案: §5.4 に「メタデータとフィンガープリントの不一致は `stepIndex` なし、`stepEnds` の矛盾はそのステップの番号」と書く。

7. **`ChoiceSource` に公開の初期化子がないので、利用者が自分の `Gen` を単体テストできない。**
   - 場所: `ChoiceSource.swift:16-36`（すべて internal）。
   - 根拠: スケッチの公開 API と同じなので、設計からの逸脱ではない。Phase 1 では要らない。
   - 修正案: 利用者の要望が出たら、`ChoiceSource(replaying: [UInt64])` のような寛容な読み取りの公開 init を検討する（後回しでよい）。

## 後続 PR への申し送り

実装者の申し送り（`P1-last.md`）は妥当。以下を補足する。

- **PR-4**
  - `drawKind(count:isEnabled:select:)` の `select` は、有効な種類だけから選んだ固定の添字を返すこと。中程度 2 が直るまでは、範囲外・無効・負の添字を返さないことを PR-4 のテストで保証する。
  - 重みの写像は `random.next(upTo: W - 1)` と累積の重みで書ける。`SplitMix64` は internal なので同じモジュールから使える。
  - coverage の「有効だった選択境界」を数えるには、`isEnabled` を PR-4／PR-6 の側で評価する必要がある。`drawKind` は seed の経路で `isEnabled` を呼ばない。
- **PR-6**
  - 厳密な読み取りでは、システムを作る前に `invalidTraceReason` を確認する。ステップの前に `hasRemainingInput` を確認し、`send` の直前に `finishStep()` を呼ぶ。`GenerationStop` は `strictReplayReason(for:)` で `InvalidTraceReason` に変換する。`.generatorFailure` は `nil` になるので `systemError(phase: .generate)` にする。
  - seed 生成の途中で `generatorFailure` や `rejected` が起きたステップは、`recordedSequence` に入らない。そのため、結果の選択列を `replay(choices:)` に渡しても、`systemError(generate)` は再現しない（推測ではなく実装からの帰結）。診断に要るなら、未確定の値を返す internal なアクセサを PR-1 の所有者に依頼する。
  - 厳密な再生で `maxSteps` に達したのに入力が残っている場合の扱いは、PR-1 の範囲外。PR-6／PR-8 で決める。
- **PR-7**
  - 値を 0 に近づけると生成される値も単純になる（総評のとおり）。ただし、配列の長さや `oneOf` の添字を減らすと、そのステップが消費する値の数が変わる。余った値は次のステップの種類の添字として読まれ、多くは棄却される。長さを減らすときは、要素の値を同時に削る候補（prior-art.md 提案 2）が効く見込み（推測）。要素の境界を記録するには `ChoiceSource` に内部の記録点を足す必要がある。これは PR-1 の所有ファイルの変更になるので、PR-10 の除外実験の前に所有者と調整する。
  - 候補の結果は、必ず `recordedSequence`（再実行で得た正規形）で比べて保存する。寛容な読み取りは `stepEnds` を無視するので、候補の `stepEnds` を作り直す必要はない。
  - prior-art.md 提案 1（縮小前に元の反例を厳密な読み取りで 1 回再現する）は、今の `ChoiceSource(strict:generatorFingerprint:)` でそのまま書ける。
- **PR-8**
  - 中程度 1 の扱い（ポリシーの復号エラーを `choiceMetadataMismatch` に写すかどうか）を決める。
  - `ChoiceSequence` の JSON には `sortedKeys` を使う。`values` は文字列、`stepEnds` は数値になっている。
- **全体**: 中程度 2 は PR-4、中程度 4 は PR-6 の前に入れると、後続のデバッグが楽になる。

## 確認できたこと（実行したコマンドと結果つき）

環境: `xcrun swift --version` → Apple Swift 6.4.2（swiftlang-6.4.2.1.9）、`arm64-apple-macosx27.2.0`。PATH の swiftly 6.3.3 は使っていない。

- `xcrun swift test --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-r1 --filter ChoicesTests`
  - 結果: `Test run with 14 tests in 1 suite passed`、終了コード 0。
- `xcrun swift test --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-r1`（全テスト）
  - 結果: 終了コード 0。`Test run with 61 tests in 4 suites passed`（ChoicesTests、SpecificationTests: PR-2、SystemTests、T8: Core dependencies）。XCTest は 0 件。ログ中の `warning:` は 0 件。ただし、このときのビルドは直前のフィルター実行の差分ビルドだった。初回ビルドの警告は、出力の末尾しか見ていないので確認していない。
- **SplitMix64 の一致。** VerticalSlice の `Choices.swift:1-11` を `sed` で取り出して型名だけを変え、PR-1 の `SplitMix64.swift` と同じ実行ファイルにリンクして比べた（`xcrun swiftc -O -swift-version 6 slice.swift pr1.swift main.swift`、作業ディレクトリは `/private/tmp/claude-501/s/110736219326/scratchpad/r1check`）。
  - 比べた seed: 0、1、9、`UInt64.max`、`UInt64.max - 1`、`0x9e3779b97f4a7c15` と、擬似乱数の seed 2,000 個。各 200 出力。
  - 結果: `prng seeds=2006 mismatches=0`。テストの固定ベクトル（`PR1ChoicesTests.swift:9-13`）も、同じ実装から得られる値。
- **`multiplyHigh/1` の写像。** 同じスクリプトで `UInt128` の参照値 `(x·(m+1)) >> 64` と比べた。
  - 比べた値: `x ∈ {0, 1, 2, max, max−1, 2^63, 2^63−1}` と `m ∈ {0, 1, 2, 9, max, max−1, 2^63, 2^63−1, 3·2^62}` の全組み合わせ、およびランダムな 20 万組。
  - 結果: 不一致 0、`m` を超える値 0。
  - 境界値: `x=0, m=9 → 0`、`x=max, m=9 → 9`、`x=max, m=0 → 0`、`x=max, m=max−1 → max−1`。
  - 偏り: seed 42、`m=9` で 100 万回引いた各値の出現回数は 99,491〜100,389 回。
- **`Gen.int(in:)` の写像。** `Gen.swift:88-103` の算術を純粋関数に写して確かめた。
  - -8…8 の中のすべての範囲 153 通りで、全単射の誤り 0、順序（`t` からの距離が単調増加し、順位 0 が `t`）の誤り 0。
  - 端の値: `Int.min...Int.max` の順位 `0, 1, 2, max−2, max−1, max` → `0, 1, −1, Int.max, Int.min+1, Int.min`。`Int.min...0` の順位 `2^63` → `Int.min`。`(Int.max−2)...Int.max`、`Int.min...(Int.min+2)`、`-1...Int.max`、`Int.min...1` も期待どおり。トラップはない。
- **コードを読んで確かめたこと（実行していない）**
  - `readValue()` の `inputStepEnds[stepEnds.count]`（`ChoiceSource.swift:128`）は、事前検査で `stepEnds` の最後が `values.count` に等しいことを保証しているので、範囲外アクセスにならない。`stepEnds` が空で値が残る列も、事前検査で `choiceBoundaryMismatch` になる。設計の文言（「空でなければ」）より厳しいが、この添字アクセスを安全にするのに必要。
  - 対象ファイルに `fatalError`、強制アンラップ、辞書のリテラルはない。整数変換でトラップしうるのは、中程度 2 の `UInt64(index)` だけ。`Gen.array` の `upperBound - lowerBound` は、下限が 0 以上であることを確かめてから計算するので、オーバーフローしない。
  - `Gen` のクロージャは `@MainActor @Sendable`、`element(of:)` は `@MainActor` で、DESIGN.md §3.3 と PR-0 の公開シグネチャのとおり（`git diff` で、本体以外の変更がないことを確認）。`ChoiceSource` と `SplitMix64` は `Sendable` で、`@unchecked` は使っていない。Core のソースは Foundation を import していない（`DecodingError` は標準ライブラリの型）。
  - DESIGN-review.md 中程度 2 のうち、PR-1 の範囲の項目は実装されている: 空の `element` / `oneOf` は `emptyDomain`、負の下限は `invalidCount`、`Int.min...Int.max` は扱える、`rejectedDuringGeneration` のコードがある。seed 生成中の `rejected` を分類するのは PR-6。
- `git status --short` で、このレビューが追加したのは `docs/phase1/PR-1-review.md` だけであることを確認した。`Sources/` と `Tests/` は変更していない。
