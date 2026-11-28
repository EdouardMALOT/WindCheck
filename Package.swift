// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "WindCheck",
    defaultLocalization: "fr",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "WindCheck", targets: ["WindCheck"]),
    ],
    targets: [
        // Pure logic: models, rules, slot grouping, network decoding. No UI.
        .target(name: "WindCore"),
        // SwiftUI menu bar app.
        .executableTarget(name: "WindCheck", dependencies: ["WindCore"]),
        .testTarget(name: "WindCoreTests", dependencies: ["WindCore"]),
    ]
)
