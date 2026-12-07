# PR-TCA2 カードレビュー（Task G66）

- レビュア　Pi / GLM（2026-12-07）。オーケストレーターからの依頼で静的レビューのみを実施（ビルド・テストは実行していない）。
- 対象　[PR-TCA2.md](PR-TCA2.md)（Codex X65、未コミットの新規カード）＋ [X65 報告](../../../.build/agent-reports/X65-report.md)。
- 基点　`main` の `e938faf`（旧 `9eb3ee4`）（PR-TCA1c）。照合対象は DESIGN（U2・U2.6、T03/T09/T10/T12）、PR-TCA1（§1・§5.2 の申し送り）、実装済みの `Sources/StateCheckTCA`・`Sources/StateCheckCore`・`Tests/StateCheckCoreTests/SendCancellationTests.swift`・既存 TCA テスト、`.github/workflows/{ci,stability}.yml`。
- 方法　カードの各検査値を実装コードと突き合わせた。seed 依存の値は、Core の `SplitMix64`（`Sources/StateCheckCore/Choices/SplitMix64.swift`）と `explore` の master seed 導出（`Sources/StateCheckCore/Exploration/Exploration.swift:104,127`）、`ChoiceSource` の draw 順（`Sources/StateCheckCore/Choices/ChoiceSource.swift`）、`ActionGenerator.generate` の ticket 計算（`Sources/StateCheckCore/Generation/ActionGenerator.swift:104–119`）を独立に再計算して検証した（`PR5bGeneratorTests.swift:71–72` の `ChoiceSource(seed: master.next(), …)` が導出の根拠）。行番号は `nl -ba docs/phase2/cards/PR-TCA2.md` のもの。

## 総評

カードの密度と照合精度は高い。T03 の拒否・診断の経路、T09 の取消・`TrialEnd`・対照、T10 の seed 2 と縮小の期待値、T12 の同期設計、2a/2b の分割、§6 の検証手順は、実装と既存テストのパターンに整合し、新規公開 API 不要の判断も正しい。**着手前に 1 件の重大な修正が必要**: T03 の seed 0 の期待値が、実装の master seed → trial seed 導出と一致しない（seed 2 と T10 は正しい）。X65 のプローブは seed 0 だけ導出の途中で取り違えた疑いが強い。修正は T03 の seed 0 列（または seed を 1 に替える）と §5.2 の調査メモに留まり、fixture・分割・CI の設計には影響しない。

## 重大

### 1. T03 の seed 0 の期待値が実装の seed 導出と不一致（`PR-TCA2.md:48`、`:121`、X65 報告「実行した調査」表）

カードは seed 0 → 外部 `[.submit(1)]`、選択値 `[1, 0]`・手境界 `[2]`、`coverage.exploration.steps` 1、note 有効／生成 1/0、submit 1/1 とする。実装では `explore(seed: M, runs: 1)` の各試行は `master.next()`（`Exploration.swift:127`）を trial seed とし、`ChoiceSource(seed: trialSeed)` の draw は `mix(trialSeed + golden)` から始まる。この導出で再計算すると:

| master seed | trial seed | 外部列 | 選択値・手境界 | steps | note 有効/生成 | submit 有効/生成 |
| --- | --- | --- | --- | --- | --- | --- |
| 0 | `0xe220a8397b1dcdaf` | `[.note, .submit(1)]` | `[0, 1, 0]`・`[1, 3]` | 2 | 1/1 | 2/1 |
| 2 | `0x975835de1c9756ce` | `[.note, .submit(2)]` | `[0, 1, 1]`・`[1, 3]` | 2 | 1/1 | 2/1 |

- seed 2 の行はカード（`:48` の seed 2 列、`:56–59` の T10、`:121` の `[0, 1, 1]`）と**一致**する。T10 への影響はない。
- seed 0 のカード値は、`master.next()` を挟まず `ChoiceSource(seed: 0)` として最初の draw を `mix(0 + golden) = 0xe220a8397b1dcdaf`（トップビット 1 → submit）から計算した場合の出力と一致する。X65 報告の「seed 0 を `[1, 0]`、seed 2 を `[0, 1, 1]`」は両者の取り違えを示し、プローブが seed ごとに異なる導出を使った可能性が高い。
- 両 seed とも note 先頭になるため、カードが意図した「submit が初期状態で有効」の経路は T03 の探索では直接試されなくなる（payload 域が `[1]` → `[1, 2]` に変わる状態依存は両 seed で試される。submit 先頭は T10 §3.3.4（`:59`）の縮小候補 `[1, 1]` → `[1, 0]` で間接的に通る）。

**修正案。** 次のいずれか。(a) T03 の seed 0 列を実値（上表）に修正し、「送信後は使える種類がなく `coverage.exploration.steps` は 1、2」を「両 seed とも 2」に、「seed 0 の有効／生成数…」を seed 2 と同じ note 1/1・submit 2/1 に直す。(b) submit 先頭の対照を保つなら seed を 1 に替える（master seed 1 → `[.submit(1)]`・`[1, 0]`・`[2]`・steps 1・note 1/0・submit 1/1 で、現在の seed 0 列の値がそのまま成立する）。併せて `:121` の調査メモを修正する。実装時に実行で再確認し、§5.2 に実測値を記録するよう一言添えると再発を防げる。

## 中程度

1. **T12 取消ケースの本体のエラー処理が未指定（`PR-TCA2.md:85`）。** 復帰後の `checkOpen()` は `StoreDependencyError.trialClosed` を投げる。`.run` 本体がこれを伝播させると TCA が runtime issue を報告し、D2.5（DESIGN §7）の「正常経路 0 件」に反して試験が失敗する。本体がこのエラーを記録して握り潰し、`.response` を送らずに戻ることを fixture の契約として 1 文明記すべき。既存 `StoreIsolationTests` の await 復帰後の遮断でも同種の処理が必要になる。
2. **Stability 追加ジョブの時間枠（`PR-TCA2.md:26`、`:309`）。** 版別ジョブで「全テスト 10 回 + TSan 各 1 回」を 2 版ぶん追加するが、現行の `stability.yml` は 10 回で `timeout-minutes: 120`（`repeat` ジョブ）。TCA suite 追加後の全件数（現行 322 + 新規 suite）と TSan ビルドの再コンパイルを考えると 120 分は更新が必要になり得る。ジョブの分割（版別 matrix）と時間枠の調整、失敗時のログ保存を実装時に記録する一文を §6.3 に足すとよい。

## 軽微

1. **Plain Swift 側の StoreEffect の解釈（`PR-TCA2.md:35`）。** 「同じ応答計算と内部遷移まで同期適用する」は、共有遷移が返す `StoreEffect.run` を Plain 側 fixture が `await operation(…)` で実行し `Send` で `.receipt` を捕捉する形で機械的に共有できる。この解釈を 1 文明記すると「同一仕様・同一遷移」という T10 の主張が検査可能になる。
2. **`extract_api` の `-I` パス（`PR-TCA2.md:167–171`）。** `StateCheckTCA` の symbolgraph-extract は依存モジュール（`ComposableArchitecture` 等）の `.swiftmodule` を見つけられる必要がある。X61 で 45 公開シンボルの抽出実績があるので、実装時は X61 の実コマンドと `-I` の実パスを突き合わせ、抽出失敗時は依存モジュールの探索パス追加で切り分ける旨を残す。
3. **`jq` への依存（`PR-TCA2.md:175–181`、`:205`）。** macOS に `jq` は既定で入っていない。X65 は手元で検証済みだが、CI は `python3` を使っている（`ci.yml:203–207`）。実装環境に `jq` がなければ `python3` に置き換える前提を§6 冒頭に注記する。
4. **T09 探索の `runs: 3`（`PR-TCA2.md:69`、`:73`）。** 初回が `incomplete(cancelled)` で探索は停止し `runsExecuted == 1` なので 3 試行目は走らない（既存 `SendCancellationTests.swift:20–32` と同じ構図）。Core が次の試行を開始しないことの検査として `runs: 3` を意図するなら、その意味を 1 行書いておくと誤解がない。
5. **TSan ビルドとマクロ（`PR-TCA2.md:302`）。** `--sanitize=thread` のビルドで TCA のマクロ（`@Reducer` 等）や plugin が動作するかは未検証（X65 の TSan 確認はマクロなしの小プログラム）。§6.3 の「実行できない環境」の切り分け手順にマクロ起因の失敗も対象として明記すると、後で迷わない。

## 実装・DESIGN との整合を確認した主な点

- **T03 行 2・3（`PR-TCA2.md:49–50`）は実装と一致。** `StoreSystem.send` は配送前に `isExternalAction` を検査し `NonExternalActionError` を投げる（`StoreSystem.swift:56–63`）ので reducer 到達・依存呼び出しは 0。`TrialRunner.performStep` は操作前に step を記録するため送信手数は 1、観測は初期境界のみ（`TrialRunner.swift:305–330`）。`includeErrorDescriptions` は `ExplorationConfiguration.output` から `runTrial` へ流れる（`Exploration.swift:122`）ので「説明の opt-in は探索」という差の明記（`:52`）は正しい。`inconclusive` に step・choices・`.send(stepIndex: 0)` が残るのも `TrialRunner.swift:285–287,332` のとおり。
- **T10 の seed 2 と縮小の期待値（`PR-TCA2.md:56–59`）は Core の実装から再現できる。** 元の選択 `[0, 1, 1]`・`[1, 3]`、バグ版の `.receipt(3)` と違反、縮小は P1 の step 削除で `[1, 1]` → lenient clamp（`ChoiceSource.draw` の `min(input, maxValue)`）により `submit(1)` が記録され `[1, 0]`・`[2]` が採用、以後の候補は passed / exhausted / duplicate / generationRejected で拒否され `.fixpoint`（`Shrink.swift:129–174`、`ShrinkPass.swift:69–88`、`Shrink.swift:189–212` の決定規則）。`candidatesAccepted == 1 > 0` で「パス別を採用値に使わない」（`:57`）も保守的で妥当。保存と再生は `counterexampleTrace`（`Documents.swift:251–272`）、`Trace.document(codec:)`、`jsonBytes()`（`JSON.swift:55`）、`replay(json:)`（`Replay.swift:44–70`）で成立する。正常版の通過に選択列が公開されない点の差の明記（`:61`）も正しい（`ExplorationResult` に選択列はない。`Results.swift:96–150`）。
- **T09 の検査値（`PR-TCA2.md:67–79`）は `TrialRunner` と既存 Core テストのパターンと一致。** 送信中取消の `TrialEnd(.cancelled, .send(stepIndex: 1), 1)`、coverage 2 手・生成 2 は `SendCancellationTests.swift:20–32` と同形。再生の入力 3・送信 2・観測 1 も `:115–125` と同形。C1 は `makeSystem` 前のチェック（`TrialRunner.swift:88–90`）なので事前取消の factory 0・tearDown 0、Store 入口の直接対照という分け方は正確。別型のエラーが `.systemError` になる規則（`TrialRunner.swift:319–325`）と `StoreSystem.send` が素の `CancellationError` を投げる現行実装（`StoreSystem.swift:56–70`）から、要判断 1 の「現行コードに変更を要する差は確認されていない」（`:94`）も裏付けられる。観測中の取消は `EffectTracker` の `onCancel` 経路（`EffectTracker.swift:120–163`）と `TrialRunner.observe` の C3（`TrialRunner.swift:355–373`）で `.awaitBoundary(stepCount: 1)`・予算切れなし・`.isolated` が成立する。
- **T12 の同期設計（`PR-TCA2.md:81–86`）は決定的に組める。** タイマー Task の起動は観察者登録と同じ MainActor 同期区間の後なので「sleep 開始通知＝待機登録済み」の証明は成立する（`EffectTracker.swift:145–160`）。追跡器の内部カウンターと内部時計は `@testable import` で到達可能（`StoreSystem.swift:19`、`EffectTracker` は internal）。各試行の `Store`・scope・時計は別インスタンスで、依存のコピーの閉鎖共有（`StoreDependencyScope.swift`）も「残った依存のコピーは閉鎖時に使えなくなる」（`:85`）と一致。T09・T12 が既存の `StoreEffectTests.swift:195`（タイマー通知）と `StoreIsolationTests.swift:137`（隔離・予算）の対照を参照するのは適切。
- **実現可能性と API。** カードが前提とする公開 API（`explore`、`replay(json:)`、`TraceCodec.codable(name:)`、`Trace/document/jsonBytes`、`counterexampleTrace`、`StoreEffect`、`StoreDependencyScope.wrap/wrapAsync/declareAllDependenciesWrapped`、`OutputPolicy(includeErrorDescriptions:)`、coverage の `steps/deadEnds/actionKinds` と有効／生成数）はすべて基点に存在する。「アダプターに公開 API の追加候補はない」（`:90`）は正しい。`EffectTracker` 内部への通知追加が要る場合の所有判断の留保（`:90`）も所有表（`:20–27`）と矛盾しない。
- **分割（`PR-TCA2.md:101–107`）。** 合計 860–1,150 行は Phase 1 §9 の M（約 800 行）を超え、PR-TCA1b の実績（+923 行）とも整合する。2a は新規 3 ファイルだけで既存 `macos-tca` CI に乗り、stability.yml を 2b に残せるので「2a だけを先にコミットしても成立する」。2a → 2b の順序と停止条件（`:109`）も PR-TCA1 の型に従う。
- **CI と検証コマンド。** `LOCKED`・`SKIP_CORE_GRAPH`・pin 検証・`seed_cache`・lockfile 前後照合は現行 `ci.yml` と X61 の実績手順と同じ形で、`test "${LOCKED[@]}" list` のフラグ順も `ci.yml:225` で実績がある。無効側の検査（`:207–219`）は既存ジョブの検査に Core 専用ビルドと lockfile 検査を足したもので過不足ない。TSan の「終了コード 0 でも診断があれば失敗」（`:292`、`:305`）と実行不能時の切り分け（`:310`）は適切。
- **要判断（`PR-TCA2.md:92–95`）。** 両方の推奨 (a) は U2 (b)・U2.6 (a) と現行実装に整合し、変更が必要になった場合の影響範囲（Core の分類、v1 出力）も正しく列挙している。

## 着手前に必要な修正

1. **必須:** T03 の seed 0 の期待値を修正する（重大 1）。seed 0 列を実値に直すか、submit 先頭の対照を seed 1 に替える。`PR-TCA2.md:48` と `:121` の両方。seed 2 と T10 は変更不要。
2. **推奨:** T12 取消ケースで `.run` 本体が `trialClosed` を握り潰すことを明記する（中程度 1）。Stability の時間枠・ジョブ分割の検討を §6.3 に足す（中程度 2）。
3. 任意: 軽微 1–5（Plain 側の StoreEffect 解釈、`extract_api` の `-I` 実績との突合、`jq` の注記、`runs: 3` の意味、TSan とマクロの切り分け）。

修正後は再レビュー不要と判断する。修正 1 の反映を確認できれば 2a の着手を許してよい。

## Codex の対応

### 重大 1 — Core の公開 API による実測

基点は `main` の `e938faf`（旧 `9eb3ee4`）。一時パッケージはリポジトリを path 依存とし、path 依存の `traits: []` で TCA を無効にして `StateCheckCore` を import した。§3.1 と同じ固定順・有効条件・payload・仕様を、値型 State を持つ Plain Swift の `SynchronousTestSystem` で実行した。T03 は正常版の探索で外部列・状態・coverage を採り、縮小を無効にしたバグ版の公開反例から元の選択値と手境界を採った。各 seed で両版の外部列、steps、種類別の有効／生成数が一致することをプローブで検査した。正常版は応答後に dead end まで進み、バグ版は応答直後の仕様違反で止まる。T10 は `maxSteps: 2` で縮小あり。以下の `observed` は各境界の `requested/received`。

X61 の 1.26.0 セルから依存キャッシュの `repositories` と `prebuilts` を `cp -cR` で複製した。Xcode 27.2、Apple Swift 6.4.2。最終の実行は終了コード 0 で、依存の取得通信は発生しなかった。

```bash
X67=/private/tmp/claude-501/s/737580278225/scratchpad/x67
X61="${X67%/*}/x61"
mkdir -p "$X67"/{Sources/SeedProbe,cache,tmp,xdg}
cp -cR "$X61/1.26.0/run/cache/"{repositories,prebuilts} "$X67/cache/"
bash "$X67/run.sh"
```

`run.sh` の実行内容。

```bash
#!/bin/bash
set -euo pipefail
X67=/private/tmp/claude-501/s/737580278225/scratchpad/x67
export DEVELOPER_DIR=/Applications/Xcode-27.2.0.app/Contents/Developer
export GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL=file
TMPDIR="$X67/tmp" XDG_CACHE_HOME="$X67/xdg" \
CLANG_MODULE_CACHE_PATH="$X67/clang" SWIFTPM_MODULECACHE_OVERRIDE="$X67/swift" \
  xcrun swift run --package-path "$X67" --disable-sandbox \
  --scratch-path "$X67/build" --cache-path "$X67/cache" --config-path "$X67/config" \
  --security-path "$X67/security" --jobs 4 SeedProbe \
  2> "$X67/build.log" | tee "$X67/output.txt"
```

```text
T03 seed=0 trialSeed=0xe220a8397b1dcdaf runs=1 verdict=passed
  external=[.submit(1)] transitions=[.submit(1), .receipt(1)] requests=[1] observed=[nil/nil, 1/1]
  steps=1 deadEnds=1 enabled/generated note=1/0 submit=1/1
  originalChoices (bug, shrink disabled)=[1, 0] stepEnds=[2]
T03 seed=1 trialSeed=0x910a2dec89025cc1 runs=1 verdict=passed
  external=[.note, .submit(1)] transitions=[.note, .submit(1), .receipt(1)] requests=[1] observed=[nil/nil, nil/nil, 1/1]
  steps=2 deadEnds=1 enabled/generated note=1/1 submit=2/1
  originalChoices (bug, shrink disabled)=[0, 1, 0] stepEnds=[1, 3]
T03 seed=2 trialSeed=0x975835de1c9756ce runs=1 verdict=passed
  external=[.note, .submit(2)] transitions=[.note, .submit(2), .receipt(2)] requests=[2] observed=[nil/nil, nil/nil, 2/2]
  steps=2 deadEnds=1 enabled/generated note=1/1 submit=2/1
  originalChoices (bug, shrink disabled)=[0, 1, 1] stepEnds=[1, 3]
T10 seed=2 runs=1 normalVerdict=passed bugVerdict=violated(receipt.matches-request) kind=invariant
  normal external=[.note, .submit(2)] transitions=[.note, .submit(2), .receipt(2)] requests=[2] observed=[nil/nil, nil/nil, 2/2]
  original external=[.note, .submit(2)] transitions=[.note, .submit(2), .receipt(3)] requests=[2] observed=[nil/nil, nil/nil, 2/3]
  originalStepCount=2 originalChoices=[0, 1, 1] stepEnds=[1, 3]
  steps=2 deadEnds=0 enabled/generated note=1/1 submit=2/1
  shrunk external=[.submit(1)] choices=[1, 0] stepEnds=[2] observed=[1/2]
  candidatesAccepted=1 stoppedBy=fixpoint timingDependentRejections=0 isTimingDependent=false
```

公開反例の `runSeed` は seed 0 で G66 が示した `0xe220a8397b1dcdaf` と一致した。実際の探索で submit が先頭になったのは seed 0。T03 は seed 0 と 2 を保ち、初期状態の payload 候補 `[1]` と note 後の候補 `[1, 2]` を直接検査する。T10 の元と縮小後の期待値も実測に一致した。§3.2・§3.3・§5.2 に結果を反映し、実装時は実 Store で再確認して §5.2 に記録するよう追記した。Store による配送・具体再生と TCA 付き TSan の検証は 2a・2b の実装時に行う。

### 中程度・軽微

| 指摘 | 対応 |
| --- | --- |
| 中程度 1 | §4.2 に、取消で復帰した `.run` が `trialClosed` を捕捉して 1 回記録し、`.response` の配送前に return することを明記。別型のエラーはテストの失敗として記録する。 |
| 中程度 2 | §6.3 で通常の 10 回実行と TSan をそれぞれ版別の matrix に分け、既存の 120 分を目安に実測から時間枠を決める。失敗時のログ保存と §5.2 への所要時間・設定値の記録を追加。 |
| 軽微 1 | §3.1 で応答要求、応答計算、`.receipt` の共有遷移を明記した。`StoreEffect.run` の操作と `Send` のコンストラクタは内部 API のため、公開 API を使う fixture では共通の値型遷移と応答計算を両側で呼ぶ。 |
| 軽微 2 | X61 の両版で `build/out/Products/Debug` 直下に `StateCheckTCA.swiftmodule` と `ComposableArchitecture.swiftmodule` があることを確認した。§6.2 に実績の `-I`、実装時の配置確認、依存が見つからない場合の検索パスの切り分けを追加。 |
| 軽微 3 | §6 に `jq` がない場合の `python3` による同等の検査を明記し、現行 CI の pin 検査を参照。 |
| 軽微 4 | §4.1 に、`runs: 3` が残りの試行枠を用意し、初回の取消後に factory が再び呼ばれないことを検査するための指定だと追記。 |
| 軽微 5 | §6.3 に、小プログラムが通過して TCA 付きビルドが失敗する場合の通常ビルドとの照合、マクロ展開と plugin 起動の切り分け、sandbox 診断時の再試行とログ保存を追記。 |

## G68 再確認

- レビュア　Pi / GLM（Task G68、2026-12-07）。X67 の修正後の [PR-TCA2.md](PR-TCA2.md) に対する静的再確認。ビルド・テスト・再計算は行っていない。行番号は `nl -ba docs/phase2/cards/PR-TCA2.md` のもので、実測値の照合先は [X67 の実測](#codex-の対応)。

### 指摘ごとの判定

- **重大 1 — 解消。** `:50` は seed 0 が `[.submit(1)]`・steps 1・note 1/0・submit 1/1、seed 2 が `[.note, .submit(2)]`・steps 2・note 1/1・submit 2/1・`deadEnds` 各 1 で、X67 実測と一致する。`:54` の seed 0 が初期状態で `submit`・payload 候補 `[1]`、seed 2 が `note` 後に候補 `[1, 2]` から 2 の説明も一致する。seed 0・2 を保ち submit 先頭と note 先頭の両経路を直接検査する構成は G66 修正案 (a)(b) の良い点を併せ持つ。`:129` の §5.2 調査メモは 3 seed の外部列と選択値・手境界を実測表どおりに更新済み。G66 の提案 (a) では steps を「両 seed とも 2」としたが、実測は seed 0 が 1・seed 2 が 2 で、カードは実測側を採っており正しい。T10（`:60`–`:65`）は変更がなく、seed 2 と縮小の期待値は実測と整合したまま。
- **中程度 1 — 解消。** `:93` に `.run` 本体が `trialClosed` を捕捉して 1 回記録し `.response` の配送前に return すること、他のエラーはテストの失敗として記録することが明記された。`:125` の T12 記録項目にも `trialClosed` の捕捉件数が入った。
- **中程度 2 — 解消。** `:322` に通常 10 回と TSan の別ジョブ化・版別 matrix・所要時間の測定・既存 120 分を目安にした `timeout-minutes` の決定・失敗時のログ・lockfile 保存・§5.2 への記録が追加された。
- **軽微 1 — 解消。** `:37` に両側で同じ試行専用の応答計算を 1 回呼ぶこと、Store 側は `StoreEffect.run` から `.receipt` を配送し reducer で共有遷移を呼ぶこと、Plain Swift 側は `SynchronousTestSystem.send` で同期適用することが明記され、指摘の主旨（「同一仕様・同一遷移」の検査可能性）は充足する。X67 報告にある「操作と `Send` の初期化子は内部 API なので、公開入口を使う fixture は共通の計算・値型遷移を呼ぶ」の一文はカードにそのままの形では見当たらないが、`:37` と `:22`（共通の値型・遷移・依存）で実質は担保されている。
- **軽微 2 — 解消。** `:286` に X61 の実績 `-I` パス、実装時の `--show-bin-path` との照合、依存モジュールが見つからない場合の `-I` 追加による切り分けと §5.2 記録がある。
- **軽微 3 — 解消。** `:137` に `jq` がない場合の `python3` による同等検査と現行 CI の `pin()` 参照がある。
- **軽微 4 — 解消。** `:77` に `runs: 3` が残りの試行枠があっても初回の取消で探索が止まることの factory 呼び出し回数による検査だと明記された。
- **軽微 5 — 解消。** `:323` に小プログラム通過・TCA 付きビルド失敗時の通常ビルドとの照合、マクロ展開と plugin 起動の切り分け、sandbox 診断時の再試行と記録が追加された。

### G66 の手計算と実装の差分の所在

`runSeed`（trial seed `0xe220a8397b1dcdaf`）の導出は X67 実測と一致しており、差は種類の選択の draw の解釈にあったと推定する。実装の `drawKind` は `next(upTo: totalWeight - 1)` の bounded ticket で種類を決め、同一 source で続けて payload を draw する（`Sources/StateCheckCore/Generation/ActionGenerator.swift:96–110`）。G66 はこれを単純なトップビットの種類選択として読み替えていた可能性が高く、同一 trialSeed で G66 が note 先頭・実測が submit 先頭となったのはこの読み替えの差による。ビット段階の正確な分岐点は再計算なしの静的確認では特定できない（不明）。

### 総評と 2a の着手可否

改訂でカード内の食い違い（T03・T10・§5.2 の値の不一致）は解消され、新しい問題・矛盾は見つからなかった。`:50`・`:54`・`:65`・`:129` の間で値は相互に一致し、X67 実測を優先した修正方針（seed 0・2 を保ち実測値を記載、実装時に実 Store で再確認して §5.2 に記録）は妥当である。全 8 指摘が解消。**2a の着手を許可する**（§5.2 の実装後記録を前提とする）。
