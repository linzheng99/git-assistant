// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GitAssistant",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "GitCore"),
        .target(name: "GitAssistant", dependencies: ["GitCore"]),
        .testTarget(name: "GitCoreTests", dependencies: ["GitCore"])
    ]
)
