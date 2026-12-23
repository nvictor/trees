// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TreesCore",
    platforms: [.macOS(.v15)],
    products: [.library(name: "TreesCore", targets: ["TreesCore"])],
    targets: [
        .target(name: "TreesCore"),
        .testTarget(name: "TreesCoreTests", dependencies: ["TreesCore"]),
    ],
    swiftLanguageModes: [.v5]
)
