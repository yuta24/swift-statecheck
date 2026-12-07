// swift-tools-version:6.2
import Foundation
import PackageDescription

let libURL = URL(fileURLWithPath: Context.packageDirectory, isDirectory: true)
    .deletingLastPathComponent()
    .appendingPathComponent("Lib.git", isDirectory: false)
    .path

// trait を指定しない（＝Lib のデフォルト trait 構成で使う）利用者。
let package = Package(
    name: "ConsumerCoreOnly",
    dependencies: [
        .package(url: libURL, from: "1.0.0")
    ],
    targets: [
        .target(name: "AppCore", dependencies: [.product(name: "LibCore", package: "Lib")]),
        .testTarget(name: "AppCoreTests", dependencies: [.target(name: "AppCore")])
    ]
)
