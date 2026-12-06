# Phase 2 設計書のレビュー（D31）

- 対象: `docs/phase2/DESIGN.md`（新規・未コミット、全 171 行）。実装は未着手。
- 方法: `CONCEPT.md` §10・§11 Phase 2・§12・§16、`docs/phase1/DESIGN.md` §2.1・§3.1・§10・§10.1・§11.1、`docs/phase1/connection-probes.md` の PR-P2 と申し送り、`docs/phase1/U2-review.md`、`docs/phase1/PR-P2-review.md`、`docs/phase0/tca.md`、`tca-tasklocal.md`、`package-traits.md`、`Spikes/Phase2StoreProbe/`、Core の実装（`TrialRunner.swift`、`TestSystem.swift`、`Exploration.swift`、`Results.swift`、`OutputPolicy.swift`、`InvalidTraceReason.swift`）を読んで照合した。ビルド・テストは実行していない（カードの指示どおり）。
- 制約: この環境に TCA のチェックアウトが無い（`Spikes/Phase2StoreProbe/.build/checkouts` は無く、`find` でも `swift-composable-architecture` が見つからない）。したがって TCA のソース（`Reduce` の公開・非推奨、`Effect.run` のシグネチャ、`Store` の deinit 時の issue）は**再確認していない**。以下の TCA に関する判断は Phase 0・PR-P2 の記録に基づく。推測はその都度「推測」と書く。

## 総評

Phase 1 §11.1 の 7 項目と CONCEPT §11 Phase 2 の 4 項目は、すべて §1.1 の受け入れ基準行・§5 のテスト・§6 の PR のどれかに割り当てられている。§4 の対応表、I3・I4・順序・ID キャンセルの記述は Phase 0/PR-P2 の実測と一致し、marker と待機件数による近似を捨てた判断も記録どおりで正しい。Phase 1 の Core API を変えずに接続できることも、理由コードが公開 init 付きの文字列型である点（`Sources/StateCheckCore/System/TestSystem.swift:157-159`）から確かめられた。

一方で、**§1 と §3.1 が「既存の TCA Feature をそのまま検査する」と読めるのに、実際には reducer の遷移を `reduce:` クロージャへ移す必要がある**点が、利用者判断にも受け入れ基準にも十分に現れていない。ここが最大の論点なので重大に置いた。次に、§3.3 の「キャンセル後の本体は利用者の処理に入らない」が I3 と §8 自身に反する。中程度は、別リポジトリ化の根拠と CI、最初の PR の大きさ、観測不能時の実時間コストと判定の集約、隔離用 Dependency ラッパーの未定義、`@MainActor` 固定の意味、配送ゲートの意味、再生時の内部 Action を `systemError` にする扱い、TCA の runtime issue、U2.1〜U2.4 の選択肢の公平さ。

## 重大

### 1. 「既存の TCA Feature」をそのまま検査できないことが、スコープにも利用者判断にも出ていない

- 箇所: `docs/phase2/DESIGN.md:7`（「既存の TCA Feature の状態遷移を…検査する」）、`:53-55`（初期化子が `reduce: @MainActor (inout State, Action) -> StoreEffect<Action>` を受け取り、内部で公開 `Reduce` を使う）、`:55`（「既存の TCA 合成を使う場合は、対象の分岐をこの契約に移行する必要がある」）、`:21`・`:133`（受け入れ基準と PR-TCA3 は「既存 TCA プロジェクトのテストターゲットに導入できる」）。
- 根拠: 設計案のアダプターは TCA の `Store` を自前の `Reduce` で作り、その本体で利用者の `reduce` クロージャを呼ぶ。つまり**利用者の Feature の `body`（`some ReducerOf<Self>`）は試行経路では実行されず**、同じ遷移を `reduce` クロージャとして書き直すか、製品側と共有する自由関数へ切り出す必要がある。§8 のリスク表（`:160`「任意の既存 reducer を丸ごと受け取る設計ではない」）と §4 の「未対応」（`:102` の `Scope` / `ifLet` / `forEach`）はこの制約を認めているが、§1 のスコープ文と §1.1 の受け入れ基準（`:21`）は「既存プロジェクトに導入できる」と読める。CONCEPT §11 Phase 2 も「README に既存 TCA プロジェクトへの導入例を追加」と書く（`CONCEPT.md:373-378`）。既存 Feature を書き換えずに計測できるのは `_reduce` を包む案（§7.1 U2.1 の (b)）だけで、U2.1 の選択肢の文言は「アンダースコア付き API への依存」という軸で書かれており、**移行コストという軸が選択肢に現れていない**。利用者は (a) を選ぶとき「既存 Feature の遷移を全部この契約へ移す」ことを同時に選んでいることが読み取れない。
- 修正案: (1) `:7` を「既存 Feature の State / Action と遷移の実装を再利用し、遷移を `StoreEffect` を返す契約に移したうえで検査する」に直す。(2) §1.1 の `:21` の合格条件に「移行に必要な変更（`body` から契約への移設、`Scope` / `ifLet` / `forEach` / `.merge` / `.cancellable` の扱い）を README に明記し、T11 で実際に要した差分を記録する」を足す。(3) §7.1 に U2.5 を新設し、選択肢を「(a) 移行を前提に公開 API を最小にする（現案）／(b) `_reduce` を内部に隔離して既存 reducer を無改修で包める経路も用意する（公開面には出さない）／(c) 今は (a)、実プロジェクトでの移行量が T11 で過大と分かった時点で (b) を再検討する」の形で、判断待ちの PR を PR-TCA1 とする。推奨は (c) か (a) だが、判断材料として T11 の移行差分の記録を先に置く。

### 2. キャンセル後の本体の挙動が I3 と §8 に反する

- 箇所: `docs/phase2/DESIGN.md:84`（「キャンセル要求後に起動した協力的な本体は利用者の処理に入らず、終了だけを記録する」）。
- 根拠: PR-P2 の I3 は「キャンセル後に `.run` 本体が起動し、終了が記録された」を 3 回とも `start/arrival/end: 1/1/1` で観測している（`docs/phase1/connection-probes.md:76`、`docs/phase1/PR-P2-review.md` の「I3 は `1/1/1`」）。`arrival` は利用者のゲートに到達したことを意味するので、本体は**利用者の処理に入る**。§8 自身も `:161` で「起動前取消でも本体に入り終了を記録できた」と書いており、`:84` と矛盾する。TCA が止めるのは `Send` の配送だけ（`docs/phase0/tca.md:203` の `Effect.swift:192, 211` の `guard !Task.isCancelled`）で、本体の副作用（ログ、外部書き込み、依存の呼び出し）は走り得る。この一文を信じると、T08 の設計や隔離の議論が「キャンセル後は本体が動かない」前提になりかねない。
- 修正案: `:84` を「キャンセル要求後に起動した協力的な本体は起動し得る（PR-P2 I3）。アダプターの送信口とルート reducer のゲートで応答は捨て、本体の終了だけを記録する。本体の副作用は止められないため、試行専用 Dependency の遮断（§3.3 の 1）と協力契約で扱う」に直す。T08 の対照に「起動後に本体が依存を 1 回呼ぶが応答は捨てられる」を足すと、この性質が回帰になる。

## 中程度

### 3. 別リポジトリにする根拠が「Phase 1 §2.1」だけで、同一リポジトリのサブディレクトリ案が検討されていない

- 箇所: `docs/phase2/DESIGN.md:38`（置き場所）、`:140`（D2.2）、`:154`（U2.4 は README の置き場所だけ）。
- 根拠: カードの観点 3 のとおり、SwiftPM の URL 依存は**リポジトリ直下の `Package.swift`** を使うため、同一リポジトリの `swift-statecheck-tca/` のようなサブディレクトリを利用者は URL で依存できない（`package(path:)` は同一マシンのローカル開発でしか使えない）。したがって「別リポジトリ」は「別パッケージ」から自動的に導かれる帰結ではなく、**配布形態の選択**である。§2 は「traits は将来の代替」と書くが、同一リポジトリに置く第 3 の案（サブディレクトリ + ローカル path 依存）がなぜ不可かを書いていない。加えて、別リポジトリにすると次の運用が増えるが、§2・§6・§8 のどこにも計画が無い: 開発中の Core への依存方法（path 依存か、都度タグか）、Core のタグと TCA の版の組み合わせ行列（CI）、アダプター側リポジトリの CI 自体、`Package.resolved` とライセンス・README の二重管理。
- 修正案: §2 に「同一リポジトリのサブディレクトリに置くと、利用者は URL で依存できない（SwiftPM はリポジトリ直下の manifest を使う）。よって配布は別リポジトリにする。開発時は Core を `path:` 依存、CI は Core のタグ × TCA の版の最小行列、公開時に互換タグへ切り替える」の 3 文を足す。あわせて §5 に「アダプターリポジトリの CI（T02 の外部利用側 + タグ行列）」を追加する。CONCEPT §16 で別パッケージが決定済みなので U2 を増やす必要はないが、**決定の理由と運用**は設計書に残すべき。

### 4. 最初の PR が「骨組みと同期接続」に収まらず、§6 の「公開 API は次の PR で固定」とも食い違う

- 箇所: `docs/phase2/DESIGN.md:130`（PR-TCA0 = 「骨組みと同期接続」、T00–T02、規模 S）、`:135`（「最初の PR で固定するのはパッケージ境界と同期の実現性。アダプターの公開 API と非同期の保証は次の PR で検証してから固定する」）、`:111-112`（T01・T02）。
- 根拠: (a) T01 は「Core の探索で一手の違反と修正版の通過を観測する」なので、PR-TCA0 には `TestSystem` に適合する `StoreSystem`（`send` / `snapshot` / `currentBoundary` / `awaitBoundary` / `tearDown`）と `explore` の接続が要る。これは事実上 §3.1 の公開 API の骨格で、`StoreSystem` の初期化子シグネチャを PR-TCA0 で固定してしまう。§6 の「公開 API は PR-TCA1 で固定」と両立しない（`StoreSystem` を internal にして smoke だけに使うなら T01 が成立しない）。(b) T02 は「Core のローカル Git リモートのタグを宣言」するが、このリポジトリにタグは 1 つも無く（`git tag --list` が空）、リリース方式は CONCEPT §16 の「未決定」に残っている。T02 を成立させるには、タグを打つ（リリース判断）か、テスト内で bare リポジトリとタグを作る fixture を用意する（`package-traits.md` の実験セットアップ相当の作業）必要がある。§2 の「公開時に互換タグ」とも時系列が合わない。
- 修正案: PR-TCA0 を「manifest と smoke（T00・T01、`StoreSystem` は仮で internal）」に絞り、T02 を独立した小さい PR（例 PR-TCA0b）に分けるか、PR-TCA3（配布・導入）へ移す。T02 を残す場合は「一時領域に bare リポジトリを作り、Core の作業ツリーをタグ付きで複製する fixture」と明記し、規模を S → M に直す。§6 の「公開 API の固定は PR-TCA1」を守るなら、PR-TCA0 の成果物は `@testable` / internal の smoke と書き分ける。

### 5. 観測不能を「予算終了まで待つ」方針の実時間コストと、最終判定への現れ方が検討されていない

- 箇所: `docs/phase2/DESIGN.md:75`（「既知の観測不能でも予算終了まで待ち、結果には実時間依存の印が付く」）、`:17`（受け入れ基準「…を `notQuiescent` として確認する」）、`:115-116`（T05・T06）。
- 根拠: 既定の観測予算は 2 秒で、`explore` は各試行の境界で `awaitBoundary` を呼ぶ（`Sources/StateCheckCore/Exploration/TrialRunner.swift:365-390`）。`notQuiescent` の試行は探索を止めず、次の run へ進む（`Sources/StateCheckCore/Exploration/Exploration.swift:129-181`）。既定の runs は 100（Phase 1 D11）なので、**plain `.run` や長寿命購読を 1 つでも含む Feature では 1 回の `explore` に約 200 秒**かかる。これは Phase 2 の主要な移行対象（既存 TCA プロジェクト）でそのまま起きる。さらに `verdict = trial.verdict` は各試行で上書きされる（`Exploration.swift:132`、`:163-180`）ため、**観測不能の試行の後に `passed` の試行が来ると最終 `Verdict` は `passed`** になり、観測不能は `inconclusive` にしか残らない。§1.1 `:17` と `:21` の「区別して報告」は `Verdict` を読む利用者には成立しない可能性がある。T05・T06 は runs / seed / maxSteps を固定していないので、この差で合否が揺れ得る。
- 修正案: (1) §3.2 に実時間コストの見積り（試行数 × 観測予算）と、既定値の見直し（TCA 用の `observationBudget` を短くする等）を書く。(2) 「既知の観測不能を即時の終端理由にする」案を、§3.2 の最後の段落の「将来」ではなく **U2.6 の判断事項**に格上げする（Core の終端分類を触るかどうかの判断は利用者向けだから）。(3) T05・T06 に `runs: 1`（または観測不能を必ず踏む seed と maxSteps）を明記し、期待する `Verdict` と `inconclusive` のどちらで確認するかを書く。Phase 1 の集約規則（最後の試行の verdict）に依存するなら、その依存を §5 に注記する。

### 6. 隔離の要である「試行専用 Dependency ラッパー」と初期化子の型が未定義

- 箇所: `docs/phase2/DESIGN.md:53`（「初期化子は概念上、…試行専用 Dependency の設定…」）、`:83`（「TCA の依存には遮断できる試行専用ラッパーを渡し…スコープ外へ逃げた依存のコピーは取り消せないため、隔離を確認できる条件として扱う」）。
- 根拠: 隔離（Phase 1 D8、`docs/phase1/DESIGN.md:200` の「隔離の報告」）は Phase 2 の受け入れ基準の中心で、T08 がその順序を検査する。しかし設計書は「遮断できるラッパー」の型・利用者の書き方・「隔離を確認できる条件」の判定方法を 1 文で済ませており、実装者は `DependencyValues` を差し替えるクロージャなのか、`DependencyKey` ごとのラッパー生成なのか、`isIsolated` をどう判定するのかを決められない。「概念上」も、公開シグネチャを固定しないという意味なら PR-TCA1 の設計課題として明示する必要がある。
- 修正案: §3.1 の初期化子を具体型（例 `dependencies: @MainActor (inout DependencyValues) -> Void` と `isolationProbe: @MainActor () -> IsolationEvidence`）まで書くか、書かないなら「PR-TCA1 の設計課題」と明記して、T08 の合格条件に「ラッパーの型と遮断の検査方法を PR 説明で確定する」を足す。TCA の `withDependencies` が escaping で Store 生成時に固定される点（`docs/phase0/tca.md:199`）も、この段落に書いておくと実装者が迷わない。

### 7. Effect 本体を `@MainActor` に固定する意味（試行と製品の実行モデルの差）が書かれていない

- 箇所: `docs/phase2/DESIGN.md:65`（「`.run` の本体は PR-P2 と同様に `@MainActor @Sendable` の非 throwing な async クロージャ」）、`:55`（製品側は `asEffect()` を呼ぶ）。
- 根拠: PR-P2 の `Effect.tracked` は `@MainActor @Sendable` の operation を受け、`.run` の中から `await operation(send)` する（`Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/EffectTracker.swift:93-101`）。TCA ネイティブの `.run` の operation は非 isolated なので、**試行中の Effect 本体の実行隔離は製品と変わる**。Phase 2 は逐次の単一 Effect しか対応しないため大きな差にはなりにくいが、「製品と同じ意味で動かして検査する」という主張（§1・D2.1）には実行モデルの但し書きが要る。`asEffect()` 側を `@MainActor` にするかも書かれていない。
- 修正案: §3.2 に「本体を MainActor に固定するのは、生成時登録と配送ゲートを同期区間で行うため。製品側の `asEffect()` は TCA ネイティブの `.run`（非 isolated）を返し、試行と製品で隔離が異なる。この差は §8 の未検証に記録し、`@MainActor` 依存の並行性（複数 Effect の交差）は Phase 3 の課題にする」の 2〜3 文を足す。

### 8. 配送ゲートが「許可する Action」の定義が無く、外部述語との関係が曖昧

- 箇所: `docs/phase2/DESIGN.md:70`（「配送を MainActor 上で検査し、許可した Action を…`Send` に渡す」）、`:57`（外部述語は `StoreSystem.send` で検査）、`:13`（受け入れ基準「`StoreSystem.send` で入力を適用」）。
- 根拠: 述語 `isExternalAction` を適用する場所が `StoreSystem.send` だけだと、**Effect 本体が外部扱いの Action を送った場合**（誤分類、あるいは利用者が内部応答を外部と宣言した場合）はゲートを通り、生成器が選んでいない Action がトレースに現れる。§3.2 は「内部応答は Effect からだけ届く」を前提にしているが、その前提を検査する仕組みが `:70` の「許可した Action」の中身に依存する。ここが未定義だと、T05 の「raw Effect を戻り値に混ぜる利用例は型が合わず」以外の誤用を検出できない。
- 修正案: `:70` の「許可した」を定義する（例: 「ゲートは試行が閉じていないことと送信元 Effect ID が生きていることだけを検査する。外部述語は送信口では再適用しない。Effect から外部 Action が届いた場合は、試行の診断 `externalActionFromEffect` として記録し、観測不能にする」）。「外部 Action を Effect から送ってよい」のか「診断にする」のかを決め、T03 か T07 に 1 ケース足す。

### 9. 再生で内部応答 Action を送られた場合を `systemError(phase: .send)` にする扱いの是非

- 箇所: `docs/phase2/DESIGN.md:57`（「違反は型付きの送信エラーを投げ、Core は `systemError(phase: .send)` とする」）、`:113`（T03「内部応答を手で入れた再生は Store に届く前に拒否する」）。
- 根拠: Phase 1 の再生には「入力が外部 Action でない」ことを表す理由コードが無い（`Sources/StateCheckCore/Replay/InvalidTraceReason.swift:12-25` の一覧に該当が無い）。`systemError` は判定の優先順位で `notQuiescent` より上（`Sources/StateCheckCore/Exploration/Results.swift:7`）なので、利用者のモデリング誤りが「システムエラー」として最上位に出る。Core 変更不要で実現できる点は良いが、UX と優先順位の影響を設計書が説明していない。T03 も期待する判定（`systemError` か、別扱いか）を書いていない。
- 修正案: `:57` に「`systemError` になるのは Core に該当する `invalidTrace` 理由コードが無いため。報告文には『外部 Action として宣言されていない Action が入力に含まれる』と分かる文言を入れ、将来 Core に理由コードを足す候補として §8 に記録する」を足す。T03 に期待値（`Verdict.systemError`、`phase == .send`、送信手数）を明記する。

### 10. TCA の runtime issue（deinit・キャンセル時）を「別課題」にしたまま、T08 の隔離試験を設計している

- 箇所: `docs/phase2/DESIGN.md:145`（D2.5「TCA 自身の runtime issue の抑止・収集は別課題とする」）、`:118`（T08 は終了を保留する本体を残し、`.notConfirmed` と 2 秒の確認を行う）。
- 根拠: Phase 0 が記録したのは `TestStore` の deinit 時の in-flight 報告（`docs/phase0/tca.md:409` の #25、§4.6）だけで、**通常の `Store` を未完了 Effect ごと破棄したときに issue が出るかは記録が無い**。T08 は意図的にその状態を作るので、もし TCA が issue を報告すると、ホストの Swift Testing が失敗し、`expectViolation` の期待と混ざる。`withIssueReporters` で抑止できることは Phase 0 で実測済み（`tca.md` §2.3 項目 5）だが、採用には `IssueReporting` の明示依存が要る（`tca.md` §4.7、§7-5）。
- 修正案: §8 の未検証に「plain `Store` の deinit / キャンセル時の runtime issue の有無」を追加し、PR-TCA1 の最初に `withIssueReporters` で観測する小さい実験を置く。issue が出る場合は D2.5 を「収集する（`IssueReporting` を明示宣言）」に変えるか、T08 を `withKnownIssue` で包む理由を書く。

### 11. U2.1〜U2.4 の選択肢に、判断に必要な軸が 3 つ足りない

- 箇所: `docs/phase2/DESIGN.md:151-154`。
- 根拠: (a) U2.1 は「アンダースコア付き API への依存」だけで選択肢を作っており、**(a) を選ぶと既存 reducer の移行が必要**という最大の代償が選択肢に書かれていない（重大 1）。(b) U2.2 は「非協力的 Effect の範囲」だが、除外される具体形（`.merge` / `.cancellable(id:)` / `cancelInFlight`）と、Phase 0 が「ID キャンセルは計測経路に届いた」（`docs/phase0/tca-tasklocal.md` の「`.cancellable(id:)` と `.cancel(id:)`」の行）と実測している事実が選択肢に出ていない。実プロジェクトで `.cancellable` は頻出なので、(a) の適用範囲がどこまで狭いかを利用者が判断できない。(c) U2.3 は下限と exact 固定しか無く、**「検証済みの minor に上限を切る」（例 `"1.26.2"..<"1.27.0"`）**という保守的な選択肢が無い。`.cancel(id:)` の意味が版依存であることは `tca-tasklocal.md` に記録があり（「この版の `.cancel(id:)` は Effect 生成時に ID キャンセルを実行する」）、`from:` で 1.x 全体を受けると未検証の版で同じ保証を約束することになる。なお U2.4（README の置き場所）は PR-TCA3 まで待てるので、判断事項としては重くない。
- 修正案: U2.1 の選択肢に「既存 Feature の移行が必要／不要」の軸を明記（重大 1 の U2.5 と統合してよい）。U2.2 の (a) に「除外される形の一覧」を書き、`.cancellable(id:)` を将来 (b) で扱う条件を 1 文足す。U2.3 に (d)「検証済み minor に上限を切る」を足し、推奨は (a) のまま「未検証の 1.x を許す理由」を書く。

## 軽微

1. **参照型 State（`@ObservableState` + class）の扱いが無い。** `docs/phase2/DESIGN.md:51` は「State は値セマンティクスを持ち」と書くが、Phase 0 は class State の `TestSystem` 適合を未検証と記録している（`docs/phase0/tca.md` §3-10）。「参照型 State は対象外（未検証）」と 1 文足すか、§8 に未検証として挙げる。
2. **「yield や固定 sleep による完了判定は採用しない」（`:77`）の主語。** Core の再判定ループは `await Task.yield()` を使う（`Sources/StateCheckCore/Exploration/TrialRunner.swift:387`）。アダプターの方針だと分かるように「アダプターは」を補う。
3. **根拠の無い断定が 2 つ。** (a) `:41`「ローカルの TCA 1.26.2 には tools-version 6.4 の通常 manifest と Swift 6.1 向け manifest がある」——Phase 0 の API 表（`docs/phase0/tca.md` §2.4）にも `connection-probes.md` にも記録が無いので、`Package.swift` / `Package@swift-6.1.swift` のパスを添える。(b) `:53`・`:111` の「公開 `Reduce`」——TCA の `Reduce` が公開かつ非推奨でないことは Phase 0 の記録に無い。PR-TCA0 で `swift-composable-architecture` の該当ファイル:行を記録してから断定する。
4. **`detail` の出力条件と T05 の合格条件。** `detail` は `.redacted` で落ちる（`Sources/StateCheckCore/Output/OutputPolicy.swift:16-18`）。`docs/phase2/DESIGN.md:115` の「それぞれ観測不能の詳細が結果に残る」は、コーデックが秘匿する設定では成立しない。T05 に「`OutputPolicy` は既定（free text 含む）」を明記するか、詳細の有無を設定に依存させない合格条件に直す。
5. **T09 の「reducer の実行中に試行 Task を取り消し」の手段が不明（`:119`）。** reducer は同期なので、テストが外から「実行中」に割り込むには Dependency のクロージャかゲートを使う必要がある。使う仕掛け（例: `send` の途中で呼ばれる依存が探索タスクを `cancel()` する）を 1 文で指定する。
6. **T03 の期待判定が未記載（`:113`）。** 中程度 9 の決定に合わせて、`Verdict.systemError` / `phase` / 手数を書く。
7. **D7 の「同じ時点」契約をアダプターが満たす根拠が無い。** `currentBoundary()` と `snapshot()` はどちらも同期で MainActor 上にあり、間に `await` が無いので構造的に満たせる（`docs/phase1/DESIGN.md:188` の「アダプターの契約」）。この 1 文と、ゲートを閉じた後の `snapshot()` が進まないことの回帰（T04 に 1 ケース）を足すと、Phase 1 の D7 を継承したことが読み取れる。
8. **§4 の「raw Effect は遅延生成に限る」（`:101`）が不明。** 「`.cancel(id:)` は Effect の生成時に取消を実行するので、`Effect` を先に作って後から返す形（キャッシュ・保存）は使えない。アダプターは Action の処理中に生成する」と書き換える。あわせて、アダプターの最低 OS（macOS 14 / iOS 17）が TCA 1.26.2 の要求と両立するかは未確認なので §8 に 1 行足す。

## 確認できたこと

1. **§11.1 の 7 項目はすべて割り当て済み。** Store の同期読み取りと送信・`@ObservableState`（`:13`、T01・T04）／対応 Effect の範囲と開始・終了・キャンセル、marker と件数近似の不使用（`:16`、`:77`、T04・T05・T08・T12）／購読解除・中継順序・未対応・帰属不明・長寿命・完了不明の `notQuiescent`（`:17`、T05–T08）／計測点前の子 Task と Phase 3 接続（`:18`、T04・T07）／内部応答を生成しない実例（`:14`、T03・T10）／Core だけを宣言する外部利用側（`:19`、T02）／実施前に PR-P2 を読む（`:20`、T00）。CONCEPT §11 Phase 2 の 4 項目（公開 API 統合、状態依存生成と内部応答の除外、同じ探索 API、README 導入例）も `:13-15`・`:21` に対応がある。CONCEPT §12 の該当行（Plain/TCA、Core のみ、内部応答、制御外待機、保存トレースの seed 非依存、縮小、既定並列）も同じ行で押さえている。
2. **PR の依存関係に循環が無い。** PR-TCA0 → 1 → 2 → 3 の順で、T04–T08（境界と終了）を境界 API の直後に置き、T03・T09・T10・T12（Core 統合）をその後、T11（導入）を最後にしている（`:130-133`）。テスト ID はすべてどれかの PR に割り当てられ、未割り当ての ID は無い。
3. **§3.2 の「型付き生成口」は PR-P2 の実装と整合する。** 生成時に同期登録する点（`Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/EffectTracker.swift:93-101` の `tracker.begin()` が effect 構築時）、本体終了を `defer` で 1 回記録する点、応答を中継バッファ無しで `Send` に渡す点、呼び出し側の個別ガードを廃止する点（現状は `Spikes/.../ProbeFeature.swift:50` の `guard tracker.canDeliverResponse`）は、`:65-74` と `:77-78` の「継承・変更」の記述どおり。
4. **I4 の回帰化（T05）と、I3 の扱い（T08）の根拠が実測に一致する。** I4 は追跡外の plain `.run` を誤って `.quiescent` と判定した（`docs/phase1/connection-probes.md:77`）。I3 は起動前取消でも `1/1/1`（同 `:76`）。
5. **§4 の順序と ID キャンセルの記述は Phase 0 の実測と一致する。** ネイティブの `1 → 2 → 外部` と `AsyncStream` 中継の `外部 → 1 → 2`、購読解除後に両ラップの `finish()` が本体より先に返ること、スコープ外 Publisher のコールバックに ID が届かないことは `docs/phase0/tca-tasklocal.md` の表のとおり。`.cancel(id:)` が Effect 生成時に取消を実行する点も同ファイルに記録がある。
6. **§2 の分離方式の記述は package-traits の実測と一致する。** traits 無効時の非解決・非ビルドは F1/F2/F6、無条件依存だと Core 専用利用者でも解決が起きることは F4、trait 有効時のみ解決失敗する対称性は F7。したがって「ルートの別 product だけでは無条件のパッケージ依存の解決を防げない」は正しい。
7. **Phase 1 の Core を変えずに接続できる。** `NotQuiescentReason.Code` は公開 init 付きの文字列型（`Sources/StateCheckCore/System/TestSystem.swift:157-159`）なので独自コードを足せる。`TrialRunner.observe` は `observationBudgetExceeded` と `observerCancelled` 以外を途中経過として扱い、予算切れで `observationBudgetExceeded` にする（`TrialRunner.swift:372-390`）——§3.2 `:75` の記述と一致する。`observationBudgetExceeded` が timing dependent である点（`TestSystem.swift:152`）、隔離未確認で次に進まない優先順位（`Results.swift:7`、`TestSystem.swift:105`）も §3.3 の記述と一致する。
8. **U2 (b) の送信経路の記述は Phase 1 の決定と U2 レビューに一致する。** 素の `CancellationError` かつ `Task.isCancelled` のときだけ中断にし、包んだエラー・SPI イベントは対象外、送信として記録した手と最後に観測した境界の手数を区別する、という 3 点は `docs/phase1/DESIGN.md` §10.1 と `docs/phase1/U2-review.md` のとおり。
9. **アダプターが TCA の非公開 API に依存しないという方針（U2.1 (a)、CONCEPT §10）は一貫している。** CONCEPT §10 の「TCA 内部の非公開 API への依存は避ける」と、D2.1 の「Core API・v1 ワイヤは Phase 1 の契約」は、§3.1 の `Store.state` / `Store.send` / `Store(initialState:reducer:withDependencies:)` の使い方と矛盾しない。
10. **テストの同期方法が方針どおり。** T04–T08 はゲートとイベント通知で同期し、`:124` で「通常の進行に固定 sleep を挟まない」と明記している。T08 は保留を解放する後始末まで書いている。

## 未確認（この環境では確かめられなかったこと）

- TCA のソースがローカルに無いため、`Reduce` の公開・非推奨状況、`Effect.run` の operation の正確な型（`@Sendable` か `@MainActor` か）、`Store` の deinit 時の runtime issue、`Store.send` 実行中の reducer からの Effect 生成順は再確認していない。設計書の該当箇所は Phase 0・PR-P2 の記録に依存している。
- TCA 1.26.2 の manifest の tools-version 2 種、TCA 1.26.2 の最低 OS、`from: "1.26.2"` で受ける 1.x 各版の `.cancel(id:)` の意味は未検証（設計書も未検証と書いている）。
- 実装が無いので、§3.2 の「生成時登録 → 本体入口 → 出口」の計測点が実際に `Store` の同期区間で成立するか、`currentBoundary()` と `snapshot()` の同一時点性が実装で保たれるかは確かめていない。
- 観測不能時の実時間コスト（runs × 2 秒）は Core のコードから導いた見積りで、実測ではない。

## 対応（Codex）

| 指摘 | 対応 | 設計書の行 |
| --- | --- | --- |
| 重大 1 既存 Feature の移行 | スコープと合格条件に `body` の移設を明記。U2.5 に旧 U2.1 を統合し、書き直し・アンダースコア付き API・Effect 完了を比較。Phase 0 の `_reduce` と購読ラップの実測を添え、T11 の移行差分を公開 API 確定前の判断材料にした | [7](DESIGN.md#L7)、[21](DESIGN.md#L21)、[119](DESIGN.md#L119)、[189](DESIGN.md#L189)、[229](DESIGN.md#L229) |
| 重大 2 取消後の本体 | I3 の `1/1/1` に合わせ、取消後も利用者の処理に入ると明記。T08 でラッパー呼び出し 1 回、依存の実体と応答配送 0 回、終了通知 1 回を検査する | [152](DESIGN.md#L152)、[186](DESIGN.md#L186) |
| 中程度 3 配布方式 | 2026-12-06 のユーザー決定に従い、ルートに既定無効の `TCA` trait を置く。利用側宣言、CI、Core 非依存検査、lockfile を記載。外部の local Git / HTTPS は T02、Xcode GUI / `xcodebuild` は T13 に割り当てた | [34](DESIGN.md#L34)、[180](DESIGN.md#L180)、[191](DESIGN.md#L191)、[215](DESIGN.md#L215) |
| 中程度 4 初回 PR の範囲 | PR-TCA0 はルート manifest、trait CI、仮の同期接続に絞り、規模を M とした。仮の `TestSystem` は internal またはテスト専用。T02 は PR-TCA3 へ移し、一時 bare Git fixture のタグと HTTPS の候補 revision で検査する | [179](DESIGN.md#L179)、[180](DESIGN.md#L180)、[203](DESIGN.md#L203)、[208](DESIGN.md#L208) |
| 中程度 5 観測不能の時間と集約 | 現行 `explore` は非 `passed` の試行でループを抜ける。最初の `notQuiescent` が最終判定に残るため、200 秒の見積もりと後続 `passed` による上書きは反映しない。既定の失敗境界は約 2 秒とし、隔離確認の予算を別記。T05・T06 の設定と判定項目を固定し、即時終端を U2.6 に追加した | [141](DESIGN.md#L141)、[143](DESIGN.md#L143)、[195](DESIGN.md#L195)、[227](DESIGN.md#L227) |
| 中程度 6 Dependency の隔離 | Store 生成時の escaping な設定、各キーのラッパー、閉鎖中の呼び出しと復帰後の書き込み、隔離未確認の条件を記載。公開型と証拠の表現は PR-TCA1 で確定し、T08 の合格条件にした | [117](DESIGN.md#L117)、[151](DESIGN.md#L151)、[186](DESIGN.md#L186) |
| 中程度 7 MainActor と製品側 | 本体を MainActor に置く理由を記載。`asEffect()` のネイティブ `.run` は同じ MainActor 本体を呼ぶ案とした。既存のネイティブ `.run` や製品側の独自変換との実行隔離の差を T04・T11 で確認する | [131](DESIGN.md#L131)、[182](DESIGN.md#L182)、[189](DESIGN.md#L189)、[245](DESIGN.md#L245) |
| 中程度 8 配送ゲート | 試行の開閉、送信元 ID と取消状態、外部 Action 述語を配送条件として定義。Effect からの外部 Action は `externalActionFromEffect` を記録し、同期・非同期の両経路を T07 で検査する | [136](DESIGN.md#L136)、[138](DESIGN.md#L138)、[185](DESIGN.md#L185) |
| 中程度 9 再生の拒否と判定 | 現行 Core で `.send` の `systemError` を使う理由と優先順位、エラー型名と説明文を記載。専用理由コードの検討を §8 に残し、T03 で判定、位置、送信・観測手数を確認する | [121](DESIGN.md#L121)、[181](DESIGN.md#L181)、[247](DESIGN.md#L247) |
| 中程度 10 通常の Store の issue | T14 で取消・deinit を T08 の前に観測する。TCA trait 配下のテストで `IssueReporting` を直接宣言し、既知の負例に限る `withKnownIssue` と、通常経路で発生した場合の扱いを D2.5 に定めた | [192](DESIGN.md#L192)、[204](DESIGN.md#L204)、[218](DESIGN.md#L218)、[246](DESIGN.md#L246) |
| 中程度 11 選択肢の判断軸 | U2.5 に移行コストを追加。U2.2 に除外する Effect、ID 取消が届いた実測、対応追加の条件を記載。U2.3 に minor 上限案を加え、U2.4 は同じリポジトリ内の配置に更新した | [224](DESIGN.md#L224)、[225](DESIGN.md#L225)、[226](DESIGN.md#L226)、[229](DESIGN.md#L229) |
| 軽微 1 参照型 State | 対象外かつ Phase 0 で未検証と明記した | [32](DESIGN.md#L32)、[115](DESIGN.md#L115) |
| 軽微 2 yield の主語 | アダプターの完了判定と Core の再判定を区別した | [145](DESIGN.md#L145) |
| 軽微 3 未確認の断定 | 確認できる TCA checkout がないため、旧設計にあった二つの manifest の版・パスの断定を削除。T01 で採用された manifest と `Reduce` の公開・非推奨状況を記録する | [90](DESIGN.md#L90)、[117](DESIGN.md#L117)、[179](DESIGN.md#L179)、[250](DESIGN.md#L250) |
| 軽微 4 detail の出力条件 | T05 でメモリ上と `.full` の詳細、`.redacted` で自由記述を落としたときに残るコードを確認する | [141](DESIGN.md#L141)、[183](DESIGN.md#L183) |
| 軽微 5 reducer 実行中の取消 | T09 で同期 reducer が呼ぶ依存に探索 Task のハンドルを取り消させる | [187](DESIGN.md#L187) |
| 軽微 6 T03 の期待値 | `systemError`、phase、位置、手数と Store への配送 0 件を明記した | [181](DESIGN.md#L181) |
| 軽微 7 D7 の同時点性 | 再判定から仕様評価まで同じ MainActor 同期区間で実行する根拠を明記。T04 でゲート閉鎖後の遅延応答によって snapshot が進まないことを検査する | [123](DESIGN.md#L123)、[182](DESIGN.md#L182) |
| 軽微 8 raw Effect の生成時点と最低 OS | `.cancel(id:)` の生成時取消を踏まえ、Action 処理中に `makeEffect` で生成する契約とした。TCA と最小 deployment target の両立は未検証として T01・T11 に割り当てた | [90](DESIGN.md#L90)、[169](DESIGN.md#L169)、[250](DESIGN.md#L250) |

## 再確認（Pi DeepSeek）

- 対象: `docs/phase2/DESIGN.md`（全 252 行、未コミット）、上の「## 対応（Codex）」、`docs/phase0/package-traits.md`、`Package.swift`、`Tests/StateCheckCoreTests/CoreDependencyTests.swift`、`Sources/StateCheckCore/Exploration/{Exploration,TrialRunner,Results}.swift`、`Sources/StateCheckCore/Replay/ReplayRunner.swift`、`Sources/StateCheckCore/System/TestSystem.swift`、`Sources/StateCheckCore/Output/{OutputPolicy,DocumentWriter}.swift`、`.github/workflows/ci.yml`、`docs/phase0/tca.md`、`docs/phase0/tca-tasklocal.md`、`CONCEPT.md` §10・§16。ビルド・テストは実行していない。
- 実行したコマンド（読み取りのみ）: `xcrun swift build --help`、`xcrun swift test --help`、`xcrun swift package --help`、`xcrun swift package resolve --help`、`xcrun swift package show-dependencies --help`、Xcode 27.2 の `PackageDescription.swiftmodule/arm64-apple-macos.swiftinterface` の grep。この環境では manifest のコンパイルが sandbox で拒否される（`swift package --help` が `sandbox-exec: sandbox_apply: Operation not permitted` で manifest 無効になり、`swift package --disable-sandbox` が要る）。TCA のチェックアウトは無い。

### 前回指摘の判定

| 前回 | 判定 | 根拠 |
| --- | --- | --- |
| 重大 1 既存 Feature の移行 | 解消 | `:7` が「遷移を `StoreEffect` を返す契約に移し」、`:21` に `body` の移設と T11 の差分記録、`:119` に移行手順、U2.5（`:229-237`）に移行コストの軸。T11 は PR-TCA1 の公開 API 確定前に置かれ（`:189`、`:204`）、判断材料が決定より先に来る |
| 重大 2 取消後の本体 | 解消 | `:152` が PR-P2 I3 の `1/1/1` を引いて「本体が起動し、利用者のゲートに到達して終了する」とし、応答破棄・終了記録・副作用は依存遮断と協力契約に依存と書く。T08（`:186`）にラッパー 1 回・実体 0 回・応答 0 件・終了 1 回の対照が入った |
| 中 3 配布方式 | 解消 | 別リポジトリをやめ、§2.1–2.3 が traits。同一バージョン配布は D2.2（`:214`）。サブディレクトリ案の論点は方式変更で消滅 |
| 中 4 初回 PR の範囲 | 解消 | PR-TCA0 は manifest・trait CI・同期 smoke（internal/テスト専用）で M（`:203`、`:208`）。T02 は PR-TCA3 へ移り、bare Git fixture と HTTPS 候補（`:180`）。`:208` の「公開 API は PR-TCA1」と両立 |
| 中 5 観測不能の時間と集約 | 解消（前回の指摘を撤回） | `Exploration.swift:126-181` は `case .passed: continue`（`:133`）で継続し、`notQuiescent`/`systemError`/`invalidTrace`/`incomplete`/`violated` では switch の後の `break`（`:180`）で for を抜ける。`verdict` は各試行で上書き（`:130`）されるが、非 passed で即座に抜けるため後続の `passed` が上書きすることはない。したがって前回の「runs × 2 秒 = 約 200 秒」と「最後の passed が最終判定を上書き」は誤り。`:141`・`:143` の記述は実装と一致し、T05・T06 の設定固定（`:195`）も妥当 |
| 中 6 Dependency の隔離 | 解消 | `:117` と `:151` がキーごとの入口、閉鎖後の戻り値／エラー、`await` 復帰後の再検査、コピー間の共有、未登録・逃げたコールバックを隔離未確認とする条件まで書く。型と証拠は PR-TCA1 と明示（`:117`、`:186`） |
| 中 7 MainActor と製品側 | 解消 | `:131` が MainActor に置く理由、`asEffect()` の隔離、`§8` `:245` に差の未検証、T04・T11（`:182`、`:189`）に確認を割当。製品側への波及は新しい指摘 6 |
| 中 8 配送ゲート | 解消 | `:136` が配送条件（試行の開閉、送信元 ID の有効・実行中・取消前、`isExternalAction` が偽）を定義し、Effect からの外部 Action は `externalActionFromEffect` で観測不能。T07（`:185`）が同期・非同期の両経路を検査 |
| 中 9 再生の拒否と判定 | 解消 | `:121` が理由（該当 `invalidTrace` コードが無い）、エラー型名、説明文と `includeErrorDescriptions`、優先順位を書き、`:247` に専用理由コードの候補。T03（`:181`）の期待値は、送信前に step を記録する `TrialRunner.swift:344-357`、`sentStepCount: steps.count`（`:462`）、観測前停止での `observedStepCount == 0`（`ReplayRunner.swift:14-20`）と一致する |
| 中 10 通常の Store の issue | 解消 | T14（`:192`）を T08 の前に置き、D2.5（`:218`）で `withKnownIssue` の範囲と通常経路で出た場合の扱いを定め、`:246` に未検証として残す。`IssueReporting` の宣言は新しい指摘 5 |
| 中 11 選択肢の判断軸 | 解消 | U2.5 に移行コスト、U2.2 に除外形と ID 取消の実測（`tca-tasklocal.md:63`）、U2.3 に (d) minor 上限、U2.4 を同一リポジトリ内の配置に更新。`.cancel(id:)` の生成時取消（`tca-tasklocal.md:56`）と整合 |
| 軽微 1 参照型 State | 解消 | `:115` が対象外・Phase 0 未検証と明記 |
| 軽微 2 yield の主語 | 解消 | `:145` がアダプターの近似不使用と Core の `Task.yield()` を区別 |
| 軽微 3 未確認の断定 | 解消 | manifest 2 種の断定を削除し、`Reduce` は T01 で調べる（`:117`、`:179`）。`:250` に互換性未検証 |
| 軽微 4 detail の出力条件 | 不十分 | T05（`:183`）は `.full`／`.redacted` を分けたが、`.redacted` で残るコードは `observationBudgetExceeded` だけになる。新しい指摘 4 |
| 軽微 5 reducer 実行中の取消 | 解消 | T09（`:187`）が同期 reducer の依存から探索 Task を `cancel()` すると指定 |
| 軽微 6 T03 の期待値 | 解消 | `:181` に `systemError`・phase・位置・手数・実配送 0 件（中 9 の裏取りどおり） |
| 軽微 7 D7 の同時点性 | 解消 | `:123` が `await` を挟まない同期区間の根拠を書き、T04（`:182`）にゲート閉鎖後の遅延応答で `snapshot()` が進まない検査。`TrialRunner.swift:371-420` の並びと一致 |
| 軽微 8 raw Effect と最低 OS | 解消 | `:169` が `makeEffect` の生成時点とキャッシュ不可、`:250` に最低 OS の未検証 |

### 新しい指摘

重大は無い。traits 方式の骨格は Phase 0 の F1–F7 と矛盾せず、`--traits`／`--disable-default-traits`／`defaults` の存在はヘルプで確認できた。

#### 中程度

1. **traits のルートビルド実測に記録が無い。** `DESIGN.md:3`、`:84`。リポジトリ内に `#if TCA` の使用例も、ルート manifest に traits を入れた実験のログも無い（`Spikes/` の grep は 0 件、`package-traits.md` はコンシューマ側の F1–F7 のみ）。設計の要（`#if TCA` で空モジュールになる、`swift test` 0 件、`swift test --traits TCA` 1 件）は今のままだと検証できない。修正案: `docs/phase0/package-traits.md` に F8 としてルート manifest の traits を追加し、コマンド・出力・`#if TCA` の可否・空ターゲットの有無を残して `:84` から参照する（`--traits` と `defaults` はヘルプの引用でよい）。
2. **`§2.2` の Core 非依存検査が既存テストの実装と違う。** `:92`。`Tests/StateCheckCoreTests/CoreDependencyTests.swift:7-50` はリポジトリのルートで `swift package --disable-sandbox --scratch-path … show-dependencies --format json` を実行する。独立作業コピーも `--disable-default-traits` も無く、「有効ジョブと同じルートの解決状態を更新しない」は現状満たせない。とくに有効ジョブの `swift test --traits TCA` は同じテストを trait 無効で起動し、ルートの `Package.resolved` から TCA の pin を落とし得る。修正案: 作業ツリーの複製、`--disable-default-traits`、`--disable-sandbox` の維持を検査の手順として書き、有効ジョブではこのテストを `--filter` で外すかこのテストを無効ジョブ専用にする、と `:92` と T15 に書く。
3. **`§2.3` の利用側宣言が依存の既定 trait を落とす。** `:103`、`:107`、`:180`。`PackageDependency.package(url:from:traits:)` の既定は `[.defaults]`（`PackageDescription.swiftinterface:242`、`Trait.defaults` は `:303`）で、指定した集合に置き換わる。既定 trait が空の今は無害だが、将来 `.default(enabledTraits:)` を足すと opt-in 利用者だけ既定 trait が無効になる。`:91` が CLI について `--traits defaults,TCA` と書くのと同じ注意が必要。修正案: 例を `traits: [.defaults, "TCA"]` にするか、「既定 trait は追加しない（追加する場合は利用側に `.defaults` を要求する）」と `§2.3`・README に書く。
4. **独自の観測不能コードは `code` として返せない。** `:136`、`:141`、`:183`。`TrialRunner.observe` は `currentBoundary()` が timing dependent（`observationBudgetExceeded`）か `observerCancelled` のときだけその理由を採り、それ以外は予算切れで `NotQuiescentReason(code: .observationBudgetExceeded)`（`TrialRunner.swift:372-382`。この init に `detail` は無い）へ置き換える。`isTimingDependent` もコードの比較（`TestSystem.swift:152`）。よって `unsupportedEffect` 等を `code` にしても最終結果には残らず、`detail`（`DocumentWriter.swift:28,36`、`.redacted` で落ちる）だけが頼り。T05 の「`.redacted` では…判定コードが残る」は `observationBudgetExceeded` が残る意味になる。修正案: `§3.2` に「独自コードは `code` として終端できない。予算終了時に `observationBudgetExceeded` + `detail`（理由・未終了 ID）をアダプターが組み立てる」と明記し、T05 の期待値を「`detail` に理由、`.redacted` では `observationBudgetExceeded` のみ」に直す。
5. **`IssueReporting` の直接依存にパッケージ宣言が要る。** `:192`、`:218`。`IssueReporting` は TCA の推移依存 `swift-issue-reporting` の product（`docs/phase0/tca.md:215-216`、`:313`）。推移依存の product は直接参照できないので `.package(url: …/swift-issue-reporting, …)` の追加が要り、TCA 1.26.2 が要求する版と整合させる必要がある（`tca.md:256-258` は product の追加だけを書く）。修正案: D2.5 に URL・下限版の決め方（TCA の pin に合わせる）、trait 条件は product だけに付ける、解決グラフが 1 パッケージ増えることを書き、T14 の前提にする。
6. **`asEffect()` が製品側の Effect 本体を MainActor 隔離に固定する決定のコストが書かれていない。** `:119`、`:131`、`:245`。`asEffect()` は試行と同じ `@MainActor` 本体を呼ぶので、移行した Feature の製品側 `.run` 本体は MainActor 上で走る（同期区間がメインアクターを占有し、actor をまたぐ前提のコードは挙動が変わる）。`§8` は「差は T04・T11 で検証」とするが、これは検証で消える差ではなく設計上の制約。修正案: `§3.2` と `§2.3`（移行ガイド）に「本体の同期区間は MainActor 上で走る。重い同期処理は依存へ移す」と書き、U2.5 の移行コスト行に「実行隔離が変わる」を足す。`asEffect()` を nonisolated のラッパーにしてホップを明示する代替も 1 行比較する。
7. **U2.6 の選択肢に「Core 変更なしで即時終端」が無い。** `:227`。`currentBoundary()` が `observationBudgetExceeded` を返せば `TrialRunner` はその場で終端する（`TrialRunner.swift:372-382`）。アダプターが既知の未対応 Effect でこれを返せば待ち時間 0 にできるが、コードの意味が変わる（timing dependent になる）。現案 (a) は必ず約 2 秒待つ（`:143`）ので、この中間案を並べないと (a)/(b) の比較が公平でない。修正案: (c)「アダプターが既知の未対応を `observationBudgetExceeded` + `detail` で即時終端（コードの意味が変わる、機械判定は不可）」を追加し、推奨の理由に「コードの意味を曲げないため (a)」を書く。

#### 軽微

1. U2.5 (b)（`:233`）に `_reduce` のリスクが無い。`docs/phase0/tca.md:254`・`:275-278` は TCA 2 系で消える可能性を挙げ、`CONCEPT.md:326`・`:336` は非公開 API 回避と版リスクを記録している。表のセルに 1 文足す。
2. `:84` の「空の…モジュールを作ることがある」は断定にし、T15（`:193`）の「TCA テストは 0 件」と対応づける。
3. `:93` の `swift package --traits TCA resolve` は、trait が `resolve --help` に無く親オプションとして解釈される（`swift build/test --help` と `swift package --help` にはある）。T15 で pin が実際に増えることを確認するか、`swift build --traits TCA` の後に `Package.resolved` を保存する手順に変える。
4. Effect から外部 Action を送ると観測不能になる制約（`:136`）を README の移行ガイドと U2.5 の表に書く（既存 Feature でよくある形なので T11 の差分に含める）。
5. T02（`:180`）の「配布候補の revision を実際の HTTPS リモート URL から参照する」の候補の置き場所を決める（一時リポジトリか検証用タグか）。PR-TCA3 の作業量が読めない。
6. U2.3 (a)（`:225`）の「新しい 1.x も解決できる」に対する CI 方針（1.26.2 のみ検証 / 最新 1.x のジョブを足す）を明記する。
7. `§2.3` の利用側 manifest は tools-version 6.1 以上が要る（`traits:` は `@available(_PackageDescription 6.1)`、`PackageDescription.swiftinterface:301-316`）。既存 TCA プロジェクトの manifest が 6.0 以下だと opt-in できないので、README と T02 の前提（利用側 manifest の tools-version）に 1 行足す。
8. T13 は利用側プロジェクトだけを対象にする。ルートを Xcode で開いたときの既定（trait 無効）と `xcodebuild test` は未検証なので、README に「ルートは `xcrun swift` で検証する」と書くか T13 に 1 ケース足す。

### 確認できたこと（traits 関連）

- Xcode 27.2 の `swift build --help`・`swift test --help`・`swift package --help` に `--traits <traits>`、`--enable-all-traits`、`--disable-default-traits` があり、「特定 trait を指定するときは `defaults` も渡す」と明記。`:91` の記述は正しい。
- `swift package resolve --help` と `show-dependencies --help` に trait オプションは無く、`:92`・`:93` の語順（親オプションを先に置く）が正しい。`--format json`、`--only-use-versions-from-resolved-file`（`:193`）も存在する。
- `PackageDescription.swiftinterface`（`_PackageDescription 6.1`）に `Package(traits:)`（既定 `[]`）、`Trait.trait(name:description:enabledTraits:)`、`Trait.default(enabledTraits:)`、`PackageDependency.package(…, traits: Set<…> = [.defaults])`、`Target.Dependency`／`BuildSettingCondition` の `.when(traits:)` がある。`§2.1` の manifest 例はこの API と一致し、tools-version 6.2 で使える（`:38`、`:57-80`）。
- `§2.1` の「product と target は常に manifest に載る」は正しく、`#if TCA` と組み合わせて trait 無効時に空モジュールになる説明は F2（ビルドされない）と矛盾しない。TCA の URL 宣言を常に置く制約も F1・F6・F7 と一致。
- Core の非依存性は `swift package --disable-default-traits show-dependencies` の空グラフで検査できる見込み（F5）。ただし指摘 2 の運用修正が要る。

### 未確認

- 実 TCA のチェックアウトが無い。`Reduce` の公開・非推奨（`:117` の T01 送り）、`Effect.run` の operation の型、`Store` の deinit 時の issue は未確認のまま。
- `#if TCA` が trait 名そのままの条件になること、空のアダプター・テストモジュールが実際に作られることは実行できていない（指摘 1）。
- リモート HTTPS での枝刈り（F1–F7 は `file://`）と Xcode 経由の traits は未検証（設計も T02・T13 送り）。

## 再確認への対応（Codex）

X34 で設計書を更新した。traits のコマンドは Xcode 27.2 / Swift 6.4.2 のローカルダミーで実行した。実 TCA、HTTPS、Xcode GUI／`xcodebuild` の検証は設計書の T01・T02・T13・T15 に割り当てている。

| 指摘 | 対応 | 設計書 |
| --- | --- | --- |
| 中程度 1 ルートの実測 | ネットワークを使わず、独立したルートで `#if TCA`、`build --build-tests`、`test`、`show-dependencies` の無効・有効を検証した。コマンド、グラフ、モジュール、テスト件数を記録した。実測の置き場所は今回の編集範囲内の §2.1.1 | [§2.1](DESIGN.md#21-ルートの-manifest) |
| 中程度 2 Core 非依存検査 | 現行は実ルートで trait の指定なしに起動する。PR-TCA0 で lockfile なしの独立コピー、`--disable-sandbox` の維持、`--disable-default-traits`、有効ジョブでグラフ検査 1 件を除外する手順を定めた。T15 で実行対象と pin を検査する | [§2.2](DESIGN.md#22-ツールチェーンciロックファイル)、[§5](DESIGN.md#5-テスト計画)、[§6](DESIGN.md#6-pr-分割) |
| 中程度 3 依存の既定 traits | 利用側の例と T02 を `traits: [.defaults, "TCA"]` にそろえ、README の opt-in にも同じ例を使う | [§2.3](DESIGN.md#23-利用側の宣言と-xcode)、[§5](DESIGN.md#5-テスト計画) |
| 中程度 4 観測不能コード | 再判定と通知から Core が採用する終端理由、および Core が生成する詳細なしのフォールバックを明記した。予算切れでアダプターが `observationBudgetExceeded` と `detail` を返す案を示し、T05・T07 の期待値を合わせた | [§3.2](DESIGN.md#32-effect-の生成時計測と観測不能)、[§5](DESIGN.md#5-テスト計画) |
| 中程度 5 `IssueReporting` の直接依存 | D2.5 と T14 に URL、PR-P2 の pin 2.1.2 を下限候補にする根拠、TCA の manifest との照合、product 辺の trait 条件を追記した。増えるのはルートの直接依存辺で、同じ identity を持つ TCA の推移依存とパッケージ・pin を共有する | [§7 D2.5](DESIGN.md#7-決定事項)、[§5](DESIGN.md#5-テスト計画) |
| 中程度 6 製品側の MainActor 隔離 | `asEffect()` の本体が製品でも MainActor を占有する区間、処理を async 依存へ移すコスト、`nonisolated` のラッパーでも共有本体にホップすることを説明した。移行試作 T11 と U2.5 の判断材料に含めた | [§3.1](DESIGN.md#31-store-と入力)、[§3.2](DESIGN.md#32-effect-の生成時計測と観測不能)、[§5](DESIGN.md#5-テスト計画)、[§7.1](DESIGN.md#71-ユーザーの判断事項) |
| 中程度 7 Core 変更なしの即時終端 | U2.6 に (c) を加え、実際の予算切れを待たずに報告できる利点と、コードの意味・実時間依存の分類・機械判定への影響を示した。三案を終端時期と変更範囲で比較し、コードの意味を保つ (a) を推奨した | [§7.1](DESIGN.md#71-ユーザーの判断事項) |
| 軽微 1 `_reduce` の版リスク | U2.5 (b) に TCA 2 系での削除の可能性と追従コストを追記した | [§7.1](DESIGN.md#71-ユーザーの判断事項) |
| 軽微 2 空ターゲット | Swift 6.4.2 の実測として空モジュールの生成を明記し、T15 でモジュール生成と TCA テスト 0 件を確認する | [§2.1](DESIGN.md#21-ルートの-manifest)、[§5](DESIGN.md#5-テスト計画) |
| 軽微 3 版指定の解決順序 | ローカル Git 依存でクリーンな版指定 resolve の失敗と、全体解決後の成功を確認した。CI 手順を二段階にし、T15 で実際の TCA pin を確認する | [§2.1](DESIGN.md#21-ルートの-manifest)、[§2.2](DESIGN.md#22-ツールチェーンciロックファイル)、[§5](DESIGN.md#5-テスト計画) |
| 軽微 4 外部 Action を送る既存 Effect | 内部応答用 Action への移行を README に載せ、T11 の移行差分と U2.5 の判断材料に含める | [§3.1](DESIGN.md#31-store-と入力)、[§5](DESIGN.md#5-テスト計画)、[§7.1](DESIGN.md#71-ユーザーの判断事項) |
| 軽微 5 HTTPS の配布候補 | T02 の HTTPS 側は一時 GitHub リポジトリの検証用タグとし、ローカル fixture と同じスナップショットを使う | [§5](DESIGN.md#5-テスト計画) |
| 軽微 6 上位 TCA 1.x の CI | 常設の有効 CI は基準版 1.26.2 を使い、動作確認済みと案内する上位版は個別に検証・記録する案とした | [§7.1](DESIGN.md#71-ユーザーの判断事項) |
| 軽微 7 利用側の tools-version | `traits:` を記述する manifest の 6.1 以上と、依存先の manifest を読むツールチェーンの Swift 6.2 以上を示した。README と T02 の前提に反映する | [§2.3](DESIGN.md#23-利用側の宣言と-xcode)、[§5](DESIGN.md#5-テスト計画) |
| 軽微 8 ルートの Xcode 検証 | README のルート検証手順を `xcrun swift` とする。ルートの GUI／`xcodebuild test` は未検証と明記し、T13 は利用側に適用する | [§2.3](DESIGN.md#23-利用側の宣言と-xcode)、[§5](DESIGN.md#5-テスト計画) |
| 前回の軽微 4 出力の `detail` | T05 はメモリ上と `.full` で `detail` の診断を確認し、`.redacted` で `detail` が落ち、理由コードが `observationBudgetExceeded` のみになることを検査する | [§3.2](DESIGN.md#32-effect-の生成時計測と観測不能)、[§5](DESIGN.md#5-テスト計画) |
| 前回の中程度 5 撤回 | 次の試行に進む条件は `.passed`。最初の `.notQuiescent` で終了し、その判定が最終 `verdict` に残る。時間の見積りは失敗した境界の観測予算 1 回分と、別枠の隔離確認を明記した | [§3.2](DESIGN.md#32-effect-の生成時計測と観測不能) |

## 最終確認（Pi GLM）

- 対象: `docs/phase2/DESIGN.md`（全 319 行、未コミット）の X34・X35 の 2 回の修正。照合した根拠: `Sources/StateCheckCore/Exploration/{Exploration,TrialRunner}.swift`、`Sources/StateCheckCore/System/TestSystem.swift`、`Sources/StateCheckCore/Output/{OutputPolicy,DocumentWriter}.swift`、`Sources/StateCheckCore/Replay/InvalidTraceReason.swift`、`Tests/StateCheckCoreTests/CoreDependencyTests.swift`、`Package.swift`、`docs/phase1/connection-probes.md`。実装は無いのでビルド・テストは実行していない（カードの指示どおり）。実行したコマンドは読み取りと grep のみ。

### 観点 1: 再確認への対応（X34）の反映

**判定: 中程度 7 件はすべて対応表どおりに反映済み。軽微 8 件は「直さなかった」ものは無く、直し方が妥当。** 根拠:

- 中程度 4（独自コードは `code` として返せない）の §3.2 の記述は Core 実装と一致する。`TrialRunner.observe` は `currentBoundary()` が timing dependent か `observerCancelled` の理由だけを採り、それ以外は予算切れに `detail` なしの `observationBudgetExceeded` を作る（`TrialRunner.swift:367-383`。この init に `detail` 引数は無い）。`observationBudgetExceeded` は timing dependent（`TestSystem.swift:152`）なので、U2.6 (a) の「アダプターが `observationBudgetExceeded` + `detail` を通知と再判定の両方で返す」は、この判定経路で `detail` ごと採用される。T05・T07 の期待値も一致する。
- 前回の中程度 5 の撤回は正しい。`Exploration.swift` の run ループは `case .passed: continue` で継続し、非 passed は switch の後の `break` で抜けるため、「最初の `.notQuiescent` で探索を終了し、その判定が最終 `verdict` に残る」（`:178-201`）は実装どおり。
- 中程度 2 の「現行テストは実ルートで trait オプションなしに起動する」は `CoreDependencyTests.swift:7-31`（`currentDirectoryURL = packageRoot`、`show-dependencies --format json` に trait 引数なし）と一致する。skip パターン `CoreDependencyTests.*packageHasNoExternalDependencies` はグラフ検査 1 件だけに一致し、同一 suite の import 検査（`coreSourcesDoNotImportTesting`）を残す構成は §2.1.1 の skip 実測と整合する。
- 中程度 3（`.defaults` を明示）は §2.3 の例（`:153`）と T02（`:234`）の両方に入り、`.traits:` 指定が既定集合を置き換えるという API の意味と整合する。中程度 5 は D2.5（`:274`）に URL・`from: "2.1.2"`・product 辺のみ trait 条件を記載し、PR-P2 の pin `swift-issue-reporting` 2.1.2（`connection-probes.md:52`）と整合する。中程度 7 は U2.6 に (c) を加え、コードの意味が広がる点と機械判定不可の点を (a) との比較に書いた。中程度 1・6 はそれぞれ §2.1.1 の実測と §3.1–3.2・§2.3 の MainActor 説明で反映確認。
- 軽微 8 件: U2.5 (b) の `_reduce` 版リスク（`:292`）、§2.1 の断定化（`:84`）、二段階 resolve（`:136`、§2.1.1 の pin 実測と同じ発見を踏まえる）、移行ガイドの外部 Action（`:171`）、T02 の検証用タグ（`:234`）、上位 1.x の個別検証（`:283`）、利用側 tools-version 6.1 / ツールチェーン 6.2（`:155`）、T13 の利用側限定とルートの `xcrun swift`（`:159`） — すべて確認済み。前回の軽微 4（`detail` の出力条件）も §3.2 の `includeFreeText` の条件文（`:201`）と T05 の `.full` / `.redacted` の区別（`:237`）で、`OutputPolicy.resolved` の既定（mode `.redacted` なら `includeFreeText == false`、`DocumentWriter.swift:8` の `freeText` 経由で `detail` を落とす）と一致する。

### 観点 2: X35 の決定の本文への反映

**判定: 一貫している。`1.26.2` を下限とする本文記述は残っていない。** grep した `1.26.2` の全 14 箇所を確認し、選択肢の説明（U2.3 の (a)(b)(d)）と実測・検査の版指定以外に古い制約の記述は無い。`from: "1.26.0"`（`:44`、`:133`、U2.3 の決定 `:283`）、CI の 1.26.0/1.26.2 の 2 版行列（`:134`、T15 `:247`、PR-TCA0 `:257`）、U2.2 (a)・U2.4 (a)・U2.5 (c)・U2.6 (a) の決定は §3.1（`:169`、`:171`）、§3.2（`:201-203`）、§4（`:218`）、§5（T05・T06・T11）、§6（PR-TCA1）、§8（`:311`、`:317`）に一貫して反映されている。「推奨」「決定待ち」「未決定」は本文に無い（`:157` の 1 件は外部リンクのアンカー名）。§2.2.1 の 1.26.0/1.26.2 の比較は D2.5・T14・T01・§4・§8 の記述と矛盾しない（tools-version 6.1 経路が `xctest-dynamic-overlay` を参照する点は 1.26.0 の `Package.swift` と 1.26.2 の `Package@swift-6.1.swift` の両方を正しく指す）。

### 観点 3: 修正で新しく入った矛盾

重大・中程度は無い。§2.1.1・§2.2・§2.2.1・§3・§5・§6・§7.1 を突き合わせ、CI 手順（全体解決 → 版指定）、skip 対象、lockfile の扱い、TCA の URL 宣言が常に有効で pin が F1/F6 の挙動に従う点は相互に一致する。軽微 3 件:

1. **README の未対応形の説明が、§1.1 の要件にだけ現れる。** `DESIGN.md:21`（README 行）は「`Scope` / `ifLet` / `forEach` / `.merge` / `.cancellable` の扱い…を説明し」と要求するが、`:171` の移行ガイドの説明（MainActor 占有と外部 Action の移行のみ）にも `:260` の PR-TCA3 の成果物にもこの列挙が無い。T11（`:243`）の「合成・ID 取消の扱い」は試作の差分記録で、README の説明そのものを指さない。修正案: `:171` に「§4 の未対応の形と移行時の扱いは README に載せる」を足すか、PR-TCA3 の成果物に列挙する。
2. **独立作業コピーの複製主体が未定。** `:135` は「PR-TCA0 では manifest と対象ファイルを一時領域の独立作業コピーに複製する」と書くが、複製するのがテストコードか CI スクリプトか、複製後に `CoreDependencyTests` が `packageRoot`（現行 `:15`）の代わりに何を参照するかが決まっていない。T15（`:247`）は「独立作業コピーで Core のグラフ検査が実行され」とだけ書く。修正案: 「テスト自身が一時コピーを作ってそこで `show-dependencies` を実行する」か「CI が複製し、テストにルートの上書き手段（環境変数等）を足す」のどちらかを `:135` か PR-TCA0 の成果物に 1 文で決める。
3. **「提案どおり」の主語が不明。** `:283`（U2.3 の決定欄）の「提案どおり有効 CI は…」は、誰の提案かが設計書内で参照できない。決定の記録としては「2026-12-06 の決定」だけで足りる。修正案: 「提案どおり」を削るか「決定時に示された案」に直す。

### 観点 4: scratchpad の一時パスを根拠にする箇所

**判定: §2.1.1 は記録として足りる。§2.2.1 は結論の記録は足りるが、手順の記録が 1 点薄い（軽微 4）。**

- `:90` の §2.1.1（X34）は、パスが消えても再現・照合に必要なものが本文に揃っている: 環境（Xcode 27.2 / Swift 6.4.2 / tools-version 6.2）、パッケージ構成（stub ソース 2 本を全文掲載、依存辺の囲い方）、共通オプション 6 つ、コマンドと実測の対応表 7 行（終了コード 0 を含む）、`show-dependencies` の出力（`:124` のツリーは出力の引用としてパスを含むので妥当）、版指定 resolve の失敗・成功の手順、skip 実験の構成と結果。pin と skip の 2 経路は散文だが、手順・コマンド・結果の 3 点がそろっている。
- `:140` の §2.2.1（X35）は、ローカルタグと両版のコミットハッシュ、差分対象のファイル列挙、`Effects/Cancellation.swift:106`・`Effects/Publisher.swift:8` の file:line の根拠、manifest の tools-version と依存パッケージ名・下限、そして「1.26.0 での実行時の…同等性は未検証」の限界明示まで記録しており、ハッシュから上流で再取得して検証できる。ただし**比較に使ったコマンドが無く**、方法は「ネットワークなしで比較した」の 1 文だけである。

### 指摘一覧

重大・中程度は無し。軽微 4 件:

| # | 箇所 | 根拠 | 修正案 |
| --- | --- | --- | --- |
| 軽微 1 | `DESIGN.md:21`、`:171`、`:260` | README 行の要件（未対応形の扱いの説明）が移行ガイドの記述と PR-TCA3 の成果物に反映されていない | `:171` に「§4 の未対応の形（`Scope` / `ifLet` / `forEach` / `.merge` / `.cancellable`）と移行時の扱いを README に載せる」を足す。または `:260` の PR-TCA3 の成果物に列挙する |
| 軽微 2 | `DESIGN.md:135`、`:247` | 独立作業コピーの複製主体（テストか CI か）と、複製後にテストが参照するルートの決め方が無い。現行の `CoreDependencyTests` は `packageRoot` を直接使う（`CoreDependencyTests.swift:15`） | `:135` に「テストが一時コピーを作ってそこで `show-dependencies` を実行する」か「CI が複製し、テストにルートの上書き手段を足す」のどちらかを 1 文で決める |
| 軽微 3 | `DESIGN.md:283` | U2.3 の決定欄の「提案どおり」の主語が設計書内で参照できない | 「提案どおり」を削るか「決定時に示された案」に直す |
| 軽微 4 | `DESIGN.md:140` | §2.2.1 に比較コマンドの記録が無い。ハッシュと差分結論はあるので再検証は可能だが、実測の記録としては手順が欠ける | 「`diff -r`（または使用したコマンド）で列挙したファイルを比較した」の 1 文を足す |

### 確認できたこと

1. **X35 の §2.2.1 の差分結論は §4 と §8 に正しく接続されている。** `.cancel(id:)` の生成時取消（`:140-141` → `:223`、`:311`）は、§4 の「キャッシュ済み Effect は対象外」と `.unobserved` の raw Effect を Action 処理中に生成する契約（`:223`）の根拠として一貫する。
2. **§2.2 の CI 手順は §2.1.1 の pin 実測と一致する。** 「クリーンな版指定 resolve は失敗し、全体解決後に成功する」（§2.1.1）を踏まえた二段階解決（`:136`）、lockfile が残る状態では trait 無効でも fetch が起きる点を動機とする lockfile の構成ごとの分離（`:135-136`）は、Phase 0 F1（無効時の fetch・pin 省略）と矛盾しない。
3. **§3.2 の終端記述は Core 実装と一致する。** 再判定の理由採用の順序、独自コードの不採用、Core 自身の `detail` なしフォールバック、`observerCancelled` と探索取消の重複時の中断（`TrialRunner.swift:367-383`）は、`:198-201` の記述どおり。
4. **§5・§6 の割当てに抜けと循環が無い。** T00–T15 はすべて PR に割当て済み。PR-TCA0 → 1 → 2 → 3 の順序は保たれ、T14・T11 を PR-TCA1 に先置きする構成は U2.5 (c) の再評価手順と一致する。
5. **既定の観測予算 2 秒の記述は Core と一致する**（`TestSystem.swift:121` の `ObservationBudget()` 既定、`:135`・`:203` の 2 秒）。

### 未確認

- 実 TCA のチェックアウトはこの環境に無く、`Reduce` の公開・非推奨、`Effect.run` の operation の型、通常の `Store` の deinit 時の issue は設計書どおり未検証のまま（T01・T14 送り）。
- §2.2.1 の「両版の manifest が宣言する最低 OS は同じ」は本文の記録からは手順が読めず、ハッシュからの再取得でのみ確認できる（軽微 4 と同根）。
- §2.1.1 の stub は `.package(path:)` のみで URL 依存を含まないため、「URL 宣言が常に有効な状態での trait 無効時の空グラフ」は pin 実験（file:// URL、lockfile あり）と Phase 0 F1 の組み合わせでしか裏づけられていない。実 URL での新規解決の fetch・pin の有無は T15 が初めての直接確認になる。§3.1 の同期の `reduce:` クロージャ（`DESIGN.md:167`）を TCA の `Reduce` がそのまま受けられるか（シグネチャと Sendable 要件）は TCA ソース無しでは確認できず、T01 の同期 smoke が初めての型検査になる。

以上。X34・X35 の修正は対応表どおりに反映されており、本設計書の確定を妨げる矛盾は見つからなかった。軽微 4 件は PR 前の文言修正で足りる。

## 最終確認への対応（Codex）

| 指摘 | 対応 | 設計書 |
| --- | --- | --- |
| 軽微 1 | README に §4 の未対応形と移行時の扱いを載せることを、移行ガイドの記述と PR-TCA3 の成果物に明記した | [§3.1](DESIGN.md#31-store-と入力)、[§6](DESIGN.md#6-pr-分割) |
| 軽微 2 | PR-TCA0 で `CoreDependencyTests` 自身が `Package.resolved` を含まない一時コピーを作り、そのルートで `show-dependencies` を実行する方針を定めた。T15 も同じ手順にそろえた | [§2.2](DESIGN.md#22-ツールチェーンciロックファイル)、[§5](DESIGN.md#5-テスト計画)、[§6](DESIGN.md#6-pr-分割) |
| 軽微 3 | U2.3 の「提案どおり」を削り、有効 CI の対象版を決定欄に明記した | [§7.1](DESIGN.md#71-ユーザーの判断事項) |
| 軽微 4 | ローカルタグ 1.26.0 と 1.26.2 の比較をネットワークなしで再実行し、ソース差分、manifest 差分、最低 OS 宣言を確認したコマンドを記録した | [§2.2.1](DESIGN.md#221-tca-1260-と-1262-のローカル比較x35) |
