# FINDINGS-untested-forms のレビュー（G58）

D54 が T11 の未検証の 4 形（`ifLet`／`forEach`／`.merge`／明示的な `.cancel(id:)`）について追加した試作と [FINDINGS-untested-forms.md](FINDINGS-untested-forms.md) の静的レビュー。ビルド・テストは実行していない（実行結果は [.build/agent-reports/D54-build.txt](../../../.build/agent-reports/D54-build.txt) の両版 11 テスト・4 スイート合格、警告 0 を信用する）。前提として PR-TCA1 の §3・§5.2、DESIGN の U2.2・U2.5、TCA 1.26.2 の checkout（`377da40`、`Spikes/TCAAdapter/.build/checkouts/swift-composable-architecture`）のソースを照合した。

## 検証して裏付けを取れたこと

- **テストが主張を検査している。** 各テストは 4 経路（従来・ネイティブ製品・型付き製品・試行）のスナップショット一致に加えて、絶対値の検査を持つ。`ifLet` は `childSteps == 2` と親イベント列（`ComposedFormTests.swift:39-42`）、`forEach` は `steps == [0: 2, 1: 2]` とイベント列（`82-86`）、`merge` は `applied == ["A:A-result", "B:B-result"]`（`152`）、`cancel(id:)` は `finishes == ["A:true"]`・`applied` 空・`status == "cancelled"`（`219-224`）。4 経路が同じ誤った値で一致して偽合格になる抜け道はない。
- **試行の観測主張は各テストの `gate.events` の検査と一致する。** (a) は `register 0 → start 0 → send 0 → end 0`（`43`）、(b) は 2 要素で各 2 回（`87-90`）、(c)(d) は `.unobserved` のみ（`155-156`、`230-232`）＋依存の開始 0 件（`157`、`229`）。
- **時間依存がない。** `GatedSearch` actor の continuation で開始と解放を確定同期し（`ComposedFormTests.swift:305-339`）、sleep がない。merge の応答順は `applied.sorted()` で並べ替えているので順序の非決定性に弱くない（`279-281`）。
- **TCA ソースの行番号参照は 3 点とも正しい**（1.26.2 checkout で確認）。
  - `IfLetReducer.swift:228-229`（子 Effect を `._cancellable(id: NavigationID)` で包む）＝FINDINGS 31 行の参照どおり。
  - `IfLetReducer.swift:169-186`・`ForEachReducer.swift:199-213`（子 nil 化・要素消失で `._cancel(id: NavigationID)`）＝同上。
  - `ForEachReducer.swift:120-130`（`forEach` が `CaseKeyPath<Action, IdentifiedAction<ID, ElementAction>>` を要求）＝FINDINGS 21 行・33 行の IdentifiedAction 制約の根拠どおり。
  - `Effects/Cancellation.swift:106-117`＝FINDINGS 23 行の「生成時取消」の参照。「生成時点で取消を実行する」は正しい。`Effect.publisher(_ createPublisher:)` は生成時にクロージャを即実行する（`Effects/Publisher.swift:8-10`）ので、`cancel(id:)` の publisher クロージャ内の取消（`Cancellation.swift:109-114`）は Effect を作ったその場で走る。型付き製品が raw Effect を Action 処理中の `asEffect()` で作る規則（`TypedComposedProduct.swift:172-179`、`NativeComposedProduct.swift:74-78`）は取消のタイミングを TCA と一致させている。
- **子先・親後の順序の主張は TCA の実装と一致する。** `IfLetReducer.swift:156/161`（子を先に reduce、親は後）、`ForEachReducer.swift:197/200`。共有遷移と試行の書き直しも同じ順序で、親イベントが「`child steps=1/2`」を記録することで順序の逆転を検出できる。
- **橋に足りないもの 5 点のうち 1・2・4・5 はコード上で正しい。** `MigrationEffect.Storage` の 4 網羅（`MigrationEffect.swift:22-27`）で join と ID 取消の型付き表現がないこと、`UnobservedReason` が `MigrationEffect<Action>` の入れ子型で Action をまたげないこと（`MigrationEffect.swift:8-11`、`TypedComposedProduct.swift:20-23`）、`forEach` の IdentifiedAction 制約は確認できた。3 はソース観察と FINDINGS 31 行が明示しており虚偽はない。
- **移行の不自然さはない。** 製品側は TCA の合成演算子をそのまま使い、内側の `Reduce` だけ共有遷移から組み立てる（`NativeComposedProduct.swift:7-27, 29-49`、`TypedComposedProduct.swift:45-61, 93-109`）。試行側は 1a の `scopedTrialTransition`（`TypedProduct.swift:57-86`）と同じ「ルート遷移で子・要素の分岐を経由する」書き直しで一貫しており、T11 の問い（既存 reducer を包まずに移せる）に沿う。`forEach` の `IdentifiedAction` への変更は D54 報告の「第 2 回：`action:` が `IdentifiedAction` を要求」のコンパイル由来の差分で、FINDINGS 21 行の経緯記述と一致する。
- **README の追記は正確。** 11 テスト・4 スイート（`README.md:37`、D54-build.txt と一致）、`FINDINGS-untested-forms.md` と追加 4 テストの説明（`README.md:8`）は内容どおり。「追えるかを記録する」は疑問形で、merge/cancel を「追える」とは言っていない。

## 重大

なし。

## 中程度

1. **新規コードの iOS Simulator 向けビルド確認の記録がない。** D54-build.txt は macOS のテスト実行のみで、README の iOS 手順（`README.md:29-49`）は 1a 時点（既存 7 テスト）の記録のまま。カード §5.2 の 1a の行は「両版で macOS 14 と iOS 17 Simulator 向けの試作をビルド」まで記録しているので、新規 4 形を加えたソースでも同じ確認をしてから §5.2 に反映するか、未実施を明記するべき。本レビューは静的のみのため、iOS ビルドが通るかは未確認。
2. **TCA 製品と試行の「子状態が nil のまま子アクションが来る」経路の扱いの差が未記録。** TCA の `ifLet` は子状態が nil の子アクションで `reportIssue` する（`IfLetReducer.swift:193-222`）が、試行の `ifLetTrialTransition` は子遷移を飛ばして親遷移だけを実行する（`TypedComposedProduct.swift:63-77`）。テストはこの経路を走っていないので FINDINGS の結論自体は正しいが、「透過追跡の契約」を議論するときに効いてくる差なので、橋に足りないもの 3（FINDINGS 31 行）に併記する価値がある。

## 軽微

1. **未走行経路の限定を結果表に足すとより正確。** (a) は present のみで dismiss（子→nil と TCA の自動取消）を、(b) は要素の削除を試していない。FINDINGS 31 行が「本試作では未実行。ソース上の観察」と明示しているので言い過ぎではないが、結果表 (a)(b) の「追える」の列に「テストで走らせたのは present／追加と要素アクションのみ」という限定があると読み違えを防げる。
2. **`MergeFeature`・`CancellationFeature` だけが `package struct` で、ほかの fixture は `package enum`**（`MergeFeature.swift:11`、`CancellationFeature.swift:10` 対 `IfLetFeature.swift:8`、`RowListFeature.swift:15`）。動作への影響なし、一貫性のみの指摘。
3. **(c) のテストで `gate.pending.isEmpty` を直接検査していない**（`ComposedFormTests.swift:152-157`）。`gate.events == ["unobserved"]` と本体の登録が起きていないことから間接的に保証されるが、(d) の `232` と対称に検査するとよい。
4. **「変える必要がある」（FINDINGS 21 行）は現行の `forEach` API の制約としては正確**だが、合成を `forEach` 以外で組み直す（手書きの要素合成など）場合には当てはまらない。「この `forEach` を使う限り」の限定があると、移行ガイドに写すときに誤解がない。
5. **テスト内の `print`（`ComposedFormTests.swift:47, 93, 158, 234`）**は記録目的と考えられるが、FINDINGS に結果を写し終えたあとの扱い（残す・消す）を決めておくとよい。

## 総評

4 テストは FINDINGS の結論（ifLet／forEach は試行で追跡できる、merge／cancel(id:) は製品は動くが試行では `.unobserved`）を偽合格なしに裏付けている。TCA ソースへの行番号参照 3 点は 1.26.2 の checkout でそのとおりであり、「生成時取消」のやや踏み込んだ主張も `Effect.publisher` の即時実行で正当化できる。移行版は T11 の問い（既存 reducer を包まずに移せる）に沿っており、試行側のルート遷移への書き直しは 1a の `Scope` の試作と一貫している。FINDINGS の「橋に足りないもの 5 点」と U2.5 (b)／U2.2 (b) の要否判断はコード・テスト・DESIGN・カードの記述に照らして正確で、言い過ぎ（テストで示していないことの断定）は見つからなかった。iOS ビルドの確認の欠落（中程度 1）と nil 子アクションの扱いの差（中程度 2）を補えば、そのまま §5.2 に反映できる水準。

## カード §5.2 に反映すべき要点

1. T11 の結論表に 4 形の行を追加する。`ifLet`／`forEach`：対象分岐を共有遷移へ移し、試行側で合成をルート遷移に書き直せば `Scope` と同じ扱いで生成時登録・送信・終了を追える。U2.5 (b) 不要。`.merge`／明示的な `.cancel(id:)`：製品は `.unobserved` の遅延生成で意味を保つ（生成時取消の規則を含む）が、試行では `.unobserved` で観測不能。追跡まで求めるなら U2.2 (b) と U2.5 (b) の再判断が必要。
2. 「既存合成を無改修で透過追跡する」要件には (b) が要る、という限定（FINDINGS 39 行）をそのまま残す。
3. 移行差分として `forEach` の `IdentifiedAction` 制約（`case row(id:action:)` → `case rows(IdentifiedAction<…>)`）を移行ガイドの材料として記す。
4. 新規ソースの iOS Simulator 向けビルドを確認して記録するか、未実施を明記する。
5. 未走行経路（dismiss／要素削除、nil 子アクションで TCA は `reportIssue`・試行は黙って親遷移のみ）を透過追跡の未解決点として明記する。

## D59 の対応

- **中程度 1（iOS Simulator 向けビルドの記録）: 対応。** [FINDINGS-untested-forms.md](FINDINGS-untested-forms.md) の結果節と再現節、[README.md](README.md) の iOS 手順節に、11 テストの現行ソースで両版をビルドした結果を記録した（2026-12-07、1.26.0・1.26.2 とも警告 0・エラー 0、iPhoneSimulator 27.2 SDK、Xcode 27.2、Swift 6.4.2、lockfile は実行前後で `cmp` 一致）。README の iOS 手順が追補の 4 テストを含む現行ソースにもそのまま当てはまることを明記した。確認したのはビルドまでで、iOS Simulator での実行は未確認と書いた。
- **中程度 2（nil 子アクションの扱いの差）: 対応。** FINDINGS の「橋に足りないもの」3 に併記した。TCA の `ifLet` は子状態が nil の子アクションで `reportIssue` し（`IfLetReducer.swift:193-222`）、試行の `ifLetTrialTransition` は子遷移を飛ばして親遷移だけを実行する（`TypedComposedProduct.swift:63-77`）。テストはこの経路を走らせていないことも書いた。カード §5.2 にも未解決点として記す。
- **軽微 1（未走行経路の限定）: 対応。** 結果表 (a)(b) の「追えるか」の列に、テストで走らせたのは present／要素の追加と子・要素アクションのみで、dismiss／要素の削除は未走行であることを加えた。
- **軽微 2（`package struct` と `package enum` の不統一）: 不対応（ソースは変更せず、理由を記録）。** `MergeFeature` と `CancellationFeature` は遷移の `@Dependency(\.searchClient)` をインスタンスで読むため `package struct` が要る。enum に揃えるには依存を引数や静的アクセスへ変えることになり、テストの `withDependencies` で注入する現在の比較条件が変わる。動作への影響はない一貫性のみの指摘なので、型の種類は依存の制約に従わせ、FINDINGS の「実装上の注記（D59）」に理由を残した。
- **軽微 3（(c) の `pending` の直接検査）: 対応。** `mergeRunsInBothProductsButIsUnobservedInTheTrial` に `#expect(gate.pending.isEmpty)` を加え、(d) と対称にした。
- **軽微 4（「変える必要がある」の限定）: 対応。** FINDINGS の (b) の行と「橋に足りないもの」5 に「この `forEach` を使う限り」の限定を加え、要素の合成を手書きするなど `forEach` 以外で組み直す場合は当てはまらないと書いた。
- **軽微 5（テスト内の `print`）: 対応（削除）。** 記録していた値は FINDINGS の表に写したので、`ComposedFormTests.swift` の 4 つの `print` を削除した。扱いは FINDINGS の「実装上の注記（D59）」に記した。
- **カード §5.2 への反映: 対応。** T11 の結論表に 4 形の行を追加し、「既存合成を無改修で透過追跡する」要件には (b) が要るという限定、`IdentifiedAction` の移行差分、iOS Simulator 向けビルドの記録、未走行経路と nil 子アクションの差を記し、FINDINGS へのリンクを付けた。1a の記録行の「未検証」も追補の結果を指すように更新した。
- **ビルドとテスト。** 軽微 3・5 でテストソースを変えたため、D59 REBUILD として両版でビルド・テストを実行した。1.26.0・1.26.2 とも 11 テスト・4 スイート（`ComposedFormTests` の 4 テストを含む）が合格し、警告 0、lockfile は不変だった（`.build/agent-reports/D54-build.txt`、2026-12-07）。本節の対応はこの結果で確定する。

## G60 再確認

D59 の対応を静的に確認した（ビルド・テストは実行せず、`.build/agent-reports/D54-build.txt` の両版 11 テスト・4 スイート合格・警告 0 とオーケストレーターの報告にある iOS Simulator 向けビルド成功を信用する）。

- **中程度 1（iOS Simulator 向けビルドの記録）: 解消。** [FINDINGS-untested-forms.md](FINDINGS-untested-forms.md) 25 行の「iOS Simulator 向けビルド（2026-12-07）」と再現節 56 行、[README.md](README.md) 39・50 行、カード §5.2 の結論表の上の段落に、11 テストの現行ソースで両版をビルドした記録がある（iPhoneSimulator 27.2 SDK、Xcode 27.2、Swift 6.4.2、警告 0・エラー 0、lockfile は `cmp` 一致）。確認したのはビルドまでで実行は未確認と明記しており（カード側と README 50 行）、言い過ぎはない。README 37 行の macOS の記録も「D59 でテストに加えた検査と `print` の削除の後も両版で再確認」と D54-build.txt の内容と一致する。
- **中程度 2（nil 子アクションの扱いの差）: 解消。** FINDINGS 33 行（「橋に足りないもの」3）に併記され、カード §5.2 の限定段落にも「TCA の `ifLet` は `reportIssue` し（`IfLetReducer.swift:193–222`）、試行の `ifLetTrialTransition` は子遷移を飛ばして親遷移だけを実行する（`TypedComposedProduct.swift:63–77`）」とある。両参照を実地で確認した。`IfLetReducer.swift:193–222` は `guard state[...] != nil else { reportIssue(...) }` のどおりで、`TypedComposedProduct.swift:63–77` の `ifLetTrialTransition` は 68 行の `if case .child(let childAction) = action, var childState = state.child` で子状態が nil のとき子遷移を飛ばして 73 行の親遷移だけを実行する。テストがこの経路を走らせていないことも両方に書いてある。
- **軽微 1（未走行経路の限定）: 解消。** FINDINGS 20 行（(a)）と 21 行（(b)）の「追える」列に「テストで走らせたのは present と子アクションのみ。dismiss は未走行」「要素の追加と要素アクションのみ。要素の削除は未走行」とあり、カード §5.2 の `ifLet`・`forEach` の行と限定段落にも同じ限定がある。
- **軽微 2（`package struct` と `package enum` の不統一）: 不対応・理由は妥当。** ソースは変更されていない（`MergeFeature.swift:5`、`CancellationFeature.swift:6` は `package struct` のまま）が、両者ともインスタンスプロパティで `@Dependency(\.searchClient)` を保持する（`MergeFeature.swift:41`、`CancellationFeature.swift:46`）ため struct が必要で、enum への統一は依存の取得経路を変える。理由は FINDINGS 39 行の「実装上の注記（D59）」に記録済みで、動作に影響しない一貫性のみの指摘を理由付きで残す判断として妥当。
- **軽微 3（(c) の `pending` の直接検査）: 解消。** `ComposedFormTests.swift:155` に `#expect(gate.pending.isEmpty)` が加わり、(a) 44・(b) 90・(c) 155・(d) 230 の 4 テストすべてで対称になった。D54-build.txt で両版とも合格。
- **軽微 4（「変える必要がある」の限定）: 解消。** FINDINGS 21 行（(b) の表内）と 35 行（「橋に足りないもの」5）に「この `forEach` を使う限り」「`forEach` 以外で組み直す場合は当てはまらない」の限定がある。カード §5.2 の `forEach` 行も「（`forEach` を使う限り。`ForEachReducer.swift:120–130`）」と限定している。
- **軽微 5（テスト内の `print`）: 解消（削除）。** `ComposedFormTests.swift` から 4 つの `print` は消えた（grep で確認）。残存する `print` は既存の `IsolationTests`・`ExecutorTests`・`MigrationTests` のみで、指摘の対象（追補の `ComposedFormTests`）の範囲外。削除の経緯は FINDINGS 40 行に記録されている。
- **カード §5.2 の追記は FINDINGS・テスト・TCA ソースと一致し、言い過ぎはない。** 追加された 4 形の行は FINDINGS 20–23 行の結果表と内容が一致する（(a)(b) は「試行で追える」＋未走行経路の限定、(c)(d) は「製品は可・試行は `.unobserved` で状態または観測の証拠が成立しない」の区分を保持し、追跡できたことを言っていない）。参照行番号を 1.26.2 の checkout で確認した: `IfLetReducer.swift:228–229`（229 の `._cancellable`）、`169–186`、`193–222`（reportIssue）、`ForEachReducer.swift:199–213`、`120–130`、`Effects/Cancellation.swift:106–117`、`TypedComposedProduct.swift:63–77`。iOS ビルドの記録は「実行は未確認」と結び、「既存合成を無改修で透過追跡する要件は未検証で、要件にするなら (b) が要る」と 1a の文言を強めすぎずに更新している。既存の 1a・1b の記録は壊していない: 1a の isolation ビルドの行は不変で、「両版の macOS 実行は各 7 テスト合格」には「（1a 時点。追補の 4 形を加えた現行ソースでは各 11 テスト）」という補足だけが加わり、1b の各行は未変更。`Scope` の行の末尾も「試作の実行範囲外」から「追補の試作で確認した（下表）」への置き換えのみ。
- **小さな残り（対応不要の観察）。** FINDINGS 20 行（(a)）の U2.5 のセルは「(b) と U2.2 の拡張が要る」、カード §5.2 の `ifLet` 行と限定段落は「(b) が要る」まで。矛盾ではない（カードの記述が誤りではない）が、FINDINGS 33 行の自動取消の議論（ID 取消の再現は U2.2 の領域）とつなげるなら、カード側にも U2.2 への言及を足せる。透過追跡の契約を次に決めるときの材料として覚えておく程度の差。
- **総評。** D59 の対応は指摘どおりに反映されており、中程度 1・2 と軽微 1・3・4・5 は解消、軽微 2 は妥当な理由付きの不対応。カード §5.2 の追記は FINDINGS・テスト・TCA ソースのどれとも矛盾せず、未走行経路と iOS 実行の未確認を過大声称なしに記録している。新規の問題は見つからなかった。1a の記録との整合も保たれており、§5.2 はこのままでよい。
