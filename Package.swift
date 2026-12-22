// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mak7",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "mak7"),
        .testTarget(name: "mak7Tests", dependencies: ["mak7"]),
    ]
)
