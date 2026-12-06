# N0 — 名称とライセンスの確認

調査日: 2026-12-05 / 調査者: Claude（Sonnet 5.5）
方法: Web検索、各パッケージレジストリの公開API（npm、PyPI、crates.io、CocoaPods trunk、Hackage）、GitHub検索API、Swift Package Index の検索ページ。名前の検索以外の情報は外部に送っていない。
**これは法的判断ではない。** 商標は、公開されている検索結果とアグリゲーターサイトの表示で分かる範囲だけを見た。

## 結論

- **「StateCheck」は、そのまま公開名にしないことを推奨する（リスクは中〜高。確定ではない）。** **2026-12-06 更新**: 第9類の指定内容が健康・ウェルネス用ソフトウェアに限られると確認でき、リスクは低いと見直した。名称は続ける（「## 商標の指定内容の確認」）。
  - 理由: 米国で `STATECHECK` が登録商標として記録されている。区分に **第9類（ソフトウェア等）** を含む。第9類は、OSSのソフトウェアと同じ分野に当たりうる。商品・役務の具体的な記載は、取得できず確認できていない（後述）。**2026-12-06 追記**: 記載を確認した。第9類は健康・ウェルネス用のソフトウェアに限られる（「## 商標の指定内容の確認」）。
  - 一方、Swift・Apple向けの同名ライブラリはなく、npm・PyPI・crates.io・Hackage・CocoaPods・Swift Package Index に同名の登録は見つからなかった。つまり、技術的な名前の衝突はほぼなく、商標だけが引っかかっている。
  - 法的な判断が必要なので、続行するか改名するかは**ユーザーの判断事項**にした（下記）。
- **ライセンスは Apache-2.0 を推奨する。** 特許条項があり、Swift の公式エコシステム（swift-testing、SwiftPM など）と揃う。依存するTCA（MIT）とも問題なく組み合わせられる。
- **代替名の第一候補は `Specwalk`。** 調べた範囲では、レジストリ・GitHub・Swift Package Index のどこにも衝突がなく、商標の検索にも同名は出なかった。ただし新しい名前も、公開前に商標検索のやり直しが要る。
- **スキーマの `$id` と `producer.name` は、名前が決まるまで確定できない。** さらに、DESIGN.md §5.1 のスキーマは `format` の定数（`statecheck.trace` など）にも名前が入っている。名前を変えるなら、PR-8 のマージ前に **`format` の接頭辞も一緒に**変える必要がある。公開後に変えると、スキーマの版が変わる。

## StateCheck の利用状況（出典 URL 付き）

### 衝突の程度の分類

| 分類 | 対象 | 内容 |
| --- | --- | --- |
| **同名で同じ分野（ソフトウェア）** | 米国商標 `STATECHECK`（第9類・第44類） | 下記。商品の記載は未確認。 |
| 同名で別の分野 | GitHub の小規模リポジトリ多数 | 授業課題とみられるJavaScriptのリポジトリ、GLPIプラグインなど。 |
| 同名で近い分野（推測を含む） | `lxingy3/mcp-statecheck` | 「MCP実装の stateful differential testing」。2026-07 作成、Star 1。 |
| 類似名 | `statechecker`、`StateCheck-v2`、`statecheckpoint`、`statechart` 系など | 下記。 |
| Swift・Apple向けの同名 | **見つからず** | SPI、CocoaPods、GitHub（language:swift）。 |

### 商標（確認した範囲）

- 米国: `STATECHECK` のシリアル番号 98421051、登録番号 7685135（出願 2024-02-26、登録 2025-02-11）。所有者は個人名（アグリゲーターによる）で、権利が V-Metrics Inc. に移ったと表示するサイトもある。区分は第9類と第44類。いずれも**非公式のアグリゲーターの表示**で、USPTO の公式 TSDR では確認していない。
  - [Justia: STATECHECK](https://trademarks.justia.com/984/21/statecheck-98421051.html)（このページ自体は、取得時に bot 対策の画面が出て本文を読めなかった。検索結果の要約から引いている）
  - [markinton: statecheck 98421051](https://markinton.com/trademark/statecheck-98421051)（同様に本文は取得できず、検索結果の要約から引いている）
- カナダ: 出願番号 2264289、第44類、2023-06-15 出願、2025-01-24 に公開（登録公告）。[trademarkelite](https://www.trademarkelite.com/canada/trademark/trademark-detail/2264289/StateCheck)（同上、要約から）。
- EUIPO、J-PlatPat（日本）: 検索では該当が出なかった。**出なかっただけで、出願が無いことの確認にはならない**（これらのデータベースを直接検索できていない）。
- 第44類は医療・保健関係の役務の区分。したがって、この商標の事業は StateCheck と別分野の可能性がある（推測）。ただし第9類はソフトウェアを含み、同じ分野と見なされる余地がある。商品の記載が読めていないので、判断できない。
- 商標の検索で、StateCheck を名乗る企業の製品ページは見つからなかった。ドメイン `statecheck.com` は応答するが、本文は114バイトの空に近いページだった（所有者は不明）。`statecheck.dev` と `statecheck.io` は接続できなかった。

### パッケージレジストリ・コード検索

| 場所 | 結果 | 出典 |
| --- | --- | --- |
| npm `statecheck` / `state-check` | 存在しない | https://registry.npmjs.org/statecheck |
| PyPI `statecheck` / `state-check` | 存在しない | https://pypi.org/pypi/statecheck/json |
| crates.io `statecheck` | 存在しない | https://crates.io/api/v1/crates/statecheck |
| Hackage `statecheck` | 存在しない | https://hackage.haskell.org/package/statecheck |
| CocoaPods `StateCheck` | 存在しない | https://trunk.cocoapods.org/api/v1/pods/StateCheck |
| Swift Package Index `statecheck` | 該当パッケージなし（"No packages found"） | https://swiftpackageindex.com/search?query=statecheck |
| GitHub、名前に `statecheck` を含むリポジトリ | 181件。大半はStar 0〜1の個人リポジトリ（JavaScript）。上位は `datacenter/statechecker`（Cisco ACI用、Star 8）、`fivestarsfi/StateCheck-v2`（Star 7）、`ericferon/glpi-statecheck`（GLPIプラグイン、GPL-2.0、Star 5）。Swift製は0件 | https://api.github.com/search/repositories?q=statecheck+in:name |
| GitHub、`lxingy3/mcp-statecheck` | Apache-2.0、Star 1、2026-07作成。MCP実装向けのテスト。同じ「stateful testing」領域だが、対象が別。 | https://github.com/lxingy3/mcp-statecheck |
| GitHub、`zowskyy/statecheck` | Python、MIT、説明なし、2026-07作成 | https://github.com/zowskyy/statecheck |
| GitHub、組織名 `statecheck` | **取得済み**（2026-08-04 作成、公開リポジトリ0件、第三者）。`github.com/statecheck` は使えない。 | https://github.com/statecheck |
| GitHub、`yuta24/swift-statecheck` | 自分のリポジトリ名としては問題ない（衝突なし） | — |

類似名のうち、Hypothesis、fast-check、QuickCheck などの確立したPBTツールとは、名前が紛れる心配はない（`StateCheck` はそれらと別の語）。ただし `stateful-check`（Clojure。[czan/stateful-check](https://github.com/czan/stateful-check)）は、名前も用途（stateful generative testing）も近い。紛らわしさの程度は低〜中（推測）。

### 検索の限界

Web検索（standard / extended）は、レジストリの名前を完全一致で探すのに向いておらず、結果が薄かった。上の表は、レジストリの公開APIを直接叩いた結果を主な根拠にしている。

## 代替名

「StateCheck」の衝突が受け入れられない場合に備えた候補。いずれも、同じ観点（npm・PyPI・crates.io・CocoaPods・GitHub・Swift Package Index・商標検索）で確認した。商標は同名の記録が検索に出なかったというだけで、**登録されていないことの確認ではない**。

| 候補 | パッケージ名の例 | 名前の意味 | レジストリ（2026-12-05） | GitHub名前検索 | 商標の検索結果 | 評価 |
| --- | --- | --- | --- | --- | --- | --- |
| **Specwalk** | `swift-specwalk` | 仕様（Spec）を満たすか、状態空間を歩き（walk）ながら探索する | npm・PyPI・crates.io・CocoaPods すべて未使用。SPIも該当なし | 0件 | 同名なし（類似の `SPECWORKS`、`SPECWIZARD` などは別名） | **第一候補。** 衝突が見つからない。仕様駆動・探索という性格を表す。 |
| Statewalk | `swift-statewalk` | 状態を歩く | npm・PyPI・crates.io・CocoaPods 未使用。SPIも該当なし | 43件。`sebivenlo/statewalker`（Java。階層型状態機械）、`statewalker-*`（JS/TS）が近い名前で、状態機械の分野 | 同名なし（`SPACEWALK` など類似名のみ） | 用途の説明は分かりやすい。ただし `statewalker` が近く、状態機械ライブラリと誤解されやすい。 |
| Stateprobe | `swift-stateprobe` | 状態を探る | PyPI `stateprobe` が使用中（LLMエージェントの注意層を見るツール。別分野）。npm・crates.io・CocoaPods は未使用 | 1件（上のPythonのみ） | 未確認（検索せず） | 別分野の同名がPyPIにあり、「probe」は監視ツールを連想させる。優先度は低い。 |
| Quiesce | `swift-quiesce` | 観測境界（quiescence）に由来 | npm `quiesce` と crates.io `quiesce` が使用中。PyPI・CocoaPods は未使用。SPIは該当なし | 149件（ほとんどが `quiescent` の別物） | 未確認（検索せず） | 技術的な核（観測境界）に合うが、フレームワーク全体の名前としては狭い。npm・crates.io が取得済み。 |
| Tracewise | `swift-tracewise` | トレースに基づく | PyPI `tracewise` が使用中。npm・crates.io・CocoaPods は未使用 | 93件、Star 数は小さい | 未確認（検索せず） | 反例のトレースを中心にした名前。ただし一般的な語で、独自性が弱い。 |

商標について、`Specwalk` と `Statewalk` は「Justia」の商標検索で同名が出なかった（検索の要約は [Justia の検索結果](https://trademarks.justia.com/775/36/spacewalk-77536708.html) などの類似名のみ）。USPTO の公式データベースでの直接検索は未実施。

## ライセンス

| 観点 | MIT | Apache-2.0 |
| --- | --- | --- |
| 特許条項 | なし（明示の特許許諾がない） | あり。貢献者から利用者へ特許ライセンスが与えられ、特許訴訟を起こした者の許諾は終了する |
| 帰属表示 | ライセンス文の保持 | ライセンス文の保持、変更の明示、NOTICE の扱い |
| 互換性 | 非常に広い | MIT製の依存を含められる。GPL-2.0 との互換性は弱い（GPL-3.0 とは互換）が、このプロジェクトには影響しない |
| Swiftエコシステム | TCA（MIT）、SwiftCheck（MIT）、swift-gen（MIT）、swift-property-based（MIT）、Premise（MIT） | swift-testing、SwiftQC（Apache-2.0）、Appleの公式のSwiftOSS |

出典（各リポジトリのライセンス。GitHub API で2026-12-05 に確認）:
[pointfreeco/swift-composable-architecture（MIT）](https://github.com/pointfreeco/swift-composable-architecture)、[swiftlang/swift-testing（Apache-2.0）](https://github.com/swiftlang/swift-testing)、[typelift/SwiftCheck（MIT）](https://github.com/typelift/SwiftCheck)、[pointfreeco/swift-gen（MIT）](https://github.com/pointfreeco/swift-gen)、[x-sheep/swift-property-based（MIT）](https://github.com/x-sheep/swift-property-based)、[Aristide021/SwiftQC（Apache-2.0）](https://github.com/Aristide021/SwiftQC)。Premise は Phase 0 の [pbt-survey.md](../phase0/pbt-survey.md) による（MIT）。

- **相性**: StateCheck の依存は、Core が外部依存なし（Phase 0 の決定）、TCA アダプターだけが TCA（MIT）に依存する。MIT の依存を、Apache-2.0 のパッケージが利用することに問題はない。PBTライブラリはコードを取り込まない前提（選択列ベースを自前実装）なので、ライセンスを混ぜる場面はない。取り込むことになれば、NOTICE の扱いを確認する。
- **推奨: Apache-2.0。** 理由は3つ。
  1. 特許条項がある。決定的な探索エンジンやスキーマには、特許の観点で貢献者・利用者ともに安心できる明文があった方がよい。
  2. Swift の公式プロジェクト（swift-testing など）と同じで、将来の連携・上流への貢献で摩擦が少ない。
  3. MIT の依存（TCA）と共存できる。MIT の方が短く、Point-Free 系の流儀に揃うが、利用側の障害になる違いは見つからなかった。
- 注意: Apache-2.0 を選ぶなら、`LICENSE` に加えて、必要なら `NOTICE` を置く。著作権者の表記は、ユーザーの判断事項（個人名か、組織名か）。

## 推奨する値

名前が決まった後の値。`<name>` は、決めた名称の小文字ハイフン区切り（例: `specwalk`）。

| 項目 | 推奨 | 補足 |
| --- | --- | --- |
| パッケージ名 | `swift-<name>`（例: `swift-specwalk`） | 現在は `swift-statecheck`。TCA 用は `swift-<name>-tca`。 |
| モジュール名 | `<Name>Core`、`<Name>Testing`、`<Name>Simulation`、`<Name>TCA` | 現在は `StateCheckCore` など。利用者のコードに `import` として現れるので、公開前に一括で変える。 |
| スキーマの `format` 定数 | `<name>.trace`、`<name>.choices`、`<name>.result` | DESIGN.md §5.1 の `statecheck.trace` などに相当。**名前を変えるなら PR-8 の前に直す。** |
| スキーマの `$id` | `https://yuta24.github.io/swift-<name>/schemas/trace/v1.json`（GitHub Pages。同様に `choices`、`result`） | URLとして実在させるのは公開後でよい（`$id` は識別子であり、取得できなくても検証はできる）。リポジトリの場所が変わると URL も変わるので、`urn:` にする案もある。 |
| `$id`（暫定の別案） | `urn:<name>:schema:trace:1` | リポジトリの場所に依存しない。ただし、公開文書としては発見しにくい。 |
| `producer.name` | `swift-<name>`（パッケージ名と同じ） | `producer.version` は、パッケージのバージョン。 |
| ライセンス | Apache-2.0 | 上記。 |

`$id` は、GitHub Pages のURLを推奨する。理由は、(1) 識別子が人に読める、(2) 公開後に実際のスキーマを置くと、`$schema` による検証と一致する、(3) 名前が決まればすぐ確定できる。リポジトリの所有者・名前が変わりうる間は、`urn:` を使う手もある（どちらも、スキーマの版は上げない前提で後から変えることはできない点に注意。識別子が変わると、利用者の保存済みトレースの `$id` 参照が切れる）。

## ユーザーの判断事項

**決定（2026-12-05）**: 1 は (a)。名称は `StateCheck` のままとする（パッケージ `swift-statecheck`、モジュール `StateCheckCore` など、`format` 定数 `statecheck.*`）。米国商標 `STATECHECK` の第9類の指定内容は、公開前に確認する（2026-12-06 に確認済み。名称を続ける判断は変えない。「## 商標の指定内容の確認」）。2 は Apache-2.0。著作権者の表記は `yuta24`（2026-12-06 決定。`NOTICE` に `Copyright 2026 yuta24` を置き、`LICENSE` の本文と付録の記入例は変えない）。3 は GitHub Pages の URL（`https://yuta24.github.io/swift-statecheck/schemas/<文書>/v<版>.json`）、`producer.name` は `swift-statecheck`。4 は改名しないので不要。

1. **名称を続けるか、改名するか。**
   - (a) `StateCheck` を続ける。米国商標 `STATECHECK`（第9類を含む）の商品・役務の記載を、公式データベース（USPTO TSDR）か専門家で確認してから決める。確認前に公開しない。
   - (b) 改名する（**推奨**）。第一候補 `Specwalk`。他の候補は上の表。改名の影響範囲は、パッケージ、4つのモジュール、`format` 定数、`producer.name`、ドキュメント。実装が進む前の今が一番安い。
   - 判断の根拠が必要なら、商標の専門家に依頼するのが確実（このメモは法的判断をしていない）。
2. **ライセンス**: Apache-2.0（推奨）か MIT か。著作権者の表記（個人か組織か）。
3. **`$id` の形**: GitHub Pages のURL（推奨）か `urn:` か。公開するGitHubの所有者（`yuta24` のままか、組織を作るか）。
4. **改名する場合のタイミング**: PR-8（トレース・スキーマ）より前。PR-0 のモジュール名は、DESIGN.md D3 で「公開前に一括で決め直す」前提なので、機械的な置換で済むはず（要確認）。

## 商標の指定内容の確認（2026-12-06）

ユーザーが USPTO TSDR（シリアル番号 98421051）の「Goods and Services」を読み、記載をこのセッションに貼った。Claude（Opus 5.5）が整理した。**これも法的判断ではない。**

| 区分 | 指定商品・役務（要約） | 状態 | 使用開始 |
| --- | --- | --- | --- |
| 第9類 | ダウンロード型ソフトウェアのうち、利用者の心身の状態を評価・改善するもの。健康・活力・ウェルビーイングの評価データの提供、現在の状態を理解するためのリアルタイムのバイオフィードバック、心拍・自律神経系・日々の回復・精神と感情の状態の監視と改善、健康とウェルネスの追跡・助言 | ACTIVE | 2023-02（取引での使用も同月） |
| 第44類 | 健康に関する相談。生理的バイオマーカーと生活習慣による健康リスクの評価、メンタルヘルスのスクリーニング、自律神経系・心血管系・体組成の評価、ストレス管理と行動変容の情報、ウェルネスの相談 | ACTIVE | 2023-02 |

- **第9類はソフトウェア一般ではなく、健康・ウェルネス用に限られる。** 「State」は利用者の心身の状態を指す。
- **判断（混同のおそれは低いと見る）**: StateCheck は Swift 開発者向けのテスト用ライブラリで、利用者（開発者と一般の健康アプリ利用者）、用途（状態遷移の検査と健康の測定）、取引の経路（SwiftPM と App Store・健康サービス）がいずれも重ならない。同じ第9類なので、リスクはゼロではない。
- **方針**: 名称 `StateCheck` を続ける（2026-12-05 の決定 1 (a) を維持）。公開時は次を守る。
  - 説明では常に Swift 向けのテスト用フレームワークであることを示す。
  - 健康・ウェルネスを連想させるロゴ・言葉を使わない。健康・医療の分野向けとして宣伝しない。
  - `StateCheck` で商標を出願しない（既存登録と衝突しうる）。
  - 権利者から申し入れがあれば改名する。候補は `Specwalk`（上の表。採用時は商標検索をやり直す）。
- 商用の製品にする場合や不安が残る場合は、公開前に弁理士に確認する。
- 未確認のまま: 所有者の最新情報、EUIPO・J-PlatPat・WIPO の同名登録。

## 確認できなかったこと

- 米国商標 `STATECHECK` の所有者の最新情報（商品・役務の記載と状態は 2026-12-06 に確認した）。アグリゲーターのページは、取得時に bot 対策の画面が出たり接続できなかったりして、本文を読めなかった。検索結果の要約に依存している。USPTO TSDR は直接確認していない。
- EUIPO、J-PlatPat、WIPO の直接検索。
- 代替名のうち Stateprobe、Quiesce、Tracewise の商標検索（実施していない）。Specwalk、Statewalk も、公式データベースでの直接検索は未実施。
- 商標以外の名称の利用（企業名、非公開の製品名、非インデックスのサイト）。Web検索は完全一致の検索に向いておらず、見落としがありうる。
- `statecheck.com` の所有者と用途。
- Swift Package Index は、登録済みのパッケージしか検索できない。未登録のSwiftリポジトリは、GitHubの検索（language:swift で0件）でしか見ていない。
- `lxingy3/mcp-statecheck` の中身（READMEは精読していない。説明文だけで同分野と判断している）。
- 日本国内の商標・不正競争防止法上の問題。
- Apache-2.0 と MIT の選択に関する法的助言。上の比較は一般的な性質の整理で、法的判断ではない。
