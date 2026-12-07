// swift-tools-version:6.2
import Foundation
import PackageDescription

// 通常版 (Lib 1.0.0): trait 条件付き依存の解決先。
// 負の検証用 (Lib 1.1.0) ではこの URL を存在しないパスに書き換える。
// identity（末尾要素 "Heavy"）は維持するため、ターゲット依存の検証は通る。
// trait 無効の利用者でこの URL が解決（fetch/clone）されるなら resolve が失敗するはず。
let heavyURL: String = {
    let manifestSibling = URL(fileURLWithPath: Context.packageDirectory, isDirectory: true)
        .deletingLastPathComponent()
        .appendingPathComponent("Heavy.git", isDirectory: false)
    if FileManager.default.fileExists(atPath: manifestSibling.path) {
        return manifestSibling.path
    }

    // 依存として読み込まれた場合、SwiftPM の作業ディレクトリは consumer のルート。
    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        .deletingLastPathComponent()
        .appendingPathComponent("Heavy.git", isDirectory: false)
        .path
}()

let package = Package(
    name: "Lib",
    products: [
        .library(name: "LibCore", targets: ["LibCore"]),
        .library(name: "LibTCA", targets: ["LibTCA"])
    ],
    // trait "TCA" はデフォルト無効（enabledTraits が空＝既定では有効化されない）。
    // 利用者が traits: [.trait(name: "TCA")] を指定したときだけ有効になる。
    traits: [
        .trait(name: "TCA")
    ],
    dependencies: [
        .package(url: heavyURL, from: "1.0.0")
    ],
    targets: [
        .target(name: "LibCore"),
        .target(
            name: "LibTCA",
            dependencies: [
                .target(name: "LibCore"),
                // trait "TCA" が有効なときだけ Heavy への依存が入る
                .product(name: "Heavy", package: "Heavy", condition: .when(traits: ["TCA"]))
            ]
        )
    ]
)
