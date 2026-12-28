// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeyGlow",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "KeyGlowCore"),
        .executableTarget(name: "KeyGlow", dependencies: ["KeyGlowCore"]),
        .testTarget(name: "KeyGlowCoreTests", dependencies: ["KeyGlowCore"]),
    ]
)
