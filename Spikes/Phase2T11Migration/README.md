# Phase 2 T11 移行試作

[T11 のカード §5.2](../../docs/phase2/cards/PR-TCA1.md#52-実装時の記録欄) の有限検索、`cancelInFlight`、親子 1 組の `Scope` と isolation を、X49 の固定ソースで再現する独立の Swift パッケージ。配置先は macOS 14 と iOS 17。試作の `StateCheckTCA` ターゲットには固定した変換コードが入っている。遷移と配送の検証はこのパッケージで完結する。カードの静的アーカイブの過去計測は、ルートの `StateCheckCore` もリンクした X49 のパッケージで行った。

- `Sources/MigrationBaseline` に元 reducer の対照、`Sources/MigrationFeature` に共有遷移と親子の fixture を置く。
- `Sources/MigrationNativeProduct` と `Sources/MigrationTypedProduct` で、同じ遷移をネイティブ Effect と試作の型付き Effect に接続する。
- `Tests/MigrationTests` で移行前後、外部 Action を内部応答へ分ける対照、実 Store の実行順と隔離を照合する。
- `Diffs/` に Phase 0 の元ソースから対照への差分と、対照から共有遷移への差分を置く。

## Swift 6.4.2 で両版を再現する

リポジトリのルートで実行する。マニフェストの `exact` は既定で TCA 1.26.2 を指定し、`PHASE2_T11_TCA_VERSION` で 1.26.0 に切り替えられる。1.26.2 の lockfile は `Package.resolved`、1.26.0 は `Pins/1.26.0/Package.resolved`。版ごとに一時コピーへ対応する lockfile を置くことで推移依存も固定する。

```bash
set -e
export DEVELOPER_DIR=/Applications/Xcode-27.2.0.app/Contents/Developer
xcrun swift --version
spike=Spikes/Phase2T11Migration
work="$(mktemp -d /private/tmp/phase2-t11.XXXXXX)"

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

各版で 7 テスト・3 スイートが通る。macOS で実行する。SwiftPM のサンドボックスが使えない環境（エージェントのサンドボックスの中など）では、`swift test` と `swift build` に `--disable-sandbox` を足す。

iOS Simulator 向けのビルドは、上のブロックの `work` を使い、版ごとに `version` と `case_dir` を設定してから次のコマンドで確認できる。

```bash
version=1.26.0   # または 1.26.2
case_dir="$work/$version"
PHASE2_T11_TCA_VERSION="$version" xcrun swift build --package-path "$case_dir" \
    --only-use-versions-from-resolved-file --scratch-path "$case_dir/.build-ios" \
    --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
    --triple arm64-apple-ios-simulator --build-tests --jobs 2
```
