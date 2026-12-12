import Engine
import Foundation
import Testing

// Agent playtesting keeps the templates working: each project's Playtests/*.playtest.json (an
// agent can record more with `playtest.start` / `playtest.save` in the editor) is played here
// headless with the template's scripts, as `GameRunner <target> --playtest Playtests` plays it.

@MainActor
@Suite(.serialized)
struct Template9BPlaytestTests {
    @Test(arguments: Template9B.allCases)
    func everyPlaytestPasses(_ template: Template9B) throws {
        let files = template.playtestFiles
        #expect(!files.isEmpty, "\(template) has no playtests")
        for file in files {
            let (result, _) = try template.play(file)
            #expect(result.passed, "\(template) \(file.lastPathComponent):\n\(result.report)")
            #expect(result.errors.isEmpty, "\(template) \(file.lastPathComponent): \(result.errors)")
        }
    }

    /// Every file in the project imports without errors (what opening it in the editor does).
    @Test(arguments: Template9B.allCases)
    func everyAssetImports9B(_ template: Template9B) throws {
        let database = AssetDatabase(project: try Project.open(at: template.folder))
        let report = database.refresh()
        #expect(database.waitForAll())
        #expect(report.errors.isEmpty, "\(template): \(report.errors)")
        #expect(report.createdSidecars.isEmpty, "\(template) is missing .meta files: \(report.createdSidecars)")
        for scene in try #require(Project.open(at: template.folder).settings.build?.scenes) {
            #expect(database.id(forPath: scene) != nil, "\(template): no \(scene)")
        }
    }

    /// The action template's title screen: New Game (a menu button, which headless playtests can't
    /// click) loads the arena, and the pause menu's Main Menu comes back to the title.
    @Test func actionMenusLinkTheScenes9B() throws {
        let project = try Project.open(at: Template9B.action.folder)
        let title = try AssetJSON.decoder().decode(UIBuild.self, from: Data(contentsOf: project.url(forAssetPath: "UI/Title.ui")))
        #expect(title.values["menu.newGameScene"] == .string("Scenes/Arena.scene"))
        #expect(title.widgets.contains { $0.event == "menu.newGame" })
        let hud = try AssetJSON.decoder().decode(UIBuild.self, from: Data(contentsOf: project.url(forAssetPath: "UI/HUD.ui")))
        #expect(hud.values["menu.mainMenuScene"] == .string("Scenes/Title.scene"))
        #expect(project.settings.build?.scenes == ["Scenes/Title.scene", "Scenes/Arena.scene"])
    }

    /// The scripts the test registers are the ones the generated registry registers.
    @Test(arguments: Template9B.allCases)
    func scriptsMatchTheRegistry(_ template: Template9B) throws {
        let sources = ScriptRegistry.sourceFiles(in: template.sources).map {
            (name: $0.lastPathComponent, text: try! String(contentsOf: $0, encoding: .utf8))
        }
        let scan = ScriptRegistry.scan(sources)
        #expect(scan.skipped.isEmpty, "\(scan.skipped)")
        #expect(scan.scripts == template.scripts.map { String(describing: $0) })
        let registry = try String(contentsOf: template.sources.appendingPathComponent(ScriptRegistry.fileName), encoding: .utf8)
        #expect(registry == ScriptRegistry.source(for: scan, target: template.rawValue),
                "\(template)'s ScriptRegistry.generated.swift is out of date: UPDATE_TEMPLATES=1 swift test --filter Template9BScenes")
    }

    /// `PROBE=<template>/<playtest file>`: prints the player's track every 5 frames while the
    /// playtest runs (for writing and tuning playtests).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PROBE"] != nil)) func probe() throws {
        let spec = ProcessInfo.processInfo.environment["PROBE"]!.split(separator: "/", maxSplits: 1).map(String.init)
        let template = try #require(Template9B(rawValue: spec[0]))
        let file = template.playtests.appendingPathComponent(spec[1])
        var playtest = try Playtest(contentsOf: file)
        let entity = ProcessInfo.processInfo.environment["PROBE_ENTITY"] ?? "Player"
        let fields = (ProcessInfo.processInfo.environment["PROBE_FIELDS"] ?? "position.x,position.y").split(separator: ",").map(String.init)
        var steps: [PlaytestStep] = []
        func sample() {
            for field in fields {
                // "Entity@Component:field", "Component:field" or "position.x".
                let at = field.split(separator: "@", maxSplits: 1).map(String.init)
                let (who, path) = at.count == 2 ? (at[0], at[1]) : (entity, field)
                let parts = path.split(separator: ":").map(String.init)
                let assertion = parts.count == 2
                    ? PlaytestAssertion(label: "probe \(field)", entity: who, component: parts[0], field: parts[1], min: -1e12)
                    : PlaytestAssertion(label: "probe \(field)", entity: who, field: path, min: -1e12)
                steps.append(.assert(assertion))
            }
        }
        for step in playtest.steps {
            guard var remaining = step.frames else {
                steps.append(step)
                continue
            }
            while remaining > 0 {
                let n = min(remaining, 5)
                steps.append(.frames(n, dt: step.dt))
                remaining -= n
                sample()
            }
        }
        playtest.steps = steps
        let scene = PlaytestHeadlessHost.resolve(try #require(playtest.scene), from: file)
        let host = try PlaytestHeadlessHost(module: template.module(), sceneURL: scene, log: { print("log:", $0) })
        let result = host.run(playtest)
        var line = ""
        var frame = -1
        for check in result.checks {
            if check.label.hasPrefix("probe ") {
                if check.frame != frame {
                    if !line.isEmpty { print(line) }
                    frame = check.frame
                    line = "frame \(frame):"
                }
                line += " \(check.label.dropFirst(6))=\(check.actual.map { "\($0)" } ?? "nil")"
            } else {
                if !line.isEmpty { print(line); line = "" }
                print("CHECK \(check.passed ? "ok" : "FAILED") \(check.label): \(check.message)")
            }
        }
        if !line.isEmpty { print(line) }
        for error in result.errors { print("ERROR", error) }
    }
}
