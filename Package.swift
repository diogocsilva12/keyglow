// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeyGlow",
    platforms: [.macOS("14.2")],
    targets: [
        .target(name: "KeyGlowCore"),
        .executableTarget(name: "KeyGlow", dependencies: ["KeyGlowCore"]),
        .testTarget(name: "KeyGlowCoreTests", dependencies: ["KeyGlowCore"]),
    ]
)
