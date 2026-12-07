# Phase 1 縮小品質と性能のベースライン（PR-10）

測定の仕組みは `Tests/AcceptanceTests/ShrinkQuality*.swift`、基準値は `Tests/AcceptanceTests/ShrinkQualityBaseline.json`。この文書の数値はすべて、`STATECHECK_MEASURE=1 xcrun swift test --filter ShrinkQualityMeasurements` が出した `STATECHECK-METRIC` の行から写した。

## 1. 測定の条件

| 項目 | 値 |
| --- | --- |
| コミット（`git rev-parse HEAD`。測定開始時） | `9a59361b4c5de8ad8e997f6cccdb48b29e26f6dc`（旧 `663ddc7f591421d87adaeb7920038e0b738a79ec`）（作業ツリーには PR-8b の未コミットの変更が混ざる。縮小・探索のコードは PR-7 と同じ） |
| ツールチェーン | Apple Swift 6.4.2（`xcrun swift`、swiftlang-6.4.2.1.9） |
| 機械・OS | Apple M4（10 コア、メモリ 16 GiB）、macOS 27.2（Darwin 27.2.0） |
| ビルド | debug（`swift test` の既定）。時間の値は release より遅い |
| 日付 | 2026-12-05 |
| 条件（DESIGN §4.5） | master seed 0..<200、`runs` 100、`maxSteps` 30、`maxCandidates` 1,000 |
| 測定時の縮小器 | PR-7 のまま。レビューの軽微 1・2・8（P6 の上限、`v-1` の重複、棄却した正規形の重複除外）は**直さずに**測った |

測定は seed を逐次に回す（並行にしない）。同じ条件で 2 回測った値は件数も候補数も一致した（決定的。`measurementIsDeterministic` でも 10 seed で確認）。

## 2. fixture ごとの検出率と最短到達率

検出率 = `detected / 200`、最短到達率 = `shortest / detected`。

（注記。Phase 1 監査）測定した時点（2026-12-05、P4・P5 の採否前）では、`ShrinkQualityTests` が実際に測る集合は既定（`passNames == nil`）= **P1・P2・P3・P6**（P4・P5 なし）で、基準値ファイルもこの集合の値（`exclusion.withoutP4P5.*` と同じ）だった。この節の数値はその **採否前の値** である。現行の既定は P5 あり（P4 なし）で、基準値は末尾の「反映」の節の表（`exclusion.default.*`）を参照。

| ケース | 最小手数 | 検出率 | 最短到達率 | 手数の分布 | 予算を使い切った seed | 候補の総数 |
| --- | --- | --- | --- | --- | --- | --- |
| `cart.allowsZeroQuantity` | 2 | 100.0%（200） | 100.0%（200） | 2:200 | 0 | 4,188 |
| `cart.removesFirstItem` | 3 | 100.0%（200） | 100.0%（200） | 3:200 | 0 | 6,795 |
| `syncSearch.indexed.A` | 4 | 100.0%（200） | 100.0%（200） | 4:200 | 0 | 21,197 |
| `syncSearch.ordinal.A` | 4 | 100.0%（200） | **24.0%（48）** | 4:48, 5:48, 6:23, 7:11, 8:12, 9:9, 10:11, 11:5, 12:8, 13:7, 14:5, 15:4, 16:3, 17:4, 18:2 | 2 | 61,768 |
| `syncSearch.indexed.B` | 3 | 100.0%（200） | **89.5%（179）** | 3:179, 4:13, 5:1, 6:4, 7:2, 8:1 | 0 | 10,730 |
| `syncSearch.ordinal.B` | 3 | 100.0%（200） | **80.5%（161）** | 3:161, 4:35, 5:4 | 0 | 26,174 |

パスごとの採用数（検出した 200 seed の合計）:

| ケース | stepBlockDeletion (P1) | choiceBlockDeletion (P2) | valueMinimization (P3) | deleteAndAdjust (P6) |
| --- | --- | --- | --- | --- |
| `cart.allowsZeroQuantity` | 251 | 0 | 133 | 0 |
| `cart.removesFirstItem` | 483 | 0 | 190 | 0 |
| `syncSearch.indexed.A` | 518 | 43 | 305 | 25 |
| `syncSearch.ordinal.A` | 983 | 56 | 752 | 0 |
| `syncSearch.indexed.B` | 521 | 22 | 137 | 0 |
| `syncSearch.ordinal.B` | 925 | 157 | 193 | 0 |

- 6 ケースとも `runs` 100 で全 200 seed が違反を検出した（検出率 100%）。
- 最短に届かない seed は ordinal の生成器に集中する（`ordinal.A` 24.0%、`ordinal.B` 80.5%）。indexed の A は 100%、B は 89.5%。
- P6（`deleteAndAdjust`）が採用されるのは `syncSearch.indexed.A` だけ（25 件）。

## 3. 除外実験（P4・P5）

`default` は全 6 パス（`ShrinkPass.allCases.map(\.rawValue)` を明示）、`withoutP4` は P5 を含み P4 を外す、`withoutP5` は P4 を含み P5 を外す、`withoutP4P5` は `nil`（P1・P2・P3・P6）。

`shortest`（検出は全ケース 200/200）:

| ケース | default | withoutP4 | withoutP5 | withoutP4P5 |
| --- | --- | --- | --- | --- |
| `cart.allowsZeroQuantity` | 200 | 200 | 200 | 200 |
| `cart.removesFirstItem` | 200 | 200 | 200 | 200 |
| `syncSearch.indexed.A` | 200 | 200 | 200 | 200 |
| `syncSearch.ordinal.A` | 82 | 82 | 48 | 48 |
| `syncSearch.indexed.B` | 200 | 200 | 179 | 179 |
| `syncSearch.ordinal.B` | 200 | 200 | 161 | 161 |
| 合計 | 1,082 | 1,082 | 988 | 988 |

`totalCandidates`:

| ケース | default | withoutP4 | withoutP5 | withoutP4P5 |
| --- | --- | --- | --- | --- |
| `cart.allowsZeroQuantity` | 4,766 | 4,766 | 4,188 | 4,188 |
| `cart.removesFirstItem` | 10,673 | 10,781 | 7,551 | 6,795 |
| `syncSearch.indexed.A` | 31,273 | 31,504 | 24,580 | 21,197 |
| `syncSearch.ordinal.A` | 73,637 | 73,701 | 62,614 | 61,768 |
| `syncSearch.indexed.B` | 15,211 | 15,211 | 10,730 | 10,730 |
| `syncSearch.ordinal.B` | 29,624 | 29,624 | 26,174 | 26,174 |
| 合計 | 165,184 | 165,587 | 135,837 | 130,852 |

予算を使い切った seed（default / withoutP4 / withoutP5 / withoutP4P5）: `ordinal.A` が 6 / 6 / 2 / 2、ほかは 0。

### 採否（カード §4.5 の 3 の規則）

- **P4（`adjacentStepSwap`）: 寄与なし。** P4 を外した `withoutP4` は `default` と 6 ケースすべてで `shortest` が同じ（合計 1,082）。`totalCandidates` の合計は 165,184 → 165,587（+0.2%）で 10% 未満。規則のどちらの条件にも当てはまらない。P4 だけを加えた `withoutP5` も `withoutP4P5` と `shortest` が同じ（988）。P4 が採用した 54（`cart.removesFirstItem`）・77（`indexed.A`）・32（`ordinal.A`）は、P4 がなければ P5 が同数を採用している（`withoutP4` の P5: 54・77・101）。→ **P4 のコードを `Shrinking/` から消す**ことを提案する（`acceptedByPass` の記録だけを残す）。
- **P5（`pairAdjustment`）: 寄与あり。** P5 を外した `withoutP5` は `ordinal.A` 82 → 48、`indexed.B` 200 → 179、`ordinal.B` 200 → 161 と、3 ケースで `shortest` が下がる（合計 1,082 → 988、−8.7%）。→ **P5 を既定の集合に加える**ことを提案する。コスト: P5 を加えると `totalCandidates` の合計は 130,852 → 165,587（+26.5%）。
- どちらも **Sources は変えていない**。基準値ファイルは現在の既定（P4・P5 なし）の値。P5 を既定に加えたら、基準値を `withoutP4`（P5 あり、P4 なし）の値で測り直す必要がある。T21 の期待値の更新（`[0,0,0,1,1,1,0,1,0,0]` 想定）は、P4 を消した状態で P5 だけで同じ値に落ち着くかを実測してから決める（PR-7 レビュー 中程度 1 は「P4 か P5 のどちらかで足りる」と読める。この測定では P5 のみの値は `withoutP4` の行で確認できる）。

PR-7 レビューの軽微 6（P5 の (a) 入れ替えが `first < second` でも試される）は**判断を保留**した。P5 を残す提案なので、`first > second` の条件を足すと候補数（+26.5% の主因の可能性）が減るかを、P5 を既定に入れる作業で測るとよい（この測定では未検証）。軽微 8（棄却した正規形の重複除外）は、候補数が今の規模（1 ケース最大 7.4 万 / 200 seed）で問題になっていないので**変えない**。

## 4. 予算の感度

既定のパス（P1・P2・P3・P6）。`shortest`、予算を使い切った seed 数:

| ケース | 200 | 1,000 | 5,000 |
| --- | --- | --- | --- |
| `cart.allowsZeroQuantity` | 200、0 | 200、0 | 200、0 |
| `cart.removesFirstItem` | 200、0 | 200、0 | 200、0 |
| `syncSearch.indexed.A` | 199、10 | 200、0 | 200、0 |
| `syncSearch.ordinal.A` | 36、119 | 48、2 | 48、0 |
| `syncSearch.indexed.B` | 177、3 | 179、0 | 179、0 |
| `syncSearch.ordinal.B` | 138、36 | 161、0 | 161、0 |

- 200 では `ordinal.A`（119 seed）と `ordinal.B`（36 seed）で予算が足りない。1,000 でほぼ収まる（`ordinal.A` に 2 seed 残る）。
- 1,000 → 5,000 で `shortest` は 1 件も増えない（`ordinal.A` の 2 seed は 5,000 で完了したが最短には届かなかった）。最短に届かない原因は予算ではなく、パスの集合が局所解から出られないこと。

## 5. P2 の変種（配列の長さと要素の同時削除）

実施した（A・B のあと別の作業として）。**採用しない。**

- 実装: カード §4.6 の 1〜5 のとおり（`ArrayRecord`、`ChoiceSource` の記録、`Gen.array` の 3 呼び出し、`TrialOutcome.arrayRecords`、`ShrinkPass.arrayElementDeletion` を P2 の直後に）。差分の全文は作業ログにある（`S10-partC-variant.diff`、約 60 行）。
- 測定（`arrayVariant.<with/without>`、パスは P1・P2・(変種)・P3・P6）:

| ケース | `shortest` without | `shortest` with | `totalCandidates` without | with |
| --- | --- | --- | --- | --- |
| `batch.short`（合成。最小は 1 手・6 値） | 200 | 200 | 13,716 | 15,077 |
| 既存の 6 ケース | 変化なし（1 件も下がらない） | | 変化なし（`Gen.array` を使わない） | |

  変種が採用したのは 76 件（`arrayElementDeletion`）だが、`valueMinimization` の採用が 796 → 720 に減っただけで、最終結果は同じ。`totalCandidates` は +9.9% 増えた。
- 採否（§4.6 の 7）: 「`shortest` が 5 seed 以上増える」も「`totalCandidates` が 10% 以上減る」も満たさない → 採用しない。
- 後始末: `Sources/` の変更（`Choices/ChoiceSource.swift`、`Generation/Gen.swift`、`Internal/Boundaries.swift`、`Exploration/TrialRunner.swift`、`Shrinking/Shrink.swift`、`Shrinking/ShrinkPass.swift`）はすべて `git checkout` で元に戻した。`arrayElementDeletion` の測定テストと合成 fixture もテストから消した。

## 6. 時間

debug ビルド、Apple M4。

（注記。Phase 1 監査）この節の時間は、P4・P5 の採否を決めた時点（既定を P4・P5 なしとして測った時点）の値であり、**採否前の値**である。

| 項目 | 値 | 内訳 |
| --- | --- | --- |
| 1 ステップあたり（探索） | 約 5.7 µs（5,644〜5,659 ns） | `Cart.fixed`、`runs` 1,000、`maxSteps` 30 で 30,000 ステップ、合計約 0.17 秒 |
| 縮小の候補 1 つあたり | 約 29〜31 µs（28,634 / 31,207 ns） | `syncSearch.indexed.A` の seed 0..<20、候補 1,898、合計約 0.054〜0.059 秒 |
| 常に実行する回帰テスト（6 ケース × 200 seed） | 約 13.8〜14.0 秒 | `ShrinkQualityTests` 全体（3 件）の実行は 13.8 秒。6 ケースは並列に走るので、`doesNotFallBelowBaseline` の最長（`ordinal.A`）が全体の時間を決める |

- 60 秒を超えていないので、夜間ジョブへの移動は不要。ただし P5 を既定に加えると候補が 26% 増え、`ordinal.A` が重くなる（増える時間は未測定）。
- 時間の値は合否に使っていない（T15）。2 回の測定の差は 1 ステップあたり 0.3%、1 候補あたり 9%（小さな標本）。

## 7. D11・D12 を見直す材料（提案。DESIGN は変えない）

### D11（既定の `maxCandidates`）

- **1,000 のままでよい。** 200 では `ordinal.A` の 119 seed、`ordinal.B` の 36 seed が予算切れ。1,000 でそれぞれ 2 seed、0 seed。5,000 にしても `shortest` は増えない（§4）。
- 予算を使い切る seed があるのは、P5 なしの既定で `ordinal.A` の 2 seed（1%）だけ。P4・P5 ありでは 6 seed（3%）に増える。P5 を加えるなら、`ordinal.A` で予算切れが増える点に注意。

### D12（最短到達率 95% の暫定目標）

- 現状（P4・P5 なし）: 6 ケース中 3 ケースが未達（`ordinal.A` 24.0%、`ordinal.B` 80.5%、`indexed.B` 89.5%）。
- P5 を既定に加えると: `indexed.B` 100%、`ordinal.B` 100%、`ordinal.A` 41.0%（82/200）。**`ordinal.A` だけが未達のまま**（予算を 5,000 にしても変わらない）。
- 提案: (a) P5 を既定に加えたうえで、D12 の 95% は「`ordinal` の A 以外」に適用し、`ordinal.A` は既知の未達として基準値に残す（改善したら基準値を上げる）。または (b) `ordinal.A` の局所解の原因（`deliver#k` の kind 番号が縮小で動かないことが疑われる。未検証）を調べる別の作業を Phase 1 の後に立てる。いずれも基準値の `shortest` 以上であることを回帰テストが守る。
- `runs` 100 で検出できない seed: **なし**（6 ケース × 200 seed がすべて検出）。fixture の違反は浅い。D11 とは別に `runs` の既定は変えなくてよい。

## 8. 再現のコマンド

```sh
xcrun swift build --build-tests
xcrun swift test --filter ShrinkQualityTests
STATECHECK_MEASURE=1 xcrun swift test --filter ShrinkQualityMeasurements
```

`ShrinkQualityMeasurements` は 138 秒前後（debug。除外実験が 4 通り × 6 ケース、予算の感度が 3 通り × 6 ケース。この時間は 4 通りの除外実験を測った当時の値で、現在の除外実験は 2 通り）。

## 反映（2026-12-05）

Phase 1 の既定に P5（`pairAdjustment`）を加え、実行順を **P1 → P2 → P3 → P6 → P5** とした。P4（`adjacentStepSwap`）は削除した。P2 の変種は採用を見送った。除外測定は `default`（実際の既定）と `withoutP5`（P1 → P2 → P3 → P6）の 2 通り。

基準値ファイルを `exclusion.default.*` の実測値で更新した。条件は §1 と同じで、最短到達率の分母は違反を検出した seed 数。

| ケース | 最小手数 | 検出率 | 最短到達率 | 予算を使い切った seed | 候補の総数 |
| --- | --- | --- | --- | --- | --- |
| `cart.allowsZeroQuantity` | 2 | 100.0%（200/200） | 100.0%（200/200） | 0 | 4,766 |
| `cart.removesFirstItem` | 3 | 100.0%（200/200） | 100.0%（200/200） | 0 | 10,781 |
| `syncSearch.indexed.A` | 4 | 100.0%（200/200） | 100.0%（200/200） | 0 | 31,504 |
| `syncSearch.ordinal.A` | 4 | 100.0%（200/200） | 41.0%（82/200） | 6 | 73,701 |
| `syncSearch.indexed.B` | 3 | 100.0%（200/200） | 100.0%（200/200） | 0 | 15,211 |
| `syncSearch.ordinal.B` | 3 | 100.0%（200/200） | 100.0%（200/200） | 0 | 29,624 |

D12 の暫定目標 95% に対し、SyncSearch の ID 版 A（`syncSearch.ordinal.A`）を **既知の未達** として基準値に残す。回帰テストは検出 200 件と最短到達 82 件を下限とする。他の 5 ケースは 95% を達成した。

T21（seed 9）は仕様 A（`SyncSearch.displayedResultMatchesQueryID`）に違反する 4 手に縮小した。選択列は `[0, 0, 0, 1, 1, 1, 0, 1, 0, 0]`、手の境界は `[2, 4, 7, 10]`。候補 159 件で固定点に達し、`acceptedByPass` は `{"deleteAndAdjust": 1, "pairAdjustment": 1}`。2 回の実行で判定、選択列、候補の試行順序、統計が一致した。T27 は選択列 `[0, 0, 1]`、採用は P3 の 1 件で、P5 の入れ替え 2 件が増えたため候補の上限を 10 件から 12 件に更新した。

PR-7 レビュー軽微 6 の検証では、P5 の (a) 入れ替えを `first > second` の場合に限ると、同じ 6 ケースで総候補数が 165,587 件から 149,416 件に減った（16,171 件減、9.8% 減）。全ケースで検出数は同じだったが、`syncSearch.ordinal.A` の `shortest` が 82 件から 48 件に下がった（他の 5 ケースは各 200 件）。この条件の採用は見送った。
