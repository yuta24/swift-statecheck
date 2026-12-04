// swift-tools-version:6.2
import PackageDescription

let libURL = "file:///Users/nova/ghq/github.com/yuta24/swift-statecheck/Spikes/PackageTraits/Lib.git"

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
