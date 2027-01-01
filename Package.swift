// swift-tools-version: 6.0
import PackageDescription
#if os(Windows)
import Foundation
#endif

var runtimeDependencies: [Target.Dependency] = ["LumiereCore", "LumierePlatform", "LumiereProviders"]
#if os(Windows)
runtimeDependencies.append("CWinStorage")
#endif

var targets: [Target] = [
    .target(name: "LumiereCore", path: "Sources/LumiereCore"),
    .target(name: "LumiereProviders", dependencies: ["LumiereCore"], path: "Sources/LumiereProviders"),
    .target(name: "LumierePlatform", dependencies: ["LumiereCore"], path: "Sources/LumierePlatform"),
    .target(
        name: "LumiereRuntime",
        dependencies: runtimeDependencies,
        path: "Sources/LumiereRuntime"
    ),
    .target(
        name: "LumiereTestSupport",
        dependencies: ["LumiereCore", "LumiereProviders", "LumierePlatform"],
        path: "Sources/LumiereTestSupport"
    ),
    .executableTarget(name: "lumiere-mcp", dependencies: ["LumiereCore", "LumiereProviders"], path: "Sources/lumiere-mcp"),
    .testTarget(
        name: "LumiereCoreTests",
        dependencies: ["LumiereCore", "LumiereTestSupport"],
        path: "Tests/LumiereCoreTests"
    ),
    .testTarget(
        name: "LumiereProvidersTests",
        dependencies: ["LumiereProviders", "LumiereTestSupport"],
        path: "Tests/LumiereProvidersTests"
    ),
    .testTarget(
        name: "LumierePlatformTests",
        dependencies: ["LumierePlatform", "LumiereTestSupport"],
        path: "Tests/LumierePlatformTests"
    ),
    .testTarget(
        name: "LumiereRuntimeTests",
        dependencies: ["LumiereRuntime", "LumiereTestSupport"],
        path: "Tests/LumiereRuntimeTests"
    ),
]

#if os(Windows)
// The parts of the Mac layer that touch no Apple framework, or guard the ones that do: one copy of each rule.
let shared = [
    "LumiereMac/AppShell/SessionGateEnrichment.swift",
    "LumiereMac/AppShell/WebPageContext.swift",
    "LumiereMac/Audio/ListeningVolume.swift",
    "LumiereMac/Speech/PersonalWords.swift",
    "LumiereMac/System/BrowserHistorySites.swift",
]
// Everything else under Sources, folder by folder, so that SwiftPM does not warn about each file.
func inside(_ folder: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: Context.packageDirectory + "/Sources/" + folder)) ?? [])
        .map { folder.isEmpty ? $0 : folder + "/" + $0 }
}
let sharedFolders = Set(shared.map { $0.split(separator: "/").dropLast().joined(separator: "/") })
let notShared = (inside("") + inside("LumiereMac") + sharedFolders.sorted().flatMap(inside)).filter {
    $0 != "LumiereWindows" && $0 != "LumiereMac" && !sharedFolders.contains($0) && !shared.contains($0)
}
targets += [
    .target(name: "CWinStorage", linkerSettings: [.linkedLibrary("advapi32")]),
    .target(
        name: "CWinUIA",
        dependencies: [],
        path: "Sources/CWinUIA",
        linkerSettings: [.linkedLibrary("ole32"), .linkedLibrary("oleaut32"), .linkedLibrary("uiautomationcore"), .linkedLibrary("user32")]
    ),
    .target(
        name: "CWinNative",
        dependencies: [],
        path: "Sources/CWinNative",
        linkerSettings: [
            .linkedLibrary("user32"),
            .linkedLibrary("gdi32"),
            .linkedLibrary("windowscodecs"),
            .linkedLibrary("ole32"),
            .linkedLibrary("oleaut32"),
            .linkedLibrary("advapi32"),
            .linkedLibrary("mmdevapi"),
            .linkedLibrary("uuid"),
            .linkedLibrary("gdiplus"),
            .linkedLibrary("shcore"),
            .linkedLibrary("shell32"),
            .linkedLibrary("dwmapi"),
            .linkedLibrary("comctl32"),
            .linkedLibrary("shlwapi"),
            .linkedLibrary("winsqlite3"),
            .linkedLibrary("windowsapp"),
            .linkedLibrary("wtsapi32"),
        ]
    ),
    .target(name: "LumiereWindows", dependencies: ["LumiereCore", "LumierePlatform", "LumiereProviders", "LumiereRuntime", "CWinUIA", "CWinNative"], path: "Sources", exclude: notShared, sources: ["LumiereWindows"] + shared),
    .executableTarget(name: "lumiere-win", dependencies: ["LumiereCore", "LumierePlatform", "LumiereProviders", "LumiereRuntime", "LumiereWindows"], path: "Sources/lumiere-win"),
    .executableTarget(name: "LumiereWinApp", dependencies: ["LumiereCore", "LumierePlatform", "LumiereProviders", "LumiereRuntime", "LumiereWindows"], path: "Sources/LumiereWinApp"),
    .testTarget(
        name: "LumiereWindowsTests",
        dependencies: [
            "LumiereWindows",
            "LumiereCore",
            "LumierePlatform",
            "LumiereProviders",
            "LumiereRuntime",
            "LumiereTestSupport",
        ],
        path: "Tests/LumiereWindowsTests"
    ),
]
#endif

#if os(macOS)
targets += [
    .target(name: "LumiereMac", dependencies: ["LumierePlatform", "LumiereCore", "LumiereProviders", "LumiereRuntime"], path: "Sources/LumiereMac", exclude: ["AppShell/Shaders/Mare.metal"]),
    .executableTarget(name: "LumiereApp", dependencies: ["LumiereMac", "LumiereProviders", "LumiereCore", "LumiereRuntime", "LumierePlatform"], path: "Sources/LumiereApp"),
    .testTarget(
        name: "LumiereMacTests",
        dependencies: ["LumiereMac", "LumiereTestSupport", "LumiereRuntime"],
        path: "Tests/LumiereMacTests"
    ),
]
#endif

let package = Package(
    name: "Lumiere",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "lumiere-mcp", targets: ["lumiere-mcp"]),
        .library(name: "LumiereCore", targets: ["LumiereCore"]),
        .library(name: "LumiereProviders", targets: ["LumiereProviders"]),
        .library(name: "LumierePlatform", targets: ["LumierePlatform"]),
        .library(name: "LumiereRuntime", targets: ["LumiereRuntime"]),
    ],
    targets: targets,
    cxxLanguageStandard: .cxx20
)

#if os(macOS)
package.products += [
    .library(name: "LumiereMac", targets: ["LumiereMac"]),
    .executable(name: "LumiereApp", targets: ["LumiereApp"]),
]
#endif

#if os(Windows)
package.products += [
    .executable(name: "lumiere-win", targets: ["lumiere-win"]),
    .executable(name: "LumiereWinApp", targets: ["LumiereWinApp"]),
]
#endif
