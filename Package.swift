// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PercolateCore",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PercolateCore", targets: ["PercolateCore"]),
        .executable(name: "percolate", targets: ["percolate-cli"]),
        .executable(name: "percolate-helper", targets: ["percolate-helper"]),
        .executable(name: "percolate-mcp", targets: ["percolate-mcp"])
    ],
    targets: [
        .target(
            name: "PercolateCore",
            path: "Sources/PercolateCore"
        ),
        .executableTarget(
            name: "percolate-cli",
            dependencies: ["PercolateCore"],
            path: "Sources/percolate-cli"
        ),
        .executableTarget(
            name: "percolate-helper",
            dependencies: ["PercolateCore"],
            path: "Sources/percolate-helper",
            exclude: ["Info.plist"]
        ),
        .executableTarget(
            name: "percolate-mcp",
            dependencies: ["PercolateCore"],
            path: "Sources/percolate-mcp"
        ),
        .testTarget(
            name: "PercolateCoreTests",
            dependencies: ["PercolateCore"],
            path: "Tests/PercolateCoreTests"
        )
    ]
)
