// swift-tools-version: 5.9
// Pure-Foundation core package for running unit tests on macOS / CI via `swift test`.
// The iOS app target is generated via XcodeGen (`project.yml`) and compiles all sources together.

import PackageDescription

let package = Package(
    name: "BandNavCore",
    platforms: [
        .macOS(.v13),
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "BandNavCore",
            targets: ["BandNavCore"]
        )
    ],
    targets: [
        .target(
            name: "BandNavCore",
            path: "BandNav/Sources/Core"
        ),
        .testTarget(
            name: "BandNavCoreTests",
            dependencies: ["BandNavCore"],
            path: "Tests/BandNavCoreTests"
        )
    ]
)
