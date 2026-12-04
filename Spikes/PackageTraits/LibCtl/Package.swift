// swift-tools-version:6.2
import PackageDescription

let heavyURL = "file:///Users/nova/ghq/github.com/yuta24/swift-statecheck/Spikes/PackageTraits/Heavy.git"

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
