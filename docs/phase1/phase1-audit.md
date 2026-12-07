# Phase 1 完了監査（Task X13）

監査対象は `main` の `86632d2`（旧 `351386b`）（2026-12-05）。表の行番号はこのコミットを指す。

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
| §9.2 T0・N0 | 満たす | `d83ecce`（旧 `d0c8c44`）、`docs/phase1/prior-art.md:1`、`docs/phase1/naming.md:94–121` | 調査と名称・ライセンス・識別子の決定あり。公開時の保留は下記。 |
| §9.2 PR-0・PR-1・PR-2・PR-3・PR-4 | 満たす | `0701041`（旧 `9d4a1f9`）、`4d2b4a8`（旧 `437c397`）、`0750a3e`（旧 `3c04cc8`）、`5f52441`（旧 `a9601f5`）、`f294196`（旧 `cac3179`）、`Package.swift:1–35`、`Tests/StateCheckCoreTests/SystemTests.swift:217–280`、T8・T10・T14・T22・T24 | 骨組み、選択列と PRNG、仕様・集計、境界・隔離、固定列挙の生成を照合。 |
| §9.2 PR-5a・PR-5b | 満たす | `427ad57`（旧 `9413dca`）、`06f7e22`（旧 `1ec97ec`）、`Tests/StateCheckCoreTests/PR5aFixtureTests.swift:154–207,224–259`、`Tests/StateCheckCoreTests/PR5bGeneratorTests.swift:8–67` | 短い列の網羅・具体列の直接送信・5 手の復号を検査。 |
| §9.2 PR-6・PR-7 | 満たす | `996362a`（旧 `32d2a8d`）、`06e05e6`（旧 `0cbb934`）、T1〜T4(a)・T6〜T7・T9〜T10・T14・T18〜T19・T21〜T23・T25〜T27、`Sources/StateCheckCore/Exploration/Results.swift:115–134` | 試行・縮小の境界と統計を照合。PR-6 の縮小スタブは PR-7 で実装済み。 |
| §9.2 PR-8（8a・8b） | 一部 | `9a59361`（旧 `663ddc7`）、`a153c5e`（旧 `0e79a8d`）、`d80b918`（旧 `bf1593c`）、T4(b)・T5・T12・T20・T24 | 文書・再生・方針・決定性プローブあり。T12 の停止理由に残件。 |
| §9.2 PR-9・PR-10・PR-11 | 満たす | `2e31600`（旧 `ad9a725`）、`7ef57d1`（旧 `bb8dcc5`）、`86632d2`（旧 `351386b`）、T11・T15〜T17・T20、`docs/phase1/baseline.md:49–175`、`README.md:181–242` | Testing 連携、除外実験と P2 変種の不採用、導入例。個別の文書差分は下記。 |
| §9.2 PR-12 | 満たす | `4e13904`（旧 `32aa2f3`）、`.github/workflows/stability.yml:18–73`、T13 | この PR の成果物である反復と TSan の CI 設定は入っている。 |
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

| レビュー | `86632d2`（旧 `351386b`）での扱い |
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

GitHub Actions の実行については依頼文の「CI は緑」を受領済み。当時の独立照会では、`gh run list --commit 86632d2`（旧 `351386b`）に相当するコマンドで API に接続できず、GitHub コネクターによる同 SHA の push・手動・schedule の照会はいずれも HTTP 404。監査では workflow の設定と macOS のローカル実測を確認し、リモートの CI と夜間 Stability の実行履歴、Linux と最低 OS の実機については証跡を取得できていない。

一時ログは `/private/tmp/swift-statecheck-x13-{build,test}-final.log`、指定引数での失敗ログ `/private/tmp/swift-statecheck-x13-build.log` と `/private/tmp/swift-statecheck-x13-test-exact.log`、 `/private/tmp/statecheck-x13-checks.kPoBkq/`、`/private/tmp/statecheck-x13-tsan.ACtuAK/`、`/private/tmp/statecheck-x13-native.xrQhR0/`。

## 再監査（HEAD `75bc77d`（旧 `8756538`））

### 結論

**はい。Phase 1 は完了としてよい。** PR-P2・PR-P3 が先行実証の要件を満たし、0 手再生と長い選択列の報告を修正した。D1 と Linux Core ジョブは記録された制限の範囲で受け入れ済み。
通常の公開 API と Action 専用 v1 ワイヤの互換性を確認し、ルート全テストと PR-P2 のテストは合格した。商標確認は公開前、U2 は Phase 2 開始前に残る。

### 前回の未達・一部・残件の照合

根拠の行番号は `75bc77d`（旧 `8756538`）を指す。前回基点からの 6 コミットを照合した。監査対応は `3371152`（旧 `d0c4ba4`）、プローブのカードは `b7047f3`（旧 `63ca61a`）、実装は `2acac47`（旧 `65fa833`）・`c522502`（旧 `3bfaf61`）、D1 の受け入れは `2bd788d`（旧 `ffc9316`）、著作権者の決定は `75bc77d`（旧 `8756538`）。カードの修正確認と実装レビューを照合し、PR-P2 の取消後の隔離確認と PR-P3 の C2 → 照合 → ステップの追加の順序を現行テストで確認した。 `docs/phase1/cards/P2-P3-cards-review.md:130–199`、`docs/phase1/PR-P2-review.md:48–56`、`docs/phase1/PR-P3-review.md:65–74`。

| 項目 | 前回の状態 | 今の状態 | 根拠 |
| --- | --- | --- | --- |
| §1.3 探索予算切れ・ハング | 一部 | Phase 1 の範囲を満たす。観測予算切れと探索期限を報告する。同期 reducer の無限ループは MainActor を占有するため中断できないという設計上の制限が残る。 | DESIGN §1.3・§6.4（`docs/phase1/DESIGN.md:62,863`）、`README.md:244`、`Tests/StateCheckCoreTests/PR6BoundaryTests.swift:6–37,348–370` の `observationBudgetStopsWithoutReadingSlowState` と `stopsAtC1BeforeCreatingASystem`。 |
| §1.3 Plain Swift / TCA が同じ Core API | 一部 | 先行実証を満たす。Plain Swift の例と TCA 1.26.2 の Store が `TestSystem` を介して同じ Core の `explore` を使う。TCA アダプター本体は Phase 2。 | `2acac47`（旧 `65fa833`）、`Tests/AcceptanceTests/ExampleTests.swift:13–52`、`Spikes/Phase2StoreProbe/Tests/Phase2StoreProbeTests/StoreProbeTests.swift:9–49,81–91` の `effectFreeActionExercisesCore`・`effectResponseIsObservedButNeverGenerated`・`effectResponseBugIsFound`、`docs/phase1/DESIGN.md:63,1101–1107`。 |
| §1.3 内部応答 Action を持つ TCA Feature | 一部 | プローブで実証済み。外部送信は 3 試行とも `.startWork` だけで、応答後は `pending == 0`、`completed == 1`、仕様を通過する。任意の Feature への適用は Phase 2。 | `2acac47`（旧 `65fa833`）、`Spikes/Phase2StoreProbe/Tests/Phase2StoreProbeTests/StoreProbeTests.swift:26–49` の `effectResponseIsObservedButNeverGenerated`、`docs/phase1/connection-probes.md:66`、`docs/phase1/DESIGN.md:67,1105`。 |
| §1.3 制御外の非同期待機 | 一部 | Phase 1 の範囲を満たす。Core と PR-P2 の追跡対象では予算切れを報告する。PR-P2 の I4 では追跡外の稼働中 Effect を見落とした。未対応 Effect の検出は Phase 2、待機の帰属と固有の観測不能理由は Phase 3。 | `Tests/StateCheckCoreTests/PR6BoundaryTests.swift:6–37`、`Spikes/Phase2StoreProbe/Tests/Phase2StoreProbeTests/StoreProbeTests.swift:93–133` の `blockedEffectIsNotQuiescentAndIsCancelled`、`docs/phase1/connection-probes.md:64,77,91–96`（I4 は保存記録）、`docs/phase1/DESIGN.md:69,849,1103,1118`。 |
| §1.3 実装変更後の再生 | 一部 | Phase 1 の Action 名・ペイロードの検査を満たす。PR-P3 では固定 ID と入力の不一致も拒否した。実データでの入力の秘匿・正規化・照合は Phase 3。 | `Tests/StateCheckCoreTests/TraceTests.swift:191–228` の `firstFailingStepWinsAndNothingIsSent`・`unknownNameAndUndecodablePayload`、`Tests/StateCheckSimulationProbeTests/SimulationProbeTests.swift:72–93` の `replayRejectsAMismatchedCompletion`、`c522502`（旧 `3bfaf61`）、`docs/phase1/DESIGN.md:72,1113`。 |
| §8.2 T12・§1.1 S7・§9.2 PR-8 の再生、残件 2 | 一部。初期境界の観測前に止まる 0 手の再生が `.completed` になった | 満たす。該当例の判定は `incomplete(isolationNotConfirmed)`、停止理由は `.cancelled`。初期境界まで観測して終えた 0 手再生なら、隔離未確認でも停止理由は `.completed`。 | `3371152`（旧 `d0c4ba4`）、`Sources/StateCheckCore/Replay/ReplayRunner.swift:14–35`、`Tests/StateCheckCoreTests/TraceTests.swift:297–322` の `cancellationBeforeInitialObservationOfEmptyTraceIsCancelled`、観測済みの対照実測は `docs/phase1/phase1-audit-fixes-review.md:33,60`。 |
| §1.1 S8 スキーマ v1 | 一部。再生結果の文書化入口がなかった | 満たす。DESIGN 改訂 3 で結果 JSON の範囲を探索結果と定義した。保存した探索結果に `trace` があれば再生できる。 | `3371152`（旧 `d0c4ba4`）、`docs/phase1/DESIGN.md:609–619,678–685,761`、`Sources/StateCheckCore/Output/Documents.swift:254–295`、`Sources/StateCheckCore/Replay/Replay.swift:49–78`、`Tests/StateCheckCoreTests/TraceWireTests.swift:115–130,237–244`。 |
| §1.1 S12・§9.2 PR-P2/PR-P3、残件 1 | S12 は一部、プローブ 2 件は未達 | 満たす。両プローブが入り、接続条件ごとの確認結果と申し送りを共有文書に記録した。 | `2acac47`（旧 `65fa833`）・`c522502`（旧 `3bfaf61`）、`docs/phase1/DESIGN.md:31,1037–1038`、`docs/phase1/connection-probes.md:58–68,130–141`。 |
| §11.1 PR-P2 の先行実証 | 未達 | 満たす。別パッケージで Effect なしの Action と協力的な単一の `.run` を探索し、境界と取消後の隔離を確認した。Effect の対応範囲と外部の Core 専用利用側での検証は Phase 2。 | `2acac47`（旧 `65fa833`）、`Spikes/Phase2StoreProbe/Package.swift:8–20`、`Spikes/Phase2StoreProbe/Sources/Phase2StoreProbe/StoreSystem.swift:36–74`、`Spikes/Phase2StoreProbe/Tests/Phase2StoreProbeTests/StoreProbeTests.swift:9–193`（8 件合格）、`docs/phase1/connection-probes.md:58–68,91–96`。 |
| §11.2 PR-P3 の足場と先行実証 | 一部 | 満たす。非 product の別ターゲットから候補 SPI を使い、型付き完了イベントの列挙・適用・再生と保留から完了までの境界を実証した。可用性の分離も確認済み。実 Task の停止の証明と複数待機、正式な公開 API と理由コードは Phase 3。 | `c522502`（旧 `3bfaf61`）、`Package.swift:13–27`、`Sources/StateCheckCore/Simulation/SimulationProbeSPI.swift:1–78`、`Sources/StateCheckSimulationProbe/SimulationProbe.swift:30–56`、`Tests/StateCheckSimulationProbeTests/SimulationProbeTests.swift:28–59,76–117,181–192`、`docs/phase1/connection-probes.md:130–160,197–203`。 |
| §8.3 Linux CI・§10 D10、残件 4 | 一部。Core テストのビルドが統合側に依存しうる | 制限を受け入れ済み。Core 単体のビルドと Core テストだけの実行は設定されている。現構成のテストビルドには統合側も含まれる。macOS の native ビルドで再現。Linux 上のビルド失敗の波及は未実測で、可能性は推測。 | `3371152`（旧 `d0c4ba4`）、`docs/phase1/DESIGN.md:976–981,1082`（2026-12-06 の決定）、`.github/workflows/ci.yml:43–75`、下記の native 検証。 |
| §10 D1 最低 OS | 一部。下限での実行と Task 照合の可用性分離を未確認 | ユーザー決定の範囲で受け入れ済み。iOS 17.0 配置先のテストが iOS 26.2 で合格した記録を確認。macOS 14 配置先のビルドと Task 照合だけの可用性分離も確認。iOS 17 と macOS 14 上での実行は未確認。 | `2bd788d`（旧 `ffc9316`）、`docs/phase1/DESIGN.md:1073`、`Package.swift:6–12`、`Sources/StateCheckSimulationProbe/TaskIdentity.swift:1–16`、下記の D1 証跡。 |
| §10 D4 公開 API | 一部。PR-P3 の候補 API との両立が未実証 | 満たす。Core・Testing の通常の公開 API は差分 0、候補 9 パスは SPI グラフで確認した。 | `c522502`（旧 `3bfaf61`）、`docs/phase1/DESIGN.md:1076`、`docs/phase1/cards/PR-P3.md:368–453`、下記の再抽出。 |
| 残件 3　257 個以上で添付がないときの案内 | 添付がなくても添付へ誘導 | 解消。添付ありは添付へ案内し、codec 未指定は codec を案内する。符号化失敗時は選択列の省略理由と添付失敗を報告する。 | `3371152`（旧 `d0c4ba4`）、`Sources/StateCheckTesting/IssueText.swift:29–37,107–129`、`Tests/StateCheckTestingTests/IssueTextTests.swift:108–145` の `limitIs256Values` と符号化失敗の検査、`docs/phase1/DESIGN.md:906`。 |

### 前回の文書と実装の食い違い

| 項目 | 前回の状態 | 今の状態 | 根拠 |
| --- | --- | --- | --- |
| 再生の停止理由 | 0 手取消の実装と §5.4・カードの説明が不一致 | 解消。初期境界の観測前後で停止理由を分け、`tearDown` の隔離未確認で判定を書き換えるのは `passed` / `incomplete` の場合と記載した。 | `3371152`（旧 `d0c4ba4`）、`docs/phase1/DESIGN.md:764–766,778–783`、`docs/phase1/cards/PR-8b.md:134,331`、`Sources/StateCheckCore/Replay/ReplayRunner.swift:18–35`。 |
| 再生結果の JSON | §5.1 が再生結果全体の文書化を含めていた | 解消。探索結果の文書化と、保存した探索結果の `trace` の再生を説明する。§5.2 から `replay` フィールドの例も削除した。 | `3371152`（旧 `d0c4ba4`）、`docs/phase1/DESIGN.md:613,678–685`、`Sources/StateCheckCore/Output/Documents.swift:20–32,254–295`。 |
| 生成失敗と再生の予算 | issue の例外、添付、予算、エラー説明文が不足 | 反映済み。生成失敗時の添付は `trace` を省き、出力方針が許せば確定済みの選択値だけを含む。README は同じ観測予算を渡すことと再生結果の説明文が `nil` になることを明記した。「通常 `.passed`」は、再生時の観測・評価・隔離も正常に終わる場合の説明として読む。隔離未確認の実測例は修正レビューに残る。 | `3371152`（旧 `d0c4ba4`）、`README.md:183–193`、`docs/phase1/DESIGN.md:908`、`docs/phase1/phase1-audit-fixes-review.md:61`。 |
| README の導入例と factory | 同梱ターゲットの前提と再利用の検出範囲が不明確 | 解消。同梱の `CartExample` を利用者自身の型に置き換えることと、同じ探索内で同一インスタンスを再度取得したときの停止を明記した。 | `3371152`（旧 `d0c4ba4`）、`README.md:41,240`、`Package.swift:13–24`、`Tests/AcceptanceTests/ExampleTests.swift:84–98` の `readmeMatchesSource`。 |
| README のワイヤ表現 | 整数精度と文字列 ID の案内がなかった | 解消。他言語の読み手では 2^53 を超える整数の精度を失う場合があるため、移植性が必要な ID を文字列にするよう記載した。 | `3371152`（旧 `d0c4ba4`）、`README.md:193`、`docs/phase1/DESIGN.md:728–729`。 |
| PR-8b カード | 文書全体の先行復号、Action 欠落時のコード、決定性プローブの件数が旧記述のまま | 改訂注記で現行を明記。必要メンバーと `metadata` の先読み、Action ステップの値欠落は `malformedDocument`、決定性プローブは 3 文書。 | `3371152`（旧 `d0c4ba4`）、`docs/phase1/cards/PR-8b.md:159,182,209,269`、`Sources/StateCheckCore/Replay/Replay.swift:35–41`、`Sources/DeterminismProbe/main.swift:7–34`。 |
| PR-10 の除外測定 | 採否時の 4 通りと現行の 2 通りを混同しうる | 解消。カードと baseline に測定時点が明記され、現行の `default` と `withoutP5` は測定コードと一致する。 | `3371152`（旧 `d0c4ba4`）、`docs/phase1/cards/PR-10.md:167`、`docs/phase1/baseline.md:19–25,121–132,153–175`、`Tests/AcceptanceTests/ShrinkQualityMeasurements.swift:14–29`。 |
| DESIGN §4.7 の削除手順 | 第 3 手を消した後の配送手番が誤っていた | 解消。縮んだ列の第 3 手で #1、第 4 手で #2 を配送する。T21 も合格。 | `3371152`（旧 `d0c4ba4`）、`docs/phase1/DESIGN.md:589–595`、`Tests/StateCheckCoreTests/PR7ShrinkTests.swift:123–139` の `seedNineShrinksByDeletingAndAdjusting`。 |
| DESIGN §10.1 の見出し | 「未決定」に決定済みの U1 も含まれていた | 解消。「ユーザーの判断事項」に改め、U1 決定済みと U2 未決定を明記した。 | `3371152`（旧 `d0c4ba4`）、`docs/phase1/DESIGN.md:1086–1093`。 |

### 検証の結果

実測環境は arm64、macOS 27.2.1、Xcode 27.2、Apple Swift 6.4.2。SwiftPM は前回と同じく `--disable-sandbox` と一時領域のキャッシュ・設定・セキュリティパスを使用した。

| 検証 | 結果 |
| --- | --- |
| 指定の `--scratch-path /private/tmp/claude-501/s/737580278225/scratchpad/build-x27` で `xcrun swift build --build-tests`・`xcrun swift test` | 両方終了 0、警告 0。Swift Testing **289 件**（Core 240、Testing 25、Acceptance 14、PR-P3 10）、測定用 skip 5、意図的な known issues 6、予期しない失敗 0。T11 は 6 ケースとも検出 200/200、最短到達は `syncSearch.ordinal.A` の 82/200 を除き 200/200。82/200 は D12 のユーザー決定で維持する下限と一致する（`docs/phase1/DESIGN.md:1084`、`docs/phase1/baseline.md:162–173`）。 |
| `xcrun swift test --package-path Spikes/Phase2StoreProbe` | 初回は空のキャッシュから依存を取得できず、テスト開始前に終了 1。既存の `build-p2` の依存チェックアウトとビルド済みマクロ支援ファイルを別の一時スクラッチにコピーし、ロックファイル固定・更新なしでビルドとテストを再実行した。終了 0、8 件合格、予期しない失敗 0。再試行で `--skip-update` の非推奨警告が 1 件。 |
| 通常の公開 API（`86632d2`（旧 `351386b`）と `75bc77d`（旧 `8756538`）） | `git archive` の比較元と現行ツリーから `swift package dump-symbol-graph --minimum-access-level public` で再抽出し、PR-P3 カード §6.2 のスクリプトで比較した。文書コメントとソース位置を除き差分 **0**。Core は 663 シンボル・985 関係、Testing は拡張グラフを含め 10 シンボル・11 関係。直接抽出の SPI 陽性対照で候補 9 パスを確認。ルートの公開 product、最低 OS 宣言、外部依存 0 を確認した（`Package.swift:6–27`）。 |
| v1 ワイヤと決定性 | `docs/schemas/` と出力実装に差分 0。 `traceDocumentGoldenBytes`・`choiceSequenceGoldenBytes`・`resultDocumentGoldenRoundTrip` が合格。 `DeterminismProbe` の現行 2 プロセスと `86632d2`（旧 `351386b`）の出力は `cmp` で一致（3 行、7,059 バイト）。 `actionOnlyReplayStillRejectsAnEvent` は位置 1 の `unknownStepKind` と factory 未呼び出しを確認した。イベント付き SPI トレースはメモリ内検証用で、v1 の保存対象は Action 専用（`docs/phase1/connection-probes.md:197–203`）。 |
| CI の設定と Linux Core ジョブの制限 | `86632d2..75bc77d`（旧 `351386b..8756538`）で workflow に差分 0。macOS と Linux 統合の全テストに PR-P3 が加わる構成で、PR-P2 は別パッケージ。macOS の夜間・手動 Stability は既定並列 10 回と TSan 3 回を維持（`.github/workflows/ci.yml:15–75`、`.github/workflows/stability.yml:6–9,18–73`）。ローカルの macOS native 指定で Core 単体ビルドと Core 240 件が合格し、後者のビルドに Testing・Acceptance・PR-P3 テストが含まれた。GitHub Actions の実行履歴、Linux での実行、夜間 Stability の再実行は今回未確認。 |

**D1 の証跡。** 指定 UUID と scratchpad 内の新規 `-derivedDataPath` で `xcodebuild test -scheme swift-statecheck-Package` を試行した。CoreSimulatorService の接続とログ書き込みが拒否され、最終的に Xcode はパッケージを認識できず終了コード 66 で停止した。今回のシミュレータ再実行はできなかった。

既存の `dd-ios/Logs/Test/*.xcresult` を `xcresulttool get object --legacy` で読み、テスト成功、指定 UUID の iPhone 17 Pro シミュレータ、実行 OS **iOS 26.2 (23C54)** を確認した。保存済み `logs/ios-sim-test.log` の Swift Testing 集計は Core 238、Testing 25、Acceptance 14、PR-P3 10 件で、`** TEST SUCCEEDED **` と一致する。Core の差 2 件は macOS 限定の `CoreDependencyTests`。 `vtool -show-build` では 4 つのテストバイナリが `IOSSIMULATOR / minos 17.0`、実機向け Core・Testing が `IOS / minos 17.0` で、保存済みの両実機向けビルドログも成功し `warning:` は 0 行だった。今回の Core、Testing、PR-P3 テストの macOS バイナリは `minos 14.0`。Task 照合関数は注釈を外すと macOS 14 配置先で非同期 `withUnsafeCurrentTask` の可用性診断が出て、macOS 15 配置先および注釈付きの macOS 14 配置先では型検査が通った。ホスト上の `taskIdentityMatchesInAnAsyncTask` も合格した。以上は DESIGN §10 D1 の受け入れ記録と一致する。最低 OS そのものの実行は iOS 17・macOS 14 とも未確認であり、tvOS・watchOS・visionOS は未検証。

一時ログは `/private/tmp/statecheck-x27-core.sY37XS/`、`/private/tmp/statecheck-x27-spike.jAGVgJ/`、`/private/tmp/statecheck-x27-api.TNA0H0/`、`/private/tmp/statecheck-x27-native.Tysz0X/`、指定 scratchpad 内の `ios-x27.fZBIgM/`。D1 の既存証跡は同じ scratchpad の `logs/ios-sim-test.log`、`logs/ios-device-StateCheck{Core,Testing}.log`、`dd-ios/`、`dd-ios-device/`。

### 残る事項

| 時期 | 残る事項 | Phase 1 の完了への影響 |
| --- | --- | --- |
| 公開前 | 米国商標 `STATECHECK` 第 9 類の指定商品・役務を USPTO TSDR または専門家で確認する。確認前は公開を保留する。著作権者は `yuta24` に決まり、`NOTICE` に記載済み。 | Phase 1 の完了は可。公開は確認待ち（`docs/phase1/naming.md:110–118`、`NOTICE:2`、`75bc77d`（旧 `8756538`））。 |
| Phase 2 開始前 | U2 を判断する。現行は `send` の `CancellationError` を `systemError(phase: .send)` とする。PR-P2 の取消試験はこの例外経路を通らない。 | Phase 1 の完了は可。判断時期は DESIGN に明記済み（`docs/phase1/DESIGN.md:1093`、`docs/phase1/connection-probes.md:96`）。 |
| Phase 2・3 の実装時 | 追跡外・長寿命 Effect と外部 Core 専用利用側の検証、実データのイベント照合、複数待機の順序、協力契約と正式な理由コード。 | 接続プローブの成果に基づく申し送り（`docs/phase1/DESIGN.md:1099–1118`、`docs/phase1/connection-probes.md:58–68,130–141`）。 |
| 受け入れ済みの検証範囲 | D1 の最低 OS 上での実行、Linux Core テストのビルド分離。DESIGN §2.2 と接続プローブに残る旧来の D1 確認予定には、後から記録された §10 D1 のユーザー決定を適用する。 | Phase 1 の完了は可（`docs/phase1/DESIGN.md:112,980,1073`、`docs/phase1/connection-probes.md:139,203`）。 |
