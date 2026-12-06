// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "swift-statecheck",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
        .tvOS(.v17),
        .watchOS(.v10),
        .visionOS(.v1),
    ],
    products: [
        .library(name: "StateCheckCore", targets: ["StateCheckCore"]),
        .library(name: "StateCheckTesting", targets: ["StateCheckTesting"]),
    ],
    dependencies: [],
    targets: [
        .target(name: "StateCheckCore"),
        .target(name: "StateCheckTesting", dependencies: ["StateCheckCore"]),
        .target(name: "StateCheckFixtures", dependencies: ["StateCheckCore"]),
        .target(name: "StateCheckSimulationProbe", dependencies: ["StateCheckCore"]),
        .executableTarget(name: "DeterminismProbe", dependencies: ["StateCheckCore", "StateCheckFixtures"]),
        .target(name: "CartExample", dependencies: ["StateCheckCore"], path: "Sources/Examples/CartExample"),
        .testTarget(name: "StateCheckCoreTests", dependencies: ["StateCheckCore", "StateCheckFixtures"]),
        .testTarget(name: "StateCheckTestingTests", dependencies: ["StateCheckTesting", "StateCheckCore", "StateCheckFixtures"]),
        .testTarget(name: "StateCheckSimulationProbeTests", dependencies: ["StateCheckSimulationProbe", "StateCheckCore"]),
        .testTarget(
            name: "AcceptanceTests",
            dependencies: ["StateCheckCore", "StateCheckTesting", "StateCheckFixtures", "DeterminismProbe", "CartExample"],
            // Read through #filePath by ShrinkQualityTests (PR-10), not bundled as a resource.
            exclude: ["ShrinkQualityBaseline.json"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
