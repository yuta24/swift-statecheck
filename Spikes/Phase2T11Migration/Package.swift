// swift-tools-version: 6.2
import Foundation
import PackageDescription

// Phase 2 T11 migration probe (PR-TCA1 §3.2). Built as a separate package.
let requestedTCA = ProcessInfo.processInfo.environment["PHASE2_T11_TCA_VERSION"] ?? "1.26.2"
guard let tcaVersion = Version(requestedTCA) else {
    fatalError("PHASE2_T11_TCA_VERSION must be a semantic version, got \(requestedTCA)")
}
let tca: Target.Dependency = .product(
    name: "ComposableArchitecture", package: "swift-composable-architecture"
)

let package = Package(
    name: "Phase2T11Migration",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "MigrationNativeProduct", type: .static, targets: ["MigrationNativeProduct"]),
        .library(name: "MigrationTypedProduct", type: .static, targets: ["MigrationTypedProduct"]),
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", exact: tcaVersion),
    ],
    targets: [
        .target(name: "MigrationFeature", dependencies: [tca]),
        .target(name: "MigrationBaseline", dependencies: ["MigrationFeature", tca]),
        .target(name: "MigrationNativeProduct", dependencies: ["MigrationFeature", tca]),
        .target(name: "StateCheckTCA", dependencies: [tca], swiftSettings: [.define("TCA")]),
        .target(name: "MigrationTypedProduct", dependencies: ["MigrationFeature", "StateCheckTCA", tca]),
        .testTarget(name: "MigrationTests", dependencies: [
            "MigrationBaseline", "MigrationFeature", "MigrationNativeProduct", "MigrationTypedProduct",
            "StateCheckTCA", tca,
        ]),
    ],
    swiftLanguageModes: [.v6]
)
