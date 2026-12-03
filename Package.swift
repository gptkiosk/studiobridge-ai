// swift-tools-version:5.5
// StudioBridge AI: a macOS 11+ studio companion with no third-party dependencies.
// Tools version 5.5 keeps the package buildable with Xcode 13 on Big Sur (the Mid-2014 MacBook Pro).
import PackageDescription

let package = Package(
    name: "StudioBridgeAI",
    platforms: [.macOS(.v11)],
    products: [
        .library(name: "StudioBridgeCore", targets: ["StudioBridgeCore"]),
        .executable(name: "StudioBridgeAI", targets: ["StudioBridgeAI"]),
    ],
    targets: [
        .target(name: "StudioBridgeCore"),
        .executableTarget(name: "StudioBridgeAI", dependencies: ["StudioBridgeCore"]),
        .testTarget(name: "StudioBridgeCoreTests", dependencies: ["StudioBridgeCore"]),
    ]
)
