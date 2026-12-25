// swift-tools-version: 6.0
import PackageDescription

// NoiseBench — portable endpointing measurements with generated audio.
// Depends on the Lumiere package by relative path, like LoopLatency.
let package = Package(
    name: "NoiseBench",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "noise-bench", targets: ["NoiseBench"])
    ],
    dependencies: [
        .package(name: "Lumiere", path: "../..")
    ],
    targets: [
        .executableTarget(
            name: "NoiseBench",
            dependencies: [
                .product(name: "LumiereCore", package: "Lumiere"),
                .product(name: "LumiereRuntime", package: "Lumiere"),
            ],
            path: "Sources/NoiseBench"
        )
    ]
)
