// swift-tools-version:6.2
import PackageDescription

let libURL = "file:///Users/nova/ghq/github.com/yuta24/swift-statecheck/Spikes/PackageTraits/LibCtl.git"

// 対照実験: LibCtl（traits 不使用・Heavy 依存は無条件）を Core プロダクトだけ使う利用者。
let package = Package(
    name: "ConsumerCtl",
    dependencies: [
        .package(url: libURL, from: "1.0.0")
    ],
    targets: [
        .target(name: "AppCtl", dependencies: [.product(name: "LibCtlCore", package: "LibCtl")]),
        .testTarget(name: "AppCtlTests", dependencies: [.target(name: "AppCtl")])
    ]
)
