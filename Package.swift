// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MixerCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "MixerCore", targets: ["MixerCore"])
    ],
    targets: [
        .target(name: "MixerCoreRealtime", publicHeadersPath: "include"),
        .target(name: "MixerCore", dependencies: ["MixerCoreRealtime"]),
        .testTarget(name: "MixerCoreTests", dependencies: ["MixerCore"])
    ]
)
