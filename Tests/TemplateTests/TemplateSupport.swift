import Engine
import Foundation
import Testing
import ActionTemplate
import PlatformerTemplate

// The project templates (Projects/ActionTemplate, Projects/PlatformerTemplate; engine Roadmap 9B)
// as TemplateTests sees them: their folders, a `GameModule` with their scripts (registered by
// hand, as the generated script registry would), and their playtests played headless.

/// The samples repository (this file is Tests/TemplateTests/TemplateSupport.swift).
let samplesRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

enum Template9B: String, CaseIterable, CustomStringConvertible {
    case action = "ActionTemplate"
    case platformer = "PlatformerTemplate"

    var description: String { rawValue }

    /// The project folder.
    var folder: URL { samplesRoot.appendingPathComponent("Projects/\(rawValue)", isDirectory: true) }
    /// The game target's sources.
    var sources: URL { folder.appendingPathComponent("Sources/\(rawValue)", isDirectory: true) }
    var playtests: URL { folder.appendingPathComponent("Playtests", isDirectory: true) }

    /// The script types the game target declares, in the order the registry sorts them.
    @MainActor var scripts: [any Script.Type] {
        switch self {
        case .action: [ActionHero.self, Grunt.self]
        case .platformer: [Checkpoint.self, Collectible.self, Goal.self, Hazard.self, PlatformerPlayer.self]
        }
    }

    /// The game module the editor would load: the target's scripts, registered as the generated
    /// registry registers them, and in `ComponentRegistry` (scenes load them by name).
    @MainActor func module() -> GameModule {
        let module = GameModule()
        module.name = rawValue
        for script in scripts { register(script, in: module) }
        for component in module.components { ComponentRegistry.register(component.type) }
        return module
    }

    @MainActor private func register<S: Script>(_ type: S.Type, in module: GameModule) {
        module.discoveredScript(type)
    }

    /// The playtest files, sorted.
    var playtestFiles: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: playtests, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasSuffix(".playtest.json") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Plays `file` headless with the template's scripts, as `GameRunner <target> --playtest` does.
    @MainActor func play(_ file: URL, log: @escaping @MainActor (String) -> Void = { _ in }) throws -> (PlaytestResult, PlaytestHeadlessHost) {
        let playtest = try Playtest(contentsOf: file)
        let scene = PlaytestHeadlessHost.resolve(try #require(playtest.scene), from: file)
        let host = try PlaytestHeadlessHost(module: module(), sceneURL: scene, log: log)
        return (host.run(playtest), host)
    }
}
