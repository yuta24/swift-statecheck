// swift-tools-version:6.2
import PackageDescription

let libURL = "file:///Users/nova/ghq/github.com/yuta24/swift-statecheck/Spikes/PackageTraits/Lib.git"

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
