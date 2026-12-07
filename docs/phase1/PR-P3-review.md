# PR-P3（Phase 3 の接続プローブ）の実装レビュー

- 対象: `main`（`b7047f3`（旧 `63ca61a`））からの未コミット差分。`Sources/StateCheckCore/Simulation/SimulationProbeSPI.swift`、`TaskIdentity.swift`、`Tests/StateCheckSimulationProbeTests/`、`docs/phase1/connection-probes-P3.md`、既存ファイルの差分。
- 方法: `docs/phase1/cards/PR-P3.md`、`docs/phase1/cards/P2-P3-cards-review.md`、実装報告（X22）、`git diff`、新規ファイル、`docs/phase1/DESIGN.md` §11.2、既存の `TrialRunner.swift`・`TestSystem.swift`・`ReplayRunner.swift`・`Documents.swift` を照合した。ビルドとテストは指定のスクラッチで実行した。
- 実行: `xcrun swift build --build-tests --disable-sandbox --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-d24` は成功。`xcrun swift test --disable-sandbox --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-d24` は成功。追加で `--filter SimulationProbeTests`（6 件）、`--filter TraceTests`（32 件）、`--filter TraceWireTests`（33 件）も成功した。
- 限界: 公開シンボルグラフの独立再抽出は、このレビューでは実行していない（作業ディレクトリ外への出力作成が環境に拒否されたため）。報告の数値と、ソース上の公開宣言を目視で確認した。以下の「報告の方法」の評価は、その範囲の判断である。

## 総評

カードと P2-P3 カードレビューの修正点は、実装に入っている。特に重大 1 の非同期版 `withUnsafeCurrentTask` による所有 Task の照合（`TaskIdentity.swift:1-15`）と、新しい問題 1 の「完了イベントの照合を `steps` への追加前に行う」順序（`TrialRunner.swift:232-240`）は満たしている。`sentStepCount` も不一致時に 1 のままで、テストと一致する。既存の Action 専用経路の C2、追加、送信、観測の順は、共通ヘルパーへの抽出後も保たれている。

重大な問題は見つからなかった。中程度として、SPI 再生の不一致判定が C2 の中断確認より先に評価される点を挙げる。軽微として、新しい検証分岐のテスト不足、SPI 再生での `kindName` の扱い、`connection-probes-P3.md` の行番号と SPI 陽性対照の記録、`Trace.document` にイベントステップを渡した場合の扱いを挙げる。

## 重大な問題

- なし。カードの重大 1（Task 照合）と、P2-P3 レビューの「修正の確認」の新しい問題 1（照合順序）・2（`sentStepCount` の読み替え）は、実装とテストで解消している。

## 中程度の問題

1. **SPI 再生のイベント不一致判定が、C2 の中断確認より先に評価される。**
   - 箇所: `Sources/StateCheckCore/Exploration/TrialRunner.swift:234-237`（`availableSimulationEvents().contains` による照合）と、`Sources/StateCheckCore/Exploration/TrialRunner.swift:324-327`（`performStep` の C2）。
   - 根拠: カード §3.2 の 3 は「照合はステップを `steps` に追加する前」と定めるが、4 の C2 との順序は定めていない。実装では不一致なら C2 を評価せずに `.invalidTrace(probe.eventMismatch)` を返すため、キャンセル済みの試行では `.incomplete(.cancelled)` ではなく `.invalidTrace` が優先される。既存の `.trace` 経路は factory 前の入力検査が C1 より先なので「入力不正優先」とも読めるが、この新経路は factory 後・実行中に検査する点が異なる。挙動は実装の順序から確実に生じ、テストでは確認されていない。
   - 修正案: C2 を先に評価してから照合する（例えば `performStep` に照合用クロージャを渡し、中断確認後に照合して追加前に返す）か、カードに「入力不正は中断より優先する」と明記する。

## 軽微な問題

1. **新しい `invalidSimulationTrace` の `unknownStepKind` と「`kindName` が非 nil の完了ステップ」の分岐がテストされていない。**
   - 箇所: `Sources/StateCheckCore/Simulation/SimulationProbeSPI.swift:62-75`。テストは `Tests/StateCheckSimulationProbeTests/SimulationProbeTests.swift:85-120` で malformed と、既存 `replay` 側の `unknownStepKind` を確認するだけである。
   - 根拠: カード §3.2 の 3 は、未知の種別を `.unknownStepKind`、既知種別で `kindName` が非 nil の完了ステップを `.malformedDocument` とする。SPI の `replay(simulationTrace:)` の新しい default 分岐と `kindName` 条件は、実装にあるがテストがないため、将来の変更で壊れても気づけない。
   - 修正案: `TraceStep(action:)` の `kind` を未知の `TraceStepKind(rawValue:)` にしたケースと、`TraceStep(simulationEvent:)` の `kindName` を非 nil にしたケースを追加し、それぞれのコード・位置・factory 未呼び出しを確認する。

2. **SPI 再生の Action ステップで、記録済みの `kindName` が落ちる。**
   - 箇所: `Sources/StateCheckCore/Exploration/TrialRunner.swift:245`（`TraceStep(action: action)` を作り直す）。既存の `.trace` 経路も同じく `TrialRunner.swift:191` で作り直す。探索側も `TrialRunner.swift:220` で `kindName` なしの Action ステップを作る。
   - 根拠: カードのテストは `result.steps == recorded.trace.steps` を要求し、探索結果の `kindName` が nil なので通る（`SimulationProbeTests.swift:53`）。ただし、将来 SPI 利用者が `kindName` 付きの Action ステップを渡すと、再生結果のステップは `kindName` を失う。既存 `.trace` の「v1 再生では `kindName` を nil にする」挙動と一致するが、SPI のメモリ内トレースでも同じ正規化をする意図はカードに明記されていない。
   - 修正案: SPI 再生でも `kindName` を保持したいなら `send(action, step: step, ...)` を渡し、保持しないならコメントとテストで「SPI 再生は `kindName` を nil に正規化する」と固定する。

3. **`connection-probes-P3.md` の行番号が 1 か所ずれている。**
   - 箇所: `docs/phase1/connection-probes-P3.md:48` は `SimulationProbeSPI.swift:7` を `SimulationEventSystem<State, Action>: TestSystem` の位置とするが、実際は `@MainActor` が 7 行目、プロトコル宣言が `Sources/StateCheckCore/Simulation/SimulationProbeSPI.swift:8` である。
   - 根拠: ドキュメントの根拠欄が実ファイルの行と一致しないと、監査時に宣言をたどれない。同じ行の `SimulationProbeSPI.swift:1` も属性行であり、宣言位置としては `:8` の方が正確である。
   - 修正案: `SimulationProbeSPI.swift:7` を `:8` に直し、必要なら `:1` も宣言の開始行に合わせる。

4. **SPI 陽性対照のフォールバックが、I3 の行だけではカードのコマンドとの関係が読み取りにくい。**
   - 箇所: `docs/phase1/connection-probes-P3.md:50`（I3 の「現在の同コマンドに `--include-spi-symbols`」）と `docs/phase1/connection-probes-P3.md:63-72`（実際は SwiftPM の出力に候補が現れず、`swift-symbolgraph-extract` で直接抽出したと記録）。
   - 根拠: カード §4.2 I3 は「抽出コマンド、モジュール別の件数と差分、SPI 陽性対照」を求める。直接抽出という判断自体は、同じビルド済み Core モジュールを使い、終了 0 と件数（679 シンボル、1002 関係）を記録しているので妥当である。ただし、I3 の行だけを読むと SwiftPM の `--include-spi-symbols` で陽性対照が得られたように読め、9 パスの実際の `pathComponents` と SwiftPM 側の失敗出力も残っていないため、報告だけからは再現しにくい。
   - 修正案: I3 の行に「SwiftPM の SPI グラフは候補を出さず、直接抽出を陽性対照に使った」と明記し、抽出された 9 パスの文字列と SwiftPM 側の失敗時の出力を記録する。

5. **公開の `Trace.document(codec:)` にイベントステップを渡した場合の扱いが未確認である。**
   - 箇所: `Sources/StateCheckCore/Trace/Trace.swift:27-33`（イベント用 `TraceStep` 初期化子）と `Sources/StateCheckCore/Output/DocumentWriter.swift:108-128`（`action == nil` のステップを `kind` と nil の name/payload で書き出す既存処理）。
   - 根拠: イベントステップは `action == nil` なので、既存の writer は `kind: simulationProbe.complete`、`name: nil`、`payload: nil` の v1 文書を書き出せる。v1 の読み手は未知種別を `unknownStepKind` で拒否するためスキーマ自体は変わらないが、カードは「JSON イベントの形式は Phase 3 の仕様として定める必要はない」としており、この経路の扱い（書き出しを許すのか、文書化だけか）がテストにも記録にもない。
   - 修正案: イベントトレースは v1 文書に書き出さない運用ならその旨をカードと `connection-probes-P3.md` に明記し、書き出しを許すなら v1 読み手の `unknownStepKind` を確認するテストを追加する（`DocumentWriter` を変更するなら公開挙動の変更として別途判断する）。

## 確認できたこと

- **カードの重大 1（Task 照合）**: `Sources/StateCheckSimulationProbe/TaskIdentity.swift:1-15` は非同期版 `withUnsafeCurrentTask` で `owner` を借り、`checkTaskIdentity` の `await Task.yield()` の後に同期版で現在 Task を取得して照合している。`@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)` はこの関数だけに付き、`checkTaskIdentity` には付いていない。`rg` で確認した範囲でも、ほかの `@available(macOS 15...)` はない。
- **カードの新しい問題 1（照合順序）**: `TrialRunner.swift:232-240` は、イベントの候補照合を `performStep` の前（したがって `steps.append` の前）に行い、不一致ならその場で `.invalidTrace` を返す。`SimulationProbeTests.swift:66-83` の ID 不一致・入力不一致の両ケースで `sentStepCount == 1`、`observedStepCount == 1`、イベント適用 0、`tearDown` 1 を確認した。
- **カードの新しい問題 2（`sentStepCount`）**: `docs/phase1/connection-probes-P3.md:76` に、SPI 再生では `send` または `applySimulationEvent` を呼んだ手数を数え、不一致の手は数えないと記録されている。`Results.swift` の公開コメントは変えていない。
- **既存挙動の維持**: `TrialRunner.swift` の差分を 1 行ずつ読んだ。`send` の共通部分は `performStep` に移り、C2（`324-327`）→ 選択の確定（`328-335`）→ `steps.append`（`337-339`）→ 送信または適用（`340-344`）→ `observe`（`345`）の順は従来どおりである。生成経路の `kindName` と選択列の記録、`.trace` 経路の `TraceStep(action:)` の作り直し、縮小経路の入力は変えていない。全テストが成功した。
- **観測の順序**: `observe` は `awaitBoundary` → `currentBoundary` → 同期 `snapshot` と評価の順を保ち、`Transition` には `steps.last?.simulationEvent` を追加しただけである（`TrialRunner.swift:390-396`）。Action 専用経路ではこの値が nil なので、既存の `Contract` の評価は変わらない。
- **公開 API と SPI**: Core の新規宣言は、`SimulationProbeEvent`、`SimulationEventSystem`、`SimulationProbeExploration`、`explore` / `replay` のオーバーロード、`TraceStep.simulationEvent` とイベント用初期化子、`TraceStepKind.simulationCompletion`、`Transition.simulationEvent` のすべてに `@_spi(SimulationProbe)` が付いている。`Package.swift` の差分はテストターゲット 1 件だけで、products（`StateCheckCore`、`StateCheckTesting`）と platforms（macOS 14、iOS 17、tvOS 17、watchOS 10、visionOS 1）は変わっていない。`StateCheckSimulationProbe` は非 product のままで、`StateCheckSimulationProbe/TaskIdentity.swift` の public 関数はカードどおりの配置である。
- **v1 のワイヤ形式**: `TraceDocument` のフィールドと `TraceStepKind.action` は変えていない。`TraceWireTests` 33 件が成功し、v1 の JSON バイト列の比較を含む。既存の Action 専用 `replay` は完了イベントを位置 1 の `.unknownStepKind` で拒否し、factory を呼ばない（`SimulationProbeTests.swift:104-120`）。
- **テストの内容**: `SimulationProbeTests` 6 件が成功した。`explorationEnumeratesAndAppliesTypedCompletion` は `.action` → `.simulationCompletion` の順、payload の排他、`.complete(requestID: 1, input: 7)`、最終状態、`appliedEvents` 1 件、`tearDown` 1 回を確認する。fixture に足した `boundaryNotifications` は `awaitBoundary` の呼び出しを記録し、`.quiescent → .parkedOnControlledWaits → .quiescent` を確認している。これは観測境界の配線確認として妥当で、実 Task の停止証明ではないこともカードとドキュメントに明記されている。
- **`connection-probes-P3.md` の §11.2**: 8 行は DESIGN §11.2 の箇条書き順に対応し、「一部」「残った」「確かめた」の判断も、実装とテストの範囲に照らして妥当である。特に、Task 照合 API の可用性は macOS 14/15 の型検査と macOS 27.2.1 での実行を根拠に「確かめた」とし、D1 の最低 OS 実機は別項目に残している。同時刻の解除順、拒否した待機の協力契約、正式な観測不能コードを「残った」とする判断も妥当である。
- **報告の SPI グラフの判断**: SwiftPM の `dump-symbol-graph --include-spi-symbols` が候補を出さない場合に、同じビルドの Core モジュールを `swift-symbolgraph-extract -include-spi-symbols` で直接抽出して陽性対照にする判断は妥当である。ただし、上記の軽微 4 のとおり、I3 の行と実際の手順の関係、9 パスの実値、SwiftPM 側の失敗出力を残すと監査しやすくなる。

## 対応（Codex）

- **中程度 1**　完了イベントは C2 の中断確認後、ステップの追加前に照合する。Action の観測中に試行を取り消して不一致のイベントを再生する回帰テストでは、修正前の `probe.eventMismatch` が修正後に `.incomplete(.cancelled)` となり、送信・観測各 1 手、イベント適用 0 回、`tearDown` 1 回を確認した。順序をカード §3.2 の 3 に記録した。
- **軽微 1・2**　未知の種別の `.unknownStepKind` と `kindName` 付き完了ステップの `.malformedDocument` を、どちらも位置 1 かつ factory 未呼び出しで検証した。SPI 再生で Action の `kindName` を `nil` に正規化する既存の挙動をコメントとテストに記録した。
- **軽微 3・4**　宣言への行参照を修正し、SwiftPM の SPI グラフでは候補が現れず、直接抽出を陽性対照に使ったことを I3 に明記した。比較スクリプトの診断と 9 件の `pathComponents` を記録した。[接続プローブの記録](connection-probes.md)（統合後。統合前は connection-probes-P3.md）
- **軽微 5**　Phase 1 の v1 JSON 書き出しは Action 専用トレースに限る。現行の `DocumentWriter` でイベントのステップを含むトレースを書き出した場合、v1 の読み手が `unknownStepKind` で拒否することをカードと接続プローブの記録に追記した。[カード §3.2](cards/PR-P3.md#32-core-のオーバーロードと内部経路)

前回と同じ SwiftPM の `--disable-sandbox` と一時キャッシュ・設定・セキュリティパスを使い、`--scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-p3` で `xcrun swift build --build-tests` と `xcrun swift test` を実行した。どちらも終了 0、警告 0。Swift Testing の集計は 289 件（プローブ 10 件）、測定用 skip 5 件、意図的な既知の issues 6 件、予期しない失敗 0 件。

基点 `b7047f3`（旧 `63ca61a`）と作業ツリーから通常の公開シンボルグラフを再抽出し、Core の 663 シンボル・985 関係、Testing の 10 シンボル・11 関係で差分 0 を再確認した。直接抽出した Core の SPI グラフでは対象 9 パスを確認した。実行ログは `/private/tmp/statecheck-x26.i9sY7f` に保存した。
