// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GitAssistant",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "GitAssistant", targets: ["GitAssistant"])],
    targets: [
        .target(name: "GitCore"),
        .executableTarget(name: "GitAssistant", dependencies: ["GitCore"]),
        .testTarget(name: "GitCoreTests", dependencies: ["GitCore"])
    ]
)
