// swift-tools-version: 6.0
import PackageDescription
import Foundation

// A checkout without the optional sibling package still builds the manual editor.
let twig = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../twig").standardizedFileURL
let hasTwig = FileManager.default.fileExists(atPath: twig.appendingPathComponent("Sources/TwigWeights/paired-v2.twig").path)

let package = Package(
    name: "TreesCore",
    platforms: [.macOS(.v15)],
    products: [.library(name: "TreesCore", targets: ["TreesCore"])],
    dependencies: hasTwig ? [.package(path: "../../twig")] : [],
    targets: [
        .target(name: "TreesCore", dependencies: hasTwig ? [.product(name: "Twig", package: "twig"), .product(name: "TwigWeights", package: "twig")] : []),
        .testTarget(name: "TreesCoreTests", dependencies: ["TreesCore"]),
    ],
    swiftLanguageModes: [.v5]
)
