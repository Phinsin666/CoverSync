// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CoverSync",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "CoverSync", targets: ["CoverSync"])
    ],
    targets: [
        .target(
            name: "CoverSyncCore",
            path: "Sources/CoverSyncCore"
        ),
        .executableTarget(
            name: "CoverSync",
            dependencies: ["CoverSyncCore"],
            path: "Sources/CoverSyncApp"
        ),
        .executableTarget(
            name: "CoverSyncVerify",
            dependencies: ["CoverSyncCore"],
            path: "Sources/CoverSyncVerify"
        ),
        .testTarget(
            name: "CoverSyncTests",
            dependencies: ["CoverSyncCore"],
            path: "Tests/CoverSyncTests"
        )
    ]
)
