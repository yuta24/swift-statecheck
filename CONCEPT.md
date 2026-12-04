# StateCheck — Concept & Implementation Brief

> Deterministic behavioral testing for Swift.
> Architecture-independent core, first-class TCA integration.

Status: Draft / implementation starting point

## 1. Vision

StateCheck is an open-source Swift testing framework for automatically exploring application behavior and finding violations of executable specifications. It combines stateful property-based testing, model-based testing, controlled concurrency testing, and deterministic simulation.

コーディングエージェントが実装を高速に変更する時代に、人間が個別のテストケースを列挙するのではなく、守るべき仕様を定義し、検証エンジンが違反する操作列を探索する開発体験を提供する。

TCA (The Composable Architecture) を最初の主要ユースケースとするが、コアはTCAに依存しない。独自Reducer、UDF、MVVM、Actor、Swift製バックエンドにも段階的に適用できる設計を目指す。

## 2. Problem statement

- 手書きテストは、開発者が事前に想定した操作順序や障害に偏る。
- 状態・操作・非同期レスポンスの組み合わせは急速に増加する。
- 既存のE2Eテストは状態観測、初期化、反例縮小のコストが高い。
- エージェントが実装とテストを同時に変更すると、仕様違反を見逃す可能性がある。
- 完全な参照モデルを別途維持することは導入障壁になる。

StateCheckは、既存の状態と操作の型を再利用し、独立した不変条件・契約を少量追加することで、段階的な自動検証を可能にする。

## 3. Design principles

1. **Architecture-independent core:** TCA、SwiftUI、UIKitに依存しない。
2. **TCA-first adoption:** 最初の実用的な統合はTCAとする。
3. **Specification over examples:** 個別の操作列ではなく、成立すべき性質を記述する。
4. **Independent oracle:** 実装自身を正解として扱わない。仕様と実装を分離する。
5. **Deterministic by construction:** 制御可能な乱数、時間、外部イベントを使用する。制御外の非決定性を隠さない。
6. **Reproducible counterexamples:** 失敗した操作列を保存・再実行・縮小する。
7. **Incremental adoption:** 一つの機能、一つの不変条件から導入できる。
8. **Swift-native:** Swift 6、Swift Package Manager、Swift Testing、型安全なAPIを優先する。
9. **Agent-friendly, not AI-dependent:** LLMなしで探索・判定・再現が可能。機械可読な結果を提供する。
10. **Reuse before invention:** 既存のジェネレーター、縮小器、Clock、テスト機構を評価し、必要な場合のみ独自実装する。

## 4. Architecture

```mermaid
flowchart TD
    A[Swift Testing / CLI / Coding Agent] --> B[StateCheck Core]
    B --> C[Simulation Runtime]
    B --> D[System Adapter Protocol]
    C --> D
    D --> E[TCA Adapter]
    D --> F[Plain Swift Reducer Adapter]
    D --> G[Custom Adapter: MVVM / Actor]
```

### Package boundaries (proposed)

| Module | Responsibility |
| --- | --- |
| StateCheckCore | Specification, generators, exploration, trace, shrinking, replay |
| StateCheckSimulation | Controlled dependencies, virtual time, external event scheduling, fault injection |
| StateCheckTesting | Swift Testing integration and final failure reporting |
| StateCheckTCA | TCA-specific adapter and dependency integration |
| StateCheckCLI | Optional trace inspection and replay orchestration (later) |

依存方向はアダプターからコアへ向ける。CoreはTCAをimportしない。SwiftPMのパッケージ解決自体からTCAを除外できるよう、TCAアダプターは別パッケージに分離することを優先する。代替案としてSwiftPMのpackage traitsによるオプショナル依存があるが、traitsで依存の解決自体を省略できるかは未検証であり、Phase 0で確認してから採否を決める。初期段階では過剰なモジュール分割を避け、必要に応じて分離する。

## 5. Core abstractions

以下は設計意図を示す暫定APIであり、コンパイル済みの実装ではない。実装時にSwiftの型制約・並行処理制約に合わせて調整する。

```swift
@MainActor
public protocol TestSystem {
    associatedtype State
    associatedtype Action

    func snapshot() async throws -> State
    func send(_ action: Action) async throws
    func reset() async throws
}
```

`@MainActor` は初期のUIロジック向けの簡略化。汎用コア全体をMainActorに固定する必要はない。Actor isolation、Sendable、スナップショットの値セマンティクスをPoCで検討する。特に `snapshot()` が返すStateに `Sendable` を要求するかどうかはTCAのStateとの相性に直結するため、PoCで判断する。

Adapter contract:

- snapshotは観測時点の安定した値を返す。可変参照の共有を避ける。
- sendは明示された観測境界まで操作を処理する。非同期Effectの全完了を暗黙に待たない。観測境界の定義は §9「Observation boundary (quiescence)」に従う。
- resetは以前のタスク・依存状態・仮想時間・乱数状態を隔離する。可能なら試行ごとに新しいシステムをfactoryから生成する。
- 実行失敗、仕様違反、タイムアウト、再現不能を区別する。
- 非同期版では外部イベントの列挙・選択・処理完了の同期を別の能力として追加する。

## 6. Executable specifications

| Kind | Meaning | Example |
| --- | --- | --- |
| Invariant | 各観測境界で成立すべき性質 | 数量は正、残高は非負 |
| Transition contract | 操作前後の関係 | 削除後に対象IDが存在しない |
| Temporal property | 履歴や時間に関する性質 | ログアウト後に古い応答を反映しない |
| Effect contract | 外部操作の履歴に関する性質 | 同一注文の決済を重複実行しない |
| Reference model (optional) | 独立した期待状態との比較 | カートの合計や同期結果 |

MVPはInvariantとTransition contractに限定する。完全な参照モデルは必須にしない。この最小構成は厳密にはstateful property-based testingに近い。参照モデルを追加することでmodel-based testingにも対応する。

### Illustrative API

```swift
let specification = Specification<CartState, CartAction> {
    Invariant("positive-quantity") { state in
        state.items.allSatisfy { $0.quantity > 0 }
    }
    Contract("remove-item") { before, action, after in
        guard case let .remove(id) = action else { return true }
        return !after.items.contains { $0.id == id }
    }
}

let result = try await explore(
    makeSystem: makeCartSystem,
    specification: specification,
    actions: cartActionGenerator,
    configuration: .init(seed: 42, runs: 100, maxSteps: 30)
)
```

仕様には安定したIDを付ける。適用対象外と成功を内部的に区別し、未実行の契約や生成されないActionを検出できるようにする。仕様を弱めて失敗を消すことを通常の修正手段としない。

### Specification quality (oracle strength)

エージェントが実装と仕様を同時に変更する状況では、「仕様を弱めない」という指示だけでは不十分である。仕様の検出力を仕組みとして可視化・検証する。

- **Specification coverage report（必須出力）:** 各Invariant / Contractの評価回数・適用回数・適用対象外回数、生成されたActionの種類別回数を結果に必ず含める。一度も適用されなかった契約や生成されなかったActionは警告として報告する。
- **Detection-power fixtures:** 意図的なバグを含むfixtureをCIで常時実行し、各仕様が対応するバグを検出し続けることを確認する（仕様の回帰テスト）。仕様の変更によってfixtureの検出が失われた場合は失敗とする。
- 将来的には実装へのミューテーションで仕様の検出力を測ることを検討する（初期スコープ外）。

## 7. Exploration engine

MVP algorithm:

1. Seed付き乱数生成器を初期化する。
2. 新しいシステムを生成し、初期状態の不変条件を検証する。
3. 現在の状態から有効なAction候補と入力値を生成する。
4. Actionを実行し、前後の状態と操作を記録する。
5. 適用可能な契約と不変条件を検証する。
6. 予算内で繰り返す。候補がなければ試行を終了する。
7. 仕様違反時は同じ違反を再現する短い操作列を探索する。
8. 結果・トレース・再現情報を返す。

状態依存の生成をサポートする（例: 既存IDの削除）。無効入力への耐性も仕様として必要なら明示的に生成する。実装の誤った状態を根拠に重要な操作を除外しないよう、生成条件をレビュー可能にする。

初期探索はseed付きランダム探索とする。BFS、状態抽象化、カバレッジ誘導、変更誘導、部分順序削減は後続機能。有限の探索は正しさの証明ではない。

### External vs internal actions

TCAなどのAction型には、ユーザー意図を表すAction（例: `.searchQueryChanged`）と、Effectの応答として内部で送られるAction（例: `.searchResponse(.success(...))`）が混在することが多い。探索器が内部Actionを直接送ると、現実には起こり得ない遷移が生成され、偽陽性の原因になる。

- ジェネレーターは「外部から送ってよいAction」の集合を明示的に定義させる。Action型から全ケースを自動列挙して生成する方式をデフォルトにしない。
- 内部Action（非同期応答）の到着は、Phase 3でDependency層の外部イベント選択として探索する。Phase 2のAction生成とPhase 3のイベント選択はこの境界で役割を分担する。

## 8. Counterexample shrinking and replay

- 操作列の区間削除、単一操作削除、入力値の縮小を試みる。
- 各候補を新しいシステムで再実行する。
- 前提条件が壊れた候補は棄却する。別の仕様違反に変わった候補も原則棄却する。
- 同じ仕様IDの違反を維持する候補だけを採用する。
- 縮小の実行回数・時間に予算を設定する。
- 大域的最短を保証しない。縮小済み反例として報告する。

### Shrinking representation: choice sequence

状態依存の生成や非同期イベントを含むトレースでは、Actionを1つ削除するだけで後続の候補集合や保留イベントIDがずれ、Action列を直接縮小する方式は壊れやすい。そこで、Hypothesis方式に倣い、探索中の乱数による**選択列（choice sequence）**を一次表現として記録し、これを縮小する。

- Action選択、入力値生成、外部イベントの選択・完了順序、仮想時間の進行をすべて選択列上の値として表現する。
- 選択列の区間削除・値の縮小（0方向）を行い、ジェネレーターを再実行して候補トレースを得る。これにより、Action列・入力値・イベント順序の縮小を単一の仕組みで扱える。
- 再実行で範囲外となった選択値は有効範囲に丸めるか、候補を棄却する（詳細はPoCで決定）。

Seedや選択列だけではジェネレーターや実装の変更後に再現できない可能性がある。そのため、縮小用の選択列とは別に、具体的な操作・イベント列（concrete trace）も保存する二本立てとする。任意のActionを自動シリアライズできるとは仮定せず、Codable制約または利用者提供のcodecを用意する。

### Machine-readable result (illustrative)

```json
{
  "schemaVersion": 1,
  "status": "violation",
  "specificationID": "positive-quantity",
  "seed": 42,
  "originalStepCount": 18,
  "trace": [
    {"kind": "action", "name": "add", "payload": {"id": "A"}},
    {"kind": "action", "name": "decrement", "payload": {"id": "A"}}
  ],
  "observed": {"quantity": 0}
}
```

実際のトレースには必要に応じて仮想時刻、外部イベント、期待値、実際値、バージョン情報を含める。機密情報の記録はデフォルトで抑制し、redactionを可能にする。

## 9. Deterministic simulation (key differentiator)

非同期処理の全スケジューリングを制御するのではなく、まずDependency境界で観測可能な外部イベントを制御する。

探索対象:

- ユーザーAction
- 保留中の外部リクエストの成功・失敗・完了順序
- 仮想時間の進行
- キャンセル、タイムアウト、再試行
- 必要に応じてストリームイベント

```mermaid
flowchart LR
    A[Application] --> B[Injected dependency]
    B --> C[Pending requests]
    D[Explorer] --> E[Controlled scheduler]
    E --> C
    C --> F[Selected completion]
    F --> A
```

本番コードは通常のDependencyインターフェースを維持し、テスト時に制御可能な実装を注入する。StateCheck専用APIを本番ロジック全体に埋め込むことを避ける。

Runtime requirements:

- 保留中イベントの安定したIDと型付き結果生成。
- 完了・キャンセルの競合に対する安全なcontinuation管理。
- イベント処理後の観測境界を明示する同期機構。
- 仮想Clockと外部イベントの再現可能な選択。
- 試行終了時のタスクのキャンセルと隔離。
- 制御外のTask、実時間、I/Oがある場合は完全な決定性を主張しない。

固定sleepやTask.yieldの反復だけを同期保証として使用しない。任意のSwift Concurrencyスケジューリングを完全制御することは初期スコープ外。

### Observation boundary (quiescence)

Swiftには「すべてのタスクがアイドルになった」ことを知る公開APIがない。このため観測境界の定義と実装可能性は、シミュレーション全体の成否を左右する最重要の技術課題であり、Phase 0の最優先検証項目とする。

暫定定義:

> すべての in-flight Effect（およびその子タスク）が「完了済み」または「制御下の待機点（制御Dependencyのcontinuation、仮想Clockのsleep）で停止中」のいずれかである状態を観測境界（quiescent）とする。

実現方針（PoCで検証）:

- 制御Dependencyと仮想Clockは、待機の開始・再開をランタイムに登録する。
- アダプターはin-flight Effectを追跡する（TCAではStore / Reducerのラップ、Plain Swiftではランタイム経由のタスク起動）。
- 1つのEffectが複数の待機点を並行して持つ場合（`async let`、TaskGroup等）があるため、単純な件数の一致ではなく、Effectごとに「実行中の部分が残っていない」ことを判定する方式を検討する。単純な件数比較で足りるかはPoCで確認する。
- 制御外の待機（実時間、制御されていないI/O、追跡外のTask）は直接検出できない前提とする。予算内に境界へ到達しない場合はタイムアウトとし、「違反なし」ではなく「非決定的/観測不能」として報告する。
- `withMainSerialExecutor` 等の既存手法は補助として評価するが、それだけを同期保証の根拠にしない。

この定義が実装できない場合は、Phase 3のスコープ（または対象とする非同期パターン）を縮小する判断をPhase 0の時点で行う。

## 10. TCA integration

TCAのState / Action / Reducer / Store / Dependenciesを利用する。TestStoreを置き換えることは目的ではない。

最初にTestStoreとStoreの公開APIを調査し、以下をPoCで比較する。

- 状態の取得とActionの送信
- Effectが発行するActionの観測
- Dependencyの差し替えとClockの制御
- 試行終了時のEffectのキャンセル
- 探索中の失敗をSwift Testingに即時報告せず収集する方法

TestStoreの失敗報告やEffect受信の仕組みが探索・縮小に適さない場合は、公開APIに基づく別アダプターを検討する。TCA内部の非公開APIへの依存は避ける。

将来的には縮小済み反例から通常のTestStore回帰テストを生成する。ただし生成可能なActionやDependencyには明示的なコード生成メタデータが必要となり得る。

## 11. MVP scope and implementation plan

### Phase 0 — Technical spike

- Swift 6 / SwiftPM / Swift Testingの最小プロジェクトを構築。
- **最優先:** §9の観測境界（quiescence）の定義が実装可能かを検証する。
- 制御可能な非同期DependencyでA/Bの完了順序を再現できるか確認。
- 既存のSwift向けPBTライブラリを評価（ジェネレーター、縮小、ライセンス、Swift 6対応）。SwiftCheckの保守状況・Swift 6対応には懸念があり、swift-genは縮小を持たないため、選択列ベースの生成・縮小は自前実装となる可能性が高い前提で見積もる（評価結果で確定）。
- Plain Swiftの小さなReducerとTCAの小さなFeatureを使い、同じ観測・操作契約で接続できるか確認。
- TCAアダプターの分離方式（別パッケージ / package traits）でCoreのみの利用時にTCAが解決されないことを確認。
- 結果と設計判断を記録してから公開APIを確定する。

### First vertical slice

Phase 0の直後に、Plain Swift + 制御Dependencyで**stale responseバグを自動検出・縮小・再現する最小の縦方向スライス**を作る。Core MVP単体（Phase 0–2）は「Swift向けstateful PBT」に留まり、TestStoreの網羅的アサーションに対する優位性を示しにくい。差別化の仮説（非同期の完了順序探索）を早期に検証し、その結果をPhase 1以降の設計に反映する。このスライスは公開APIの確定を目的とせず、Phase 3で正式に作り直してよい。

### Phase 1 — Core MVP

- 型付きAction generatorとseed付き探索。
- Invariant / Transition contract。
- 試行ごとの初期化と予算管理。
- 構造化された失敗結果、選択列ベースの縮小、具体的トレースによる再実行。
- Specification coverage reportの出力。
- Swift Testing連携。
- Plain Swiftのサンプルとユニットテスト。

### Phase 2 — TCA adapter

- 公開APIによるTCA統合。
- State依存のAction生成と状態観測。外部から送ってよいActionの明示的な定義（内部応答Actionを生成対象から除外）。
- Coreと同じ仕様・探索APIで実行できることを実証。
- READMEに既存TCAプロジェクトへの導入例を追加。

### Phase 3 — Simulation MVP

- 制御可能なDependencyと保留イベント。
- 成功・失敗・完了順序・仮想時間の探索。
- 非同期イベントを含むトレースの再現と縮小。
- stale responseバグを自動検出するデモ。

Phase 0–2をCore MVP、Phase 3を差別化を実証する最初の実用リリースの目標とする。Phase 0で非同期制御の実現性（特に観測境界）を先に確認し、First vertical sliceで差別化を早期に検証することで、コアだけを作り込むリスクを減らす。

## 12. Acceptance criteria

| Scenario | Expected outcome |
| --- | --- |
| カートの数量が0以下になる意図的なバグ | Invariant違反を自動検出 |
| 削除処理が誤ったIDを削除するバグ | Transition contract違反を検出 |
| 初期状態が不正 | Action実行前に検出 |
| 同じseed・同じ制御環境 | 同じ探索列と判定を再現 |
| 保存した具体的トレース | seedに依存せず再実行可能 |
| 長い失敗操作列 | 同じ仕様違反を保つ短い列に縮小 |
| 正常な実装 | 設定した探索予算内で違反なし |
| 探索予算切れ・ハング | 違反なしと混同せず報告 |
| Plain Swift / TCA | 同じCore APIを利用可能 |
| Coreのみの利用 | TCAパッケージを解決・ビルドする必要がない |
| 古い検索応答が最新結果を上書き（Phase 3） | 完了順序の探索で検出・再現・縮小 |
| 非同期処理を含む正常な実装（Phase 3） | 完了順序・仮想時間の探索でも偽陽性なし |
| 内部応答Actionを持つTCA Feature | 内部Actionを直接生成せず、偽陽性なし |
| 一度も適用されない契約・生成されないAction | coverage reportで警告 |
| 制御外の非同期待機がある実装 | 観測境界に到達できないことを「違反なし」と区別して報告 |

意図的なバグを含むfixtureと修正版の両方を用意し、fixtureの検出を仕様の回帰テストとしてCIで常時実行する。性能目標はPoCでベースラインを測定してから決定する。

## 13. Non-goals for initial release

- 任意のUI操作を自動生成するHeadless E2E。
- SwiftUI/UIKitの描画・アクセシビリティ・UIとActionの接続の検証。
- 任意のSwiftコードの完全な決定的実行。
- SMT、形式証明、無制限の状態空間探索。
- 独自DSL、Swift Macro、GUI、MCP、クラウドサービス。
- 全アーキテクチャ・全言語への対応。
- LLMによる合否判定。

UI固有の正しさは既存のE2EやUIテストで補完する。

## 14. Prior art and references

- [TCA / TestStore](https://github.com/pointfreeco/swift-composable-architecture): 状態・Effect・依存関係のテスト基盤。
- [Swift Dependencies](https://github.com/pointfreeco/swift-dependencies): Dependency injection。
- [Swift Clocks](https://github.com/pointfreeco/swift-clocks): 仮想時間の参考。
- [Swift Testing](https://github.com/swiftlang/swift-testing): テスト実行・報告。
- [SwiftCheck](https://github.com/typelift/SwiftCheck): SwiftのPBT。
- [fast-check](https://fast-check.dev/): 状態依存のコマンド生成、縮小、非同期スケジューラー。
- [XState](https://stately.ai/docs/model-based-testing): 状態機械とモデルベーステスト。
- [Microsoft Coyote](https://github.com/microsoft/coyote): Controlled concurrency testing。
- [determined](https://github.com/glideapps/determined): TypeScriptの決定的シミュレーション。

これらは設計参考であり、依存ライブラリとして採用決定したものではない。最新API、保守状況、ライセンス、競合機能は実装開始時に確認する。市場の空白や独自性は仮説であり、保証しない。

## 15. Instructions for the coding agent

1. 既存リポジトリ、Swift toolchain、テスト環境を確認する。既存構成を尊重する。
2. Phase 0の小さなPoCから開始し、実際にビルド・テストして技術的な不確実性を解消する。
3. 検証できた事実、未検証事項、採用した依存関係、設計判断を記録する。
4. 最小の縦方向の実装（生成 → 実行 → 判定 → 縮小 → 再現）を優先する。
5. CoreのTCA非依存性をテスト可能な形で維持する。
6. 仕様違反を隠すために仕様を緩和しない。仕様変更が必要なら理由を明示し、承認を求める。
7. 公開APIや大きな抽象化はPoCで必要性が確認されるまで固定しない。
8. 実行できなかったテストや環境制約を明示し、成功したと主張しない。
9. 各段階で実行可能なサンプルと回帰テストを残す。

## 16. Open decisions

- StateCheckという名称の利用可能性とライセンス。
- 最低Swiftバージョン、対応OS、Linux CIの範囲。
- 既存PBTライブラリの再利用か独自実装か（独自実装の可能性が高い）。
- TestStore / Store / 独自adapterの選択。
- 観測境界（quiescence）の実装方式とキャンセル契約。
- 選択列の表現形式と、縮小時に範囲外となった選択値の扱い。
- `snapshot()` のStateに `Sendable` を要求するか。
- Trace codec、スキーマ、機密データの扱い。
- SwiftPMパッケージ分離（別パッケージ / package traits）とリリース方式。

## Summary

**Generic by design. Concrete in implementation. TCA-first in adoption.**

StateCheck should make it practical to specify what must remain true, automatically explore what can happen, and return reproducible counterexamples when behavior violates the specification.

