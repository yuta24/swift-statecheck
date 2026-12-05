# Phase 1 完了監査（Task X13）

監査対象は `main` の `351386b`（2026-12-05）。表の行番号はこのコミットを指す。

## 結論

**いいえ。** Core MVP の主要経路はローカルで検証できたが、Phase 1 のスコープに含まれる接続プローブ PR-P2・PR-P3 が未達で、D1 の最低 OS での実行確認も残っている。

0 手再生の中断を `completed` と返すケースも再現した。完了判定には、接続プローブと D1 の実施、または明示的なスコープ変更が必要。

## 受け入れ基準の照合表

「一部」は、確認できた範囲と残る条件がある項目。「対象外」は DESIGN が後続 Phase の本体に割り当てたもの。§1.3 の行は CONCEPT §12（`CONCEPT.md:389–413`）と対応させた。

### DESIGN §1.3

| 項目（DESIGN の節） | 状態（満たす／一部／未達／対象外） | 根拠（ファイル:行、テスト名） | 備考 |
| --- | --- | --- | --- |
| §1.3 数量が 0 以下 | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:7–10,34–56` `detectsZeroQuantity`、T1 | 数量 0 の観測と Invariant ID を照合。 |
| §1.3 誤った ID の削除 | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:12–21,34–56` `detectsRemovalOfWrongID`、T2 | 複数商品から削除し、対象 ID が残ることを確認。 |
| §1.3 不正な初期状態 | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:23–32` `detectsInvalidInitialStateWithoutSending`、T3 | 0 手、送信列と選択列は空。 |
| §1.3 同じ seed・制御環境 | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:59–103` `sameMasterSeedRepeatsFiveTimes`、`Sources/DeterminismProbe/main.swift:1`、T4 | 同期・決定的なシステムと codec が前提。実時間依存の印も確認。 |
| §1.3 保存した具体的トレース | 満たす | `Tests/StateCheckCoreTests/TraceTests.swift:85–136` `savedTraceReplaysWithoutSeed`、`fixedVersionDoesNotReproduce`、T5 | バグ版で再現、修正版で `passed`。 |
| §1.3 長い失敗操作列 | 満たす | `Tests/StateCheckCoreTests/PR7ShrinkTests.swift:8–31,123–139`、T6・T21 | 同じ主違反を保持。seed 9 型は 5 手から 4 手。 |
| §1.3 正常な実装 | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:34–56` `checkCart`、`Tests/StateCheckTestingTests/StateCheckTestingTests.swift:64–70` `fixedCartPasses` | Core は 3 シナリオで各バグ版と同一予算を使用。Testing 経由でも `passed`。 |
| §1.3 探索予算切れ・ハング | 一部 | `Tests/StateCheckCoreTests/PR6BoundaryTests.swift:6–37,348–370` `observationBudgetStopsWithoutReadingSlowState`、`stopsAtC1BeforeCreatingASystem`、`README.md:238` | 観測予算切れと探索期限を `passed` から区別。同期 reducer の無限ループは中断不能。 |
| §1.3 Plain Swift / TCA が同じ Core API | 一部 | `Sources/StateCheckCore/System/TestSystem.swift:20–56,174–198`、`Tests/AcceptanceTests/ExampleTests.swift:13–52`、DESIGN §9.2・§11.1 | Plain Swift は実証済み。TCA 本体は Phase 2、先行する PR-P2 は未達。 |
| §1.3 Core のみの利用 | 満たす | `Package.swift:13–25`、`Tests/StateCheckCoreTests/CoreDependencyTests.swift:7–65`、T8 | TCA のパッケージ依存はゼロ。外部の Core 専用利用側パッケージによる検証は §11.1 の条件。 |
| §1.3 古い検索応答の上書き | 対象外 | DESIGN §1.2・§4.6、`Tests/StateCheckCoreTests/PR5aFixtureTests.swift:154–207,224–259` | Phase 1 の同期 fixture は縮小用。非同期の完了順序の探索は Phase 3。 |
| §1.3 非同期処理を含む正常な実装 | 対象外 | DESIGN §1.2・§11.2 | 完了順序と仮想時間の探索は Phase 3。 |
| §1.3 内部応答 Action を持つ TCA Feature | 一部 | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:105–121` `sendsOnlyDeclaredExternalActions`、`Sources/StateCheckCore/Generation/ActionGenerator.swift:11–15` | Core が送るのは利用者が宣言した生成器の出力。TCA での内部応答の除外と偽陽性の検証は Phase 2。 |
| §1.3 未適用の契約・未生成の Action | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:123–143` `reportsCoverageWarningsInDeclarationOrder`、T10 | 未適用・未有効・未生成の 3 種を照合。 |
| §1.3 制御外の非同期待機 | 一部 | `Tests/StateCheckCoreTests/PR6BoundaryTests.swift:6–37`、`Sources/StateCheckCore/Exploration/TrialRunner.swift:285–325` | Phase 1 は観測予算切れを報告。待機の帰属・固有理由は Phase 3。 |
| §1.3 1 Effect の複数制御待機 | 対象外 | DESIGN §1.2・§11.2 | 仮想時間下での境界と子タスクの扱いは Phase 3。 |
| §1.3 複数 seed での縮小 | 満たす | `Tests/AcceptanceTests/ShrinkQualityTests.swift:6–26` `doesNotFallBelowBaseline`、`docs/phase1/baseline.md:156–173` | 6 ケース各 200 seed で回帰を検査。D12 の合意済み例外は別記。 |
| §1.3 実装変更後の再生 | 一部 | `Tests/StateCheckCoreTests/TraceTests.swift:191–228` `firstFailingStepWinsAndNothingIsSent`、`unknownNameAndUndecodablePayload` | Action 名と復号できないペイロードを検出。発行時の入力との照合は Phase 3。 |
| §1.3 既定の並列実行を反復 | 満たす | `Tests/AcceptanceTests/ParallelExplorationTests.swift:19–81`、`.github/workflows/stability.yml:18–73`、T13 | 並列照合と反復設定あり。既定 10 回・TSan 3 回を macOS で実測。 |

### DESIGN §8.2

| 項目（DESIGN の節） | 状態（満たす／一部／未達／対象外） | 根拠（ファイル:行、テスト名） | 備考 |
| --- | --- | --- | --- |
| §8.2 T1 数量 | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:7–10,34–56` `detectsZeroQuantity`、`Tests/StateCheckTestingTests/StateCheckTestingTests.swift:39–45,64–70` `detectsZeroQuantity` / `fixedCartPasses` | Core と Testing の両経路で期待 ID と修正版を検査。 |
| §8.2 T2 誤 ID | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:12–21,34–56` `detectsRemovalOfWrongID`、`Tests/StateCheckTestingTests/StateCheckTestingTests.swift:47–53,64–70` `detectsWrongRemoval` / `fixedCartPasses` | 主違反は Transition contract。 |
| §8.2 T3 初期状態 | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:23–56` `detectsInvalidInitialStateWithoutSending`、`Tests/StateCheckTestingTests/StateCheckTestingTests.swift:55–70` `detectsInvalidInitialState` / `fixedCartPasses` | 初期の主違反と 0 手を確認。Core では修正版も `maxSteps: 0`。 |
| §8.2 T4 決定性 | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:59–103` `sameMasterSeedRepeatsFiveTimes`、`Tests/StateCheckCoreTests/TraceTests.swift:397–406` `counterexampleChoicesReproduceTheTrial`、`.github/workflows/ci.yml:34–41` | 5 回で判定・選択列・ステップ・coverage が一致。別プロセスの `cmp` も実測一致。 |
| §8.2 T5 seed なしの再生 | 満たす | `Tests/StateCheckCoreTests/TraceTests.swift:85–136` `savedTraceReplaysWithoutSeed` / `fixedVersionDoesNotReproduce` | JSON バイト列だけから `reproduced`、修正版で `passed` / `differentStatus`。 |
| §8.2 T6 縮小 | 満たす | `Tests/StateCheckCoreTests/PR7ShrinkTests.swift:8–57` `keepsPrimaryViolationAndStoresNormalizedChoices` / `comparesTheNormalizedStepCountBeforeRawValues` | 2→1 手、別仕様の候補を実際に評価して `differentSpecification`、丸め後の正規形と手数で比較。 |
| §8.2 T7 観測不能 | 満たす | `Tests/StateCheckCoreTests/PR6BoundaryTests.swift:6–37` `observationBudgetStopsWithoutReadingSlowState` | 制御時計で 5 秒経過し、`notQuiescent(observationBudgetExceeded)`、実時間依存の印、初期境界だけの評価・snapshot を照合。 |
| §8.2 T8 Core の依存 | 満たす | `Tests/StateCheckCoreTests/CoreDependencyTests.swift:7–65` `packageHasNoExternalDependencies` / `coreSourcesDoNotImportTesting` | 子プロセスで依存グラフを取得し、Core の Swift ファイルで import を検査。 |
| §8.2 T9 外部 Action | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:105–121` `sendsOnlyDeclaredExternalActions` | 12 件の送信を記録し、すべて列挙した add と有効な ID であることを照合。 |
| §8.2 T10 coverage | 満たす | `Tests/StateCheckCoreTests/PR6ExplorationTests.swift:123–198` `reportsCoverageWarningsInDeclarationOrder` / `countsSelectionsAndAllEvaluationsAtViolation`、`Tests/StateCheckCoreTests/PR7ShrinkTests.swift:298–315` `chargesReproductionAndKeepsExplorationCoverageSeparate` | 3 警告、`applied=2` / `evaluated=3`、違反・上限の境界を除外し dead end は含むこと、探索と縮小の別集計。 |
| §8.2 T11 縮小品質 | 満たす | `Tests/AcceptanceTests/ShrinkQualityTests.swift:6–26`、`Tests/AcceptanceTests/ShrinkQualitySupport.swift:127–153`、`Tests/AcceptanceTests/ShrinkQualityBaseline.json` | ケースごとの検出数・最短到達数を別々に比較。今回も全ケースで下限を達成。 |
| §8.2 T12 再生の失敗 | 一部 | `Tests/StateCheckCoreTests/TraceTests.swift:139–240,256–383,409–440` `malformedAndUnsupportedDocuments` / `laterBrokenStepStopsBeforeSending` / `stoppedBeforeEnd` / `choiceBoundaryAndExhaustion` ほか | §5.4 の理由コードと主要な優先順位、後半異常で送信 0、5→4 手の停止、選択列の境界・枯渇・範囲外を検査。§5.4 の停止理由には 0 手再生の反例が残る。 |
| §8.2 T13 並列安定性 | 満たす | `Tests/AcceptanceTests/ParallelExplorationTests.swift:19–81` `concurrentExplorationsMatchSequentialOnes` / `taskGroupOfExplorationsMatchesSequentialRuns`、`.github/workflows/stability.yml:18–73` | 16 seed に対して判定・試行数・選択列・操作・coverage を逐次実行と比較。全テストの既定 10 回、TSan 3 回もローカルで全回合格。 |
| §8.2 T14 冪等性・正規化 | 満たす | `Tests/StateCheckCoreTests/PR1ChoicesTests.swift:75–119` `seededSequenceRoundTrips`、`Tests/StateCheckCoreTests/PR6ExplorationTests.swift:200–275` `normalizesLenientChoicesAndRejectsInvalidKinds` | 複数手の再記録一致、範囲外値の丸め、無効 kind の棄却。 |
| §8.2 T15 性能ベースライン | 満たす | `Tests/AcceptanceTests/ShrinkQualityMeasurements.swift:42–75` `stepTiming` / `candidateTiming`、`docs/phase1/baseline.md:119–130` | 約 5.7 µs/手、約 29〜31 µs/候補を記録。PR-10 測定時の値で、合否には使わない。 |
| §8.2 T16 Testing 連携 | 満たす | `Tests/StateCheckTestingTests/IssueTextTests.swift:91–178`、`Tests/StateCheckTestingTests/StateCheckTestingTests.swift:72–220` `oneIssueAtTheCallSite` / `codecFailureRecordsOneIssue` / `replayChoicesLineReproducesViolation`・`SystemError`・`NotQuiescent`、`Tests/StateCheckTestingTests/AttachmentSmokeTests.swift:6–21` | 呼出元・件数、codec 例外、実ファイル、3 種の再生、256/257 境界、秘匿・choices 無効、再現失敗の案内を確認。添付保存先の障害と、添付なしで上限超過した場合は別記。 |
| §8.2 T17 サンプル | 満たす | `Package.swift:24,27–31`、`Tests/AcceptanceTests/ExampleTests.swift:13–53,62–98` `readmeMatchesSource` ほか | サンプルをビルドし、正常・バグ・再生を実行。README の指定 5 スニペットをソースと比較。 |
| §8.2 T18 境界の不可分性 | 満たす | `Tests/StateCheckCoreTests/PR6BoundaryTests.swift:39–98,174–199` `rechecksAfterStateAdvancesDuringAwait` / `retriesUnobservableRecheckWithRemainingBudget` / `cancellingWhileWaitingOutranksObserverCancellationAndDeadline` | 古いヒントの後の revision、残り予算 5→3 秒、キャンセル後に新たな観測・評価がないことを検査。 |
| §8.2 T19 隔離 | 満たす | `Tests/StateCheckCoreTests/PR6BoundaryTests.swift:6–37,174–199,214–312,432–515`、`Tests/StateCheckCoreTests/PR7ShrinkTests.swift:59–121` `waitsForOriginalTearDownBeforeStartingShrink` / `stopsAfterUnconfirmedIsolation` / `stopsWhenFactoryReusesSystemDuringShrinking` | 作成後・途中送信・待機・snapshot 失敗・取消・期限で `TrialEnd` の理由と手数、終了 1 回、再利用時の停止、縮小との順序を照合。 |
| §8.2 T20 出力方針 | 満たす | `Tests/StateCheckCoreTests/TraceTests.swift:559–653` `redactedOutputHasNoSecrets` / `fullOutputShowsSecretsAsControl` / `secretFreeTextAndErrorsAreRedacted`、`Tests/StateCheckTestingTests/StateCheckTestingTests.swift:222–332` `redactionKeepsSecretsOutOfTextAndAttachment` | 結果・トレース・issue・添付バイト列を検査。秘密の payload は codec で秘匿し、自由文・選択列・観測値・エラー説明の方針は別に確認。 |
| §8.2 T21 seed 9 型 | 満たす | `Tests/StateCheckCoreTests/PR7ShrinkTests.swift:123–151,194–207,444–449` `seedNineShrinksByDeletingAndAdjusting` / `nonMonotonicValueMinimizationUsesSmallValuesInOrder` | 固定 5 手入力から仕様 A の 4 手、P6 と P5 を各 1 回採用、159 候補の固定点。2 回の試行順と統計も一致。 |
| §8.2 T22 構成・生成器 | 満たす | `Tests/StateCheckCoreTests/PR4GenerationTests.swift:61–250`、`Tests/StateCheckCoreTests/PR6ConfigurationTests.swift:6–145` `rejectsInvalidConfigurationsBeforeCallingFactory` / `zeroStepsEvaluatesInitialInvariantsOnly` / `replaysFullWidthIntegerChoicesIndependentlyOfWeights`、`Tests/StateCheckCoreTests/PR1ChoicesTests.swift:261–317` | 無効設定・生成失敗・dead end の区別、0 試行拒否、0 手初期評価、整数の両端、重み変更後の固定添字での再生。配列の絶対長の保留は別記。 |
| §8.2 T23 時間・取消 | 満たす | `Tests/StateCheckCoreTests/PR6BoundaryTests.swift:136–199,348–403,432–540`、`Tests/StateCheckCoreTests/PR7ShrinkTests.swift:224–296,367–386` `c4StopsBeforeReproduction` / `candidateDeadlineIsTimingDependent` | 制御時計・ゲートで C1〜C4、重複条件の優先順位と縮小時の `isTimingDependent`。 |
| §8.2 T24 ワイヤ表現 | 満たす | `Tests/StateCheckCoreTests/TraceWireTests.swift:18–62,68–170,282–379` `integerBoundariesRoundTrip` / `nonFiniteDoubleFails` / `payloadNullAbsentAndRedacted` / `codableCodecRejectsUnsupportedEncoding` / `codableCodecClassifiesDecodingFailures` | 指定された整数の境界、非有限、null・欠落、未知の名前を検査。深さと Decimal の既知の制約は別記。 |
| §8.2 T25 非 Sendable | 満たす | `Tests/StateCheckCoreTests/PR6ConfigurationTests.swift:190–240` `exploresWithNonSendableStateAndAction` | 非 Sendable な State と Action で公開 API を実行し、違反と Action の値を確認。 |
| §8.2 T26 縮小前の再現確認 | 満たす | `Tests/StateCheckCoreTests/PR7ShrinkTests.swift:86–103,298–405` `chargesReproductionAndKeepsExplorationCoverageSeparate` / `stopsWhenOriginalChanges` / `reproductionRequiresTheSameStepBoundaries` / `observationBudgetRejectionDuringReproductionPropagates` / `reproductionRespectsCandidateBudget` / `stopsAfterUnconfirmedIsolation` | 確認 1 回の課金、採用数への非加算、元の反例保持、両棄却キー、実時間依存、候補 0、隔離未確認の停止。 |
| §8.2 T27 0 より後ろの値 | 満たす | `Tests/StateCheckCoreTests/PR7ShrinkTests.swift:209–221,420–438` `valueMinimizationDoesNotGenerateTheOriginalSequence` / `valuesAfterZeroPositionsShrinkWithoutRetryingEitherBest` | `[0,0,8]`→`[0,0,1]`、候補 12 以内、両最良列の評価は各 1 回、再実行で候補順一致。 |

### DESIGN §1.1、§8.3、§11

| 項目（DESIGN の節） | 状態（満たす／一部／未達／対象外） | 根拠（ファイル:行、テスト名） | 備考 |
| --- | --- | --- | --- |
| §1.1 S1 型付き Action generator | 満たす | `Sources/StateCheckCore/Generation/ActionGenerator.swift:1–25,66–118`、T9・T22 | 固定添字、状態ごとの有効条件・値生成、重みの検証。 |
| §1.1 S2 seed 付き探索 | 満たす | `Sources/StateCheckCore/Exploration/Exploration.swift:98–137`、`Sources/StateCheckCore/Exploration/TrialRunner.swift:125–165`、T4・T19 | SplitMix64 から試行用 seed を導出し、試行ごとに factory を呼ぶ。依存の新規作成は利用者の契約。 |
| §1.1 S3 Invariant / Transition contract | 満たす | `Sources/StateCheckCore/Specification/Specification.swift:4–96,108–153`、`Tests/StateCheckCoreTests/SpecificationTests/SpecificationTests.swift:12–95` | 3 値、重複 ID、Invariant → Contract の順、同じ境界での全仕様評価。 |
| §1.1 S4 予算管理 | 満たす | `Sources/StateCheckCore/Exploration/Exploration.swift:3–50`、`Sources/StateCheckCore/Exploration/TrialRunner.swift:285–325`、`Sources/StateCheckCore/Shrinking/Shrink.swift:41–88`、T7・T19・T22・T23 | 試行・手数・観測・縮小候補、協力的な期限と取消。 |
| §1.1 S5 構造化された結果 | 満たす | `Sources/StateCheckCore/Exploration/Results.swift:9–37,77–181`、T7・T10・T23・T26 | 6 判定、反例、観測不能の記録、coverage、縮小統計、実時間依存。 |
| §1.1 S6 選択列ベースの縮小 | 満たす | `Sources/StateCheckCore/Shrinking/Shrink.swift:91–169`、`Sources/StateCheckCore/Shrinking/ShrinkPass.swift:30–43`、T6・T21・T26・T27 | 正規形と主仕様 ID で採否を判定。P4 は測定後に削除。 |
| §1.1 S7 具体的トレースによる再生 | 一部 | `Sources/StateCheckCore/Replay/Replay.swift:28–79`、`Sources/StateCheckCore/Replay/ReplayRunner.swift:14–47,64–88`、T5・T12 | 主経路と手数・期待値の照合あり。0 手の中断時の停止理由に実測の不一致。 |
| §1.1 S8 結果とトレースのスキーマ v1 | 一部 | `docs/schemas/result/v1.json:1`・`docs/schemas/trace/v1.json:1`・`docs/schemas/choices/v1.json:1`、`Sources/StateCheckCore/Output/DocumentWriter.swift:3–84,107–138`、`Tests/StateCheckCoreTests/TraceWireTests.swift:115–130,237–280` | 3 文書・codec・出力方針あり。§5.1 が挙げる再生結果の書き出し口は見つからない。 |
| §1.1 S9 coverage | 満たす | `Sources/StateCheckCore/Coverage/Coverage.swift:43–119`、`Sources/StateCheckCore/Exploration/Exploration.swift:148–157`、T10 | 探索と縮小を別集計し、探索側の警告を出す。 |
| §1.1 S10 Swift Testing | 満たす | `Sources/StateCheckTesting/StateCheckTesting.swift:21–72,97–123`、T16 | 最終判定に対する issue は StateCheck が 1 回記録。添付保存に失敗すると Swift Testing 自身が追加警告を出しうる。 |
| §1.1 S11 Plain Swift サンプルとテスト | 満たす | `Sources/Examples/CartExample/CartExample.swift:10–92`、`Sources/StateCheckCore/System/TestSystem.swift:174–198`、T1〜T3・T11・T17・T21 | 正常版とバグ版、README、縮小回帰。 |
| §1.1 S12 後続 Phase への接続 | 一部 | `Sources/StateCheckCore/System/TestSystem.swift:20–56,62–168`、`Sources/StateCheckCore/Trace/Trace.swift:11–46`、`Sources/StateCheckSimulationProbe/SimulationProbe.swift:1–3` | Core の接続点あり。設計がこの節で求める PR-P2・PR-P3 の実証は未達。 |
| §8.3 macOS CI | 満たす | `.github/workflows/ci.yml:3–6,15–41`、`.github/workflows/stability.yml:6–9,18–73` | 設定上は Swift 6.4.2、全テストと別プロセス比較、夜間・手動の反復と TSan。リモート実行結果の照会については下記。 |
| §8.3 Linux CI | 一部 | `.github/workflows/ci.yml:43–75` | Swift 6.4.2 の 2 ジョブと Core 単体のビルド手順あり。Core テストのフィルターは同じ native 方式の macOS で他ターゲットのビルドを伴った。Linux での挙動は未確認。 |
| §8.3 fixture と縮小品質の常時回帰 | 満たす | `.github/workflows/ci.yml:30–33,72–75`、`Tests/AcceptanceTests/ShrinkQualityTests.swift:4–35`、`Tests/StateCheckCoreTests/PR7ShrinkTests.swift:123–139,420–438` | T1〜T3、T11、T21、T27 は通常ジョブの全テストに含まれる。 |
| §11.1 Phase 1 の先行実証（PR-P2） | 未達 | `docs/phase1/DESIGN.md:1034,1098–1104`、`git ls-tree -r HEAD` | 指定の `Spikes/Phase2StoreProbe/` と `docs/phase1/connection-probes.md` がない。Phase 0 の `Spikes/TCAAdapter/` は履歴資料。Phase 1 Core の `explore` につないだ指定の実証は見つからない。 |
| §11.1 TCA アダプター本体と外部 Core 専用利用側の検証 | 対象外 | `docs/phase1/DESIGN.md:1098–1104`、`Package.swift:13–23` | Effect の追跡・未対応時の報告・内部応答の除外と、外部利用側の依存解決／ビルドは Phase 2。 |
| §11.2 Phase 1 の足場と先行実証（PR-P3） | 一部 | `docs/phase1/DESIGN.md:824–834,1035,1108–1115`、`Package.swift:6–24`、`Sources/StateCheckSimulationProbe/SimulationProbe.swift:1–3`、`Tests/StateCheckCoreTests/TraceTests.swift:191–196` | 開いた種別・理由、`parkedOnControlledWaits`、Action API、未知種別の拒否あり。別ターゲットからの候補 SPI、Task 照合 API の可用性分離、既存 API 差分の検証、結果文書は見つからない。 |
| §11.2 Simulation 本体 | 対象外 | `docs/phase1/DESIGN.md:1108–1115` | 型付きイベントの公開、入力照合、解除順、複数待機、協力契約と固有理由の実装は Phase 3。 |

### DESIGN §9.2 の成果物

実装コミットはローカル履歴で照合した。完了条件の対応テストは上表を参照。

| 項目（DESIGN の節） | 状態（満たす／一部／未達／対象外） | 根拠（ファイル:行、テスト名） | 備考 |
| --- | --- | --- | --- |
| §9.2 T0・N0 | 満たす | `d0c8c44`、`docs/phase1/prior-art.md:1`、`docs/phase1/naming.md:94–121` | 調査と名称・ライセンス・識別子の決定あり。公開時の保留は下記。 |
| §9.2 PR-0・PR-1・PR-2・PR-3・PR-4 | 満たす | `9d4a1f9`、`437c397`、`3c04cc8`、`a9601f5`、`cac3179`、`Package.swift:1–35`、`Tests/StateCheckCoreTests/SystemTests.swift:217–280`、T8・T10・T14・T22・T24 | 骨組み、選択列と PRNG、仕様・集計、境界・隔離、固定列挙の生成を照合。 |
| §9.2 PR-5a・PR-5b | 満たす | `9413dca`、`1ec97ec`、`Tests/StateCheckCoreTests/PR5aFixtureTests.swift:154–207,224–259`、`Tests/StateCheckCoreTests/PR5bGeneratorTests.swift:8–67` | 短い列の網羅・具体列の直接送信・5 手の復号を検査。 |
| §9.2 PR-6・PR-7 | 満たす | `32d2a8d`、`0cbb934`、T1〜T4(a)・T6〜T7・T9〜T10・T14・T18〜T19・T21〜T23・T25〜T27、`Sources/StateCheckCore/Exploration/Results.swift:115–134` | 試行・縮小の境界と統計を照合。PR-6 の縮小スタブは PR-7 で実装済み。 |
| §9.2 PR-8（8a・8b） | 一部 | `663ddc7`、`0e79a8d`、`bf1593c`、T4(b)・T5・T12・T20・T24 | 文書・再生・方針・決定性プローブあり。T12 の停止理由に残件。 |
| §9.2 PR-9・PR-10・PR-11 | 満たす | `ad9a725`、`bb8dcc5`、`351386b`、T11・T15〜T17・T20、`docs/phase1/baseline.md:49–175`、`README.md:181–242` | Testing 連携、除外実験と P2 変種の不採用、導入例。個別の文書差分は下記。 |
| §9.2 PR-12 | 満たす | `32aa2f3`、`.github/workflows/stability.yml:18–73`、T13 | この PR の成果物である反復と TSan の CI 設定は入っている。 |
| §9.2 PR-P2・PR-P3 | 未達 | `docs/phase1/DESIGN.md:1034–1035`、`Sources/StateCheckSimulationProbe/SimulationProbe.swift:1–3` | §11 の照合と同じ。PR-0〜PR-12 のコミット完了の範囲には含まれない。 |

### DESIGN §10・§10.1 の決定

| 項目（DESIGN の節） | 状態（満たす／一部／未達／対象外） | 根拠（ファイル:行、テスト名） | 備考 |
| --- | --- | --- | --- |
| §10 D1 最低 OS | 一部 | `Package.swift:6–12`、`README.md:13–16` | 宣言は一致。macOS 14 実機・iOS 17 の実行と PR-P3 の可用性分離を確認できていない。 |
| §10 D2 非 Sendable を許す | 満たす | `Sources/StateCheckCore/Exploration/Results.swift:178–181,246`、`Sources/StateCheckCore/Trace/Trace.swift:188–199,333`、`README.md:233`、T25 | 生成・変換は MainActor、結果の準拠は条件付き。 |
| §10 D3 名称 | 満たす | `Package.swift:4–17`、`docs/phase1/naming.md:112`、`docs/schemas/result/v1.json:3`・`docs/schemas/trace/v1.json:3`・`docs/schemas/choices/v1.json:3`、`Tests/StateCheckCoreTests/TraceWireTests.swift:256–280` | 名前、`$id`、producer を照合。 |
| §10 D4 公開 API | 一部 | `Sources/StateCheckCore/Exploration/Exploration.swift:75–83`、`Sources/StateCheckCore/Replay/Replay.swift:5–59`、`Sources/StateCheckTesting/StateCheckTesting.swift:21–61` | 現行の命名・入口あり。PR-P3 の追加 API との両立は未実証。 |
| §10 D5 seed 0 | 満たす | `Sources/StateCheckCore/Exploration/Exploration.swift:5–6,20–30,115–129`、`README.md:45,183`、T4 | master seed と診断用 run seed を区別。 |
| §10 D6 選べない操作の棄却 | 満たす | `Sources/StateCheckCore/Choices/ChoiceSource.swift:75–103,131–175`、T12・T14 | 種類の範囲外、無効、途中の枯渇を区別。 |
| §10 D7 同期 snapshot | 満たす | `Sources/StateCheckCore/System/TestSystem.swift:25–56`、`Sources/StateCheckCore/Exploration/TrialRunner.swift:285–335`、T18 | 待機後の同期再判定と読み取り。 |
| §10 D8 factory と隔離 | 満たす | `Sources/StateCheckCore/Exploration/TrialRunner.swift:125–165`、`README.md:234`、T19 | 新規作成、終了通知、隔離不明で打ち切り。 |
| §10 D9 拒否した待機 | 対象外 | `docs/phase1/DESIGN.md:860–869,1078,1114` | Phase 3 の協力契約として文書化済み。ランタイムでのゲート遮断と一度だけの解放は Phase 3。 |
| §10 D10 Linux | 一部 | `.github/workflows/ci.yml:43–75` | CI は設定済み。Core テストのビルド分離は §8.3 の残件。 |
| §10 D11 既定予算 | 満たす | `Sources/StateCheckCore/Exploration/Exploration.swift:20–50`、`Sources/StateCheckCore/System/TestSystem.swift:111–122`、`docs/phase1/baseline.md:87–101,132–144` | 100 試行・30 手・観測 2 秒・候補 1,000。測定では 5,000 に増やしても最短到達数は増えなかった。 |
| §10 D12 縮小品質 95% | 満たす | `docs/phase1/DESIGN.md:1081`、`docs/phase1/baseline.md:156–173`、T11・T21 | 合意済みの除外ケース以外の 5 ケースは 100%。`ordinal.A` は 41.0% を維持。 |
| §10.1 U1 再現未確認の表し方 | 満たす | `docs/phase1/DESIGN.md:1089`、`Sources/StateCheckCore/Exploration/Results.swift:115–134`、`Sources/StateCheckCore/Shrinking/Shrink.swift:75–95`、T26 | (a) 決定済み。棄却キーと `fixpoint` を使い、公開 enum は変更していない。 |
| §10.1 U2 `send` の `CancellationError` | 対象外 | `docs/phase1/DESIGN.md:1090`、`Sources/StateCheckCore/Exploration/TrialRunner.swift:274–282` | 現状は `systemError(send)`。分類の変更判断は Phase 2 開始前。 |

## 既知の未達と保留

### DESIGN・baseline・レビューに記録済み

- **D1**。macOS 14 実機と iOS 17 の実行は未確認。設定している最低版への macOS ビルドと、macOS 27.2.1 での実行を今回確認した。PR-P3 での Task 照合 API だけの可用性分離も未実証。根拠は `docs/phase1/DESIGN.md:112,1070`、`README.md:15`、`Package.swift:6–12`。
- **D12**。`syncSearch.ordinal.A` は検出 200/200、最短到達 82/200（41.0%）、候補予算切れ 6 seed。ユーザー決定で 95% の適用から外し、回帰の下限 82 を維持する。原因が種類番号の縮小のしづらさにあるという説明は baseline の推測。根拠は `docs/phase1/DESIGN.md:1081`、`docs/phase1/baseline.md:139–143,162–175`。
- **§10.1**。U1 は (a) で決定済み。Phase 2 で非決定性が実測された場合に追加の公開フラグを検討する。U2 は未決定で、Phase 2 開始前の判断事項。根拠は `docs/phase1/DESIGN.md:1083–1090`。
- **公開前の保留**。Apache-2.0 は決定済みで、著作権者表記は未決定。`LICENSE:189` のプレースホルダーは Apache ライセンス本文に付属する記入例。米国商標の第 9 類の指定内容も公開前に確認する取り決め。スキーマの URL での配布は公開後でよい。根拠は `docs/phase1/naming.md:110–121`、`docs/phase1/DESIGN.md:619`。
- **Phase 2・3 に送った仕様**。TCA の対象 Effect と隔離、内部応答を除く実例、外部 Core 専用利用側の検証は Phase 2。完了イベントの入力照合・仮想時間・複数待機・型付き協力契約・終端の観測不能理由は Phase 3。Phase 1 で必要な接続プローブは上表のとおり。根拠は `docs/phase1/DESIGN.md:848–850,860–869,1096–1115`。
- **協力的な中断**。チェック点まで制御が返らない同期処理や、上限を守らないアダプターは探索器から止められない。根拠は `docs/phase1/DESIGN.md:383–392,860–869`、`README.md:238`。

### 各 PR のレビュー文書の残件と申し送り

`HEAD` にある 10 件を照合した。PR-2・PR-4・PR-5b・PR-10・PR-12 の個別レビュー文書は追跡されていない。PR-10 は baseline とカード、PR-12 はカード・テスト・CI を照合した。

| レビュー | 351386b での扱い |
| --- | --- |
| `docs/phase1/PR-0-review.md:34–98,139–149` | 時計・停止理由は `Sources/StateCheckCore/Internal/Boundaries.swift:3–89` に実装。Linux は native build に変更し、CI の起動条件も整理済み（`.github/workflows/ci.yml:3–10,43–75`）。Core テストのビルド分離は今回の残件 4。タグの pull、Linux の Testing 添付の実動作は今回の独立検証では未確認。T8 の検査範囲は外部依存と `import Testing` で、他のテストモジュールや手動リンクは検査外。AcceptanceTests からプローブへの依存は残り、プローブは別プロセスを起動する CI 手順に落ち着いた（`Package.swift:23,29`、`ci.yml:34–41`）。 |
| `docs/phase1/PR-1-review.md:20–75,81–95` | メタデータ写像・種別添字の防御・複数ステップ往復は反映済み（`ChoiceSequenceJSON.swift:19–35`、`ChoiceSource.swift:75–116`、T12・T14）。配列は **幅** 10,000 まで。例えば `Int.max...Int.max` は幅 0 で通り、生成中に長さを使い切ろうとする（読解。巨大な入力の実行は省略）。先頭 0 の十進文字列は受理、`finishStep()` の内部 precondition は残存。文書全体のエラーの添字の記載、テストファイル名の変更、公開 `ChoiceSource` 初期化子の提案は保留。寛容な読み取りの表には、範囲外の kind 添字を棄却する例外が明記されていない（`docs/phase1/DESIGN.md:452–466`）。根拠は `Gen.swift:68–85`、`Choices.swift:27–42`、`ChoiceSource.swift:16–36,106–116`。 |
| `docs/phase1/PR-3-review.md:13–33` | 重大指摘の終了後配送、境界内の取消、観測のひも付け、ゲート待ち、reducer の再入読み取り、加算の端点・失敗送信の境界キーは修正と回帰テストを確認（`Tests/StateCheckCoreTests/SystemTests.swift:155–170,305–392,455–489,526–606,676–696`）。fixture の `boundaryOverride`・`pendingReason`・生ログ・観測集約の整理提案は一部保留（`Sources/StateCheckFixtures/Scripted/ScriptedSystem.swift:217–320,353–376,468–482`）。 |
| `docs/phase1/PR-5a-review.md:15–32` | 古い応答の扱い、SlowSystem の制御時計、秘密マーカー・修正版、添字版の仕様 B はテストで確認（`Tests/StateCheckCoreTests/PR5aFixtureTests.swift:243–308,370–416,469–512`）。fixture で手動指定した初期値付近の overflow は残る（`Cart.swift:71`、`SyncSearch.swift:108`、`SlowSystem.swift:72`、`ThrowingSystem.swift:43–45`、`CoverageGaps.swift:35,53`、いずれも `Sources/StateCheckFixtures/`）。既定の小さな状態からの通常試行とは別の経路。§4.7 の説明文への申し送りは次節参照。 |
| `docs/phase1/PR-6-review.md:33–100` | 待ち直しの yield、予算コピー、縮小中の期限依存の伝播、`runsExecuted` のコメント、4 件の回帰テストを確認（`TrialRunner.swift:285–325`、`Results.swift:139–142`、`PR6BoundaryTests.swift:100–134,314–331,405–429,490–516`、`PR7ShrinkTests.swift:258–296`）。生成失敗の選択列は確定済みの prefix だけで、失敗の再生はできない。決定的な観測不能理由の終端扱いは Phase 3、`send` 例外の取消扱いは U2。 |
| `docs/phase1/PR-7-review.md:26–69` | P5 採否、未知パス名の拒否、P6 の丸め上限と重複、T21/T27、縮小中の再利用は反映済み（`ShrinkPass.swift:30–43,120–138,190–196`、`PR7ShrinkTests.swift:104–151,209–221,420–438`）。棄却した候補の正規形の重複除外は保留（`Shrink.swift:100–121`）。P5 の交換を辞書順で小さくなる場合に限る案は、ordinal.A の最短到達が 82→48 に悪化したため不採用（`baseline.md:175`）。 |
| `docs/phase1/PR-8a-review.md:69–97` | 指数付きゼロを含む再々レビューの修正を、T24 と `zerosWithAnyExponentDecodeAsIntegerZero`（`TraceWireTests.swift:368–374`）で確認。Decimal の 38 桁への丸め、極端に深い payload での `nonFiniteNumber`／プロセス停止は既知の制約として残す判断（`DESIGN.md:728`、`Trace.swift:82–83,94–132`、`JSON.swift:51–66`）。 |
| `docs/phase1/PR-8b-review.md:26–55` | 部分再生の誤った完了、結果文書の無関係な観測値、事前エラー時の coverage、action 欠落のコード、メタデータ範囲外は主経路で修正済み（`ReplayRunner.swift:30–32,101–157`、`Replay.swift:15–41`、`TraceTests.swift:108–118,198–209,297–383`）。秘匿フラグと payload の同居は JSON の構造エラーで添字なし、型付き入口は添字あり。別プロセスのプローブは違反とシステムエラーを比較するよう更新済み。観測不能の別プロセス比較は引き続き範囲外。Linux の実動作、およびコードとカードの更新差分は別記。 |
| `docs/phase1/PR-9-review.md:11–47` | 自由文改行の無害化、秘匿検査、生成失敗の案内、観測不能の比較、強制アンラップを修正（`IssueText.swift:6–20,100–115`、`StateCheckTestingTests.swift:154–220,314–360`）。保存失敗時の Swift Testing 自身の警告は残り、公開コメントに明記（`StateCheckTesting.swift:100–105,116–123`）。深い payload は上記制約により、判定を記録する前の符号化中にも停止しうる。Linux の添付ファイルは独立に未検証。 |
| `docs/phase1/PR-11-review.md:20–67` | issue の status・試行番号、import、既定値、バグ説明、秘匿クロージャ、観測未確認 OS、version の例などを README に反映。残る観測予算・生成失敗・エラー説明の申し送りと、外部向けの導入例の実行条件は次節を参照。T17 では手数を検査する。今回の追加実行では、同梱サンプルが README のとおり `add(A)` / `decrement(A)` に縮むことも確認。README の秘匿例は今回同梱ターゲットの文脈で型検査した。 |

短いファイル名で示したレビュー対応の根拠は、同名の `Sources/` または `Tests/` のファイルを指す。

### 今回新たに確認した未達・残件

1. **接続プローブ 2 件**。PR-P2 のディレクトリと共通の結果文書がなく、PR-P3 は `import StateCheckCore` と予約コメントだけ。Phase 1 の終了条件から送り出す決定は見つからなかった。根拠は `docs/phase1/DESIGN.md:31,1034–1035,1104,1108`、`Sources/StateCheckSimulationProbe/SimulationProbe.swift:1–3`、`git ls-tree -r HEAD`。
2. **0 手の再生が、初期観測前に中断しても `completed` を返す**。空の `Trace<Int>` を再生し、`awaitBoundary` 内でタスクをキャンセル、`tearDown` から `.notConfirmed` を返した。実測は `TrialEnd.reason == .cancelled`、`lastObservedStepCount == nil`、`verdict == .incomplete(.isolationNotConfirmed)`、`stopReason == .completed`。送信数・観測数・入力数の比較がすべて 0 で成立するため。既存の 1 手の回帰テストはこのケースを通らない。根拠は `Sources/StateCheckCore/Replay/ReplayRunner.swift:14–32`、`Sources/StateCheckCore/Exploration/TrialRunner.swift:149–164`、`Tests/StateCheckCoreTests/TraceTests.swift:297–307`。
3. **257 個以上の選択列で、添付がなくても「添付を使う」と案内する**。1 手につき選択値 1 個のシステムを 257 手目で違反させ、codec なしで `issueReport()` を呼んだ。実測では `attachment == nil` だが `use "choices" in the result JSON attachment` と表示した。既存の 257 個のテストは codec なしで、この文面を固定している。根拠は `Sources/StateCheckTesting/IssueText.swift:29–37,107–114`、`Tests/StateCheckTestingTests/IssueTextTests.swift:108–118`、DESIGN §7.2。
4. **Linux の Core ジョブで統合ターゲットのビルド失敗が Core の結果に波及する可能性**。ジョブは Core を単体でビルドした後、`swift test --filter StateCheckCoreTests` を実行する。macOS 上で同版の native build を指定して再現すると、Core 239 件だけを実行する前に `StateCheckTesting`、`StateCheckTestingTests`、`AcceptanceTests` もコンパイルした。Linux で同様に波及するかは推測。根拠は `.github/workflows/ci.yml:54–59`、今回の native build ログ、`docs/phase1/DESIGN.md:977`。

## 文書と実装の食い違い

- **再生の停止理由**。DESIGN §5.4 は取り消された再生を `cancelled`、最後まで観測した正常終了を `completed` と記述。PR-8b カード §4.2 / D-8b-11 は全ステップを送信・観測した後の隔離未確認を完了として説明する。現行実装は 1 手以上の途中取消では `cancelled` に修正したが、0 手で初期境界が未観測の場合は上記のとおり `completed`。根拠は `docs/phase1/DESIGN.md:765,775–782`、`docs/phase1/cards/PR-8b.md:134,323`、`ReplayRunner.swift:14–32`。
- **再生結果の JSON**。DESIGN §5.1 は `statecheck.result` を「探索・再生の結果全体」とする。文書化の公開入口は `ExplorationResult.document(codec:stateCodec:)` と `Trace.document(codec:)` で、`ReplayResult` の文書化入口は見つからない。保存した探索結果の `trace` を読む経路はある。根拠は `docs/phase1/DESIGN.md:609–619`、`Sources/StateCheckCore/Output/Documents.swift:254–295`、`Sources/StateCheckCore/Exploration/Results.swift:183–246`、`Sources/StateCheckCore/Replay/Replay.swift:49–78`。
- **生成失敗と再生の予算**。DESIGN §7.2 と README の選択列の説明は `systemError(generate)` の例外を示さない。現行の issue は再生できない旨を示して選択列の行を省く。添付上の選択列は失敗前の prefix で、再生すると `passed` になりうる。また観測不能の再現時に予算を変えると結果が変わりうる。README の再生例は既定の観測予算を使い、`includeErrorDescriptions` を有効にした探索結果と再生結果の説明文の違いも記載していない。根拠は `docs/phase1/DESIGN.md:904–905`、`README.md:181–207`、`Sources/StateCheckTesting/IssueText.swift:100–115`、`Tests/StateCheckCoreTests/TraceTests.swift:517–557`、`docs/phase1/PR-9-review.md:33`。
- **README の導入例**。`README.md:20–45` のインストール例は公開されている 2 product を追加するが、その直後の Quick start は同梱ターゲットの `import CartExample` も前提にする。外部の利用側にこの import を提供する product はない。T17 は同梱ターゲットの例を検査する。加えて、`README.md:234` の「class の同一インスタンスで停止」は、実際には同じ探索中に同じインスタンスを再度取得した時点の検出。初回の作成だけで利用済みかを検査する仕組みはない。根拠は `Package.swift:13–24,27–31`、`Tests/AcceptanceTests/ExampleTests.swift:84–98`、`Sources/StateCheckCore/Exploration/TrialRunner.swift:1–41,137–147`。
- **README のワイヤ表現の案内**。DESIGN §5.3 は他言語で精度を保つ ID を文字列にするよう文書化する条件を置く。Core の `TraceValue` コメントには記載があるが、README の再生・秘匿の説明にはない。根拠は `docs/phase1/DESIGN.md:725–729`、`Sources/StateCheckCore/Trace/Trace.swift:76–83`、`README.md:185–229`。
- **PR-8b カードの旧記述**。カード §4.6 / §4.8 は文書全体を先に `TraceValue` に復号する。現行はヘッダー／必要なメンバーだけを先に読み、再生に関係しない巨大な数値で失敗しない。カード §4.4 は具体トレースに Action がない場合を `unknownStepKind` にするが、現行は Action 種別で値がない場合を `malformedDocument` にする。プローブも現在は Cart・SyncSearch に ThrowingSystem を加えた 3 文書。根拠は `docs/phase1/cards/PR-8b.md:153–158,165–179,197–204,261–308`、`ReplayRunner.swift:101–157`、`Replay.swift:35–41`、`ChoiceSequenceJSON.swift:7–35`、`Sources/DeterminismProbe/main.swift:7–34`。
- **PR-10 カードの除外測定**。カード §4.4 の 4 通りは採否を決めたときの測定。現在の再実行は既定と P5 なしの 2 通り。baseline §2 の古い「既定」と §6 の時間は採否前の値で、現行の基準値は末尾の「反映」。根拠は `docs/phase1/cards/PR-10.md:150–165`、`Tests/AcceptanceTests/ShrinkQualityMeasurements.swift:14–31`、`docs/phase1/baseline.md:19–23,119–130,156–175`。
- **§4.7 の 5 手からの削除の説明**。第 3 手だけを消した場合、残りの最初の配送は縮んだ列の **3 手目**で #1 を受け取り、**4 手目**の #2 で現クエリに合う結果を表示する。DESIGN は最初の配送を「4 手目」としている。現在の T21 の期待値と合否はこの番号の説明に依存しない。根拠は `docs/phase1/DESIGN.md:579–595`、`docs/phase1/PR-5a-review.md:29`、`Tests/StateCheckCoreTests/PR7ShrinkTests.swift:123–139`。
- **§10.1 の見出し**。「未決定」の見出しの下に U1 の決定済みと U2 の未決定が並んでいる。根拠は `docs/phase1/DESIGN.md:1083–1090`。

## 検証の結果

環境は arm64、macOS 27.2.1、Xcode 27.2（27B52）、`xcrun swift --version` は Apple Swift 6.4.2（`swiftlang-6.4.2.1.9`）。

指定された引数のまま `xcrun swift build --build-tests --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-x13` と `xcrun swift test --scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-x13` を実行した。既定キャッシュは書き込みを拒否された。環境変数でキャッシュを移した再試行では SwiftPM の入れ子の sandbox が `sandbox_apply: Operation not permitted` になった。これらの試行は manifest の段階で終了コード 1、環境警告各 3 件、テスト実行なし。管理サンドボックス内で実行したまま、SwiftPM 側の `--disable-sandbox` を指定し、キャッシュ・設定・セキュリティのパスを `/private/tmp` の専用ディレクトリに置くと成功した。

~~~sh
cache_dir=/private/tmp/statecheck-x13-cache.4JWE6s
export CLANG_MODULE_CACHE_PATH="$cache_dir/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$cache_dir/swift"
export XDG_CACHE_HOME="$cache_dir/cache"
scratch=/private/tmp/claude-501/s/737580278225/scratchpad/build-x13
flags=(--disable-sandbox --cache-path "$cache_dir/cache" --config-path "$cache_dir/config"
       --security-path "$cache_dir/security" --scratch-path "$scratch")
xcrun swift build --build-tests "${flags[@]}"
xcrun swift test "${flags[@]}"
~~~

| 検証 | 終了コード | 警告 | テスト件数、失敗、known issues |
| --- | --- | --- | --- |
| 指定スクラッチで全ターゲット・テストのビルド | 0 | 0 | 約 11.57 秒。 |
| 指定スクラッチで全テスト | 0 | 0 | Swift Testing の集計 **278 件**（Core 239、Testing 25、Acceptance 14）。このうち **5 件は測定専用の skip**（`STATECHECK_MEASURE` 未指定）、実行 273 件、予期しない失敗 **0**、意図した known issues **6**。XCTest の集計は 0 件。 |
| 同じ `xcrun swift test` を既定並列で 10 回 | 全回 0 | 各回 0 | 各回 278 件、skip 5、失敗 0、known issues 6。 |
| 別スクラッチで `xcrun swift build --build-tests --sanitize=thread` と `xcrun swift test --sanitize=thread` を 3 回（同じキャッシュ指定方式） | ビルド・全回 0 | 各回 0、TSan の警告 0 | 各回 278 件、skip 5、失敗 0、known issues 6。 |
| `DeterminismProbe` を別プロセスで 2 回実行し `cmp` | 0 | 0 | 3 行 7,059 バイトが一致（違反 2、システムエラー 1）。 |
| `xcrun swift test --skip-build --filter AttachmentSmokeTests --attachments-path <作成済み一時ディレクトリ>` | 0 | 0 | 1 件、失敗 0、known issue 1。実ファイルの JSON を Python で読み、`statecheck.result`、`violation`、add/decrement の 2 手、選択値 `["0","0","1","0"]`、`observed` の欠落を確認。初回は出力先が未作成で CLI が拒否したため、作成後に再実行した。 |
| 別スクラッチで `xcrun swift build --build-system native --target StateCheckCore`、続けて `xcrun swift test --build-system native --filter StateCheckCoreTests` | 両方 0 | 各 1（macOS での native 指定に対する非推奨警告） | Core 239 件、失敗・known issues 0。フィルター後の実行に先立ち Testing と Acceptance のターゲットもコンパイル。 |
| `xcrun swiftc -typecheck` で README の秘匿例 | 0 | 0 | 同梱モジュールを import した async `@MainActor` 関数で、README の行 220–228 を型検査。外部への依存解決は行っていない。 |
| `xcrun swiftc` で標準入力から組み立てた小さな検証を実行 | コンパイル・実行とも 0 | 0 | 公開 API で 0 手中断時の停止理由と、257 個・添付なし時の文面を実測。入力条件と結果は「今回新たに確認した未達・残件」に記載。同梱 CartExample も別途実行し、操作値が `add(A)` / `decrement(A)` であることを確認。 |

known issues 6 件は、呼出元位置 1、期待した違反との不一致 2、構成エラー 1、codec 失敗 1、添付の smoke test 1。どれも意図的な issue を `withKnownIssue` で捕捉したもの。T11 の実測では 6 ケースすべて検出 200/200、最短到達は `syncSearch.ordinal.A` の 82/200 を除き 200/200 で、現在の基準値と一致した。T15 の時間の数値は baseline の記録を使用した。

GitHub Actions の実行については依頼文の「CI は緑」を受領済み。独立照会では `gh run list --commit 351386b` が API に接続できず、GitHub コネクターによる同 SHA の push・手動・schedule の照会はいずれも HTTP 404。監査では workflow の設定と macOS のローカル実測を確認し、リモートの CI と夜間 Stability の実行履歴、Linux と最低 OS の実機については証跡を取得できていない。

一時ログは `/private/tmp/swift-statecheck-x13-{build,test}-final.log`、指定引数での失敗ログ `/private/tmp/swift-statecheck-x13-build.log` と `/private/tmp/swift-statecheck-x13-test-exact.log`、 `/private/tmp/statecheck-x13-checks.kPoBkq/`、`/private/tmp/statecheck-x13-tsan.ACtuAK/`、`/private/tmp/statecheck-x13-native.xrQhR0/`。
