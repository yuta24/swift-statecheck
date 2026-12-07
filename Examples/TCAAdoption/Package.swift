// swift-tools-version: 6.1
import PackageDescription

let tca: Target.Dependency = .product(
    name: "ComposableArchitecture", package: "swift-composable-architecture"
)

let package = Package(
    name: "TCAAdoption",
    platforms: [.macOS(.v14), .iOS(.v17)],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", from: "1.26.0"),
        .package(path: "../..", traits: [.defaults, "TCA"]),
    ],
    targets: [
        .target(name: "SearchFeature", dependencies: [tca]),
        .testTarget(name: "SearchFeatureStateCheckTests", dependencies: [
            "SearchFeature",
            tca,
            .product(name: "StateCheckTCA", package: "swift-statecheck"),
            .product(name: "StateCheckCore", package: "swift-statecheck"),
            .product(name: "StateCheckTesting", package: "swift-statecheck"),
        ]),
    ],
    swiftLanguageModes: [.v6]
)
