// swift-tools-version: 6.0
import PackageDescription

// DecisionRouterBench — the free OpenRouter decision models against Jev, on the app's own element-choice call
// (OpenRouter free-tier study). Same cases and the same two grouped questions the Jev-only planner sends
// (`element` choice with `none`, and the `exists` noul guard), the app's own acceptance rule (choice ≥ 0.85 and exists ≥ 0.5).
// Depends on the Lumiere package by relative path; the main package tree is not touched.
let package = Package(
    name: "DecisionRouterBench",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "decision-router-bench", targets: ["DecisionRouterBench"]),
    ],
    dependencies: [
        .package(name: "Lumiere", path: "../.."),
    ],
    targets: [
        .executableTarget(
            name: "DecisionRouterBench",
            dependencies: [
                .product(name: "LumiereCore", package: "Lumiere"),
                .product(name: "LumierePlatform", package: "Lumiere"),
                .product(name: "LumiereProviders", package: "Lumiere"),
            ],
            path: "Sources/DecisionRouterBench"
        ),
    ]
)
