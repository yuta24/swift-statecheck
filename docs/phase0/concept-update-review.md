# Phase 0 — CONCEPT.md への反映のレビュー（Task H）

レビュー: Claude Opus 5.5
対象: 未コミットの `CONCEPT.md` と `docs/phase0/SUMMARY.md` の差分（`git diff`）
根拠: `docs/phase0/` の SUMMARY.md、quiescence.md、tca.md、tca-tasklocal.md、package-traits.md、pbt-survey.md、vertical-slice.md、vertical-slice-review.md
方針: ファイルは編集していない。行番号は、レビュー時点の作業ツリーのもの。

## 総評

反映はおおむね正確で、数値（14→4 手、83 回、200 seed 中 21 seed、5 回中 2 回のフレーク）、API 名（`beginResume` / `endResume`、`_EffectPublisher`、`withIssueReporters`、`useMainSerialExecutor`）、traits の実験結果は、どれもレポートと一致している。§9 の「resume 済み・未消費」の区間や、キャンセルの記録、仮想 Clock の登録など、スパイクをまたいだ発見も漏れなく入っている。

ただし、次の 3 点は直したほうがよい。

1. **§9 の子タスクの扱いが、レポートより強く書かれている。** 子タスクを検出できるのは、子が制御待機を試みた時点だけである。親が先に停止すると、境界が誤って成立しうる。§12 の新しい受け入れ基準もこの穴を前提にしていない。
2. **§10 の「Effect ごとの ID」と「汎用ラッパー」の対比が不正確。** 実行の意味を変えたのは、Effect ごとの ID を付けるのに使った `_EffectPublisher` のラップそのものだった。
3. **§16 の「決まったこと」に、まだ決まっていない内容が含まれている。** 範囲外の選択値の扱いは §8 で「丸めるか棄却する」と書かれている。正規化は vertical slice では実装されていない。

抜けで最も大きいのは、OS 要件の iOS 18（TCA の主な対象は iOS）と、tca.md の `send` の意味（境界の待ち方を `TestSystem` に足す提案）の 2 点。

## 事実の誤り・過大な主張

### 1. 子タスクを常に検出できるように読める（§9）

- CONCEPT.md §9 L268:「`async let` / `TaskGroup` の子タスクがTaskLocalを引き継いで待機した場合は、誤って親を停止中と数えず、検出して `.notQuiescent` にする」。見出しは「実装の契約（Phase 0で確認済み）」（L263）。
- 根拠: quiescence.md L75「子 Task を検出できるのは、子が制御 Dependency または仮想 Clock の待機を試みた時点。親が先に制御下で停止し、子がまだ計測点に達していない場合、その子の存在は把握できない」。tca-tasklocal.md L86 も同じ。`runtime.spawn` / `join` は未実装（quiescence.md L70）。
- 問題: 例えば `async let a = dep1(); let b = await dep2()` の形で、子が `dep1` に着く前に親が `dep2` で停止すると、境界が誤って成立しうる。「確認済み」の見出しの下では、どの場合でも安全だと読める。
- 修正案: L268 に「子が制御待機を試みた時点で検出する。子がまだ計測点に達していない間は検出できないので、状態に影響する子タスクは起動時から追跡するか、対象を逐次実行の Effect に限る」と制約を書き足す。

### 2. `_EffectPublisher` による ID 付与と「汎用ラッパー」を対比しているが、同じ仕組みである（§10）

- CONCEPT.md §10 L295:「公開の `_EffectPublisher` を使えば、reducerが返すEffectごとに別のIDを渡せる。一方、任意のEffectを包む汎用ラッパーは、元の実行の意味…を変えてしまう」。
- 根拠: tca-tasklocal.md L59–65。Effect ごとの ID は、`_EffectPublisher` の購読を `withValue` で包む 2 方式（Publisher と `AsyncStream` 中継）で付けた。キャンセル後に `StoreTask.finish()` が本体の終了より先に返ったのは、**この両方式**である。Action の順序が変わったのは `AsyncStream` 中継だけ。L92 は「汎用 Publisher 変換による Store のキャンセル意味の変化を避ける」ために、Effect の生成時に本体を計測する API を検討するよう勧めている。
- 問題: 「ID は付けられる（問題なし）。汎用ラッパーは別物で、問題がある」と読める。実際には、ID を付ける方法そのものに副作用がある。SUMMARY.md L71–72 も同じ書き方なので、そこから引き継いだとみられる（推測）。
- 修正案: 「`_EffectPublisher` の購読をTaskLocalで包めばEffectごとにIDを渡せるが、この包み方自体がキャンセル後の `StoreTask.finish()` の順序を変える（`AsyncStream` で中継するとActionの順序も変わる）」と一つの文にまとめる。

### 3. 「範囲外の選択値」を決定事項にしているが、§8 と vertical slice の実態に合わない（§16、§8）

- CONCEPT.md §16 L424:「範囲外の選択値 | 有効範囲の端に丸め、記録時に正規化する」を「Phase 0 で決まったこと」に入れている。§8 L185 も「丸めた値は記録時に保存して、選択列を正規化する」と書いている。
- 根拠: vertical slice が記録しているのは丸める前の生の値で、正規化はしていない（vertical-slice-review.md L60）。正規化はレビューの提案である（同 L133）。範囲外の扱いは SUMMARY.md の設計判断の表（L94–108）にない。さらに、CONCEPT.md §8 L188 自身が「その状態で選べない操作は丸めるか棄却する」と、まだ選択肢を残している。
- 修正案: §16 では「丸める（vertical slice で採用）。正規化と、選べない操作を棄却するかどうかは Phase 1 で決める」とし、未決定の「選択列の詳細な表現」（L431）に正規化を移す。

### 4. 0.02 秒は縮小だけの時間ではない（§8）

- CONCEPT.md §8 L187:「14手から4手に縮んだ（seed 42、縮小候補83回、0.02秒）」。
- 根拠: vertical-slice.md L20「バグ版の探索と縮小が計 90 試行で 0.02 秒」。プロセスの起動と JSON 出力も含む。
- 修正案: 「探索7試行と縮小83回を合わせて0.02秒」と書く（SUMMARY.md L79 も同じ書き方なので、合わせて直す）。

### 5. 局所最小の原因は推測だが、断定している（§8）

- CONCEPT.md §8 L188:「選択肢の意味を状態に依存させない。…保留リクエストを添字で選ぶと、削除後に別のIDを指してしまう」。原因と対策をそのまま書いている。
- 根拠: vertical-slice-review.md L134「この形の方が縮小が安定する（推測。軽微 2 の局所最小の原因）」。SUMMARY.md L82 も「推測されている」と書いている。添字がずれること自体は事実（vertical-slice.md L83）。
- 修正案: 箇条書きの前に「原因は、選択肢の意味が状態に依存することだと推測している」と一文を置く。

### 6. PBT 調査の結論が、確定した調査結果のように読める（§14、§16）

- CONCEPT.md §14 L399「採用実績が十分なものがないと分かった。そのため…自前実装する」。§16 L421 は決定事項にしている。
- 根拠: pbt-survey.md L3「Web検索とGitHub APIのメタデータのみ。ソースコードは未精読」。L23 の見出しは「推奨（暫定）」。
- 問題: 結論そのものは SUMMARY.md の設計判断（L106）と一致していて、妥当である。ただ、根拠がメタデータだけであることが読み取れない。
- 修正案: L399 に「（メタデータのみの調査。ソースは未精読）」を添える。

### 7. traits の検証範囲（§4）

- CONCEPT.md §4 L64「traitsでもCoreのみ利用者の要件は満たせる」。未検証として挙げているのは Xcode と Linux だけ。
- 根拠: package-traits.md L181「リモート URL（GitHub 等）での挙動は未検証。本実験はローカル `file://` URL のみ」。依存先もダミーの `Heavy` である（L30）。
- 修正案: 未検証の項目に「リモートURL（実験はローカルの `file://` とダミー依存のみ）」を加える。

## 抜け

### 1. iOS 18 の要件（§9、§16）

- CONCEPT.md §9 L267 と §16 L430 には「macOS 15以上」としか書いていない。
- 根拠: tca-tasklocal.md L85「Task 照合は macOS 15／iOS 18 以上を条件にしている」。macOS 14 では制御待機を `.taskIdentityUnavailable` で拒否する、つまり厳密な境界が使えない（quiescence.md L32）。この拒否の経路は実機で検証していない（L71）。
- 修正案: §9 と §16 を「macOS 15 / iOS 18 以上。それより古い OS では制御待機を拒否するので、厳密な境界は使えない」に直す。

### 2. `send` の意味と、境界を待つ能力（§5）

- CONCEPT.md §5 L88 は「この形に合う」とだけ書いている。
- 根拠: tca.md L352「形は適合する。ただし要件を 2 つ足すべき」。L360–362: TCA の `Store.send` は Effect の完了を待たないので、`send` の戻り値に境界の結果を含めるか、`settle()` をプロトコルに足すべき。L356–359: State の前提条件として `@ObservableState`、`Equatable`、`Sendable` を文書化する。
- 修正案: §5 の Phase 0 結果に「`TestSystem` に境界の結果を返す手段（`send` の戻り値または `settle()`）を足す必要がある」を加える。

### 3. 入力・キャンセル・境界判定・スナップショットの直列化（§5 Adapter contract、§9）

- 根拠: quiescence.md L22（外部キャンセルが判定中や判定後に起きると、スナップショットまでの安定性に入力の直列化が要る）、L81。tca-tasklocal.md L94（キャンセル入力、応答入力、境界判定、スナップショットを同じ actor で直列化する。再開の予約とキャンセル要求は continuation を動かす前に記録する）。
- 修正案: §5 の Adapter contract に「入力の適用から境界判定、スナップショットの取得までを同じ actor で直列化する」を加える。

### 4. 制御外の待機を拒否したときの、アプリへの影響（§9）

- 根拠: vertical-slice-review.md L84–87, L147。所有者が不明な待機を拒否すると、アプリに例外を投げる。アプリはこれを依存の失敗として処理するので、状態が「失敗を受け取った後」に進む。
- 修正案: §9 の契約に「待機を拒否するときにアプリへ何を返すか（例外か、永久に停止させるか）を Phase 1 で明文化する」を加える。

### 5. 同時に解除される待機の順序（§9 Runtime requirements）

- 根拠: vertical-slice-review.md L118, L147（同じ仮想時刻に解除された sleep の順序は、メインアクターの FIFO 頼みで、言語仕様の保証はない）。quiescence.md L77（同じ仮想時刻で再開した複数 Task の実行順は、決定性を保証しない）。
- 修正案: §9 の Runtime requirements（L249）に「同じ時刻に解除する待機は、ランタイムが 1 つずつ解除して境界を待つ」を検討事項として加える。

### 6. TCA で未検証の範囲（§10、§16）

- 根拠: tca.md L238–243, L296（long-living な Effect、つまり `AsyncStream` の購読やタイマーは、終了マーカーが来ないので境界に到達しない。`Scope` / `ifLet` / `forEach` の入れ子と `CancelID` の衝突は未検証）。tca-tasklocal.md L73（`StoreTask.cancel()` による購読解除では、本体の終了が見えないので `.notQuiescent(.subscriptionCancelled)`）、L66（スコープの外の Publisher が完了すると、ID が伝わらない）。SUMMARY.md L89（協力的な Effect が実プロジェクトのどれだけをカバーするか）。
- 修正案: §10 の Phase 0 結果に「未検証: long-living な Effect、入れ子の Feature、実プロジェクトでのカバー率」の一行を加える。これらは Phase 2 の見積もりに直接効く。

### 7. 選択列のメタデータと、再生失敗の理由コード（§8）

- 根拠: vertical-slice.md L93（生成器と PRNG の版、範囲外ポリシーを選択列のメタデータに入れ、具体トレースのスキーマとは別に版管理する）、L95（再生失敗の理由にも、機械判定できるコードを設ける）。vertical-slice-review.md L44（`invalidTrace` にコードを付ける）。
- 修正案: L213–218 の箇条書きに、この 2 点を加える。

### 8. 性能のベースラインを測っていない（§12）

- CONCEPT.md §12 L373「性能目標はPoCでベースラインを測定してから決定する」が、そのまま残っている。
- 根拠: SUMMARY.md L92（性能のベースラインは未検証）。vertical-slice.md L77（性能上限は未測定）。
- 修正案: 「Phase 0 では測定していない。Phase 1 で測る」に書き換え、§16 の未決定にも加える。

## 不整合

### 1. §9 の定義と契約が食い違う（子タスク）

- 定義（L261）では、「in-flight Effect（およびその子タスク）」が制御下の待機点で停止中なら境界になる。契約（L268）では、子タスクの制御待機は拒否して `.notQuiescent` にする。今のスコープでは、子が制御待機で停止している状態は境界にならない。
- 修正案: 定義の後に「Phase 1 のスコープでは、子タスクの制御待機は扱わず `notQuiescent` とする（子ごとの登録と join の計測は将来の拡張）」と注記する。

### 2. §12 の決定性の受け入れ基準と、§9 の「未解決」

- §12 L356「同じseed・同じ制御環境 → 同じ探索列と判定を再現」は無条件で書かれている。一方、§9 L275 は、観測予算が実時間なので判定が実時間に依存しうると認めている。vertical-slice-review.md L68 も、§12 の基準は厳密には成り立たないと指摘している。
- 修正案: §12 の行に「実時間の予算切れによる `notQuiescent` を除く」と条件を書き足す。

### 3. §6 の 3 値と Illustrative API

- L136 は評価結果を `notApplicable` / `satisfied` / `violated` の 3 値にすると決めた。しかし同じ節の Illustrative API（L120–123）の `Contract` は `Bool` を返し、対象外を `return true`（＝成立）で表している。
- 修正案: 例の `Contract` を 3 値を返す形に書き換えるか、「例は簡略化している」と注記する。

### 4. §6 のイベント情報は Phase 3 のランタイムが前提で、MVP の範囲と合わない

- §6 L111 は「MVP は Invariant と Transition contract に限定する」と書き、続けて Transition contract にランタイムのイベント情報（完了したリクエストの ID、保留の集合）を渡すとしている。しかし保留リクエストを持つのは StateCheckSimulation（§4）で、Phase 3 の範囲である（§11）。
- 修正案: 「Simulation Runtime を使う場合は、Transition contract にイベント情報も渡す（Phase 3）」と、適用範囲を書く。

### 5. §12 の新しい行に Phase の表示がない

- 既存の行は、非同期に関するものに「（Phase 3）」を付けている（L363–364）。新しく足した L368（1 つの Effect の複数待機）と L370（保存トレースの入力照合）は Simulation の機能だが、Phase の表示がない。
- 修正案: L368 と L370 に「（Phase 3）」を付ける。L368 の「正しい境界を返す」は、子ごとの登録が未実装なので（quiescence.md L70）、当面は `notQuiescent` だけを期待値にする。

### 6. 古い記述が残っている

- §5 L84「…`Sendable` を要求するかどうかは…PoCで判断する」。直後の L89 は「未決定（§16）」と書いている。PoC は終わったので、「Phase 1で判断する」に直す。tca.md L363–364 は「探索器がスナップショットを別タスクへ渡すなら、要求したほうが安全」と勧めているので、その傾きも添えるとよい。
- §10 L281「最初にTestStoreとStoreの公開APIを調査し、以下をPoCで比較する」。比較は済んでいる。「（Phase 0 で実施。結果は下記）」を添える。
- SUMMARY.md L98「CONCEPT §9 の暫定定義を採用する」。CONCEPT.md からは「暫定」が消え、定義に「resume 済み・未消費」が加わった。SUMMARY 側の表現は、§9 の現在の定義を指すように直す。

### 7. 参照先の節が違う（§5）

- §5 L98「経路によって観測結果が違うことを Phase 0 で確認した（§9）」。経路ごとの違い（`.cancelled` / `.completed` / マーカー）を書いているのは §10 L297 で、§9 L269 は Plain Swift のキャンセル競合のほうである。
- 修正案: 参照を「§9、§10」にする。

### 8. §10 の失敗の収集が、Store ベースの判断と噛み合っていない

- §10 L293 で、探索には TestStore を使わないと決めている。それなのに、L298 では「`withIssueReporters` でTestStoreのissueを収集できる」と書いている。探索中に収集したいのは、TCA や依存が出す issue 全般のはずである（推測）。
- 修正案: 「`withIssueReporters` で探索中の issue を収集できる（PoC では TestStore の issue で確認）」と、目的と検証範囲を分けて書く。

## 読みやすさ

1. **§6 L111 の挿入位置。** 「MVPはInvariantとTransition contractに限定する」と「完全な参照モデルは必須にしない」の間に、イベント情報の長い文が入り、段落の流れが切れている。別の段落に分けるとよい。また「（Phase 0 のレビュー指摘）」がどのレビューか分からないので、vertical-slice-review.md へのリンクにする。
2. **§9 の契約の箇条書きの書き方がそろっていない。** L265–272 は太字のラベルで始まるが、最後の L273 だけラベルがない。「**既存手法**:」などのラベルを付ける。Plain Swift と TCA の結果が一つの箇条書きに混ざっている（例: L270 の `TestClock` は TCA 版の話）ので、どちらの結果かを括弧で添えると読みやすい。
3. **§11 の Phase 0 と First vertical slice。** 完了した節に「当初の計画」の全文が残り、節が長くなっている。当初の計画は SUMMARY.md に任せて削るか、`<details>` で畳むとよい。
4. **英字と和文の間の空白がそろっていない。** 既存の本文は「Phase 0で」「PoCで」のように空白を入れないが、追記には「Phase 0 結果」「Phase 0 で確認した」と空白を入れた箇所と入れない箇所（L257「Phase 0で検証し」）が混ざっている。どちらかに統一する。
5. **§8 の Machine-readable result の例。** L213–218 で `shrunkStepCount` などのフィールドを足すと決めたのに、直前の JSON の例（L196–209）には `originalStepCount` しかない。例にも `shrunkStepCount` を足すと、本文と例が合う。
