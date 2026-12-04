// swift-tools-version: 6.2
// Phase 1 API sketch. Only the public signatures matter; most bodies are `fatalError` stubs.
// `Gen` and `ActionKind` have real bodies so that the capture rules of their closures are
// type-checked (DESIGN.md §3.3, decision D2). See docs/phase1/DESIGN.md.
import PackageDescription

let package = Package(
    name: "Phase1APISketch",
    // Decision D1 (b): Core and Testing target macOS 14 / iOS 17. Only the Phase 3 Simulation
    // APIs that need Task identity checks will carry `@available(macOS 15, iOS 18, ...)`.
    platforms: [.macOS(.v14), .iOS(.v17), .tvOS(.v17), .watchOS(.v10), .visionOS(.v1)],
    products: [
        .library(name: "StateCheckCore", targets: ["StateCheckCore"]),
        .library(name: "StateCheckTesting", targets: ["StateCheckTesting"]),
    ],
    targets: [
        // Architecture-independent core. No external dependencies, no `import Testing`.
        .target(name: "StateCheckCore"),
        // Swift Testing integration (final-result reporting only).
        .target(name: "StateCheckTesting", dependencies: ["StateCheckCore"]),
        // Usage examples that exercise the API shape: a Plain Swift cart (Sendable state) and a
        // notes feature whose State and Action are not Sendable.
        .target(name: "SketchExamples", dependencies: ["StateCheckCore"]),
        .testTarget(
            name: "SketchExamplesTests",
            dependencies: ["SketchExamples", "StateCheckCore", "StateCheckTesting"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
