# 観測予算切れの調査文書の検証（G82）

対象: `docs/phase2/observation-budget-investigation.md`（C78、未コミット）。検証者は Pi（G82）。ビルドとテストは実行していない。方法は次のとおり。

- 文書が挙げるファイル:行を、リポジトリの実コードと `nl -ba` の行番号で照合した（Sources・Tests・docs/phase1・phase2 の DESIGN、cards/PR-TCA1・PR-TCA2）。Sources と Tests は `git status` で未変更（HEAD `836d6ea`（旧 `6ef87ac`）と同じ）なので、行番号はそのまま当てはまる。
- X73 のログ（`/private/tmp/claude-501/s/737580278225/scratchpad/x73/`）の該当行を読んだ。`tsan.log` の 283・292–300・309・314–330・454–465・583–606・614、`tsan-serial.log`（両版の末尾と :179–200）、`tsan-focused-T03.log:26–30`、`repeat-1.log` を確認した。
- 文書が「推測」とした TCA の `.run` の両版同一性は、依存キャッシュの git リポジトリ（`~/Library/Caches/org.swift.swiftpm/repositories/swift-composable-architecture-0fbbcc21`）で `git diff --stat 1.26.0 1.26.2 -- Sources/ComposableArchitecture` を実行して確かめた（オーケストレーターの許可済みの手順）。

## 1. 結論

重大な問題は見つからなかった。引用の行番号と根拠は確認した限りすべて実在し、本文の記述と一致する。推論の筋道は根拠から導ける。判定 (b) と推奨は停止条件と整合する。指摘は中程度 2 件、軽微 5 件で、いずれも結論を覆すものではない。

## 2. 重大

なし。

## 3. 中程度

### M1. 案 E の効果の限界として、Core 側の自前判定が残ることの言及がない

`observation-budget-investigation.md` §6 の案 E は「`register`・`end`・`stopDelivery` の前に行う予算切れの確定をやめ、MainActor のタイマージョブだけで判定する」もので、「今回の 1 ジョブの本体はすべて救われる」とある。これは FIFO 前提の下で正しいが、次の点が書かれていない。

- Core はアダプターが予算切れを確定しなくても、境界が観測不能のまま予算を超えれば自ら `observationBudgetExceeded` を作る（`Sources/StateCheckCore/Exploration/TrialRunner.swift:380–381`、`docs/phase2/DESIGN.md:211` も記載）。したがって案 E を入れても「予算切れの報告がなくなる」わけではなく、なくなるのは**アダプターが本体の未起動を本体の遅さと同じ理由で確定してしまう経路**だけである。本体が期限までに終わらない限り、最終的には Core 側の判定で同じ `observationBudgetExceeded` になる。E の採否を測るときに「誤検知が消える」のではなく「確定の主体とタイミングが変わる」ことが分かる書き方の方が誤解がない。
- §6 の選択肢表に「期限（予算）の起点を本体の起動に移す」系の案がない。`tracker.start(id)`（`Sources/StateCheckTCA/EffectTracker.swift:67–71`、`Sources/StateCheckTCA/StoreSystem.swift:150`）の時点で期限を取り直せば、本体の MainActor の起動待ちを予算から外せる。ただしこれは「予算は境界ごとの待ち直しの合計に効く」（`docs/phase1/DESIGN.md:387`）と「途中の通知で期限を延ばさない」（`docs/phase2/DESIGN.md:209`、`cards/PR-TCA1.md:181`）に触れるため、案 E と同じく U2.6・Phase 1 D11 の判断事項になる。表に載せるか、載せない理由（観測契約が「送信から本体の終了まで」を測るものであること）を一行書いておくと、選択肢の網羅性が上がる。

### M2. §2 の「失敗の内容」行の T03 について、verdict の直接の証拠がログにない

§2 の表は「T03・T10・T08 の outside gate は `.notQuiescent(observationBudgetExceeded)`、`effectBodiesPending, unfinishedEffectIDs=[1]`」とし、出典に `tsan.log:314–330,454–465` を挙げる。T10（`:314–330`）と T08 outside gate（`:454–465`）には判定そのものが出るが、T03 のログには判定が直接現れない。1.26.2 の T03 の記録は `tsan.log:417,439,441,443`（seed 2）と `:545,567,569,571`（seed 0）で、いずれも `StoreInputTests.swift:34/36/40/52` の連鎖する不一致（`store.coverage == plain.coverage`、`result.verdict == .passed` など）であり、1.26.0 も同じ形である。T03 の判定が `notQuiescent` だとする根拠は「`result.verdict == .passed` が失敗した」という間接の証拠から、§4 の歩 6（Plain 側との coverage 比較などの連鎖）で組み立てることになる。筋道は一貫していて結論には影響しないが、表の出典には T03 の verdict の直接の証拠がないことを付記するか、T03 を「verdict は :36 の失敗から推定」と分けて書くと正確である。

## 4. 軽微

### L1. §1 の「TSan によって MainActor 上の処理が約 100 倍遅くなり」は言い過ぎの気味がある

100 倍の出典は suite 全体の所要時間（通常 0.035 秒 → TSan で 4.105 秒。`repeat-1.log:253` と `1.26.2/tsan.log:614`）で、非 MainActor の処理と runner の固定費を含む。§4 の歩 4 では「テストランナーの固定費を含む概算」と但し書きがあり、§4.1 では混雑の内訳を未確定としているので、結論は揺らない。§1 の「混雑の出どころ」の段落も同じ但し書きを一分つけると、単独で読んだときの誇張を防げる。

### L2. 「TCA の `.run` の実装は両版で同一（推測。確度: 中）」は確認可能だった

依存キャッシュの git リポジトリで `git diff --stat 1.26.0 1.26.2 -- Sources/ComposableArchitecture` を実行したところ、差分は Documentation.docc の文書と `Internal/NotificationName.swift` の削除（52 行）だけで、`Core.swift` と `Effect.swift` には差分がない。§2 の表の行「Core.swift・Effect.swift は同一」と整合する。`.run` の実装は `1.26.2:Sources/ComposableArchitecture/Core.swift` の 157–159 行で `Task(name:priority:) { @MainActor [weak self] in … }` であり、文書の引用（TCA `Core.swift:159`）と一致する。「推測」としたのは保守的で誤りではないが、§2 の表の行の「両版の checkout を diff で確認」と同じ根拠で確定できる。

### L3. §2 の「各 suite は 0.023〜0.042 秒」は repeat-1.log の範囲と微妙にずれる

repeat-1.log の TCA の 8 suite は 0.027〜0.034 秒（`:222,231,235,241,246,248,250,252`）。0.043 秒は repeat-2.log、0.025 秒台は repeat-3・10 で出るので、0.023〜0.042 は複数回の範囲と見られる。出典が repeat-1.log 一つだと、範囲の取り方が読者に伝わりにくい。全体時間 0.035 秒（repeat-1.log:253）は正確。

### L4. §2 の「T03 では 1 ケースあたり 4 件の失敗になる」の出典の行番号が本文にない

§4 の歩 6 に「1 ケースあたり 4 件の失敗になる」とあるが、対応するログの行番号（1.26.2 の `tsan.log:417–443` など）が本文に挙がっていない。他の行は行番号付きで、この部分だけ推敲の密度が落ちている。数自体は `grep -c "recorded an issue"` = 16（1.26.2）・14（1.26.0）と t03 の 8 件（両 seed × 4 行）から確認できる。

### L5. §2 の「失敗したテストの Effect 本体は、どれも開始後に中断点を持たない」の T10 の出典

T03・T10 の本体として `StoreInputFixture.swift:139–145,199` が挙がっている。`:139–145` は T03 と T10 共通の fixture の `.run` で、T10 側の呼び出し経路は `Tests/StateCheckTCATests/StoreCoreIntegrationTests.swift` にある。fixture の本体が同期 `send` で済むこと自体は正しいが、T10 がこの fixture を使うことの出典が §2 にはない。検証の結果、T10（seed 2、maxSteps 2）の失敗は `tsan.log:314–330` で fixture の State 型と `submit(2)` が現れるので一致するが、文書としては一行の補足があると亲切である。

## 5. 確認できた主要な根拠（抜粋）

- 予算の型と既定値 2 秒: `Sources/StateCheckCore/System/TestSystem.swift:111–122`（コメント `:112–114`、既定 `:117`）。
- 予算の消費の始点と再判定: `Sources/StateCheckCore/Exploration/TrialRunner.swift:362–389`（`started = clock.now()` が `:366`、`awaitBoundary` が `:368`、`currentBoundary()` が `:372`、Core 自前の判定が `:380–381`、yield と残り予算が `:387–389`）。
- アダプターの時計と期限: `Sources/StateCheckTCA/EffectTracker.swift:13–20`（continuous）、`:125`（deadline）、`:132–135`（MainActor 上のタイマー）、`:210–223`（resolveObservers での budgetFailure 確定）、`:108`（以後の currentBoundary）。
- 「期限の証拠を残す」仕組み: `EffectTracker.swift:59–61,73–76,84–85`（コメントが `:74`）。
- 本体の登録と起動: `Sources/StateCheckTCA/StoreSystem.swift:134–138,145–156`。TCA の `.run` は `@MainActor` の Task（TCA `Core.swift:157–159`）。
- 診断が未起動と実行中を区別しないこと: `EffectTracker.swift:30,38,53,204–208`。
- 隔離期限の固定 2 秒: `EffectTracker.swift:166`、`StoreSystem.swift:85`。
- 失敗テストの本体: T03・T10 は `Tests/StateCheckTCATests/StoreInputFixture.swift:139–145`（respond は同期 `:94–100`）、T08 outside gate は空本体 `Tests/StateCheckTCATests/StoreIsolationTests.swift:260`、T07 expired は `Tests/StateCheckTCATests/StoreEffectTests.swift:319`。
- ログの実在と数値: 並列 TSan 1.26.2 は 36 テスト 4.105 秒 16 issues（`tsan.log:614`）、1.26.0 は 4.086 秒 14 issues（`1.26.0/tsan.log:611`）、直列は両版合格（`tsan-serial.log` 末尾 `:316` と `:320`）、T03 単独 TSan は 0.126 秒で合格（`tsan-focused-T03.log:28,30`）、通常並列は 0.035 秒（`repeat-1.log:253`）、最初の合格が 3.026 秒（`tsan.log:283`）、T07 は 1.26.2 だけ（`tsan.log:292–300`。1.26.0 の失敗一覧に T07 なし）、T08 起動前取消は両版（`tsan.log:309` と 1.26.0 の同形行）、T03 は 1 ケースあたり 4 件（1.26.2 は seed 2 と seed 0 の各 4 行）。
- 失敗が `.continuous()` と既定 2 秒のテストに限ること: 手動時計の T06・T08 期限系は並列 TSan でも合格（`tsan.log:583–606`）。
- TCA 1.26.0 と 1.26.2 のソース差: 依存キャッシュの `git diff --stat` で Documentation.docc と `Internal/NotificationName.swift` の削除のみ（§2 表の行どおり）。
- 文書の引用した DESIGN・カード: `docs/phase1/DESIGN.md:356,387,860,1085`、`docs/phase2/DESIGN.md:198,209,211,213,215`、`cards/PR-TCA1.md:181,252`、`cards/PR-TCA2.md:117,189,379` — すべて確認済み。

## 6. 推論と判定・推奨の評価

- **筋道。** 「MainActor の混雑で本体の開始が遅れ、期限の証拠が先に確定する」は、(i) 予算が送信から本体の終了までを壁時計で測ること（`TrialRunner.swift:366–368`、`EffectTracker.swift:125`）、(ii) 本体の起動が MainActor のジョブの順番待ちであること（TCA `Core.swift:157–159`）、(iii) `end()` が削除より先に `resolveObservers()` を呼ぶこと（`EffectTracker.swift:73–76`）、(iv) T08 outside gate の空本体が落ちたこと（`tsan.log:454–465` と `StoreIsolationTests.swift:260`）、の 4 点から導ける。空本体が落ちた点が本体の処理時間を原因から外す最強の証拠で、この証拠の使い方は適切である。
- **未確定点の扱い。** §4.1 に挙げた 4 点（混雑の内訳、未起動か期限後起動か、FIFO 前提、確認方法未実施）はいずれも実際に確定できない内容で、確度の自己評価（中〜高、中）と整合する。T08 起動前取消を「推測（確度: 中〜高）」と明示しているのも正直である。
- **判定 (b)。** 予算の契約は Core の公開既定値（`TestSystem.swift:117,121`）とアダプターの公開経路（`StoreSystem.swift:35`）だけで決まり、利用者の並列テストで同じ筋道が起こる。この「製品の問題」の付け方は妥当である。「誤判定ではなく誤検知」の根拠も確かめられる: 予算切れでは探索が最初の `.notQuiescent` で終わる（`docs/phase2/DESIGN.md:215`、`TrialRunner.swift:383–384`）ので、偽の合格にはならず、`isTimingDependent` と「Timing dependent: yes」の印も付く（`TestSystem.swift:152`、`IssueText.swift:68–71`）。
- **推奨。** 短期（A: 案内、TSan 直列の維持）は `cards/PR-TCA2.md:189,379` の判断済み事項と重複せず、中期（D の実装と E の実測）と後回し（C は Phase 1 D11、F は Phase 3）の順序は保守的で、停止条件（`cards/PR-TCA2.md:117`）に触れる項目をすべてユーザーの判断に回している。C のトレードオフ（失敗報告までの時間が同じ倍率で延びる）は `docs/phase2/DESIGN.md:215` の U2.6 (a) の扱いから正しく導いている。見落としは M1 の「起点を本体起動に移す」系の案だけで、これは Core 変更になるので C・E と同じ「ユーザーの判断」の枠に入る。推奨の方向性は変わらない。

## 7. 総評

事実の集め方が行番号付きで一貫しており、引用の正確さは確認した限り完全に近い。推論は「空本体でも落ちる」という反証可能な観察を軸に組まれていて、確度の自己評価と未確定点の明示も正直である。判定と推奨は既存の停止条件・判断済み事項を踏まえた保守的な構成になっており、受け入れられる。修正するなら M1（E の効果の限界と、起動起点の案の不在）を最優先にし、M2・L1 の表現の正確さを続くとよい。

## Codex の対応

- **M1 対応。** 案 E に、正の予算でタイマーだけが期限切れを確定する条件と、Core が `awaitBoundary` 後の再判定でまだ観測不能なら独自に予算切れを返す条件を追記した（`EffectTracker.swift:119–135,153–156,210–228`、`TrialRunner.swift:362–384`、`docs/phase2/DESIGN.md:211`）。案 E の影響先に T06 の観測期限テストを記載した。初稿の `StoreIsolationTests.swift:102` の T08 は隔離期限を検査するため、案 E の変更対象から外した。案 H として `tracker.start(id)` を起点にする案を追加し、Core の計時と残予算、観測契約、停止条件への影響と、採否はユーザーが判断することを明記した（`EffectTracker.swift:67–71`、`StoreSystem.swift:145–152`、`TrialRunner.swift:365–389`、`docs/phase1/DESIGN.md:387,860,1085`、`docs/phase2/DESIGN.md:209,213,318–322`、`docs/phase2/cards/PR-TCA1.md:181`、`docs/phase2/cards/PR-TCA2.md:117`）。
- **M2 見送り（判定の推定扱い）。** T03 の `result.verdict` と `detail` は両版のアサーション出力に直接記録されている。1.26.2 は `tsan.log:441,445`（seed 2）と `:569,573`（seed 0）、1.26.0 は `tsan.log:335,339`（seed 0）と `:372,376`（seed 2）。§2 の出典不足には対応し、T03 の判定と直接の出典を表に追加した。
- **L1 対応。** 1.26.2 の 0.035 秒と 4.105 秒は TCA テスト全体の比較として記載した（`repeat-1.log:253`、`tsan.log:614`）。個別の MainActor ジョブの時間は未計測とし、同じ所要時間から導いていた §4・§5 の待ち時間や発生頻度の推定も修正した。
- **L2 対応。** 依存キャッシュの `git show` で 1.26.0 と 1.26.2 の `Sources/ComposableArchitecture/Core.swift`・`Effect.swift` を照合した。両タグの `Core.swift:157–162` に同一の `.run` の Task 起動コードがあり、§4 では両版同一を確認済みの事実として記載した。
- **L3 対応。** 反復 1 に対象を明示し、1.26.2 の suite の範囲を 0.027〜0.034 秒に修正した。1.26.0 の範囲と両版の全体時間も記載した（1.26.2 の `repeat-1.log:222–253`、1.26.0 の `repeat-1.log:219–253`）。
- **L4 対応。** 両版とも T03 の seed 0・2 で各 4 件の Issue を確認し、§4 の手順 6 に各 4 行を引用した。1.26.2 の seed 2 は `tsan.log:417,439,447,450` で、後ろの 2 件はレビューの例示範囲より後にある。
- **L5 対応。** T10 が `StoreInputFixture.Run.makeStore(response: .matching)` を通る根拠（`StoreCoreIntegrationTests.swift:10–22`）を §2 に追記した。同期の `respond` と `.run` の呼び出しも `StoreInputFixture.swift:94–100,124–145,199` で照合した。

## G87 再確認

検証者は Pi（G87）。HEAD `ff47666`（旧 `2e7c69a`）上で `observation-budget-investigation.md` を `nl -ba` の行番号で読み直し、Codex が挙げたログの行と引用先のコードを実物と照合した。静的確認のみで、ビルド・テストは実行していない。

- **M1（解消）。** §6 の案 E の行（調査文書 104 行目）の効果欄に「待機から戻っても観測不能なら Core の自前判定が残る」が入った。続く本文（111 行目）は「タイマーが判定した時点でまだ観測不能ならアダプターが確定し、Core は `awaitBoundary` 後の `currentBoundary()` が観測不能で採用できる終端理由がなく、経過が予算以上なら `detail` なしの `observationBudgetExceeded` を作る」と明記しており、`TrialRunner.swift:372–381`（自前判定は `:380–381`、`detail` なしの `.init(code:)` が `:381`）と一致する。案 E の本文（109 行目）の「予算ゼロでは入口で即時判定する（`:119–122`）」は `EffectTracker.swift:119–122`（`:119` の `wallClock <= .zero` で `:120–121` の確定と通知）と一致する。表（104 行目）に影響先の T06（`StoreEffectTests.swift:225–252`、タイマーを止めて期限時点の未完了 ID を検査する `t06BodyEndingAtDeadlinePreservesUnfinishedIDs`）が記載され、隔離期限の T08 が外れたのは適切な入れ替えである。案 H（107 行目）は `tracker.start(id)` 起点の案として `EffectTracker.swift:67–71`・`StoreSystem.swift:145–152` を出典に追加され、Core の独自判定と残予算（`TrialRunner.swift:365–389`）、`docs/phase1/DESIGN.md:387` と `docs/phase2/DESIGN.md:209,213`・`cards/PR-TCA1.md:181` の契約見直し、停止条件**該当**と採否はユーザー判断を備え、停止条件の枠組みから外れていない。§1・§6.1 の推奨に案 H が列挙されていない点は軽微 N1 を参照。
- **M2（解消。Codex の見送り判断は正しい）。** 挙げられた 8 行を実物のログで確認した。1.26.2 の `tsan.log:441` は `result.verdict → .notQuiescent(... observationBudgetExceeded ...)`、`:445` は `detail → "effectBodiesPending, unfinishedEffectIDs=[1]"`（seed 2）、`:569,573` は同形（seed 0）。1.26.0 の `tsan.log:335,339`（seed 0）と `:372,376`（seed 2）も同形で、いずれも `StoreInputTests.swift:36` の `result.verdict == .passed` 失敗の展開に直接記録されていた。G82 が「判定そのものがログに現れない」としたのは、§2 の表が挙げていた `tsan.log:314–330,454–465`（T10・T08）を見ての指摘であり、T03 の行は指摘の範囲外にあった。Codex が T03 の判定行を特定して§2 の表（調査文書 23 行目）の出典に `tsan.log:439–446,567–574`・`1.26.0/tsan.log:333–340,370–377` を追加したため、推定扱いに落とす必要はなく、出典の追加で十分である。対応は正しい。同じ行の追記で、§2 の T10・T08 行（24 行目）に 1.26.0 の出典 `tsan.log:388–395,488–495` が加わったことも `nl -ba` で確認した（verdict が `:390,492`、`isTimingDependent` の失敗が `:396`）。
- **L1（解消）。** §1 の混雑の段落（調査文書 8 行目）は「TCA テスト全体の所要時間」「MainActor 外の処理とテストランナーの固定費を含む」「個々の MainActor ジョブの実行時間と混雑の内訳は未計測（§4.1）」に書き換えられ、単独で読んでも誇張でなくなった。§4 の歩 4（63 行目）の但し書きと矛盾しない。
- **L2（解消）。** §2 の表の差分行（27 行目）は「`Core.swift`・`Effect.swift` は両タグで同一」を `git show` での確認済みとして記載し、§4 の段落（71 行目）から「推測」の限定が外れた。G82 が依存キャッシュの `git diff --stat 1.26.0 1.26.2` で確認した内容（Documentation.docc と `Internal/NotificationName.swift` の削除のみ）と一致し、T07 や T03・T10 の揺らぎの説明（「行列の中での位置による揺らぎ」（推測、確度は中））はそのまま保たれている。
- **L3（解消）。** §2 の表の行（20 行目）は「TSan なしの並列（反復 1）」として 1.26.2 の suite を 0.027〜0.034 秒、1.26.0 を全体 0.048 秒・各 suite 0.034〜0.048 秒に修正した。反復 1 の実物を照合した: 1.26.2 の `repeat-1.log:222–253`（StoreSmoke `:222` が 0.027 秒、StoreCoreIntegration `:252` が 0.034 秒、全体 `:253` が 0.035 秒）、1.26.0 の `repeat-1.log` の Store suite は 0.034〜0.048 秒（全体は末尾行の 0.048 秒）。範囲と出典が一致する。
- **L4（解消）。** §4 の歩 6（65 行目）に両版・両 seed の 4 行ずつの行番号が入った（1.26.2 は `:417,439,447,450`〔seed 2〕・`:545,567,575,578`〔seed 0〕、1.26.0 は `:311,333,341,344`〔seed 0〕・`:348,370,378,381`〔seed 2〕）。実物のログで、各番号が coverage 比較・verdict・`deadEnds`・観測列の 4 件の Issue の先頭行であることを確認した。seed 2 の `:447,450` が G82 の例示範囲（`417–443`）の後ろに出るのは問題ない（レビュー側が連続範囲で書いたのが例示にすぎなかった）。
- **L5（解消）。** §2 の本体の一覧（31 行目）に「T03・T10 はどちらも `StoreInputFixture.Run.makeStore(response: .matching)` を使う」の出典が付き、T10 側は `StoreCoreIntegrationTests.swift:10–22`（`Fixture` の typealias が `:10`、`t10` が `run.makeStore(response: .matching)` を `:21` で使う）と一致する。`StoreInputFixture.swift:94–100`（同期の `respond`）、`:124–145`（`makeStore` と `.run` 本体の `send(.receipt(try respond(request)))` が `:141`）、`:199`（`storeInputResponse` の拡張）も確認した。

### 新規

- **N1（軽微）。** §1 の結論の推奨（調査文書 10 行目）と §6.1（113–117 行目）は、案 H が表に加わる前の文言のままで、「見直しの論点として残す」に挙がるのは C と F だけである。案 H は停止条件**該当**の Core 変更で、表では「採否はユーザーが判断する」とされているので、推奨の列挙に足りないだけで矛盾ではない。§6.1 の 3. に H を一語足すか、表の案 H の欄だけで済ませるかは文書量との引き合い。判定 (b)・推奨の方向性には影響しない。

### 総評

M1・L1〜L5 はすべて解消した。引用した行番号は、今回読んだ限り実物とすべて一致する。特に M2 について Codex が見送りの根拠として挙げた 8 行（1.26.2 の `tsan.log:441,445,569,573`、1.26.0 の `tsan.log:335,339,372,376`）は実在し、T03 の verdict と `detail` が直接記録されていたという主張は正しい。G82 の指摘は T03 を T10・T08 と同じ扱いで見たときの表の出典の話であり、判定を推定扱いに落とす必要はなかった。調査文書は判定 (b) と推奨（A → D → E の実測、C・F は後回し）を保ったまま、案 E の限界と案 H を足しており、停止条件の枠組みから外れる記述はない。残る点は軽微 N1（推奨の列挙に案 H がない）のみで、受け入れられる。

## N1 の対応（オーケストレーター）

§6.1 の 3. に案 H を加えた（「H（期限の起点を本体の起動に移す。Core と観測契約の変更で停止条件に当たる）」）。§1 の結論は推奨の方向を述べる段落で、案の列挙はしていないため変えていない。
