// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LumiereTestHost",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TestHostProtocol", targets: ["TestHostProtocol"]),
        .executable(name: "LumiereTestHost", targets: ["LumiereTestHost"]),
        .executable(name: "lumiere-testhost", targets: ["lumiere-testhost"]),
    ],
    targets: [
        .target(
            name: "TestHostProtocol",
            path: "Sources/TestHostProtocol",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
            ]
        ),
        .executableTarget(
            name: "LumiereTestHost",
            dependencies: ["TestHostProtocol"],
            path: "Sources/LumiereTestHost",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
            ]
        ),
        .executableTarget(
            name: "lumiere-testhost",
            dependencies: ["TestHostProtocol"],
            path: "Sources/CLI"
        ),
        .testTarget(
            name: "TestHostProtocolTests",
            dependencies: ["TestHostProtocol"],
            path: "Tests/TestHostProtocolTests"
        ),
    ]
)
