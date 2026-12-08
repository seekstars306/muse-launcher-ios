// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MuseCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MuseCore",
            targets: ["MuseCore"]
        )
    ],
    targets: [
        .target(
            name: "MuseCore",
            path: "Sources/MuseCore"
        ),
        .testTarget(
            name: "MuseCoreTests",
            dependencies: ["MuseCore"],
            path: "Tests/MuseCoreTests"
        )
    ]
)
