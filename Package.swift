// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pacebar",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PacebarCore"),
        .executableTarget(name: "Pacebar", dependencies: ["PacebarCore"]),
        .testTarget(name: "PacebarCoreTests", dependencies: ["PacebarCore"]),
    ]
)
