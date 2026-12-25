// swift-tools-version: 6.0
import PackageDescription

// TargetVisibleBench — does the decision model know when what was asked is not on the screen?
// Invented screens, the app's own request (`DecisionBatchBuilder`) and its own rule (`TargetClickCheck`).
let package = Package(
    name: "TargetVisibleBench",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "target-visible-bench", targets: ["TargetVisibleBench"])],
    dependencies: [.package(name: "Lumiere", path: "../..")],
    targets: [
        .executableTarget(
            name: "TargetVisibleBench",
            dependencies: [
                .product(name: "LumiereCore", package: "Lumiere"),
                .product(name: "LumierePlatform", package: "Lumiere"),
                .product(name: "LumiereProviders", package: "Lumiere"),
                .product(name: "LumiereRuntime", package: "Lumiere"),
            ],
            path: "Sources/TargetVisibleBench"
        ),
    ]
)
