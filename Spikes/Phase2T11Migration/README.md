# Phase 2 T11 移行試作

[T11 のカード §5.2](../../docs/phase2/cards/PR-TCA1.md#52-実装時の記録欄) の有限検索、`cancelInFlight`、親子 1 組の `Scope` と isolation を、X49 の固定ソースで再現する独立の Swift パッケージ。配置先は macOS 14 と iOS 17。試作の `StateCheckTCA` ターゲットには固定した変換コードが入っている。遷移と配送の検証はこのパッケージで完結する。カードの静的アーカイブの過去計測は、ルートの `StateCheckCore` もリンクした X49 のパッケージで行った。

- `Sources/MigrationBaseline` に元 reducer の対照、`Sources/MigrationFeature` に共有遷移と親子の fixture を置く。
- `Sources/MigrationNativeProduct` と `Sources/MigrationTypedProduct` で、同じ遷移をネイティブ Effect と試作の型付き Effect に接続する。
- `Tests/MigrationTests` で移行前後、外部 Action を内部応答へ分ける対照、実 Store の実行順と隔離を照合する。
- `FINDINGS-untested-forms.md` に、カード §5.2 で未検証とした `ifLet`、`forEach`、`.merge`、明示的な `.cancel(id:)` の結果表を置く。追加の 4 テストは、形ごとに従来の reducer・ネイティブ製品・型付き製品・試行の状態を比べ、試行で生成時登録・送信・終了を追えるかを記録する。
- `Diffs/` に Phase 0 の元ソースから対照への差分と、対照から共有遷移への差分を置く。

## Swift 6.4.2 で両版を再現する

リポジトリのルートで実行する。マニフェストの `exact` は既定で TCA 1.26.2 を指定し、`PHASE2_T11_TCA_VERSION` で 1.26.0 に切り替えられる。1.26.2 の lockfile は `Package.resolved`、1.26.0 は `Pins/1.26.0/Package.resolved`。版ごとに一時コピーへ対応する lockfile を置くことで推移依存も固定する。

```bash
set -e
export DEVELOPER_DIR=/Applications/Xcode-27.2.0.app/Contents/Developer
xcrun swift --version
spike=Spikes/Phase2T11Migration
work="$(mktemp -d "${TMPDIR:-/tmp}/phase2-t11.XXXXXX")"

for version in 1.26.0 1.26.2; do
    case_dir="$work/$version"
    lock="$spike/Package.resolved"
    if [ "$version" = 1.26.0 ]; then
        lock="$spike/Pins/1.26.0/Package.resolved"
    fi
    mkdir -p "$case_dir"
    cp -R "$spike/Package.swift" "$spike/Sources" "$spike/Tests" "$case_dir/"
    cp "$lock" "$case_dir/Package.resolved"
    PHASE2_T11_TCA_VERSION="$version" xcrun swift test --package-path "$case_dir" \
        --only-use-versions-from-resolved-file --jobs 2
    cmp "$lock" "$case_dir/Package.resolved"
done
```

各版で 11 テスト・4 スイートが通る。macOS で実行する（D59 でテストに加えた `pending` 空の検査と `print` の削除の後も両版で再確認、2026-12-07）。SwiftPM のサンドボックスが使えない環境（エージェントのサンドボックスの中など）では、`swift test` と `swift build` に `--disable-sandbox` を足す。

iOS Simulator 向けのビルドは、上のブロックの `work` を使い、版ごとに `version` と `case_dir` を設定してから次のコマンドで確認できる。この手順は、追補の 4 テストを含む現行の 11 テストのソースにもそのまま当てはまる。

```bash
version=1.26.0   # または 1.26.2
case_dir="$work/$version"
PHASE2_T11_TCA_VERSION="$version" xcrun swift build --package-path "$case_dir" \
    --only-use-versions-from-resolved-file --scratch-path "$case_dir/.build-ios" \
    --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
    --triple arm64-apple-ios-simulator --build-tests --jobs 2
```

2026-12-07 に現行の 11 テストのソースで両版をビルドし、1.26.0・1.26.2 とも成功した（警告 0・エラー 0）。iPhoneSimulator 27.2 SDK、Xcode 27.2、Swift 6.4.2。lockfile は両版とも実行前後で `cmp` 一致。iOS Simulator での実行は未確認で、確認したのはビルドまで。
