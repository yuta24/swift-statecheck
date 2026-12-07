// swift-tools-version:6.2
import Foundation
import PackageDescription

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

// 対照実験用: traits を使わず、Heavy 依存を無条件の別ターゲットにしただけのパッケージ。
let package = Package(
    name: "LibCtl",
    products: [
        .library(name: "LibCtlCore", targets: ["LibCtlCore"]),
        .library(name: "LibCtlTCA", targets: ["LibCtlTCA"])
    ],
    dependencies: [
        .package(url: heavyURL, from: "1.0.0")
    ],
    targets: [
        .target(name: "LibCtlCore"),
        .target(
            name: "LibCtlTCA",
            dependencies: [
                .target(name: "LibCtlCore"),
                .product(name: "Heavy", package: "Heavy")
            ]
        )
    ]
)
