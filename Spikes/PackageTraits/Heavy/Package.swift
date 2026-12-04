// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Heavy",
    products: [
        .library(name: "Heavy", targets: ["Heavy"])
    ],
    targets: [
        .target(name: "Heavy")
    ]
)
