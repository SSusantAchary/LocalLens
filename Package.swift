// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LocalLens",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "LocalLensKit", targets: ["LocalLensKit"]),
        .executable(name: "LocalLens", targets: ["LocalLensApp"]),
        .executable(name: "locallens-cli", targets: ["locallens"])
    ],
    targets: [
        .target(name: "MLXOneWorkerClient"),
        .target(name: "LocalLensKit", dependencies: ["MLXOneWorkerClient"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "LocalLensApp", dependencies: ["LocalLensKit", "MLXOneWorkerClient"]),
        .executableTarget(name: "locallens", dependencies: ["LocalLensKit", "MLXOneWorkerClient"]),
        .testTarget(name: "LocalLensKitTests", dependencies: ["LocalLensKit"])
    ]
)
