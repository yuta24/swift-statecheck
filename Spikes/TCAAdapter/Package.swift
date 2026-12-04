// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TCAAdapterSpike",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "TCAAdapterSpike", targets: ["TCAAdapterSpike"]),
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "TCAAdapterSpike",
            dependencies: [
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ]
        ),
        .testTarget(name: "TCAAdapterSpikeTests", dependencies: ["TCAAdapterSpike"]),
    ]
)
