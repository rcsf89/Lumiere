// swift-tools-version: 6.0
import PackageDescription

// PlannerQualityBench — how often the text model writes the right plan, on invented screens.
// Depends on the Lumiere package by relative path, like LoopLatency.
let package = Package(
    name: "PlannerQualityBench",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "planner-quality", targets: ["PlannerQualityBench"])
    ],
    dependencies: [
        .package(name: "Lumiere", path: "../..")
    ],
    targets: [
        .executableTarget(
            name: "PlannerQualityBench",
            dependencies: [
                .product(name: "LumiereCore", package: "Lumiere"),
                .product(name: "LumierePlatform", package: "Lumiere"),
                .product(name: "LumiereProviders", package: "Lumiere"),
                .product(name: "LumiereRuntime", package: "Lumiere"),
            ],
            path: "Sources/PlannerQualityBench"
        )
    ]
)
