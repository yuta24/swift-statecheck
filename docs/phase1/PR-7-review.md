# PR-7（縮小器）レビュー

- 対象: `Sources/StateCheckCore/Shrinking/Shrink.swift`、`Shrinking/ShrinkPass.swift`、所有外の変更（`Internal/Boundaries.swift` の `ShrinkOutcome.isTimingDependent`、`Exploration/Exploration.swift:146-158`、`Exploration/Results.swift:118-126` のコメント）、`Tests/StateCheckCoreTests/PR7ShrinkTests.swift`
- 実装: Codex（未コミットの作業ツリー）。同じ作業ツリーにある PR-8a の変更（`Trace/`、`Output/`、`TraceWireTests`、`docs/schemas/`）は対象外
- 根拠: DESIGN.md 改訂 2（§3.4 C4・実時間依存の伝播、§3.5、§4 全体、§8.2 の T6・T19・T21・T23・T26・T27、§9.2 の PR-7）、PR-6-review.md の PR-7 への申し送りと中程度 3、cards/README.md の PR-7 への依頼、cards/PR-10.md §4.2・§4.4・§4.5

## 総評

マージしてよい水準。重大な問題はない。

- 縮小前の再現の確認（§4.2）は設計どおり。C4 → 課金 → 寛容な読み取りでの実行の順で行い、主違反の仕様 ID・種別と正規形（`values` と `stepEnds`）の一致を確かめる。失敗時は `originalChanged` / `originalNotReproduced` を 1 にして `stoppedBy: .fixpoint` で元の反例を返す。`maxCandidates == 0` では確認しない（`Shrink.swift:37, 82-95`）。
- 採用条件（§4.3）の順序（仕様 ID → 種別 → 正規形での (ステップ数, 値の数, 辞書順) の比較）と、採用した正規形の保存は正しい（`Shrink.swift:143-171`）。
- 重複除外の集合には元の正規形と採用した正規形が入る（`Shrink.swift:41, 120`）。重複は予算を使わない。集合は「含まれるか」の判定にだけ使っている。統計の辞書は数えるだけで、候補の生成には使っていない。決定性は保たれる。
- C4・予算・隔離・キャンセルの優先順位（isolationNotConfirmed > cancelled > timeLimit）と、`isTimingDependent` の伝播（PR-6 の中程度 3 への対応）は §3.4 に合う（`Shrink.swift:64-79`、`Exploration.swift:157-158`）。
- P1・P2・P3・P6 の候補の作り方は §4.2 の表どおり。P6 の「削除して 1 増やす」で T21 の 4 手に着く。P3 は値 0 の位置を飛ばし、同じ値の候補を作らない（`ShrinkPass.swift:99`、`smallerValues` の各値は `v` 未満）。
- クラッシュしうる経路を読解で探したが、範囲の計算（`0...(count - width)`、P6 の `index = offset - (end - start)`、`value ± 1`）に越境・桁あふれはなかった。`ChoiceSource.finishStep` が「どのステップにも種類の値が 1 つ以上ある」ことを precondition で保証しているので、P6 の payload の範囲（`start+1..<end`）も逆転しない。

中程度は 2 件。どちらも「P4・P5 を既定で無効にした判断」と、PR-10 のカード・T21 の期待値とのずれに関わる。修正はコードより文書（DESIGN・カード）が中心。

## 重大な問題

なし。

## 中程度の問題

### 中程度 1. P4・P5 を既定で無効にした判断が、PR-10 のカードの「既定」と T21 の期待値の両方とずれている

- 場所: `ShrinkPass.swift:38-43`（`selected`。`nil` なら P1・P2・P3・P6 だけ）、`PR7ShrinkTests.swift:110, 131`
- 根拠:
  - DESIGN §4.2 は「P1、P2、P3、P6 は既定で入れる」「P4 と P5 は、PR-10 の除外実験で寄与を示せた場合だけ残す」と書く。既定から外す読み方も、入れておいて PR-10 で消す読み方もでき、実装の判断は §4.2 と §9.2 の文面に反しない。
  - 一方、cards/PR-10.md §4.4 の `passExclusion` は「既定、P4 を外す、P5 を外す、P4 と P5 を外す」の 4 通りで、既定に P4・P5 が入っている前提で書かれている。§4.2 の手順 2 も「既定の順序からその名前のパスだけを残す」と書く。PR-7 の実装では `nil` が `withoutP4P5` と同じになる。PR-10 の実装者が `default` に `nil` を使うと、4 通りのうち 2 組が同じ集合になり、P4・P5 の寄与を測れない。`ShrinkQualityTests`（`nil` で測る基準値）も P4・P5 なしの値になる。
  - さらに、実装者の報告と `experimentalPassesCanCanonicalizeSeedNine` が示すとおり、P4 か P5 を有効にすると T21 は `[0,1,0,0,1,1,0,1,0,0]` からさらに辞書順で小さい `[0,0,0,1,1,1,0,1,0,0]`（`a`, `ab`, `deliver(#2 "ab")`, `deliver(#1 "a")`）に進む。手で追っても 4 手のまま仕様 A に違反する。つまり **DESIGN §4.7 の T21 の合格条件（選択列の完全一致）は、P4・P5 が既定で無効であることを暗に前提にしている**。PR-10 が「寄与あり」と判定して P4・P5 を既定に入れると、T21 が落ちる。
- 修正案: オーケストレーターが次の 3 点を文書で確定する（コードの変更は不要）。(a) DESIGN §4.2 に「Phase 1 の既定は P1・P2・P3・P6。P4・P5 は `ShrinkPassOverride` で明示したときだけ動き、PR-10 で寄与ありなら既定に加える」と書く。(b) cards/PR-10.md §4.4 の `default` を「全 6 パス（`ShrinkPass.allCases.map(\.rawValue)` を明示）」に、`withoutP4P5` を「`nil` と同じ」に直し、§4.5 の 3 の「残す」を「`selected` の既定に加える」と具体化する。(c) DESIGN §4.7 の T21 の合格条件を「4 手で、選択列が `[0,1,0,0,1,1,0,1,0,0]` 以下（辞書順）」に緩めるか、「P4・P5 を既定に加えたら期待値を `[0,0,0,1,1,1,0,1,0,0]` に更新する」と PR-10 の作業に含める。

### 中程度 2. `ShrinkPassOverride.passNames` の知らない名前が黙って無視される

- 場所: `ShrinkPass.swift:42`（`allCases.filter { names.contains($0.rawValue) }`）
- 根拠: PR-10 は、この注入点で P4・P5 の採否（コードを消すかどうか）を数値で決める（cards/PR-10.md §4.5 の 3）。名前の綴りを誤る（例: `"adjacentStepsSwap"`）と、そのパスが動かないだけで測定は成功し、「外しても変わらない＝寄与なし」という誤った結論になる。空の配列や全部誤った名前では、パスが 1 つもなく、再現の確認の 1 回だけで `fixpoint` になる。PR-10 §4.6 で `arrayElementDeletion` を足すときも同じ危険がある。
- 修正案: `selected` で、`names` のうち `ShrinkPass(rawValue:)` が `nil` になるものがあれば `preconditionFailure`（テスト専用の内部の注入点なので、落ちてよい）にする。

## 軽微な問題

1. **P6 の上限が丸めた値そのものを試す。** `ShrinkPass.swift:124`（`where replacement <= ceiling`）。`ceiling` は「要求した値を丸めた結果」なので、`replacement == ceiling` の候補は、直前に棄却された候補と同じ正規形で実行され、決定性の前提のもとでは必ず同じ理由で棄却される。テスト `deleteAndAdjustStopsRequestingValuesAboveTheClampedValue`（`PR7ShrinkTests.swift:145`）の `[0, 2]` がその 1 回。修正案: `replacement < ceiling` にし、テストの期待値を `[[0,5],[0,0],[0,1]]` にする。
2. **P6 の (c)「1 減らす」が (b) の 0〜7 と重なる。** `ShrinkPass.swift:208-214`。`v ≤ 8` では `v−1` が (b) にすでに入っており、2 回目は重複として `rejections["duplicate"]` に数えられる。予算は使わないが、JSON に出る統計の `duplicate` が、パスの内部の都合で増える。修正案: `if value > 0, value - 1 > 7 { replacements.append(value - 1) }`。
3. **T27 は「P3 が同じ値の候補を作らない」ことを直接は確かめていない。** `PR7ShrinkTests.swift:375-390`。`attempts` は重複除外の後に記録されるので、P3 が現在と同じ列を作っても重複として吸収され、テストは通る（DESIGN §4.2 は「候補を作らず、次の位置へ進む」を規則にしている）。修正案: `rejections["duplicate"]` の値も固定するか、`ShrinkPass.valueMinimization.tryCandidates(of:)` を直接呼んで、渡された列に入力と同じ列がないことを確かめる単体テストを足す。
4. **T27 の上限 10 は実測値そのもの。** `PR7ShrinkTests.swift:381`。手で数えると、再現の確認 1 + P1 の `[]` 1 + P2 の `[0]`・`[8]`・`[0,0]`・`[0,8]` 4（`[0,8]` の 2 回目は重複）+ P3 の `[0,0,0]`・`[0,0,1]` 2 + 採用後の P2 の `[1]`・`[0,1]` 2 = 10 で、報告と一致する。DESIGN §4.7 の「PR-7 で実測して固定する」に沿っており、上限の根拠としては妥当。ただし内訳がテストにないので、パスの順序を変えた PR が上限を緩めるだけで済ませやすい。修正案: 上の内訳をテストのコメントに書き、DESIGN §4.7 の「50 以内（暫定）」を「10 以内」に更新する（オーケストレーター）。
5. **T21 の「候補 200 以内」が予算と同じ値で、検査として弱い。** `PR7ShrinkTests.swift:112` と `451`（`maxCandidates: 200`）。予算を使い切っても `candidatesTried <= 200` は真になる（結果の完全一致が別にあるので、退行は検出できる）。修正案: `stoppedBy == .fixpoint` を足し、実測の 83 を `==` で固定するか、ヘルパーの予算を 1,000 にする。
6. **P5 の (a) 入れ替えが、辞書順で大きくなる候補も作る。** `ShrinkPass.swift:218`。P4（`157` 行）は辞書順で小さくなる場合だけ試すのに、P5 は `first < second` でも入れ替える。その候補は `notSmaller` で棄却されるはずで（推測。正規化で長さが変わる場合を除く）、パスごとの上限 64 を無駄に使う。DESIGN の表どおりではあるので、PR-10 の除外実験の数値の解釈に注意すれば足りる。修正案: PR-10 で P5 を残す場合に `first > second` の条件を足すかを判断する。
7. **`decision` で `.incomplete` を `systemError` に数えている。** `Shrink.swift:162`。`run` が cancelled / timeLimit / isolationNotConfirmed を先に取り除くので、現状は到達しない（読解による）。到達したら理由が誤って記録される。修正案: `.incomplete` は `assertionFailure` を付けて別のキー（例: `incomplete`）にするか、到達しない旨のコメントを書く。
8. **棄却した候補の正規形を重複除外に入れていない。** `Shrink.swift:101`。DESIGN §4.2 の「試した候補の `values` の列そのもの」には合っている。ただし丸めや途中で尽きた候補の正規形が後で別のパスから候補として出ると、同じ実行をもう一度行う（軽微 1 はその一例）。決定性の前提（§3.4）のもとでは入れても結果は変わらない。修正案: PR-10 で候補数が問題になったときに、棄却した正規形も集合に入れることを検討する（今は変えなくてよい）。
9. **縮小の候補で「同じインスタンスを返す factory」のテストがない。** T19 は「同じインスタンスを返す factory で `isolationNotConfirmed`」を挙げる。`TrialIsolationTracker` は探索と縮小で共有され（`Exploration.swift:101, 141`）、`TrialRunner.swift:146` が `.notConfirmed` を返すので、`Shrink.swift:70` で止まるはず（読解による）。修正案: 2 回目の `makeSystem` から 1 回目と同じインスタンスを返す factory で `stoppedBy == .isolationNotConfirmed` を確かめるテストを足す。

## 後続 PR への申し送り

- **オーケストレーター（DESIGN・カードの更新）**
  - 中程度 1 の (a)〜(c)。
  - DESIGN §3.4「実時間依存の伝播」の列挙に「縮小の候補が期限で止まった（隔離の未確認が優先された場合を含む）」を足す。実装は `ShrinkOutcome.isTimingDependent` で立てている（PR-6 の中程度 3 の解決。`candidateDeadlineIsTimingDependent(unconfirmed: true)` で確認済み）。
  - DESIGN §4.7 の T27 の上限を 10 に更新する（軽微 4）。
  - P3 の (3) は「採用された値と現在値の中点」を逐次に求めるのではなく、`4 + (v−4)/2, …` の固定の中点を昇順に試し、採用されたら全パスを P1 からやり直す形になっている（`ShrinkPass.swift:196-206`）。単調な性質なら結果は二分探索と同じになる。§4.2 の表の文言をこの形に合わせてよい。
- **PR-10**
  - 全 6 パスの測定には `ShrinkPassOverride.$passNames.withValue(ShrinkPass.allCases.map(\.rawValue))` を明示する。`nil` は P4・P5 なし。
  - パスの名前は `stepBlockDeletion`（P1）、`choiceBlockDeletion`（P2）、`valueMinimization`（P3）、`deleteAndAdjust`（P6）、`adjacentStepSwap`（P4）、`pairAdjustment`（P5）。指定した集合は `allCases` の順（P1, P2, P3, P6, P4, P5）で動く。`arrayElementDeletion` を足すときは、`enum ShrinkPass` の `choiceBlockDeletion` の直後に case を置けば、カードの「P2 の直後」になる。
  - `@TaskLocal` は `withValue` の中のタスクと子タスク（`Task {}` を含む）にだけ効き、Swift Testing の並列実行で他のテストに漏れない。`Task.detached` には引き継がれないので、測定の中で detached を使わない。
  - 採用のたびに P1 からやり直すので、P3 で値を少しずつ下げる場合は、毎回 P1・P2 の新しい候補を作り直す。長い列で候補数が増える原因になりうる（推測。PR-10 の `totalCandidates` で確かめる）。
  - 軽微 1・2・8 は候補数に効く。PR-10 で数値を取る前に直すか、直さないまま測ったことを `baseline.md` に書く。
- **PR-8**
  - 実装者の報告どおり、再現の確認に失敗したときは `counterexample.choices == originalChoices`、`stoppedBy == .fixpoint`、`rejections` に `originalNotReproduced` か `originalChanged` が 1。期限と隔離の未確認が重なると `stoppedBy == .isolationNotConfirmed` と `isTimingDependent == true` が両立する。
- **PR-9**
  - §7.2 の「再現しなかった旨の文」は、`rejections` のキー `originalNotReproduced` / `originalChanged` を見て出す（U1 の (a)）。

## 確認できたこと（実行したコマンドと結果つき）

### 実行したコマンド

| コマンド | 結果 |
| --- | --- |
| `xcrun swift test --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-r7 --filter ShrinkTests` | `Test run with 18 tests in 1 suite passed`（引数つきのケースを含めて全件合格） |
| `xcrun swift test --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-r7` | `Test run with 191 tests in 10 suites passed`。失敗 0 |
| `xcrun swift build --build-tests --scratch-path <新しいスクラッチ>` | `Build complete!`。出力に `warning:` / `error:` を含む行は 0 件 |

### 読解で確かめたこと

- **再現の確認**: C4（`Shrink.swift:45`）→ `candidatesTried += 1`（`56`）→ `runCandidate`。寛容な読み取りで元の正規形を渡す（`Exploration.swift:141`）。`coverage.shrinking` に数え、`acceptedByPass` には数えない。T26 (1)〜(6) はそれぞれ `chargesReproductionAndKeepsExplorationCoverageSeparate`、`stopsWhenOriginalChanges`（3 ケース）と `reproductionRequiresTheSameStepBoundaries`、`stopsWhenOriginalChanges(.differentSpecification)`、`observationBudgetRejectionDuringReproductionPropagates`、`reproductionRespectsCandidateBudget(0)`、`stopsAfterUnconfirmedIsolation(2)` が該当し、§8.2 の各条件を `#expect` している。`reproductionRespectsCandidateBudget(1)` は、確認で予算を使い切った場合の `candidateBudget` も確かめている。
- **予算**: 棄却の直後に `candidatesTried == maxCandidates` で止め（`Shrink.swift:112`）、採用の後は `while` の条件で止める（`126`）。どの経路でも `maxCandidates` を超えない。
- **C4・優先順位**: 候補の前に C4（キャンセル優先）。候補の後は isolation > cancelled > timeLimit（`70-79`）。期限は探索と縮小の早い方を候補にも渡す（`14, 57`）。期限での停止は `stop == .timeLimit` か `end?.reason == .timeLimit` で判定しており、PR-6 レビューの軽微 4 の申し送りに合う。
- **P1**: 幅 n, n/2, …, 1 を後ろから。**P2**: 幅 8, 4, 2, 1 を後ろから。**P3**: 位置を前から、0 → 1…min(v−1, 4) → 中点 → v−1、値 0 の位置は飛ばす。**P6**: ステップを後ろから削除し、続く 2 ステップの payload（種類の添字を除く）に +1 → 0〜7 → −1、丸めを検出したら上限を下げ、削除ごとに 32 候補。**P4**: 辞書順で小さくなる隣接の入れ替えだけ。**P5**: 距離 8 以内の組、64 候補。どれも §4.2 の表と一致（差は軽微 1・2・6 と申し送りの P3 の文言）。
- **決定性**: `seedNineShrinksByDeletingAndAdjusting` と `nonMonotonicValueMinimizationUsesSmallValuesInOrder`、`valuesAfterZeroPositionsShrinkWithoutRetryingEitherBest` が、2 回の実行で `runCandidate` に渡された列そのものの一致を確かめている。候補の生成に `Dictionary` / `Set` の走査順を使う箇所はない。
- **T6**: `[0,8]` が丸められて `[0,3]` で採用され、`[0,3]` が二度と実行されないこと（採用した正規形が重複除外に入る）、辞書順で小さい `[0,0]` が `differentSpecification` で棄却されること、正規形のステップ数で比べること（`comparesTheNormalizedStepCountBeforeRawValues`）を確かめている。
- **T19**: `waitsForOriginalTearDownBeforeStartingShrink` は、元の試行の `tearDown` をゲートで止めている間に 2 つ目のシステムが作られないことを確かめる。
- **T23**: `c4StopsBeforeReproduction`（期限・キャンセル）と `candidateDeadlineIsTimingDependent`（縮小の期限、隔離の未確認との重なり）。制御時計とゲートを使い、実時間の sleep はない。
- **Swift 6 の並行性**: 縮小器、パス、`runCandidate`、`checkpoint` はすべて `@MainActor`。クロージャは逃げない引数で、`Sendable` の要求はない。`@TaskLocal` の値の型 `[String]?` は `Sendable`。クリーンビルドで警告 0。
- **P4・P5 の T21 での挙動**: `experimentalPassesCanCanonicalizeSeedNine` が、T21 の 4 手から P4 単独・P5 単独のどちらでも `[0,0,0,1,1,1,0,1,0,0]` に進むことを確かめている。手で復号して、4 手で仕様 A に違反することを確認した（中程度 1 の根拠）。5 手の元の列から全 6 パスで縮めた場合の結果は実行していない（推測では同じ列になる）。
