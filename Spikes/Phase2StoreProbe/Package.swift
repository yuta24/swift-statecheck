// swift-tools-version: 6.2
import PackageDescription

// Phase 2 connection probe (DESIGN.md §9.2 PR-P2). Not part of the root package.
let package = Package(
    name: "Phase2StoreProbe",
    platforms: [.macOS(.v14), .iOS(.v17)],
    dependencies: [
        // Name the local dependency explicitly so it also resolves in renamed worktrees.
        .package(name: "swift-statecheck", path: "../.."),
        // Same version as the Phase 0 spike (Spikes/TCAAdapter/Package.resolved, tca.md).
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", exact: "1.26.2"),
    ],
    targets: [
        .target(
            name: "Phase2StoreProbe",
            dependencies: [
                .product(name: "StateCheckCore", package: "swift-statecheck"),
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ]
        ),
        .testTarget(
            name: "Phase2StoreProbeTests",
            dependencies: [
                "Phase2StoreProbe",
                .product(name: "StateCheckCore", package: "swift-statecheck"),
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
