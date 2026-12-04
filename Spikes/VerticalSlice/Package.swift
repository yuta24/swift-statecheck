// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VerticalSlice",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "VerticalSlice", targets: ["VerticalSlice"])],
    targets: [
        .executableTarget(name: "VerticalSlice"),
        .testTarget(name: "VerticalSliceTests", dependencies: ["VerticalSlice"]),
    ],
    swiftLanguageModes: [.v6]
)
