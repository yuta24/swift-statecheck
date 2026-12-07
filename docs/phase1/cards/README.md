# Phase 1 の実装カード（PR-8a〜PR-12）

作成: Claude Opus 5.5（Task K2、2026-12-05）。根拠: `docs/phase1/DESIGN.md`（改訂 2）、`Spikes/Phase1APISketch/`、`Sources/` の PR-0〜PR-5b の実装（コミット `41aa6e8`（旧 `3b283de`））、`docs/phase1/PR-*-review.md` の申し送り。

各カードは、設計の判断をカードの中で済ませ、実装者が「カードを満たすだけ」で済むように書いた。カードで決めたことは、各カードの「カードでの決定」の表にある。推測は「推測」と書いた。

## 1. カードの一覧

| カード | 内容 | 想定実装者 | 推奨レビュー | 規模 | 依存（マージ済みであること） |
| --- | --- | --- | --- | --- | --- |
| [PR-8a](PR-8a.md) | 3 つの文書の Codable 型、ワイヤ表現、`TraceCodec` / `StateCodec`、`DocumentWriter.trace`、JSON Schema | Claude Sonnet | Codex | M | PR-0、PR-1、PR-2（**PR-6 は不要**） |
| [PR-8b](PR-8b.md) | 3 つの `replay`、理由コードと優先順位、期待値との一致、`OutputPolicy` と結果の文書、`ChoiceSequence(jsonBytes:)`、DeterminismProbe | Codex | Claude | L | PR-6、PR-8a |
| [PR-9](PR-9.md) | Swift Testing 連携（文面、`Replay choices:` の行、添付） | Claude Sonnet | Codex | M | PR-6、PR-8b |
| [PR-10](PR-10.md) | 縮小品質と性能のベースライン、P4・P5 の除外実験、P2 の変種 | Codex か Claude Sonnet | 実装者と別のモデル | M | PR-7 |
| [PR-11](PR-11.md) | サンプル（`CartExample`）と README、T17 | GLM | Claude Sonnet | S | PR-7、PR-8b、PR-9 |
| [PR-12](PR-12.md) | 並列実行の安定性のテストと夜間の CI | DeepSeek | Claude Sonnet | S | PR-6、PR-7、PR-9 |

DESIGN §9.2 の PR-8 は、機械的に書ける PR-8a と、規則の多い PR-8b に分けた。`--filter` の名前は、PR-8a が `TraceWireTests`、PR-8b が DESIGN どおり `TraceTests`。

## 2. 依存関係

```
PR-6（実装中）──┬──────────────── PR-8b ──── PR-9 ──┬── PR-11
                │                   ▲                 └── PR-12
PR-8a ──────────┼───────────────────┘
（今すぐ始められる）│
                └── PR-7 ──────── PR-10
                         └─────────────────────（PR-11、PR-12 も PR-7 の後）
```

- PR-11 が PR-7 に依存するのは、サンプルのテストが「反例が 2 手に縮む」ことを確かめるため（DESIGN §9.2 は PR-9 だけを依存に挙げている）。
- PR-12 が PR-7 に依存するのは、比較する結果に縮小後の反例が含まれるため。

## 3. 並行に進められる組

| 時点 | 並行に進められるもの | 衝突しない理由 |
| --- | --- | --- |
| いま（PR-6 の実装中） | **PR-8a** と PR-6 | PR-8a は `Trace/`、`Output/`、新しいテストファイル、`docs/schemas/` だけを変える。PR-6 の `Exploration/` に触れず、`explore` も呼ばない |
| PR-6 のマージ後 | **PR-8b** と PR-7（と PR-P2） | PR-8b は `Replay/`、`Output/`、`DeterminismProbe`。PR-7 は `Shrinking/`（と `Results.swift` のコメント）。どちらも `Package.swift` を変えるのは PR-8b だけ |
| PR-7 と PR-8b のマージ後 | **PR-9** と **PR-10**（と PR-P3） | PR-9 は `Sources/StateCheckTesting/` と `Tests/StateCheckTestingTests/`。PR-10 は `Tests/AcceptanceTests/ShrinkQuality*` と `Shrinking/`（と、C の実験を行う場合だけ `Gen.swift` などの内部） |
| PR-9 のマージ後 | **PR-11** と **PR-12**（PR-10 とも並行可） | PR-11 は `CartExample`、`README.md`、`ExampleTests.swift`、`Package.swift` の 1 行。PR-12 は 2 つの新しいファイルだけ |

同じファイルを変えるもの（順番を守る）:

| ファイル | 変えるカード | 順番 |
| --- | --- | --- |
| `Package.swift` | PR-8b（`DeterminismProbe` の依存）、PR-11（`AcceptanceTests` の依存） | PR-8b → PR-11（別の行なので、順番が逆でも衝突は小さい） |
| `.github/workflows/ci.yml` | PR-8b（ステップ 1 つ） | PR-12 は別ファイル `stability.yml` にしたので衝突しない |
| `Output/Documents.swift` | PR-8a（struct の本体）、PR-8b（extension の本体） | PR-8a → PR-8b |
| `Output/DocumentWriter.swift` | PR-8a（`trace`）、PR-8b（`result`） | PR-8a → PR-8b |
| `Shrinking/` | PR-7、PR-10（注入点、P4・P5 の削除、C） | PR-7 → PR-10 |

## 4. PR-6 の完了後に見直す点

PR-6（Codex が実装中）の内部実装には依存しないように書いたが、次の点は PR-6 の振る舞いを仮定している。PR-6 のマージ後、PR-8b・PR-9 に着手する前に、オーケストレーター（またはレビュー担当）が PR-6 のコードを読んで確かめる。違っていたら、対応するカードの節を直す。

| # | 仮定 | 影響するカードと節 |
| --- | --- | --- |
| 1 | `runTrial` に `.trace(t)` と `maxSteps == t.steps.count` を渡すと、全ステップを送って違反がなければ `verdict == .passed` | PR-8b §4.2、§8 の 1 |
| 2 | `.strict(choices)` の実行中の読み取りの問題は `verdict == .invalidTrace(reason)`、生成器の失敗は `systemError(phase: .generate)`、`sentStepCount` はそれまでに送った手数 | PR-8b §4.5、§8 の 2、テスト 13〜16 |
| 3 | 違反などのない試行で `tearDown` が `.notConfirmed` を返すと `verdict == .incomplete(.isolationNotConfirmed)`（作業中の PR-6 で確認済み。PR-8b D-8b-11 はこれに合わせた）。`deadline == nil` なら期限で止まらない | PR-8b §4.2 の `stopReason`、§8 の 3 |
| 4 | `TrialOutcome.end?.lastObservedStepCount` が最後に観測した境界の手数 | PR-8b §4.2 の `observedStepCount`（D-8b-6） |
| 5 | `send` が投げたステップは `steps` / `InconclusiveTrial.steps` に入り、`sentStepCount` に数えられる。その選択列（`InconclusiveTrial.choices`）は投げたステップまでを含む | PR-8b §4.10（`counterexampleTrace` の `stepCount`）、テスト 12・23。PR-9 テスト 10（`Replay choices:` で `systemError` を再現） |
| 6 | 観測不能の試行の `InconclusiveTrial.choices` は、観測できなかった境界の直前のステップまでを含む | PR-9 テスト 11 |
| 7 | `ConfigurationError.invalidBudget` の文字列（作業中の PR-6 に合わせて `"observationBudget.wallClock"`） | PR-8b D-8b-9、テスト 18 |
| 8 | `SystemErrorInfo.errorDescription` は `includeErrorDescriptions` のときだけ埋まる（作業中の PR-6 の `runTrial` の引数）。`runTrial` の追加の引数（`isolationTracker:`、`includeErrorDescriptions:`）に既定値があること | PR-8b テスト 23 の 2 回目、§8 の 7・8 |
| 9 | `ExplorationResult.timings` を `includeTimings` のときに埋める | PR-10 §4.4 の時間の測定 |
| 10 | `Verdict.status` の実装（PR-6 のスタブ） | PR-8b、PR-9 の全体 |
| 11 | アダプターが `awaitBoundary` で返した `notQuiescent` の理由（`detail` を含む）を、そのまま判定に入れるか、探索器の理由に置き換えるか | PR-8b テスト 27(a)（どちらでもテストは成り立つように書いた） |

PR-7 への依頼（PR-10 が使う）:

- 縮小のパスの集合をテストから変える **内部** の注入点（PR-10 §4.2）。PR-7 に入っていなければ、PR-10 が `ShrinkPassOverride`（`@TaskLocal`）を足す。
- `acceptedByPass` のパスの名前の一覧を、PR-7 の説明かドキュメントコメントに書く（PR-10 の除外実験と `baseline.md` で使う）。

## 5. カードが決めた公開 API の追加

DESIGN とスケッチにない公開 API を、次のとおりカードで追加した。いずれも追加だけで、既存のシグネチャは変えない。スケッチ（`Spikes/Phase1APISketch/`）は更新していない。

| 追加 | カード | 理由 |
| --- | --- | --- |
| `TraceDocument` / `ResultDocument` の格納プロパティ、入れ子の型、`schemaID` | PR-8a | DESIGN §5.2 のフィールド（PR-0 のスタブに「PR-8 adds the schema fields」とある） |
| `TraceDocument.jsonBytes()`、`ResultDocument.jsonBytes()`、`ChoiceSequence.jsonBytes()` | PR-8a | 別モジュール（PR-9）と `DeterminismProbe` が、同じ符号化の設定でバイト列を作るため |
| `ChoiceSequence.init(jsonBytes:)` | PR-8b | DESIGN §5.4 の「選択列の JSON を受け取る入口」がどの関数かが決まっていなかった。`metadata` の復号エラーを `choiceMetadataMismatch` に写す場所 |
| `OutputPolicy.resolved(codecRedactsPayloads:)` | PR-8b | PR-9 が Core と同じ規則で、文面に選択列や自由文を載せてよいかを決めるため |

## 6. 設計への提案（DESIGN.md は変えていない）

1. **§5.2 の `null` の扱い。** 結果の文書の例は `"notQuiescent": null` のように `null` を書いているが、PR-8a は `nil` のフィールドのキーを書かない（D-8a-1）。読み手は欠落と `null` の両方を受け付ける。§5.2 に「`null` の例は説明のため。v1 の書き手は省く」と書き足すことを提案する。
2. **§5.2 の `replay` フィールド。** 再生の結果から結果の文書を作る公開 API（例: `ReplayResult.document(codec:)`）がないので、PR-8a は `ResultDocument` に `replay` を入れなかった（D-8a-6）。CONCEPT §8 の「再生結果に入力の手数・再生した手数・止まった理由」は、メモリ上の `ReplayResult` で満たしている。必要になったら任意フィールドとして足す（版は上げない）。
3. **§5.3 の整数値の小数表記。** `2.0` のような JSON の数値は `.int(2)` に正規化される（D-8a-2）。`.double(2.0)` は往復で `.int(2)` になる。§5.3 のワイヤ表現の表に 1 行足すことを提案する。
4. **§5.3 の `sortedKeys` の順序。** Foundation の `.sortedKeys` が大文字と小文字を区別しない比較をする場合（推測）、`runSeed` と `runsConfigured` の順序が Unicode の順と違う。バイト列の一致（T4）には影響しないが、他言語の書き手が同じバイト列を作るには規則が要る。PR-8a の実測の結果を §5.3 に書くことを提案する。
5. **§5.4 の選択列の JSON の入口。** `ChoiceSequence.init(jsonBytes:)` を §5.4 の入口の一覧に足す（公開 API の追加。§5 の表）。
6. **独自の codec の理由コード。** 利用者が自分で書いた codec は、`unknownActionName` を返す手段がない（`TraceDecodingFailure` と `InvalidTraceReason` に公開の初期化子がない）。Phase 1 では独自の codec の復号の失敗はすべて `actionDecodingFailed` になる。公開の初期化子を足すかを、Phase 2 の前に決めることを提案する。
7. **T4 (b) の実行方法。** DESIGN §9.2 の「`DeterminismProbe` の 2 回の実行の出力が `cmp` で一致する」を、テストではなく CI のステップ（`ci.yml` の macOS ジョブ）で行う（D-8b-10）。`AcceptanceTests` の `DeterminismProbe` への依存（PR-0-review 軽微 3）は不要になったが、PR-8b では外していない。外すなら PR-12 以降で `Package.swift` の 1 行を消す。
8. **T16 の添付の実ファイル。** 子プロセスの `swift test` を自動テストに入れず、`swift test --attachments-path` を使った手元の確認にした（D-9-6）。`--attachments-path` が Swift 6.4.2 にあることは `xcrun swift test --help` で確かめた。CI に入れるなら、`AttachmentSmokeTests` だけを `--attachments-path` つきで実行し、ファイルの有無を調べるステップを足す。
9. **T13 の実行場所。** 10 回の繰り返しと TSan は、`ci.yml` ではなく夜間の `stability.yml` に置いた（§8.3 が認めている形）。`ParallelExplorationTests` 自体は通常の CI の全テストに含まれる。
10. **§4.2 の P4・P5 の「寄与」の基準。** PR-10 §4.5 の 3 で「どれかの fixture で `shortest` が下がる、または候補の合計が 10% 以上増える」と決めた。DESIGN §4.2 に同じ基準を書くことを提案する。
11. **D1 の未検証事項。** DESIGN §2.2 と D1 は「macOS 14 の実機・iOS 17 での実行を PR-11 の前に確認する」としているが、どのカードもこれを行わない（実機が要る）。PR-11 の README には「確認済み」と書かないよう指示した。確認の担当を決める必要がある。
12. **`Package.swift` と `ci.yml` の所有。** PR-0 の所有だが、PR-8b と PR-11 が 1 行ずつ変える。§9.1 の所有表に「依存の追加は各 PR が行い、説明に書く」と足すことを提案する。

## 7. 全カードに共通の約束

- ツールチェーンは `xcrun swift`（Xcode 27.2 の Swift 6.4.2）。PATH の swiftly 6.3.3 は使わない。
- 完了条件: Swift 6 言語モードで警告 0、`xcrun swift test` が既定の並列実行で合格、カードの `--filter` のスイートが合格。
- サンドボックスの中で SwiftPM が失敗する場合は、DESIGN §3.0 のオプション（`--disable-sandbox`、`--scratch-path`、`--cache-path`、`--config-path`、`--security-path`、`CLANG_MODULE_CACHE_PATH`）を足す。
- 公開 API を変えない（カードが明示した追加だけを行う）。所有外のファイルを変えない（カードが明示した 1 行の変更を除く）。`git commit` しない。
- 軽量モデル向けのカード（PR-11、PR-12）は、シェルのループ・パイプ・スクリプトでの書き換えを使わないことを明記した。
