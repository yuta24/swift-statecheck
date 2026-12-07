# PR-TCA2a 実装レビュー（Task G70）

- レビュア　Pi / GLM（2026-12-07）。オーケストレーターからの依頼で静的レビューのみを実施（ビルド・テスト・値の再計算はしていない。seed 依存の値は X67・X69 の実行実測を正とする）。
- 対象　X69 の未コミット差分: `Tests/StateCheckTCATests/StoreInputFixture.swift`（新規 204 行）、`StoreInputTests.swift`（新規 145 行）、`StoreCoreIntegrationTests.swift`（新規 162 行）、`docs/phase2/cards/PR-TCA2.md` §5.2 の 2a 欄。照合対象はカード §2–3・§5、[PR-TCA2-review.md](PR-TCA2-review.md)（G66/G68/X67）、Phase 2 DESIGN の T03・T10、`Sources/StateCheckCore` と `Sources/StateCheckTCA` の公開 API。
- 方法　テストの各検査をカード §3 の受け入れ値・実装の公開 API と突き合わせ、Plain Swift と Store の対称性、時間依存・一時ファイル・並列干渉、所有範囲を確認した。行番号は各ファイルの `nl -ba` のもの。

## 総評

T03・T10 ともカード §3 の受け入れを網羅し、期待値は「実測の写し」ではなく seed の意味（`noted = seed == 2`、`StoreInputTests.swift:28–32`）とカード記載の値から導出されていて、偽合格の構図は見当たらない。Plain Swift と Store は同じ State・Action・共有遷移（`StoreInputFixture.swift:56–61` の `reduce` を両 factory 経由で通る）、同じ応答計算（`Trial.respond`、:87–100）、同じ `Specification`・生成器・codec を共有し、coverage の同値（`StoreInputTests.swift:34`）、試行記録の同値（:47–53）、バグ版反例の全フィールド同値（`StoreCoreIntegrationTests.swift:70–73`）で直接比較している。実時間の sleep・時計・Date は新規 3 ファイルに一切なく、一時ファイルは UUID ディレクトリに作って `defer` で後始末し（`StoreCoreIntegrationTests.swift:100–109`）、テスト間の共有可変状態もない（各テストが固有の `Fixture.Run` を持つ）。所有範囲は §2 の 2a どおりで、`git status` は新規 3 ファイルとカードの §5.2 追記のみ（Core・Testing・`StateCheckTCA` のソース、CI、`Package.swift` は無変更）。§5.2 の記録はテストの検査値と行列とも一致し、seed 1 をプローブ実施と明記するなど言い過ぎは見つからなかった。**コミット前の必須修正は 1 件もない。**以下は軽微 3 件のみ。

## 重大

なし。

## 中程度

なし。

## 軽微

1. **§5.2 の「両版」が文脈で読び替わる恐れがある（`PR-TCA2.md:141`）。** 「T03 の `.receipt(1)` 具体再生は両版で `.systemError`／…／型名 `NonExternalActionError`」の「両版」は TCA 1.26.0・1.26.2 の意味（:133 の冒頭文と整合）だが、同文は Plain Swift 側の具体再生も読める。実際にコミットされたテストは Store 経路だけを実行し（`StoreInputTests.swift:57–87`、カード §3.2 も Plain 側を要求しない）、Plain 側 fixture は非公開の `PlainInputError` を投げるため（`StoreInputFixture.swift:49`、:154）、アダプター両方の意味に取ると型名 `NonExternalActionError` は成立しない。`:142` が「両アダプター」と明記している対照で、1 語の曖昧さだけなので、「両 TCA 版の Store 経路」等に直すか、Plain 側をこの経路に入れない旨を一文添えると誤読を防げる。
2. **T10 の縮小候補の同定が入力列の照合に依る（`StoreCoreIntegrationTests.swift:77`）。** 採用候補を `trials.dropFirst().first { $0.inputs == [.submit(1)] }` で拾う。現行の応答計算では `[.submit(1)]` の候補は必ず違反して採用されるため最初の一致が必ず採用側になるが、この前提は明示されていない。応答計算や縮小経路を変えて再利用する場合に誤った試行に束縛され得るので、一行コメントか「到達 `.receipt(2)` でフィルタする」形にしておくと堅くなる。現行実測（X69: 縮小候補で `.receipt(2)` 到達は 1 回）では動作に影響はない。
3. **`Run.specification` の観測記録が `trials.last` への位置依存（`StoreInputFixture.swift:109–116`）。** コメント（:103–104）のとおり逐次実行が前提で、factory が作る試行が常に `trials.last` になる現行の使い方では正しく、teardown 後の遅延配送も `declareAllDependenciesWrapped()` と tracker の閉鎖で届かない。ただし 2b がこの fixture を並行試行に流用すると観測が他試行に混入する。2b 用の `StoreTrialProbe` は別ファイルなので影響はないが、fixture を再利用する場合の注意として知っておくとよい。

## カード §3 の受け入れとの照合（偽合格なしの根拠）

- **§3.2 正常経路。** seed 0・2 で両アダプターを探索し、外部列・到達列・依存・最終状態・`steps`/`deadEnds`・種類別の有効／生成を期待値で検査（`StoreInputTests.swift:35–53`）。`kinds.map(\.name)` と `actionKinds` の 2 種限定も検査（:33、:41）。seed 0 が submit 先頭（payload 候補 `[1]`）、seed 2 が note 後（`[1, 2]` から 2）で、状態依存の生成器と payload 域の変化（`StoreInputFixture.swift:58–61`）を両経路で直接試す。G68 で確定したカードの値と一致。
- **§3.2 不正な内部入力の具体再生。** `.receipt(1)` 一手を v1 JSON にして `replay(json:)` へ。`.systemError`／`.send`／index 0／`NonExternalActionError`／説明 `nil`／入力 1・送信 1・観測 0・実到達・依存 0・初期 State のみを検査（`StoreInputTests.swift:57–75`、`checkInputError` :113–126、`checkRejectedTrial` :128–136）。`.submit(1)` の正常対照は 1/1/1・`.passed`・`.completed`（:76–89）。型名は実 Store の公開経路（`StoreSystem.swift:56–63` の `NonExternalActionError`）から採り、X69 が報告したとおり。
- **§3.2 誤生成と説明の opt-in。** `receipt` 唯一の手の別生成器で既定と `includeErrorDescriptions: true` の 2 ケースを arguments で分離し、同じ型名・phase・index・coverage 1 手・`inconclusive` の step と `.send(stepIndex: 0)`、opt-in 時のみ説明文を検査（`StoreInputTests.swift:92–111`）。DESIGN T03 の「外部扱いでない Action を生成した探索で説明文を検査」を満たす。
- **§3.3 探索・縮小・保存再生。** seed 2・`maxSteps: 2` で正常版は両アダプター `.passed`・反例なし・`isTimingDependent == false`（`StoreCoreIntegrationTests.swift:18–26`）。バグ版は違反 ID・種別・元の選択値 `[0, 1, 1]`・手境界 `[1, 3]`・縮小後 1 手 `[.submit(1)]`・値 `[1, 0]`・手境界 `[2]`・採用 `> 0`（カードの「採用回数を受け入れ値に使わない」に従い上限を切らない）・`.fixpoint`・時間依存棄却 0・`observation.after` を検査（:30–66）。元と縮小後の `ChoiceSequence`・steps・violations をアダプター間で同値比較（:68–73）。最初の試行（`.receipt(3)`）と縮小候補の実配送記録も検査（:75–82）。保存した v1 トレースの format・version・step name・期待値・復元 Action を検査し、読込バイトを両アダプターのバグ版・正常版へ再生して入力／送信／観測 1/1/1、判定・`stopReason`・`expectation`・最終状態を比較（:84–85、:97–162）。一時ファイルは後始末済み。DESIGN T03・T10 の文言（内部応答が生成列・保存トレースに現れない、固定 seed での選択列比較）も充足。
- **API 使用はすべて公開入口。** `explore`・`replay(json:)`・`ExplorationConfiguration`・`OutputPolicy`・`TraceCodec.codable(name:)`・`counterexampleTrace`・`TraceDocument` は基点の公開 API に存在し、`@testable` import は新規 3 ファイルにない。カード §2 の「製品の入口の受け入れは通常の `import StateCheckTCA`」に従う。3 ファイルとも `#if TCA` で囲まれ、ファイル名・suite 名は §2 どおり。

## 所有範囲の確認

`git status` は `M docs/phase2/cards/PR-TCA2.md`（§5.2 の 2a 欄のみ、§3・§6 の既存行は無変更）と新規 3 テストファイルだけ。Core・Testing・`StateCheckTCA` のソース、`Package.swift`、`.github/workflows/*`、既存テストは無変更。新規 Swift は 511 行で §5.1 の 2a 見積もり（400–530 行）に収まる。

## コミット前に必要な修正

必須なし。任意で軽微 1（`:141` の「両版」の言い換え）を直せば、記録の曖昧さが消える。軽微 2・3 は将来の再利用時の注意であり、現行の通りでもよい。

## Codex の対応

1. カード §5.2 に、T03 の具体再生を TCA 1.26.0・1.26.2 の各セルで実 Store 経路のみ実行したと明記した。 [カード §5.2](PR-TCA2.md#52-実装時の記録欄)
2. T10 の縮小候補を、外部入力列 `[.submit(1)]` と内部到達 `.receipt(2)` の両方で絞った。到達列全体、依存呼び出し、観測列の検査も引き続き行う。 [StoreCoreIntegrationTests.swift](../../../Tests/StateCheckTCATests/StoreCoreIntegrationTests.swift#L75)
3. `StoreInputFixture.Run` は観測を `trials.last` に記録するため逐次試行専用と注記し、カード §5.2 の 2b への申し送りにも記載した。 [StoreInputFixture.swift](../../../Tests/StateCheckTCATests/StoreInputFixture.swift#L103)・[カード §5.2](PR-TCA2.md#52-実装時の記録欄)

X69 の `verify.sh` の `test` 段階で TCA 1.26.0・1.26.2 の全テストを再実行した。各版とも 593 ケースが合格し、警告は 0 件。X69 と同じく、カード指定の Core 依存グラフ検査 1 件を除外し、既存の skip 5 件と既知 issue 6 件があった。別実行の `SendCancellationTests` も各版 7 ケースが合格した。

## G72 再確認

- レビュア　Pi / GLM（2026-12-07）。X71 の対応に対する静的再確認のみ（ビルド・テストは実行していない）。行番号は現行の作業ツリーの `nl -ba` のもの。

1. **軽微 1（§5.2 の「両版」の曖昧さ）— 解消。** `PR-TCA2.md:141` は「T03 の具体再生は TCA 1.26.0・1.26.2 の各セルで実 Store 経路のみ実行した」と明記され、Plain 側の読み替えの余地がなくなった。記載の期待値（`.systemError`／`NonExternalActionError` など）と実際の検査（`StoreInputTests.swift:57–89`、X69 の実測）も一致している。
2. **軽微 2（T10 の縮小候補の同定）— 解消。T10 の検査は弱まっていない。** `StoreCoreIntegrationTests.swift:77–79` の採用条件は `inputs == [.submit(1)] && arrivals.contains(.receipt(2))` になり、外部入力列と内部到達の両方で同定する。その直後の `:80–82` で到達列全体（`arrivals == [.submit(1), .receipt(2)]`）、依存呼び出し（`requests == [1]`）、観測列を引き続き検査し、`:76` の最初の試行（`checkOriginalTrial` :90–97）の検査もそのまま残る。フィルタの追加で既存のいずれの検査も緩められていない。
3. **軽微 3（観測記録の `trials.last` 依存）— 解消。** `StoreInputFixture.swift:103–104` に逐次試行専用である旨のコメントが追加され、カード §5.2 の 2b への申し送り（`PR-TCA2.md:157`）にも同一の注意が記載された。fixture 本体の実装（:106–122）は無変更で、現行の逐次の使い方に影響はない。

新規の問題は見つからなかった。所有範囲も `git status` で再確認したところ、X70 時点と同じく `M docs/phase2/cards/PR-TCA2.md` と新規 3 テストファイルにレビュー文書を加えたものだけで、他の変更は入っていない。軽微 1〜3 はすべて解消し、コミット前の必須修正は 1 件もない。
