// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mac-stress",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "mac-stress"),
        .testTarget(name: "mac-stressTests", dependencies: ["mac-stress"]),
    ]
)
