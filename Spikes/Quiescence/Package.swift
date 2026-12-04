// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Quiescence",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Quiescence"),
        .testTarget(name: "QuiescenceTests", dependencies: ["Quiescence"]),
    ],
    swiftLanguageModes: [.v6]
)
