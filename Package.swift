// swift-tools-version: 6.0
import PackageDescription
import Foundation

// Acro samples: the Demo app, and SampleGame and Orbfall, games built as game modules that the
// editor (github.com/acro-game-engine/editor) and the engine's GameRunner load.

let environment = ProcessInfo.processInfo.environment

// The engine: ACRO_ENGINE=<folder> or a checkout beside this one (../engine) when there is one,
// so engine and samples can be changed together; else the engine's main branch on GitHub.
let localEngine: String? = {
    if let path = environment["ACRO_ENGINE"], !path.isEmpty { return path }
    let sibling = URL(fileURLWithPath: Context.packageDirectory).deletingLastPathComponent().appendingPathComponent("engine")
    return FileManager.default.fileExists(atPath: sibling.appendingPathComponent("Package.swift").path) ? "../engine" : nil
}()
let enginePackage: Package.Dependency = localEngine.map { .package(path: $0) }
    ?? .package(url: "https://github.com/acro-game-engine/engine", branch: "main")
let engine: Target.Dependency = .product(name: "Engine", package: "engine")

// ENGINE_WASM=1: building for WebAssembly (swift build --swift-sdk <wasm sdk>), as in the engine's
// Package.swift (the variable reaches its manifest too). See Scripts/web-player.sh.
let wasmBuild = environment["ENGINE_WASM"] != nil

// WebAssembly: these modules import WASIFoundation instead of Foundation, and leave Foundation
// unlinked and compile with SIMD128, like the engine's own (see wasmFoundationSettings in the
// engine's Package.swift for why).
let wasiFoundationDependency: [Target.Dependency] = wasmBuild ? [.product(name: "WASIFoundation", package: "engine")] : []
let wasmFoundationSettings: [SwiftSetting] = wasmBuild
    ? [.enableUpcomingFeature("MemberImportVisibility"),
       .unsafeFlags(["Foundation", "FoundationInternationalization", "_FoundationICU", "CoreFoundation"]
        .flatMap { ["-Xfrontend", "-disable-autolink-library", "-Xfrontend", $0] } + ["-Xcc", "-msimd128"])]
    : []

// WebAssembly: JavaScriptKit (also the engine's dependency) for WebPlayer, and its PackageToJS
// plugin (`swift package js`), which Scripts/web-player.sh packages the player with.
let webPackages: [Package.Dependency] = wasmBuild
    ? [.package(url: "https://github.com/swiftwasm/JavaScriptKit.git", from: "0.63.0")]
    : []

// The browser player with SampleGame linked in statically (Scripts/web-player.sh,
// Scripts/wasm-size.sh), built only with ENGINE_WASM=1.
let wasmTargets: [Target] = wasmBuild
    ? [.executableTarget(name: "WebPlayer",
                         dependencies: [engine, "SampleGame", .product(name: "JavaScriptKit", package: "JavaScriptKit")] + wasiFoundationDependency,
                         path: "Players/WebPlayer",
                         swiftSettings: [.enableExperimentalFeature("Extern")] + wasmFoundationSettings)]
    : []

// The iOS player with SampleGame linked in statically (Players/IOSPlayer, the engine's
// Scripts/ios-sim-smoke.sh and docs/iOS.md), built only with ACRO_IOS_PLAYER=1.
let iosTargets: [Target] = environment["ACRO_IOS_PLAYER"] != nil
    ? [.executableTarget(name: "IOSPlayer", dependencies: [engine, "SampleGame"], path: "Players/IOSPlayer",
                         swiftSettings: [.enableExperimentalFeature("Extern")])]
    : []

// The Android player with SampleGame linked in statically (Players/AndroidPlayer, the engine's
// Scripts/android-emulator-smoke.sh and docs/Android.md): a shared library NativeActivity loads,
// built only with ENGINE_ANDROID=1 (which the engine's manifest needs for Android builds too).
let androidBuild = environment["ENGINE_ANDROID"].map { $0 != "0" && !$0.isEmpty } ?? false
let androidProducts: [Product] = androidBuild ? [.library(name: "AndroidPlayer", type: .dynamic, targets: ["AndroidPlayer"])] : []
let androidTargets: [Target] = androidBuild
    ? [.target(name: "AndroidPlayer", dependencies: [engine, "SampleGame"], path: "Players/AndroidPlayer",
               swiftSettings: [.enableExperimentalFeature("Extern")])]
    : []

// The file the editor and GameRunner generate in a game target's folder (the engine's ScriptRegistry).
let templateScriptRegistry = "ScriptRegistry.generated.swift"

let package = Package(
    name: "AcroSamples",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "Demo", targets: ["Demo"]),
    ] + androidProducts,
    dependencies: [enginePackage] + webPackages,
    targets: wasmTargets + iosTargets + androidTargets + [
        // The engine's feature scenes: `swift run Demo [--scene <name>]`, `Demo --list`.
        .executableTarget(
            name: "Demo",
            dependencies: [engine] + wasiFoundationDependency,
            resources: [.copy("Shaders"), .copy("Models")],
            swiftSettings: wasmFoundationSettings
        ),
        // Games as game modules: targets (not products: a `.dynamic` product would link its own
        // copy of Engine), which GameModuleBuilder links into a shared library that the editor
        // and GameRunner load. Projects/SampleGame is SampleGame's project.
        .target(name: "SampleGame", dependencies: [engine] + wasiFoundationDependency, swiftSettings: wasmFoundationSettings),
        // Orbfall: a peg-clearing arcade game.
        .target(name: "Orbfall", dependencies: [engine]),
        // The project templates (the editor's New Project, engine Roadmap 9B): each folder in
        // Projects/ is a project with a package of its own, which is what a new project gets. Their
        // game code is built here too, for TemplateTests, without the generated script registry
        // (its entry point is the same symbol in every game, so two of them can't be linked together).
        .target(name: "ActionTemplate", dependencies: [engine], path: "Projects/ActionTemplate/Sources/ActionTemplate",
                exclude: [templateScriptRegistry]),
        .target(name: "PlatformerTemplate", dependencies: [engine], path: "Projects/PlatformerTemplate/Sources/PlatformerTemplate",
                exclude: [templateScriptRegistry]),
        // Plays every template's playtests headless with its scripts (`swift test --filter Template9B`).
        .testTarget(name: "TemplateTests", dependencies: [engine, "ActionTemplate", "PlatformerTemplate"]),
    ]
)
