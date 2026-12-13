// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Shelf",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ShelfCore", targets: ["ShelfCore"]),
        .executable(name: "Shelf", targets: ["Shelf"]),
        .executable(name: "shelf-cli", targets: ["ShelfCLI"]),
    ],
    targets: [
        .target(
            name: "ShelfCore",
            path: "Sources/ShelfCore"
        ),
        .executableTarget(
            name: "Shelf",
            dependencies: ["ShelfCore"],
            path: "Sources/Shelf"
        ),
        .executableTarget(
            name: "ShelfCLI",
            dependencies: ["ShelfCore"],
            path: "Sources/ShelfCLI"
        ),
        .testTarget(
            name: "ShelfCoreTests",
            dependencies: ["ShelfCore"],
            path: "Tests/ShelfCoreTests"
        ),
    ]
)
