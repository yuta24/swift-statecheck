# PR-11 レビュー（サンプルと README）

対象: 未コミットの README.md（234 行）、CartExample.swift、ExampleTests.swift、Package.swift。レビュー担当は Claude Sonnet 5.5。ビルドとテストは実行していない（実装者の報告 G11-report.md の結果は未確認）。確認したのは README と、DESIGN・カード・実装のソースの突き合わせ。

## 総評

README はカード §4.2 の見出し 12 個と必須の事実をほぼすべて含み、DESIGN と実装の API 名・ラベル・制約と大きくは食い違わない。未確認事項（macOS 14 実機、iOS 17 での実行）を「確認済み」とは書いておらず、著作権者の表記も書いていない。重大な誤りはない。

主な問題は 3 つある。
1. issue の文面の説明が、実装とずれて読める（`state` の語）。
2. 初めて使う人が詰まる点がある。import が書かれていない、`seed` の既定値が 0 なので何度走らせても同じ列になる、設定の仕方が書かれていない。
3. 英文に不正確・不自然な箇所がある（「buggy variant at the end」「The result is `expectation`」など）。

## 重大な問題

なし。

## 中程度の問題

### M1. README 179 行目「The issue message contains the state, …」は実装と合わない

- 根拠: `Sources/StateCheckTesting/IssueText.swift` の `makeIssueReport` は、`Status:`（`passed` / `violated` など）、`Seed:`、`Failing run:`、`Steps:`、`Timing dependent:` の各行を作る。観測した State の値は出さない。観測した State は `StateCodec` を渡したときの結果 JSON にだけ載る（OutputPolicy.swift:19-21）。カードの「状態」は、おそらく `Status` の意味。
- 影響: State 型を扱うライブラリなので、`state` は利用者の State の値と読める。
- 修正案: 「The issue message contains the status, the ID of the primary violation, …」に置き換える。主違反の ID が本当に文面にあるかは、見出しの `defaultHeadline` を読んでいないため未確認（推測）。
- 同じ文の「the seed and the attempt number」は、実装では `Failing run: N`（run index）。「the failing run number」に直すとよい。

### M2. Replay choices の行が出る条件が書かれていない（179 行目）

- 根拠: IssueText.swift:106-115。行が出るのは、(a) `includeChoices` が真（`.full` の既定）、(b) 値が 256 個以下（`replayChoicesLineLimit`、暫定）、(c) 生成器の失敗ではない、の 3 条件がすべて成り立つとき。条件を満たさないと、行の代わりに説明文が出るか、何も出ない（DESIGN §7.2、T16）。
- 影響: 「`Replay choices: ` で始まる行の JSON を…」とだけ読むと、いつも行があると受け取れる。`.redacted` では行がない（211 行目の説明に間接的にしか出ない）。
- 修正案: 179 行目の該当文を次に置き換える。「When the output policy allows choices and the sequence has at most 256 values, the message also contains a line beginning with `Replay choices: `; …」。256 は暫定（DESIGN の決定表）なので、数値を書くなら「currently」を付ける。

### M3. 初めて使う人向けの import と実行方法がない

- 根拠: カードの規則「スニペットは 1 文字も変えずにコピー」により、スニペットに `import` がない。`@Test`、`#expect`、`explore` などがどのモジュールか、README のどこにも書かれていない。ExampleTests.swift の冒頭には `import CartExample` / `StateCheckCore` / `StateCheckTesting` / `Testing` がある。
- 修正案: Quick start の冒頭に、スニペット外の短い散文を足す。「The snippets assume `import StateCheckCore`, `import StateCheckTesting` and `import Testing`. The complete code is in `Sources/Examples/CartExample` and `Tests/AcceptanceTests/ExampleTests.swift`; run it with `swift test`.」散文なので T17 には影響しない。`Foundation` はサンプルのテストでは `#filePath` 用なので、スニペットには不要。

### M4. `seed` の既定値と設定方法がなく、探索量が伝わらない

- 根拠: `ExplorationConfiguration.init` の既定は seed 0、runs 100、maxSteps 30（Exploration.swift:20-28）。README は 179 行目で `ExplorationConfiguration.seed` に触れるが、設定方法も既定値も書いていない。
- 影響: 既定のままだと、毎回同じ 100 試行を走らせる。「ランダム」と書いてあるので、回すたびに別の列を試すと誤解される。runs と maxSteps を変える方法もわからない。
- 修正案: 「## Quick start」の 4 番の説明の後ろに次の英文を足す。「By default the exploration runs 100 trials of up to 30 actions each from seed 0, so the same code explores the same sequences every time. Pass `configuration: ExplorationConfiguration(seed: 42, runs: 500)` to change this.」`configuration:` ラベルは StateCheckTesting.swift:24 で確認済み。カードは「事実を足さない」と言うが、これは実装にある既定値なので、オーケストレーターが許すかを判断してほしい。

### M5. 41 行目「The buggy variant at the end of the quick start」が不正確

- 根拠: バグのある variant（`allowsZeroQuantity`）は、スニペット 1 の `CartVariant` に定義があり、使われるのは 4 番の 2 つ目のテスト。「end」ではない。
- 修正案: 「The example is a small shopping cart. Its `allowsZeroQuantity` variant has an intentional bug: decrementing the last unit leaves the item in the cart with quantity 0, which the specification catches.」

### M6. Example B（213-221 行目）の `redacting` の向きが説明されず、コンパイルも検証外

- 根拠: `redacting(_ shouldRedact:)` は true を返した Action を秘匿する（Trace.swift:217）。例では `.add` だけ false（見せる）で、decrement と remove を秘匿する。README は説明なしで、`return false` が「見せる」だとは読み取りにくい。
- 検証範囲: T17 が確認するのは 5 つのスニペットだけ。例 A（Package.swift）と例 B は検証されていない。例 B は、型の面では `redacting` のシグネチャに合い、私にはコンパイルできるように見える（推測。実際には未コンパイル）。トップレベルの `await` は、`@MainActor` な async のテスト関数の中でしか使えない。README はそれを書いていない。
- 修正案: 例 B の先頭にコメントを足す。`// Return true for the actions whose payloads must not leave the process.` と、`// Inside an async @MainActor test:`。
- 補足: 例 B を ExampleTests に足せば T17 の範囲に入れられるが、カードの禁止事項（ファイルの内容の変更）に当たる。報告にとどめる。

## 軽微な問題

- **m1（183 行目）** 「The result is `expectation`, either `.reproduced` or `.notReproduced(reason)`.」は英語として不自然。`ReplayResult.expectation` は `ExpectationMatch?` で、期待が付いていない入力と `invalidTrace` のときは `nil`（Results.swift:192-193、ReplayRunner.swift:35・59）。修正案: 「Check the result's `expectation`: it is `.reproduced`, or `.notReproduced(reason)` when the replay did not match.」同じ文の後半、「instead, the result carries the `invalidTrace` reason code」は、`verdict` が `.invalidTrace(reason)` になる意味。「the result's `verdict` is `.invalidTrace(reason)`, and `expectation` is `nil`.」と書くと正確。`replay` 自体は `ConfigurationError`（仕様 ID の重複など）を投げうる（DESIGN §5.4）ので、「not reported by throwing」は「decoding problems are not reported by throwing」と限定するとよい。
- **m2（179 行目）** `ChoiceSequence(jsonBytes:)` は `[UInt8]` を取る（ChoiceSequenceJSON.swift:7）。issue の行は文字列なので、`Array(jsonText.utf8)` が要る。そのままではつながりが見えない。修正案: 「(`ChoiceSequence(jsonBytes: Array(json.utf8))`)」を括弧書きで足す。
- **m3（223-230 行目）規則 4**「Bump `version`」の構文がない。`ActionGenerator(version: "2") { … }` で型は `String`、既定は `"1"`（DESIGN §3.3）。サンプルは `version` を指定していない。修正案: 「`ActionGenerator(version: "2") { … }`」を 1 例として足す。
- **m4（227 行目）規則 3**「it is not a defect of StateCheck」は強い言い方で、責任の押し付けに読める。修正案: 「When that assumption breaks, StateCheck cannot guarantee that results match.」と、`timingDependent`（JSON のキー。Swift の API は `isTimingDependent`）の対応を括弧で足す。
- **m5（128 行目）**「The kinds form a fixed enumeration, and recorded choice values refer to indexes into the kinds.」は意味がつかみにくい。値の一部だけが種類の添字を指すので、「a recorded choice sequence stores the index of the chosen kind, so keep the order of kinds stable (see rule 4)」のほうが利用者の行動につながる。カードの文言どおりなので、変えるかはオーケストレーターの判断。
- **m6（151 行目）**「the counterexample shrinks to two steps, `add(A)` and `decrement(A)`」の 2 手は `zeroQuantityBugIsFound` が検証する。具体的な ID `A` はテストで検証されていない（手数だけ）。縮小が最小の添字を選ぶので `A` になるはずだが、確認していない（推測）。修正案: 「two steps, an `add` followed by a `decrement` of the same item」。ただし、カードが `add(A)`、`decrement(A)` と指定しているので、カードどおりでもよい。
- **m7（14-15 行目）** 最低 OS を「Minimum OS versions」と書くのは Package.swift と一致する。DESIGN §2.2・D1 では macOS 14 の実機と iOS 17 での実行は未検証。README は「確認済み」と書いていないので条件は満たすが、読み手は検証済みと受け取りうる。修正案: 「Minimum OS versions (declared in `Package.swift`; not yet tested on macOS 14 hardware or on iOS 17): …」。事実の足し算なので、オーケストレーターが判断する。
- **m8（5・9 行目）** 「Phase 1 (Core MVP)」「Phase 2/3」は、README だけを読む人には意味がない。修正案: 「Core MVP」だけで足りる。
- **m9（186 行目付近）**「Specification IDs must be unique」を破ったときの挙動（`ConfigurationError.duplicateSpecificationID`。`expectNoViolations` は issue を 1 件記録する。StateCheckTesting.swift:34-36）は書いていない。必須ではない。
- **m10（225 行目）** 規則 1「`State` and `Action` need not be `Sendable` or `Equatable`」。DESIGN §3.1 と一致。ただしサンプルの `CartState` は `Sendable, Hashable, Codable` を宣言している。サンプルの宣言は `.codable` のために `Codable` が必要、という説明がない。修正案: 「`Action` must be `Codable` if you use `TraceCodec.codable`.」（Trace.swift:238、DESIGN §5.3。「合成された `Codable` の enum 専用」）。
- **m11（20 行目）** `branch: "main"` は、リリースタグがないので妥当。0.x の説明と矛盾しない。

## 確認できたこと

- **見出しの構成**: カード §4.2 の 12 個の見出しが、順序と文言どおりにそろっている（`# StateCheck`、Status、Requirements、Installation、Quick start の 4 小見出し、Reading a failure、Replaying a saved trace、Keeping secrets out of shared output、Rules for systems and tests、License）。5 つのスニペットは §4.2 の位置に入っている。
- **スニペットの一致**: README の 5 スニペットを、カード §3.1・§3.2 のコードと目視で突き合わせて同一（ExampleTests.swift の T17 が機械的に確かめる範囲）。実際の `ExampleTests.swift` の先頭 3 行を確認した。`git status --short` の 4 行はカードの期待どおり。Package.swift の差分は AcceptanceTests の依存に `"CartExample"` を足した 1 行のみ。
- **API 名・ラベル・既定値**:
  - `expectNoViolations(_:actions:configuration:codec:sourceLocation:makeSystem:)` と `expectViolation(of:_:actions:…)` は StateCheckTesting.swift:21-60 と一致。
  - `replay(choices:specification:actions:observationBudget:makeSystem:)`、`replay(json:codec:specification:…)`、`ChoiceSequence(jsonBytes:)`、`TraceCodec.codable.redacting(_:)`、`result.document(codec:).trace`、`trace.jsonBytes()` は実装に存在する（Replay.swift:5-53、Output/JSON.swift:55・64）。
  - `incomplete(isolationNotConfirmed)` は Results.swift:49 と一致。
  - 出力方針（`.redacted` が選択列・自由文・観測した状態を省く、エラー説明は `includeErrorDescriptions` のときだけ）は OutputPolicy.swift と DESIGN §5.3 の表と一致。
  - 「run seed は診断用で、`seed` に渡しても再現しない」は Exploration.swift:5-6 のコメントと一致。
  - 「ツールチェーンは Swift 6.4.2（Xcode 27.2）」は CI のワークフロー（`xcode-27`、`Apple Swift version 6.4.2`）と一致。
  - Linux の Core と Testing が CI にある、は ci.yml（`linux-core`、`linux-integration`）で確認。
- **未確認・未決定の扱い**: macOS 14 の実機と iOS 17 の実行を「確認済み」と書いていない。ライセンスは Apache-2.0 とし、著作権者の表記を書いていない（naming.md では未決定）。LICENSE はテンプレートのままなので、README の「See LICENSE」は問題ない。
- **設計の条件の記載**: State の値セマンティクス、factory が毎回新しいシステムを返す条件、`isolationNotConfirmed`（値型では検出できない）、決定性の前提と `Codable` の決定性、`version` を上げる規則、`#expect` / `Issue.record` を呼ばない制約、同期 reducer の無限ループの制約は、DESIGN の該当節（§3.1、§3.3、§3.4、§6.4、§7.2）と合う。Phase 2・3 を「使える」とは書いていない。
- **実行していないこと**: このレビューではビルドもテストも走らせていない。例 A・例 B のコンパイル可否、T17 の合格は、実装者の報告に頼っている。
