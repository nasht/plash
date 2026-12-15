// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "plash",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "PlashCore"),
        .executableTarget(name: "plash", dependencies: ["PlashCore"]),
        .testTarget(name: "PlashCoreTests", dependencies: ["PlashCore"]),
    ]
)
