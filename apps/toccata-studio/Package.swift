// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "toccata-studio",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/facebook/zstd.git", exact: "1.5.7")
    ],
    targets: [
        .executableTarget(
            name: "toccata-studio",
            dependencies: [.product(name: "libzstd", package: "zstd")],
            path: ".",
            exclude: ["Tests"],
            sources: ["Sources"],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "ToccataStudioTests",
            dependencies: ["toccata-studio", .product(name: "libzstd", package: "zstd")],
            path: "Tests"
        )
    ]
)
