# Task J — Phase 1 設計の独立レビュー

対象は DESIGN.md と Phase1APISketch。行番号はレビュー時点のもの。

## 総評

**重大 5 件、中程度 12 件。** 公開シグネチャと Cart の呼び出しは Swift 6.4.2 の Swift 6 言語モードでビルドできた。再利用できる設計は、外部 Action の明示、3 値仕様と安定 ID、観測不能と違反の区別、主違反を維持した縮小、seed に依存しない具体トレース、TCA の別パッケージ化。公開前に、観測と試行の隔離、保存データの再生と秘匿の契約を確定したい。

固定の種類添字は Phase 0 の「保留の有無で操作の種類が変わる」問題に効き、丸め後の正規化は「同じ候補に複数の値が対応する」問題を減らす。値側の添字のずれと縮小の局所最小は残る。観測予算の実時間依存は、タイムアウトを明示して再試行しない設計で診断しやすくなる。判定そのものは依然として実時間に依存し、縮小候補のタイムアウトも最終結果に伝える必要がある。

Phase 2 は、対応する Effect の範囲を明示すれば Store ベースの Core 適合を目指せる。Phase 3 も、既存の Action 専用 API を維持し、Core 側に追加のイベント能力と入口を置けば、既存の呼び出し元や適合型を保てる見込み（推測）。スケッチで確認したのは型とリンクまでで、探索・縮小・再生本体およびアダプターとの接続は未実装である。

## 重大な問題

1. **観測判定とスナップショットの間に競合が残る。** DESIGN.md §3.1 L145–162、§6.1 L584–596 は `awaitBoundary` の結果を読むところまで型で保証するとしているが、同じ MainActor でも判定後に内部で中断して状態が更新される適合実装が書け、CONCEPT.md §5 L99–101・§9 L276–285 と Quiescence のキャンセル競合（quiescence.md L16–24）も入力直列化を要求するため、`snapshot()` の同期性を維持し、通知を受けた後の再判定と読取りを同じ同期区間に置くかアダプターがその区間で状態を確保する契約を置き、`.quiescent` の既定実装は同期専用と明記して中断・再開・キャンセルを回帰テストにする。
2. **factory と `tearDown` の現契約では、次の試行が前の処理を引き継ぎ得る。** DESIGN.md §3.1 L161、§3.4 L296–302、§4.4 L404、§6.4 L628 とスケッチの TestSystem.swift L27–43 では、初回観測前や `send` が一部を処理した後の失敗を「最後の境界が観測可能だったか」だけで区別できず、Phase 0 でも観測不能後に非協力 Task が残り得た（vertical-slice.md L86、tca-tasklocal.md L61–65）ため、作成済みシステムの終了理由と進行中の操作を表す文脈を決め、元試行を閉じてから縮小を始め、中断経路では入力・Action の配送と試行ごとの依存を先に切り離し、隔離を確認できない場合は次の候補・試行に進まない。
3. **破損した保存用選択列を正規の試行終了として扱い得る。** DESIGN.md §4.1 L348–370、§4.3 L391–397、§5.4 L559–573 とスケッチの Generation.swift L3–47、Exploration.swift L88–97 には可変の `stepEnds` やメタデータを検証する規則と途中枯渇用の公開理由コードがなく、たとえば 1 個の値に対する終端 `[2]` や値引きの途中で切れた列を「ステップを実行しない」で処理すると正しい終端との区別がつかないため、公開再生では版・ポリシー・固定種類の範囲・オフセットの単調増加と最終値・ステップごとの消費量を検査して理由付きで失敗させ、縮小内部の可変長候補には別の読取り規則を適用し、採用前に再実行で得た正規形を現最良と比較する。
4. **具体トレース再生の停止・再現条件が公開結果と噛み合っていない。** DESIGN.md §5.2 L448–458・L513–515、§5.4 L559–576 とスケッチの Trace.swift L110–135、Results.swift L204–217 では、期待値に停止位置や観測不能の理由がなく、途中の同一 ID を再現成功と数えるか、全件デコードの後半に破損があったとき何手を返すか、JSON 構文エラーやキャンセルをどの入口・停止理由から返すかが未定義であり、Phase 0 で確認した「5 手を渡して 4 手で止まる」ケース（vertical-slice-review.md L78–82）を曖昧に扱わないよう、期待値の必須項目と一致条件、0 手の初期違反、実行済みと観測済みの手数、デコードと実行の失敗の優先順位、公開 JSON 入口とキャンセルの停止理由を先に定める。
5. **Action の redaction を通しても同じ添付から値が復元され得る。** DESIGN.md §5.2 L498–518、§5.3 L544–549、§7.2 L664–666 では payload を落とした結果にも元・縮小後の選択列を埋め込むため、たとえば安定した ID カタログの添字から秘匿した ID を復元でき（CONCEPT.md §8 L219、vertical-slice.md L88）、仕様メッセージや診断詳細にも値を載せられるので、共有用出力ではトレース・選択列・観測値・自由文を一つの記録方針で制御し、秘匿ありの添付で復元可能な選択列を既定で省き、既知の秘密がすべての出力経路から消えることをテストする。

## 中程度の問題

1. **非 `Sendable` 対応が生成器と codec で途切れる。** DESIGN.md §3.1 L164–168、§3.3 L235–247、§5.3 L544–546 とスケッチの Generation.swift L71–94、Trace.swift L63–92 について、非 `Sendable` な状態を `Gen` が捕捉する例と UI オブジェクトの MainActor プロパティを codec が読む例は実際に Swift 6 で型検査に失敗したため、MainActor 限定で呼ぶ生成・変換クロージャに `@MainActor @Sendable` を付けるか対応範囲を明示し、その型で Cart 以外の公開 API 利用例をコンパイルする。
2. **重み・値域・生成棄却・ゼロ試行の動作が未定義。** DESIGN.md §3.3 L235–247・L262–266、§3.4 L273–301 とスケッチの Generation.swift L50–64・L89–107、Exploration.swift L65–70 は、負・ゼロ・合計がオーバーフローする重み、空の `element/oneOf`、負の配列長、`Int.min...Int.max`（幅は `2^64`）、seed 生成中の `rejected`、`runs == 0` の扱いを決めていないため、確率・描画・記録用の整数写像と入力検証を定義し、無効構成・生成器の失敗・全種類が無効な正規の行き止まりを分け、0 手の検査と 0 試行を区別する。
3. **P3 と P6 の記述では既知の局所最小に効く条件が足りない。** DESIGN.md §4.2 L376–387・§4.3 L393–395 の二分探索は違反の保存が非単調（例として 1 と 8 だけが違反）なら最小値を保証できず、Phase 0 の seed 9 の実測では第 3 ステップを削除して最初の完了の保留添字を 0 → 1 に上げると 4 手で違反を再現した一方、後続 2 ステップの payload はすべて 0 で P5 の交換・同時減少・減少と増加の組だけではその変更を直接作れないため、P3 を決定的な試行順のヒューリスティックと定義し、P6 で削除と局所的な単独増加・対象の再選択を組み合わせる回帰を置き、順序・重複除外・候補予算を固定する。
4. **`SyncSearch` の「4 手」が fixture の仕様から導けない。** DESIGN.md §4.1 L372、§4.5 L408–414、§4.6 L418–425 の State には表示を抑止する `isLoading` 相当の規則がなく、Phase 0 では新しい応答待ちの間は結果を非表示にするから 3 手の古い応答で違反せず（VerticalSlice の Search.swift L6–13・L43–64、Specification.swift L37–43）、さらに発行序数は削除後に再採番され、単一の `ActionKind.isEnabled(State)` に選択後の ID は渡らないため、表示条件と 4 手の下限を具体トレースで固定し、序数版は ID ごとの固定候補または payload 選択時の棄却を明示して、同一クエリ再発行を区別する独立したオラクルで両方式を測る。
5. **実時間の影響とキャンセルの優先順位が結果全体に伝わらない。** DESIGN.md §3.4 L296–308、§4.3–4.4 L397–404、§6.2–6.4 L600–627 の「同期システムでは判定を変えない」は任意の探索・縮小期限とは両立せず、観測タイムアウトで縮小候補を棄却しても最終の違反は `timingDependent` として扱われず、さらに `observerCancelled` と `incomplete(cancelled)` が競合するため、単調時計の期限・同時到達の優先順位・各チェック点（factory、send、観測、縮小、終了）と協力的な上限の意味を定義し、縮小中の時間依存も最終結果に伝え、同期・期限・キャンセルを制御時計か明示ゲートで検証する。
6. **配列順と `sortedKeys` だけでは結果 JSON のバイト一致を保証できない。** DESIGN.md §3.4 L304–308、§5.3 L544–549、§8.2 L702 の既定 Codable codec では、集合を含む Action の同一ペイロードが実際に 20 プロセスで 13 通りの順で符号化され、ユーザーの生成器・オラクル・codec も非決定的にできるため、決定性の前提をこれらの純粋性と安定順に限定し、可逆な安定 codec を使った別プロセスの T4 と、探索列・判定の一致を直接比較するテストを入れる。
7. **payload のワイヤ表現が宣言した整数と JSON の範囲を満たさない。** DESIGN.md §5.2 L460–467・L506、§5.3 L544–546 とスケッチの Trace.swift L37–60・L79–82 は「任意の JSON」「64 ビット ID」を掲げる一方で `UInt64.max` を `Int64` で表せず `Double` への退避では値を失い、列挙型ケース名の `Mirror` は任意の `Codable` Action の安定名の契約にならないため、符号なし整数・機械間での seed 往復・非有限数・null と payload 欠落・Action 名照合を v1 で定義し、安定名の指定と境界値／未知名の round-trip テストを用意する。
8. **フィンガープリントと試行 seed だけでは公開 API から単一試行を再現できない。** DESIGN.md §3.3 L265–266、§3.4 L295、§5.2 L506–517、§8.2 L702 とスケッチの Exploration.swift L3–8・L50–62、Results.swift L97–112・L183–196 は、前者について同一の名前・版でもカタログや `Gen` が変わる場合の版の更新責任が曖昧で、後者の `failingRunSeed` を master seed に設定すると再度 SplitMix64 で導出され、全試行の選択列の格納先も公開結果に見当たらないため、版を上げる変更と安定なフィンガープリント符号化を定め、単一試行の再生入口か元の試行番号と選択列による再生へ約束を揃える。
9. **Phase 2 の Store 接続と厳密な Effect 追跡の間に受け入れ条件が要る。** DESIGN.md §1.2 L38、§3.1 L159–169、§6.1 L584–596 に対し、Store の同期読取り・送信は適合可能だが、Phase 0 ではマーカーと待機件数による近似で誤境界が起こり、汎用ラップでは購読解除時の終了と `AsyncStream` 中継の Action 順が変わり、未計測の子 Task は計測点に達するまで見えなかった（tca.md L269–302、tca-tasklocal.md L51–86、CONCEPT.md §10 L306–315）ため、Phase 2 では Store と `@ObservableState` を使い、開始・終了・アダプター経由のキャンセルを追える Effect から対応し、未対応・帰属不明・長寿命とキャンセル完了不明を観測不能として検証し、協力的な Effect の生成時計測を Phase 3 の接続条件にする。
10. **Phase 3 の型と探索入口の所有モジュールが未定義。** DESIGN.md §2.1 L93–96、§3.2 L230、§4.1 L356、§5.2 L470–486、§6.1 L588–596 の内部の供給元は別ターゲットから直接実装できず、`TraceStep.action == nil` だけでは完了・仮想時間・キャンセルを復元できず、先に予約した v1 の完了 ID・照合材料が任意のまま公開されると後で必須化して版が変わる（CONCEPT.md §5 L99–101、§6 L116、§9 L254–285）ため、Core 所有の追加能力と対応する `explore/replay` オーバーロード・型付きイベント情報を最小のダミー Simulation ターゲットで通し、既存の Action 用アクセサを維持し、Phase 3 の受け入れ条件に入力の照合と同時刻の待機の解除順・途中の境界の扱いを入れる。
11. **PR の並行化を表と完了条件が支えていない。** DESIGN.md §9 L731–760 では PR-5 の仕様が PR-2 を使い、PR-6 の T1–T3・T7・T10 が PR-5 の fixture を使い、T1–T3 の `expectViolation` は PR-9、T4 の結果 JSON は PR-8、T9 の送信検査は PR-6 を要するほか PR-7 と PR-8 の結果型に接点があるため、先に試行ランナー・縮小／再生・結果型の境界とファイル所有を固定し、PR-4 を生成の単体検査、PR-5 を状態・reducer と仕様／生成器の追補、PR-6 を縮小なしの Core 検査までに分け、T4 の JSON と再生は PR-8、T1–T3 の Testing 経由確認は PR-9 に置き、T0 と Phase 2・3 の接続プローブを依存図へ反映する。
12. **Swift Testing の実行時受け入れ条件が曖昧。** DESIGN.md §2.3 L108–110、§7.2 L664–669、§8.2 L714 とスケッチの StateCheckTesting.swift L39–49、CartTests.swift L6–9 では、全テストが無効なので 1 件の issue と実際の添付からなる結果は未検証で、`withKnownIssue` だけでは添付の内容や codec が投げたときの挙動も確認できないため、失敗が既知の子テスト実行で issue 数・source location・JSON 添付の内容を検査し、codec 失敗時にも元の判定の issue を保持する規則と Swift Testing の出力設定を PR-9 の完了条件に含める。

## 軽微な問題

1. **coverage の `applied` の説明が実装式と食い違う。** DESIGN.md §3.5 L337 の「前二者の和」は列挙順だと `evaluated + satisfied` を指すが、スケッチの Results.swift L137–143 と CONCEPT.md §6 L147 に照らすと `satisfied + violated` なので、式を明記し、成立・違反・適用対象外が各 1 件の集計例を T10 に入れる。
2. **有効回数の分母が探索の境界数と一致するとは限らない。** DESIGN.md §3.3 L267、§3.4 L297–301、§8.2 L707–708 の「有効だった境界」には初期違反直後・手数上限・候補なしの境界が含まれるか未定義で、一度も生成されなかった種類のチェックも T10 に明示されていないため、「次の操作の選択を試みた境界」を集計単位として定義し、有効だが未生成の警告も検証する。
3. **Phase 1 の追加 API を小さくできる。** DESIGN.md §7.3 L675 の環境変数による上書きと §6.1 L592 の汎用供給元は初期の Action 専用利用に必須ではなく、前者は明示 seed で代替でき、後者は接続プローブで必要な境界を確認してから具体化できるため、環境変数のヘルパーと先行した抽象の公開を後送りし、固定の縮小パスも T11 の改善で寄与を示せる操作から採用する。
4. **予約と実装した機能の区別を公開 API に反映したい。** DESIGN.md §5.2 L470–486、§5.4 L574–578、§6.2 L603–616 の FNV-1a・ミリ秒単位・Phase 3 専用の定数は実データで未検証で、CONCEPT.md §8 L223 が求めるのは入力の記録と照合なので、Phase 1 では未知イベントの拒否と開いた理由コードを保証し、秘匿と正規化も含む完了照合の具体仕様を Phase 3 の受け入れ条件にする。
5. **Core 単独利用をコンシューマー側でも確かめたい。** DESIGN.md §2.1 L93–96、§8.2 L706 のルート依存グラフと import の確認は現パッケージには有効で、package-traits.md L168–185・L198–215 ではコンシューマーの依存解決とビルドを別々に確認したため、別パッケージ化を維持し、Phase 2 の受け入れ条件に Core だけを外部から宣言する小さな利用側パッケージの解決・ビルドを入れる。
6. **外部 Action の列挙は、生成クロージャを書く利用者の契約。** DESIGN.md §3.3 L235–238・L262、§8.2 L707 とスケッチの Generation.swift L127–134 の `Gen<Action>` は同じ型の内部応答にも値を作れ、TCA の公開 API から発生元は取得できない（tca.md L366–373）ため、T9 を fixture の利用者定義に対する検査と明記し、Phase 2 で列挙または述語により内部応答を除外する実例を検証する。

## 判断事項 D1〜D12 への意見

| 判断 | 意見 |
| --- | --- |
| D1（§10 L770、§2.2 L102–106） | **(b) を推奨。** 最低 macOS だけ 14 に落としたスケッチのコピーはビルドでき、Task 照合の要件は Simulation の厳密な境界に固有なので（CONCEPT.md §9 L280）、Core と Testing の下限は実機・対応 SDK の検証で決め、Simulation の API だけに利用条件を付ける。 |
| D2（§10 L771、§3.1 L164–169） | **条件付きで (a)。** MainActor で同期的に扱う値に一律の `Sendable` は不要だが、現スケッチの非隔離の `@Sendable` クロージャでは動的な非 `Sendable` 値が使えないため、中程度 1 の修正と値セマンティクスの条件を採用し、actor を越える結果は条件付き準拠とする。 |
| D3（§10 L772、§5.2 L446） | **(a) に賛成。** モジュール名は CONCEPT.md §4 L52–66 に沿うため、CONCEPT.md §16 L445 の名称・ライセンス確認を公開名とスキーマ識別子を固定する前の作業として PR 計画に置く。 |
| D4（§10 L773、§3.1 L162） | **現案に賛成。** MainActor と自由関数は Plain Swift・Store の実測に沿うため（CONCEPT.md §5 L84–91）、別 actor への一般化は後送りし、Phase 3 の追加入口が既存のシグネチャを保つことを確認する。 |
| D5（§10 L774、§3.4 L274・L295） | **(a) に賛成。** 既定の固定 seed は CONCEPT.md §3 L32 と合うため、探索の幅は明示 seed で増やし、master seed と試行 seed の使い方を公開 API で区別する。 |
| D6（§10 L775、§4.1 L358–372） | **(a) に賛成。** 種類の固定添字を守る拒否は種類の意味のずれを防ぐ一方、値の添字による対象変更は残るため、種類外・無効・不完全な列を別に定義し、状態依存の値を使う fixture で十分に縮むか測る。 |
| D7（§10 L776、§3.1 L145–160） | **(a) に賛成し、保証の説明に異論。** Store が同期で読めることは Phase 0 で確認済み（tca.md §5.3）だが、同期署名で除けるのは呼出側の読取り時の中断だけなので、判定と読取りの原子性をアダプターの契約に加え、決定時に CONCEPT.md §5 L78・L95–101 も揃える。 |
| D8（§10 L777、§3.1 L161） | **(a) に賛成し、隔離の保証に条件。** 作り直しは CONCEPT.md §5 L97 に沿うが共有依存や非協力 Task は factory の外に残れるため、毎回新しいシステムと依存を作る条件、失敗・キャンセル時の終了通知と隔離失敗時の停止を決めてから CONCEPT.md の `reset()` を更新する。 |
| D9（§10 L778、§6.4 L628） | **(a) に条件付きで賛成。** 判定前に依存失敗を注入するとアプリの状態が進むことは Phase 0 で確認済み（vertical-slice-review.md L84–87）なので、拒否時は結果を先に確定し、終了時に拒否済み待機も一度だけ安全に解放できる型付きの協力契約と、その後の Action 配送の遮断を決める。 |
| D10（§10 L779、§8.3 L719–721） | **(a) に賛成。** Phase 0 は Linux 未検証（SUMMARY.md L85–91）なので、Swift のバージョンと Core／Testing の確認範囲を CI に明記し、Testing の添付・プラットフォーム固有箇所とは別に Core の合否を確認できるようにする。 |
| D11（§10 L780、§3.4 L273–280） | **暫定値として賛成。** Phase 0 は 200 → 5,000 候補でも 21 seed が残ったため（vertical-slice-review.md L48–60）、既定の 1,000 候補は修正した fixture の分布・実行コストで見直し、観測 2 秒と同期・非同期の上限の意味を分けて記載する。 |
| D12（§10 L781、§4.5 L408–414） | **95% は暫定目標として賛成。** Phase 0 の 177/200 と同期 fixture の率は候補空間が異なり直接比較できないため、固定した条件で検出率と検出済み中の最短到達率を別に示し、既知の seed 9 型の回帰と fixture ごとの比較を先に合格条件にする。 |

## 確認できたこと（実行したコマンドと結果つき）

- `xcrun swift --version`、`xcodebuild -version`、`sw_vers` を実行。Apple Swift 6.4.2、Xcode 27.2（27B52）、macOS 27.2.1、arm64。
- 指定のクリーンビルドをリポジトリルートから実行し、終了コード 0、警告・エラー 0、3.70 秒。マニフェストは tools-version 6.2、`swiftLanguageModes: [.v6]`（スケッチの Package.swift L1–2・L25）。

  ```sh
  s="$TMPDIR/statecheck-task-j.cdGvtz"
  export CLANG_MODULE_CACHE_PATH="$s/clang"
  xcrun swift build --build-tests --disable-sandbox \
    --package-path Spikes/Phase1APISketch --scratch-path "$s/sketch-verified" \
    --cache-path "$s/cache" --config-path "$s/config" --security-path "$s/security"
  ```

- 同じパス指定で `xcrun swift test --disable-sandbox --package-path Spikes/Phase1APISketch` を実行。終了コード 0、Cart の 3 件とも `.disabled` によりスキップ。
- `xcrun swift test --disable-sandbox --package-path Spikes/VerticalSlice` と `xcrun swift test --disable-sandbox --package-path Spikes/Quiescence` を、ビルド・キャッシュ・設定・セキュリティの各パスをそれぞれ `$TMPDIR` に指定して実行。VerticalSlice は 11 件、Quiescence は 13 件が合格し、警告・エラー 0。
- `xcrun swift test --disable-sandbox --package-path "$s/slice-sweep" --scratch-path "$s/slice-sweep-build" --cache-path "$s/cache-sweep" --config-path "$s/config-sweep" --security-path "$s/security-sweep" --filter taskJSweep` を実行。VerticalSlice の一時コピーで seed 0〜199 の 200 件すべてが違反を検出し、候補上限 200 では 4 手 177 件、5 手 7 件、6 手 11 件、7 手 2 件、8 手 1 件、10 手 2 件。未到達 23 件中 8 件が予算を使い切り、上限を 5,000 に上げても 21 件が未到達。seed 9 は 49 候補で 5 手に固定され、`[0,1,0,0,0,1,1,0,0,1,0,0]` の第 3 ステップを削除し続く最初の完了の添字を 1 にすると、同じ仕様 ID の 4 手の違反を再現した。
- `xcrun swiftc -swift-version 6 -module-cache-path "$s/probe-cache" -typecheck -I "$module" "$s/ActorPayload.swift"` を実行（`module` は指定ビルドが生成した StateCheckCore モジュールのディレクトリ）。終了コード 1、スケッチの `Gen` が非 `Sendable` State を捕捉できず、`TraceCodec` が MainActor プロパティを読めないことを確認した。両クロージャを `@MainActor @Sendable` にした独立の縮約例 `ActorPayloadIsolated.swift` は同じ Swift 6 型検査で終了コード 0。
- `xcrun swiftc -swift-version 6 -module-cache-path "$s/probe-cache" -parse-as-library "$s/Boundary.swift" -o "$s/boundary" && "$s/boundary"` は終了コード 0、`classifiedAt=0 snapshot=1`。同じ MainActor 上で `awaitBoundary` の判定後に意図的に中断し、戻った直後に同期で読んだ状態が判定時と違う適合形を再現した。
- `xcrun swiftc -swift-version 6 -module-cache-path "$s/probe-cache" "$s/Serialization.swift" -o "$s/serialization"` は終了コード 0。バイナリの 20 回の別プロセス実行で、`JSONEncoder.sortedKeys` を使っても `Set<String>` を含む Codable Action に 13 通りの出力があり、`UInt64.max` の `Int64(exactly:)` は `nil`、隣接する 2 個の整数 `2^53` と `2^53 + 1` の `Double` は一致した。
- `CLANG_MODULE_CACHE_PATH="$s/clang" xcrun swift build --build-tests --disable-sandbox --package-path "$s/macos14" --scratch-path "$s/macos14-build" --cache-path "$s/cache-macos14" --config-path "$s/config-macos14" --security-path "$s/security-macos14"` を実行。最低 macOS だけ 14 に変更したスケッチの一時コピーで終了コード 0、警告・エラー 0。macOS 14 実機、その他の Apple OS、Linux、TCA 統合、Phase 1 の探索・縮小・再生本体は今回の実行確認の範囲外。
- `shasum -a 256 -c "$s/input.sha256"` は DESIGN.md とスケッチの Swift ファイルすべてが一致し、`git status --porcelain=v1 --untracked-files=all` の追加はこのレビュー文書 1 件だった。
