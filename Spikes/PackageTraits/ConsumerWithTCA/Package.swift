// swift-tools-version:6.2
import Foundation
import PackageDescription

let libURL = URL(fileURLWithPath: Context.packageDirectory, isDirectory: true)
    .deletingLastPathComponent()
    .appendingPathComponent("Lib.git", isDirectory: false)
    .path

// trait "TCA" を明示的に有効化して Lib を使う利用者。
let package = Package(
    name: "ConsumerWithTCA",
    dependencies: [
        .package(url: libURL, from: "1.0.0", traits: ["TCA"])
    ],
    targets: [
        .target(name: "AppTCA", dependencies: [.product(name: "LibTCA", package: "Lib")]),
        .testTarget(name: "AppTCATests", dependencies: [.target(name: "AppTCA")])
    ]
)
