// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mac7",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "mac7"),
        .testTarget(name: "mac7Tests", dependencies: ["mac7"]),
    ]
)
