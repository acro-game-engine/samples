// swift-tools-version: 6.0
// The Platformer template's game code (Sources/PlatformerTemplate): the package the editor builds
// and hot-reloads when this project is open, and Build Game links into the app. New projects made
// from the template get a package like this one, pointing at the editor's engine.
//
// The engine: ACRO_ENGINE=<folder>, else a checkout beside the samples repository
// (../../../engine), else the engine's main branch on GitHub.
import PackageDescription
import Foundation

let environment = ProcessInfo.processInfo.environment
let localEngine: String? = {
    if let path = environment["ACRO_ENGINE"], !path.isEmpty { return path }
    let sibling = URL(fileURLWithPath: Context.packageDirectory).appendingPathComponent("../../../engine").standardizedFileURL
    return FileManager.default.fileExists(atPath: sibling.appendingPathComponent("Package.swift").path) ? sibling.path : nil
}()
let enginePackage: Package.Dependency = localEngine.map { .package(path: $0) }
    ?? .package(url: "https://github.com/acro-game-engine/engine", branch: "main")
let engineIdentity = localEngine.map { URL(fileURLWithPath: $0).standardizedFileURL.lastPathComponent.lowercased() } ?? "engine"

let package = Package(
    name: "PlatformerTemplate",
    platforms: [.macOS(.v14)],
    dependencies: [enginePackage],
    targets: [
        // A plain target, not a product: the editor links only its objects into the game module,
        // and the module uses the editor's own copy of Engine.
        .target(name: "PlatformerTemplate", dependencies: [.product(name: "Engine", package: engineIdentity)]),
    ]
)
