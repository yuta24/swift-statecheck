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

## A と B の食い違い（最優先の未解決事項）

- A は `@TaskLocal` を使って待機を Effect ごとに特定できた。B は「TCA では Effect の Task を Core が作るので、外から TaskLocal を仕込む入口がない」として、数え上げの近似にとどめた。
- **仮説（未検証）:** 非構造化 `Task {}` は、作成した文脈の TaskLocal を引き継ぐ。`store.send` の呼び出しを TaskLocal の `withValue` で包めば、その Action から起動した Effect の Task に値が伝わる可能性がある。Effect の中から送られた Action も、親 Effect の値を引き継ぐ。ただし Effect ごとに異なる ID を付けられるかは別問題で、reducer は Effect を返すだけで Task を作るのは Core のため。
- これが成立すれば、TCA でも A と同じ厳密な境界判定ができる。成立しなければ、TCA アダプターの境界は近似にとどまる。その場合は限界（1 Effect 内の並行待機）をドキュメントに書き、検出できる場合は `.notQuiescent` にする方針になる。**Phase 1 に入る前に、小さなスパイクで決着させる。**

## 未検証事項

- 上の TaskLocal 伝播の仮説。
- `Reducer._reduce(into:action:)`（public だがアンダースコア付き）に依存したラップが、TCA の将来のバージョンでも使えるか（B §4.2）。
- package traits を Xcode プロジェクトから利用する場合の挙動と、Linux での挙動（C）。
- Premise / SwiftQC の実装の中身（D）。
- 性能のベースライン（1 ステップあたりのコスト、境界待ちのコスト）。

## 設計判断（Phase 1 に持ち込むもの）

| 項目 | 判断 | 根拠 |
| --- | --- | --- |
| 観測境界の定義 | CONCEPT §9 の暫定定義を採用する。「resume 済み・未消費」を走行中として数えることを契約に加える | A、B |
| 境界の結果 | 少なくとも `quiescent` / `blockedOnControlled` / `notQuiescent(timedOut 等)` の 3 値。予算切れを「違反なし」に丸めない | A、B |
| キャンセル | ランタイム／アダプターを経由させて明示的に記録する | A、B |
| 時間 | ランタイムに登録する仮想 Clock を用意する（TestClock をそのまま使わない） | A、B |
| TCA アダプター | Store ベース。TestStore は回帰テストの生成先 | B |
| TCA の分離 | 別パッケージを第一候補とする（traits も可） | C |
| 生成・縮小 | 選択列ベースで自前実装する | D |
| 最低 OS | Task 照合を使うなら macOS 15 以上。macOS 14 を対象にする場合は代替手段が必要 | A |
| ツールチェーン | Swift 6.4.2（Xcode 27.2）で検証済み | 環境 |

## 次のステップ（提案）

1. **TaskLocal 伝播スパイク（小）:** `Spikes/TCAAdapter` で、`store.send` を `withValue` で包んだときに Effect の Task と制御 Dependency から値が見えるかを確かめる。A と B の食い違いを決着させる。
2. **First vertical slice（CONCEPT §11）:** A のランタイムを土台に、選択列の記録・再生と縮小を最小限で実装する。stale response のバグを「自動検出 → 縮小 → 具体的トレースでの再生」まで通す。
3. CONCEPT.md の §9・§16 に、Phase 0 の結果（resume ハンドシェイク、キャンセルの記録、仮想 Clock の登録、最低 OS）を反映する。
4. リポジトリ直下に `.gitignore` を追加する（`.build/`、`.swiftpm/`、スパイクの一時ログ）。
