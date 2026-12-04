# StateCheck — Concept & Implementation Brief

> Deterministic behavioral testing for Swift.
> Architecture-independent core, first-class TCA integration.

Status: Draft / Phase 0完了（結果: [docs/phase0/SUMMARY.md](docs/phase0/SUMMARY.md)）。Phase 0で確かめた事実と設計判断を本文に反映済み。各所の「Phase 0結果」は、そのスパイクのレポートを根拠にしている。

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

依存方向はアダプターからコアへ向ける。CoreはTCAをimportしない。SwiftPMのパッケージ解決自体からTCAを除外できるよう、TCAアダプターは別パッケージに分離することを優先する。代替案としてSwiftPMのpackage traitsによるオプショナル依存がある。

**Phase 0結果**（[package-traits.md](docs/phase0/package-traits.md)）: Swift 6.4.2 / tools-version 6.2 で、traitを有効にしない利用者は条件付き依存をfetchもビルドもしない。`Package.resolved` にも記録されない。依存先のURLを解決できない状態にしても、trait無効側のresolveは成功する。traitsでもCoreのみ利用者の要件は満たせる。それでも**別パッケージを第一候補とし、traitsを有力な代替とする**。未検証: Xcodeプロジェクトから利用する場合、Linuxでの挙動、リモートURL（実験はローカルの `file://` とダミー依存のみ）。

初期段階では過剰なモジュール分割を避け、必要に応じて分離する。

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

`@MainActor` は初期のUIロジック向けの簡略化。汎用コア全体をMainActorに固定する必要はない。Actor isolation、Sendable、スナップショットの値セマンティクスをPoCで検討する。特に `snapshot()` が返すStateに `Sendable` を要求するかどうかはTCAのStateとの相性に直結するため、Phase 1で判断する。

**Phase 0結果**:
- Plain SwiftのPoC（[quiescence.md](docs/phase0/quiescence.md)）とvertical slice（[vertical-slice.md](docs/phase0/vertical-slice.md)）では、Store・ランタイム・探索器を `@MainActor` に置く構成で、境界判定・決定性・再生が成立した。
- TCAでも形は合う。`Store` は状態を同期で読め、`send` はreducerを同期実行する（[tca.md](docs/phase0/tca.md)）。ただし次の2点を足す必要がある。
  - `Store.send` はEffectの完了を待たない。そのため `TestSystem` に、観測境界の結果を返す手段が要る（`send` の戻り値に含めるか、`settle()` を足す）。
  - Stateの前提条件を文書化する。`snapshot()` には実質 `@ObservableState` が必要。`Equatable` と `Sendable` の要否も書く。
- `Sendable` を要求するかは未決定（§16）。探索器がスナップショットを別のタスクへ渡すなら、要求したほうが安全（tca.md の推奨）。

Adapter contract:

- snapshotは観測時点の安定した値を返す。可変参照の共有を避ける。
- sendは明示された観測境界まで操作を処理する。非同期Effectの全完了を暗黙に待たない。観測境界の定義は §9「Observation boundary (quiescence)」に従う。
- resetは以前のタスク・依存状態・仮想時間・乱数状態を隔離する。可能なら試行ごとに新しいシステムをfactoryから生成する。
- 実行失敗、仕様違反、タイムアウト、再現不能を区別する。
- 非同期版では外部イベントの列挙・選択・処理完了の同期を別の能力として追加する。
- キャンセルはアダプター／ランタイムを経由させ、明示的に記録する。`Task.isCancelled` から推測しない。経路によって観測結果が違うことをPhase 0で確認した（§9、§10）。
- 入力の適用（Action、応答、キャンセル）から、境界の判定、スナップショットの取得までを、同じactorで直列化する。再開の予約とキャンセルの要求は、continuationを動かす前に記録する。
- プロセス全体に作用する設定（例: TCAの `useMainSerialExecutor`）を、試行ごとに切り替えない。Swift Testingは並列に実行するので、他のテストを壊す。Phase 0では実際に既存テストがフレークした（[tca-tasklocal.md](docs/phase0/tca-tasklocal.md)）。

## 6. Executable specifications

| Kind | Meaning | Example |
| --- | --- | --- |
| Invariant | 各観測境界で成立すべき性質 | 数量は正、残高は非負 |
| Transition contract | 操作前後の関係 | 削除後に対象IDが存在しない |
| Temporal property | 履歴や時間に関する性質 | ログアウト後に古い応答を反映しない |
| Effect contract | 外部操作の履歴に関する性質 | 同一注文の決済を重複実行しない |
| Reference model (optional) | 独立した期待状態との比較 | カートの合計や同期結果 |

MVPはInvariantとTransition contractに限定する。完全な参照モデルは必須にしない。この最小構成は厳密にはstateful property-based testingに近い。参照モデルを追加することでmodel-based testingにも対応する。

Simulation Runtimeを使う場合（Phase 3）は、Transition contractに操作の前後の状態だけでなく、ランタイムのイベント情報も渡す。イベント情報とは、完了したリクエストのID、残っている保留の集合、最新の発行IDなどである。そうすれば、実装と同じ前提（例: クエリ文字列の一致）に依存しない独立したオラクルを書ける（[vertical-slice-review.md](docs/phase0/vertical-slice-review.md) の指摘）。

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

評価結果は `notApplicable` / `satisfied` / `violated` の3値とする（上のIllustrative APIの `Contract` は簡略化して `Bool` を返しており、対象外を `true` で表している）。同じ観測境界で複数の仕様が違反したときの報告順（vertical sliceでは、Invariantの後にContract、それぞれ宣言順）をAPIとして明文化する。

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
- 再実行で範囲外となった選択値は、有効範囲の端に丸める（vertical sliceで採用）。vertical sliceは丸める前の値を記録しており、丸めた値で選択列を正規化するかはPhase 1で決める。

**Phase 0結果**（[vertical-slice.md](docs/phase0/vertical-slice.md)、[vertical-slice-review.md](docs/phase0/vertical-slice-review.md)）: 選択列に対する区間削除と値の縮小で、stale responseの反例が14手から4手に縮んだ（seed 42。探索7試行と縮小候補83回を合わせて0.02秒）。同じ仕様IDの違反だけを採用し、別の仕様違反に変わった候補を棄却できることも確かめた。一方、200 seedのうち21 seedでは、予算を増やしても5〜8手の局所最小で止まった。

原因は、選択肢の意味が状態に依存することだと推測している（保留リクエストを添字で選ぶと削除後に別のIDを指すこと自体は確認済み）。Phase 1では次を行う。
- 選択肢の意味を状態に依存させない。操作の種類は固定の列挙とし、その状態で選べない操作は丸めるか棄却する（どちらにするかはPhase 1で決める）。
- 縮小の操作に、隣接値の入れ替えと、減少と調整の組み合わせを加える。
- 複数seedでの縮小品質（例: 最小手数への到達率）を回帰の指標にする。

Seedや選択列だけではジェネレーターや実装の変更後に再現できない可能性がある。そのため、縮小用の選択列とは別に、具体的な操作・イベント列（concrete trace）も保存する二本立てとする。任意のActionを自動シリアライズできるとは仮定せず、Codable制約または利用者提供のcodecを用意する。

### Machine-readable result (illustrative)

```json
{
  "schemaVersion": 1,
  "status": "violation",
  "specificationID": "positive-quantity",
  "seed": 42,
  "originalStepCount": 18,
  "shrunkStepCount": 2,
  "trace": [
    {"kind": "action", "name": "add", "payload": {"id": "A"}},
    {"kind": "action", "name": "decrement", "payload": {"id": "A"}}
  ],
  "observed": {"quantity": 0}
}
```

実際のトレースには必要に応じて仮想時刻、外部イベント、期待値、実際値、バージョン情報を含める。機密情報の記録はデフォルトで抑制し、redactionを可能にする。

Phase 0の結果、スキーマには次も含める。
- 結果の種別、仕様ID、元の手数と縮小後の手数（`originalStepCount` / `shrunkStepCount`）、試行数を、それぞれ独立したフィールドにする。
- 完了イベントには、リクエスト発行時の入力（またはそのダイジェスト）を記録し、再生時に照合する。照合しないと、実装が変わったときに別の入力への応答を再生しても気づけない。
- 再生結果には、入力の手数、実際に再生した手数、途中で止まった理由を入れる。
- `notQuiescent` の理由コード（観測予算切れ、所有者不明の待機、制御外の子タスク、キャンセル）をスキーマで固定する。
- 探索のcoverageと縮小のcoverageを、別のフィールドにする。
- 再生の失敗（`invalidTrace` など）にも、機械判定できる理由コードを付ける。
- 選択列には、生成器とPRNGの版、範囲外の値の扱いをメタデータとして付け、具体的トレースのスキーマとは別に版管理する。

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
- （検討事項）同じ仮想時刻に解除される複数の待機は、メインアクターのFIFOに頼らず、ランタイムが1つずつ解除して、そのたびに境界を待つ。現在の順序は言語仕様で保証されていない（Phase 0のレビュー指摘）。

固定sleepやTask.yieldの反復だけを同期保証として使用しない。任意のSwift Concurrencyスケジューリングを完全制御することは初期スコープ外。

### Observation boundary (quiescence)

Swiftには「すべてのタスクがアイドルになった」ことを知る公開APIがない。このため観測境界の定義と実装可能性は、シミュレーション全体の成否を左右する最重要の技術課題だった。Phase 0で検証し、条件付きで実装可能と確認した（[quiescence.md](docs/phase0/quiescence.md)）。

定義:

> すべての in-flight Effect（およびその子タスク）が「完了済み」または「制御下の待機点（制御Dependencyのcontinuation、仮想Clockのsleep）で停止中」のいずれかであり、かつ「resume済みだが未消費」の待機が1つもない状態を観測境界（quiescent）とする。

Phase 1のスコープでは、子タスクの制御待機は扱わず `notQuiescent` とする。子タスクごとの登録とjoinの計測は、将来の拡張とする。

実装の契約（Phase 0で確認済み。どのスパイクの結果かを括弧で示す）:

- **計測の前提**: Effectの起動・終了と、待機点での停止・再開を、すべてランタイムが計測できること。この前提のもとでは、Swift Concurrencyの公開APIだけで判定でき、`Task.yield` やポーリングを同期に使わずに済んだ。
- **resume済み・未消費の区間**: continuationをresumeしてから、再開したタスクが結果を処理するまでの間は「走行中」として数える。resumeの前に走行中へ戻すか、`beginResume` / `endResume` のハンドシェイクを入れる。Plain Swift版とTCA版の両方のスパイクが、独立にこの競合に行き着いた。
- **Effectの特定**: Effectの識別子は `@TaskLocal` で伝える。Dependencyのシグネチャに識別子を入れない。待機が本当にそのEffectの本体Taskから来たかの照合に、`UnsafeCurrentTask` の比較を使う。これにはmacOS 15 / iOS 18以上が必要。それより古いOSでは制御待機を拒否するので、厳密な境界は使えない（Plain Swift、TCA）。
- **子タスク**: `async let` / `TaskGroup` の子タスクがTaskLocalを引き継いで制御待機を試みた時点で検出し、誤って親を停止中と数えずに `.notQuiescent` にする（Plain Swift、TCA）。ただし、子がまだ計測点に達していない間は検出できない。親が先に制御下で停止すると、境界が誤って成立しうる。状態に影響する子タスクは起動時から追跡するか、対象を逐次実行のEffectに限る。単純な件数の比較は、子タスクがなくても1つのEffectが複数の待機を持つだけで誤判定する（TCAで実証）。
- **キャンセル**: ランタイムを経由してキャンセルし、待機中のEffectを同期的に走行中へ戻す。`onCancel` がactorに届くまでの間に、境界が誤って成立していたことをPhase 0で確認し、修正した（Plain Swift）。
- **時間**: 仮想Clockの待機もランタイムに登録する。TCAの `TestClock` の待機はトラッカーから見えず、境界に到達しない（TCA）。
- **結果**: 少なくとも `quiescent` / `blockedOnControlled` / `notQuiescent(理由)` を区別する。予算切れを「違反なし」に丸めない。
- **制御外の待機**: 実時間、制御されていないI/O、追跡外のTaskは、直接検出できない前提とする。予算内に境界へ到達しない場合は `notQuiescent` として報告する。
- **既存手法**: `withMainSerialExecutor` 等は、同期保証の根拠にしない（プロセス全体に作用する点も含め §5）。

未解決（Phase 1で設計する）:
- 観測予算が実時間なので、判定が実時間に依存しうる（vertical sliceのレビュー指摘）。予算超過の扱いと、実時間に依存しない判定の範囲を決める。
- 所有者が不明な待機などを拒否するとき、アプリケーションに何を返すか（例外を投げるか、永久に停止させるか）。例外を投げると、アプリはそれを依存の失敗として処理し、状態が「失敗を受け取った後」に進んでしまう。

## 10. TCA integration

TCAのState / Action / Reducer / Store / Dependenciesを利用する。TestStoreを置き換えることは目的ではない。

最初にTestStoreとStoreの公開APIを調査し、以下をPoCで比較する（Phase 0で実施。結果は下記）。

- 状態の取得とActionの送信
- Effectが発行するActionの観測
- Dependencyの差し替えとClockの制御
- 試行終了時のEffectのキャンセル
- 探索中の失敗をSwift Testingに即時報告せず収集する方法

TestStoreの失敗報告やEffect受信の仕組みが探索・縮小に適さない場合は、公開APIに基づく別アダプターを検討する。TCA内部の非公開APIへの依存は避ける。

**Phase 0結果**（TCA 1.26.2。[tca.md](docs/phase0/tca.md)、[tca-tasklocal.md](docs/phase0/tca-tasklocal.md)）:

- **アダプターはStoreベースにする。** `TestStore` はEffectのActionをバッファするので、探索の各ステップで状態が遅れる。さらに `exhaustivity = .off` でも、明示アサーションの不一致は報告される。このため探索には使わず、縮小済み反例から回帰テストを生成する先として残す。
- **Effectの追跡**: 開始はreducerのラップで同期的に登録し、終了は `Effect.concatenate` で後ろに付けたマーカーで検出する。
- **Effectの特定**: `store.send` を `@TaskLocal` の `withValue` で包むと、その値はEffectに伝わる。Effectが送ったActionや、`.merge` などの合成でも伝わる。さらに、公開の `_EffectPublisher` の購読をTaskLocalで包めば、reducerが返すEffectごとに別のIDを渡せる。ただし、この包み方自体が元の実行の意味を変える。キャンセル後に `StoreTask.finish()` がEffect本体の終了より先に返り、`AsyncStream` で中継するとActionの相対順序も変わる。将来は、Effectの生成時に本体を計測するAPIを検討する。
- **境界の厳密さ**: 厳密な判定は「協力的なEffect」に限る。協力的なEffectとは、開始・終了を追跡でき、本体のTaskから制御Dependencyを直接呼ぶものを指す。それ以外は、所有者が不明な待機、同じEffectからの複数の待機、制御外の子Taskを検出した時点で `notQuiescent` とする。
- **キャンセル**: 経路によって観測結果が違う。`StoreTask.cancel()` は `.cancelled`、`.cancellable(id:)` + `cancel(id:)` は `.completed`、Storeの破棄はマーカーの実行として見える。そのため、キャンセルはアダプターが明示的に記録する。
- **失敗の収集**: `withIssueReporters` で、探索中に報告されるissueを収集できる（PoCではTestStoreのissueで確認）。IssueReportingは明示的な依存として宣言する。
- **リスク**: `Reducer._reduce(into:action:)` と `_EffectPublisher` は、publicだがアンダースコア付き。TCAの将来のバージョンで残るかは未検証。
- **未検証**: long-livingなEffect（`AsyncStream` の購読、タイマー）は終了マーカーが来ないので、境界に到達しない。`StoreTask.cancel()` で購読を解除すると、本体の終了が見えない。`Scope` / `ifLet` / `forEach` の入れ子と `CancelID` の衝突、スコープ外のPublisherが完了したときのIDの伝播、協力的なEffectが実プロジェクトのどれだけをカバーするかは、まだ確かめていない。これらはPhase 2の見積もりに直接効く。

将来的には縮小済み反例から通常のTestStore回帰テストを生成する。ただし生成可能なActionやDependencyには明示的なコード生成メタデータが必要となり得る。

## 11. MVP scope and implementation plan

### Phase 0 — Technical spike（完了）

結果と設計判断は [docs/phase0/SUMMARY.md](docs/phase0/SUMMARY.md) を参照。検証したツールチェーンは Xcode 27.2 付属の Swift 6.4.2。swiftly の Swift 6.3.3 は、TCAの依存のマニフェストをコンパイルする段階でクラッシュした。以下は当初の計画。

- Swift 6 / SwiftPM / Swift Testingの最小プロジェクトを構築。
- **最優先:** §9の観測境界（quiescence）の定義が実装可能かを検証する。
- 制御可能な非同期DependencyでA/Bの完了順序を再現できるか確認。
- 既存のSwift向けPBTライブラリを評価（ジェネレーター、縮小、ライセンス、Swift 6対応）。SwiftCheckの保守状況・Swift 6対応には懸念があり、swift-genは縮小を持たないため、選択列ベースの生成・縮小は自前実装となる可能性が高い前提で見積もる（評価結果で確定）。
- Plain Swiftの小さなReducerとTCAの小さなFeatureを使い、同じ観測・操作契約で接続できるか確認。
- TCAアダプターの分離方式（別パッケージ / package traits）でCoreのみの利用時にTCAが解決されないことを確認。
- 結果と設計判断を記録してから公開APIを確定する。

### First vertical slice（完了）

**結果**（[vertical-slice.md](docs/phase0/vertical-slice.md)、独立レビュー [vertical-slice-review.md](docs/phase0/vertical-slice-review.md)）: 差別化の仮説は、最小構成で成り立った。stale responseを自動検出し、選択列の縮小で4手に縮め、seedも選択列も持たないJSONトレースから再生できた。修正版では違反が出なかった。レビューで重大な問題はなく、【中】の指摘（トレース再生時の入力照合、縮小の局所最小、実時間に依存する観測予算）は §8・§9 に反映した。

当初の計画: Phase 0の直後に、Plain Swift + 制御Dependencyで**stale responseバグを自動検出・縮小・再現する最小の縦方向スライス**を作る。Core MVP単体（Phase 0–2）は「Swift向けstateful PBT」に留まり、TestStoreの網羅的アサーションに対する優位性を示しにくい。差別化の仮説（非同期の完了順序探索）を早期に検証し、その結果をPhase 1以降の設計に反映する。このスライスは公開APIの確定を目的とせず、Phase 3で正式に作り直してよい。

### Phase 1 — Core MVP

- 型付きAction generatorとseed付き探索。Spikes/VerticalSlice の選択列・探索器・縮小・トレースを土台に作り直す。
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
| 同じseed・同じ制御環境 | 同じ探索列と判定を再現（実時間の予算切れによる `notQuiescent` を除く。§9） |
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
| 1つのEffectが複数の制御待機を並行して持つ（Phase 3） | 誤って境界と判定せず、`notQuiescent` を返す |
| 複数seedでの縮小 | 縮小品質（最小手数への到達率）を測り、回帰しない |
| 実装変更後に保存トレースを再生（Phase 3） | 入力の不一致を検出し、別の入力への応答を黙って再生しない |
| 既定の並列実行でテストを繰り返す | フレークしない（プロセス全体の設定を切り替えない） |

意図的なバグを含むfixtureと修正版の両方を用意し、fixtureの検出を仕様の回帰テストとしてCIで常時実行する。性能目標はベースラインを測定してから決定する。Phase 0では測定していないので、Phase 1で測る。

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

Phase 0の調査（[pbt-survey.md](docs/phase0/pbt-survey.md)。GitHubのメタデータとWeb検索のみで、ソースは未精読）で、Swift 6とSwift Testingに対応したPBTライブラリには、採用実績が十分なものがないと分かった。そのため、生成・縮小エンジンは選択列ベースで自前実装する。Premise（トレースベースの縮小）とSwiftQC（stateful testing）は、Phase 1の着手前にソースを精読する設計参考とする。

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

### Phase 0で決まったこと

| 項目 | 決定 | 根拠 |
| --- | --- | --- |
| PBTライブラリ | 生成・縮小は選択列ベースで自前実装する | §14、[pbt-survey.md](docs/phase0/pbt-survey.md) |
| TCAアダプター | Storeベース。TestStoreは回帰テストの生成先 | §10 |
| 観測境界の実装方式とキャンセル契約 | §9 の定義と契約（resume済み・未消費、ランタイム経由のキャンセル、仮想Clockの登録、子タスクの検出） | §9 |
| 範囲外の選択値 | 有効範囲の端に丸める（vertical sliceで採用）。正規化と、選べない操作を棄却するかはPhase 1で決める | §8 |
| パッケージ分離 | 別パッケージを第一候補とし、traitsを代替とする | §4 |

### 未決定

- StateCheckという名称の利用可能性とライセンス。
- 最低Swiftバージョン、対応OS、Linux CIの範囲。Swift 6.4.2で検証済み。Taskの照合を使う場合はmacOS 15 / iOS 18以上が必要になる。それより古いOSを対象にするなら、代替手段が要る。
- 選択列の詳細な表現（操作の種類の固定列挙、保留リクエストの指定方法、縮小の操作セット、範囲外の値での正規化）。§8 の方針をPhase 1で具体化する。
- `snapshot()` のStateに `Sendable` を要求するか。
- Trace codec、スキーマ、機密データの扱い。§8 で追加したフィールドを含めて、スキーマのバージョン1を確定する。
- 実時間に依存しない観測予算の扱いと、待機を拒否するときにアプリへ返すもの（§9）。
- 性能のベースラインと目標（§12）。
- TCAの「協力的でないEffect」をどこまで扱うか。アンダースコア付きAPIへの依存を続けるか（§10）。
- リリース方式。

## Summary

**Generic by design. Concrete in implementation. TCA-first in adoption.**

StateCheck should make it practical to specify what must remain true, automatically explore what can happen, and return reproducible counterexamples when behavior violates the specification.

