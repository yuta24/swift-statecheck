# Phase 0 — Swift向けPBTライブラリ調査

調査日: 2026-12-04 / 調査者: Claude（Web検索とGitHub APIのメタデータのみ。ソースコードは未精読）

## 候補一覧

| ライブラリ | Stars | 最終push | License | 特徴（公開情報より） |
| --- | --- | --- | --- | --- |
| [typelift/SwiftCheck](https://github.com/typelift/SwiftCheck) | 1428 | 2022-04-03 | MIT | QuickCheck系。最新タグは0.12.0（2019年）。Swift 6 language modeでdata raceエラー5件（グローバルな乱数生成器など）が報告されている。XCTest前提。 |
| [pointfreeco/swift-gen](https://github.com/pointfreeco/swift-gen) | 302 | 2025-08-04 | MIT | 合成可能な乱数生成のみ。0.5.0でSendableに対応。縮小（shrinking）はない。 |
| [x-sheep/swift-property-based](https://github.com/x-sheep/swift-property-based)（PropertyBased） | 26 | 2026-11-26 | MIT | Swift Testing統合。swift-genのフォーク（shrinkerを生成器の入力に結びつける破壊的変更あり）を同梱。縮小はtraitで有効化するopt-in方式。Swift 6.2以上が必要。 |
| [brunogama/Premise](https://github.com/brunogama/Premise) | 0 | 2026-11-07 | MIT | Hypothesisに着想を得たトレースベースの縮小と決定的なリプレイ。Swift TestingとXCTestの両方のアダプターがある。 |
| [Aristide021/SwiftQC](https://github.com/Aristide021/SwiftQC) | 28 | 2026-07-20 | Apache-2.0 | Swift 6以上。縮小、stateful testing、並列テスト、Swift Testingへの報告。v1.0.0。 |
| swift-test-kit | — | — | — | Swift Forumsで告知。stateful testingと縮小がある。リポジトリは特定できなかった。 |

## 評価

- **成熟度**: Swift 6とSwift Testingに対応した候補はどれもStarsが30未満で、外部での採用実績が乏しい。StateCheck Coreの中核（生成・縮小）を依存させるには、継続的な保守を見込める根拠が足りない。
- **設計の一致度**: CONCEPT.md §8の「選択列（choice sequence）ベースの縮小」と方式が一致するのはPremise（トレースベースの縮小）だけ。PropertyBasedとSwiftQCは値ごとに縮小するQuickCheck系とみられる（未精読）。
- **非同期イベント選択との統合**: Phase 3では、Action生成・入力値・外部イベントの選択・仮想時間を、1本の選択列で扱いたい。既存ライブラリの生成器APIにこれらを載せるには、内部構造に手を入れる必要が高そうだ（推測）。
- **Swift Testingとの関係**: Swift Forumsの[スレッド（2025年5月）](https://forums.swift.org/t/capture-all-issues-in-a-block-without-reports-for-property-based-testing/79743)で、「ブロック内のissueを報告せずに捕捉したい」というPBT向けの要望が議論されている。CONCEPT.md §10の「探索中の失敗を即時報告せず収集する」と同じ課題であり、Task B（TCA）の調査結果と合わせて検討する。

## 推奨（暫定）

1. **生成・縮小エンジンは自前で実装する。** 選択列を一次表現とする小さな実装（乱数の記録と再生、区間削除、値の0方向への縮小）にとどめ、外部依存は持たない。
2. **設計の参考にする。** Premise（トレースベースの縮小）とSwiftQC（stateful testingのAPI）のソースを、Phase 1の着手前に精読する。swift-genの生成器合成APIは、利用者向けの生成器DSLの参考にする。
3. **SwiftCheckは採用しない。** 長期間メンテナンスされておらず、Swift 6のstrict concurrencyにも対応していない。

## 未検証

- 各ライブラリのソース、APIの実際の形、縮小の実装方式（READMEと告知文からの推測を含む）。
- PremiseとSwiftQCが、状態依存の生成や非同期イベントを扱えるか。
- swift-test-kitのリポジトリと保守状況。
