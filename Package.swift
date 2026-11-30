// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "slywriter",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SlyWriter", targets: ["SlyWriter"])
    ],
    targets: [
        .executableTarget(
            name: "SlyWriter",
            path: "Sources/SlyWriter"
        ),
        .testTarget(
            name: "SlyWriterTests",
            dependencies: ["SlyWriter"],
            path: "Tests/SlyWriterTests"
        )
    ]
)
