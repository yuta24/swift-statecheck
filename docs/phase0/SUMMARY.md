# Phase 0 — まとめ

日付: 2026-12-04
対象: CONCEPT.md §11 Phase 0（技術スパイク）
統合・レビュー: Claude（オーケストレーター）

各スパイクの詳細はレポートを参照。ここでは結論・検証状況・各スパイクをまたぐ発見・次の判断事項だけを書く。

| スパイク | 担当 | レポート | コード | 検証 |
| --- | --- | --- | --- | --- |
| A. 観測境界 + A/B 完了順序（Plain Swift） | Codex (gpt-6.2-sol) | [quiescence.md](quiescence.md) | `Spikes/Quiescence/` | Claude が再実行して 13 テストすべて合格を確認 |
| B. TCA 公開 API と Effect 追跡 | Pi (DeepSeek V4.1 Flash) | [tca.md](tca.md) | `Spikes/TCAAdapter/` | Claude が再実行して 31 テストすべて合格を確認（known issue 1 件は意図したもの） |
| C. package traits による依存解決の省略 | Pi (GLM-5.3 Flash) | [package-traits.md](package-traits.md) | `Spikes/PackageTraits/` | 決め手の実験（F6/F7）を Claude がクリーンなコピーで再現 |
| D. PBT ライブラリ調査 | Claude | [pbt-survey.md](pbt-survey.md) | — | Web とメタデータのみ。ソースは未精読 |
| E. TCA での TaskLocal による Effect 特定 | Codex (gpt-6.2-sol) | [tca-tasklocal.md](tca-tasklocal.md) | `Spikes/TCAAdapter/.../TaskLocal/` | Claude が並列実行で 10 回連続、43 テストすべて合格を確認 |
| F. First vertical slice | Codex (gpt-6.2-sol) | [vertical-slice.md](vertical-slice.md) | `Spikes/VerticalSlice/` | Claude が再実行して 11 テストすべて合格を確認。Claude Opus 5.5 が独立レビュー（[vertical-slice-review.md](vertical-slice-review.md)） |

## 環境

- **Xcode 27.2 付属の Swift 6.4.2（`xcrun swift`）を使う。** PATH 上の swiftly Swift 6.3.3 は、TCA の依存（xctest-dynamic-overlay）のマニフェストをコンパイルする段階でクラッシュする。
- TCA 1.26.2、tools-version 6.2、macOS 14 以上。
- サンドボックス内で SwiftPM を動かすと `--disable-sandbox` が必要になる（入れ子の sandbox_apply が拒否されるため）。

## 結論（CONCEPT.md Phase 0 の問いへの回答）

### 1. 観測境界（quiescence）は実装できるか — **条件付きで可能**

- Plain Swift では可能（A）。条件は、Effect の起動・終了と、待機点での停止・再開をすべてランタイムが計測できること。`Task.yield` やポーリングは同期に使っていない。
  - Effect の識別は `@TaskLocal` で伝えられ、Dependency のシグネチャに `EffectID` を入れずに済む。
  - `async let` / `TaskGroup` の子タスクによる待機は誤判定せず、検出して `.notQuiescent` を返す。
  - Task の同一性の照合に `UnsafeCurrentTask` の比較を使うため、macOS 15 以上が必要。
- TCA の公開 API でも近似はできる（B）。開始は reducer のラップで同期的に登録し、終了は `Effect.concatenate` で後ろに付けたマーカーで検出する。
  - ただし境界判定は「待機数 ≥ in-flight 数」という数え上げの近似で、待機をどの Effect のものか特定できていない。1 つの Effect が 2 つの待機を持つと、誤って境界と判定しうる。
  - quiescent の再確認に `Task.yield()` を 1 回使っている（ヒューリスティックだと明記されている）。

### 2. 制御可能な Dependency で A/B の完了順序を再現できるか — **できる**

- A: stale response のバグ版は B→A の順でだけ違反になる。修正版はクエリ照合でもキャンセルでも両方の順序で違反しない。同じ選択列を 4,000 回再実行して、トレースと判定がすべて一致した。
- B: TCA の検索 Feature でも、完了順序を B→A にするとバグ版の違反を検出できた。

### 3. Plain Swift と TCA を同じ観測・操作契約で接続できるか — **形は合う。境界の精度に差がある**

- TCA アダプターは **Store ベースを推奨**（B）。状態を同期で読めて、`send` が reducer を同期実行するため。
- `TestStore` は Effect の Action をバッファし、`.off` でも明示アサーションの不一致を報告する。そのため探索には使わず、縮小済み反例から回帰テストを生成する先として残す。
- `snapshot()` には実質 `@ObservableState` が必要（B §4.1）。

### 4. Core だけを使う利用者が TCA を解決せずに済むか — **どちらの方式でも可能**

- package traits で依存を条件付けると、trait 無効の利用者は TCA を fetch しない。`Package.resolved` にも載らず、ビルドもされない（C。Swift 6.4.2 で再現済み）。
- 推奨は **別パッケージを第一候補とし、traits を有力な代替とする**（C）。traits を使う場合は、Xcode プロジェクトから利用するケースを別途確認する必要がある（未検証）。

### 5. PBT ライブラリを再利用できるか — **生成・縮小エンジンは自前で実装する**

- Swift 6 と Swift Testing に対応した候補は、どれも採用実績が乏しい。選択列ベースの縮小と方式が一致するのは Premise だけ（D）。

## スパイクをまたぐ発見

1. **「resume 済み・未消費」の状態を必ず扱う。** A と B はそれぞれ独立に、continuation の resume から再開したタスクが結果を処理するまでの間に境界が誤って成立する競合に行き着いた。対策も同じで、resume の前に「走行中」へ戻す（A）か、`beginResume` / `endResume` のハンドシェイクを入れる（B）。この区間は Simulation Runtime の契約として必須にする。
2. **キャンセルは経路ごとに観測結果が違う。**
   - A: Store の外からの `Task.cancel()` と、`onCancel` が actor に届くまでの間に境界が誤って成立していた。ランタイムを経由するキャンセルで修正済み。
   - B: `StoreTask.cancel()` は `.cancelled`、`.cancellable` + `cancel(id:)` は `.completed`、Store の破棄はマーカーの実行として観測される。
   - 共通の結論: キャンセルは `Task.isCancelled` から推測せず、アダプター／ランタイムが明示的に記録する。
3. **時間も制御下の待機点として登録しなければならない。** TCA の `TestClock` の待機はトラッカーに見えないので、`.timedOut` になる（B §4.5）。A の仮想 Clock のように、ランタイムに登録する Clock が要る。
4. **探索中の失敗は収集できる。** `withIssueReporters` で `TestStore` の issue を収集できた（B）。ただし IssueReporting は宣言していない推移的依存として import されている。本実装では明示的に依存を宣言する。

## A と B の食い違い → 追加スパイク E で決着

- A は `@TaskLocal` を使って待機を Effect ごとに特定できた。B は「TCA では Effect の Task を Core が作るので、外から TaskLocal を仕込む入口がない」として、数え上げの近似にとどめた。
- 追加スパイク E（Codex、[tca-tasklocal.md](tca-tasklocal.md)、`Spikes/TCAAdapter/.../TaskLocal/`）で検証した。Claude が再実行し、並列実行で 10 回連続、43 テストすべて合格を確認した。
  - **伝播は成立した。** `store.send` を `withValue` で包むと、その値は起動した Effect に伝わる。Effect が送った Action から起動した Effect や、`.merge` などの合成でも伝わる。
  - **Effect ごとの ID も付けられたが、その包み方に副作用がある。** 公開の `_EffectPublisher`（アンダースコア付き）の購読を TaskLocal で包むと、reducer が返す Effect ごとに別の ID を渡せた。しかし、この包み方自体が元の実行の意味を変える。キャンセル後に `StoreTask.finish()` が Effect 本体の終了より先に返り、`AsyncStream` で中継すると Action の相対順序も変わった。
  - 対象を追跡できる Effect に絞った新しい境界判定は、旧判定（数え上げ）が誤って `blockedOnControlled` を返すケースで、正しく `.notQuiescent` を返した。
- **結論:** TCA で厳密な境界判定が成り立つのは、「協力的な Effect」に限られる。協力的な Effect とは、開始・終了を追跡でき、本体の Task から制御 Dependency を直接呼ぶものを指す。それ以外は、所有者が不明な待機、同じ Effect からの複数の待機、制御外の子 Task を検出した時点で `.notQuiescent` とし、誤って `quiescent` を返さない。
- **追加の発見:** TCA の `useMainSerialExecutor` はプロセス全体に作用する。そのため、Swift Testing の並列実行中に、StateCheck が試行ごとに切り替えることはできない。最初の E のテストはこれを切り替えたせいで、並列実行時に既存テストを 5 回中 2 回失敗させていた。現在は、既定ではスキップし、環境変数で指定したときだけ単独で実行する形になっている。アダプターはホスト側の executor 設定をそのまま使い、観測境界は計測だけで判定する。

## First vertical slice（F）と独立レビュー（G）

- **差別化の仮説は、最小構成で成り立った。** seed 42 では 7 試行目で stale response を検出した。縮小で 14 手から 4 手（クエリ A → クエリ B → B の応答 → A の応答）になり、縮小の候補は 83 回で、探索 7 試行と合わせて 0.02 秒だった。seed も選択列も持たない JSON トレースから、同じ仕様 ID の違反を再生できた。修正版は同じ予算の 100 試行で違反しなかった。
- **独立レビュー（Claude Opus 5.5）:** 重大な問題はなかった。主張はすべて再現し、同じ seed なら出力 JSON のバイト列まで一致した。並列実行で 10 回連続、Thread Sanitizer で 3 回連続、全件合格した。Phase 1 の設計に影響する指摘【中】は次の 3 点。
  1. 具体トレースを再生するとき、リクエストの入力と応答の整合を検証していない。完了イベントに発行時の入力（またはダイジェスト）を記録し、照合する。
  2. 縮小は seed によっては局所最小で止まる。200 seed のうち 21 seed は、予算を増やしても 5〜8 手で止まった。原因は、選択肢の意味が状態に依存すること（操作の種類の添字、保留リクエストの添字）だと推測されている。操作の種類は状態によらない固定の列挙にし、縮小に入れ替え操作を加え、複数 seed での縮小品質を回帰の指標にする。
  3. 観測予算が実時間なので、判定が実時間に依存しうる。
- そのほかの提言: Transition contract にランタイムのイベント情報（完了したリクエストの ID、保留の集合）を渡し、実装と同じ前提に依存しない独立したオラクルを書けるようにする。結果スキーマで `notQuiescent` の理由コードを固定する。探索の coverage と縮小の coverage を分ける。

## 未検証事項

- `Reducer._reduce(into:action:)` と `_EffectPublisher`（どちらも public だがアンダースコア付き）に依存したラップが、TCA の将来のバージョンでも使えるか（B §4.2、E）。
- 「協力的な Effect」に限定した厳密な境界が、実際の TCA プロジェクトの Effect のうちどれだけをカバーできるか。
- package traits を Xcode プロジェクトから利用する場合の挙動と、Linux での挙動（C）。
- Premise / SwiftQC の実装の中身（D）。
- 性能のベースライン（1 ステップあたりのコスト、境界待ちのコスト）。

## 設計判断（Phase 1 に持ち込むもの）

| 項目 | 判断 | 根拠 |
| --- | --- | --- |
| 観測境界の定義 | CONCEPT §9 の定義と契約（「resume 済み・未消費」を走行中として数えることを含む）を採用する | A、B |
| 境界の結果 | 少なくとも `quiescent` / `blockedOnControlled` / `notQuiescent(timedOut 等)` の 3 値。予算切れを「違反なし」に丸めない | A、B |
| キャンセル | ランタイム／アダプターを経由させて明示的に記録する | A、B |
| 時間 | ランタイムに登録する仮想 Clock を用意する（TestClock をそのまま使わない） | A、B |
| TCA アダプター | Store ベース。TestStore は回帰テストの生成先 | B |
| TCA の境界の厳密さ | 協力的な Effect だけを厳密に判定する。それ以外は誤判定を検出して `.notQuiescent` にする | E |
| executor 設定 | `useMainSerialExecutor` を試行ごとに切り替えない（プロセス全体に作用するため） | E |
| TCA の分離 | 別パッケージを第一候補とする（traits も可） | C |
| 生成・縮小 | 選択列ベースで自前実装する | D |
| 最低 OS | Task 照合を使うなら macOS 15 以上。macOS 14 を対象にする場合は代替手段が必要 | A |
| ツールチェーン | Swift 6.4.2（Xcode 27.2）で検証済み | 環境 |

## 次のステップ（提案）

1. ~~TaskLocal 伝播スパイク~~ → 完了（上記 E）。
2. ~~First vertical slice~~ → 完了（上記 F と G）。G の【中】の 3 点を、Phase 1（Core MVP）の設計に反映する。
3. ~~CONCEPT.md に Phase 0 の結果を反映する~~ → 完了（§4, §5, §6, §8, §9, §10, §11, §12, §14, §16）。
4. リポジトリ直下に `.gitignore` を追加する（`.build/`、`.swiftpm/`、スパイクの一時ログ）。
