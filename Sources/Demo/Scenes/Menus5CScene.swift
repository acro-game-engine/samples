import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// The game UI and accessibility kit (Roadmap 5C): the engine's main menu over a small scene,
/// with two save slots to load, a subtitle conversation (a guard's lines in their color) and a
/// captioned sound to the right. Red and green blocks stand side by side, the pair protanopes
/// and deuteranopes confuse.
///
/// `MENUS5C_SCREEN=pause` (the pause menu), `saves` (the load screen), `accessibility`,
/// `graphics`, `audio` or `none` picks the screen; `MENUS5C_CONTRAST=1` turns the high-contrast
/// theme on; `MENUS5C_COLORBLIND=protanopia|deuteranopia|tritanopia` the correction filter
/// (`MENUS5C_SIMULATE=1` shows what a player with it sees instead); `MENUS5C_SUBTITLES=1.5` sets
/// the subtitle size. Esc opens the pause menu, as in a game.
final class Menus5CScene: DemoScene {
    static let name = "menus5c"
    static let summary = "Game UI kit: main / pause menus, save slots, settings pages, subtitles, captions, colorblind filters, high contrast"

    private let world = World()
    private let sceneRenderer: SceneRenderer
    private let ui = UIContext.gameUI()
    private let layer: GameUILayer
    private let folder: URL
    private let simulate: ColorVisionFilter?

    var uiContext: UIContext? { ui }
    var initialView: OrbitView { OrbitView(yaw: 0.25, pitch: 0.3, distance: 11, target: Vec3(0, 1, 0)) }
    var lighting: Lighting { Lighting(direction: normalize(Vec3(0.3, 0.8, 0.4)), intensity: 1.2, shadowExtent: 20) }
    var status: String {
        let menus = layer.menuController
        let open = [menus.mainMenu != nil ? "main menu" : nil, menus.pauseMenu != nil ? "paused" : nil,
                    menus.saveSlots != nil ? "save slots" : nil, layer.settingsScreen?.page].compactMap { $0 }
        return open.isEmpty ? "playing" : open.joined(separator: ", ")
    }

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(0.5, 0.52, 0.5, 1), checker: true, specular: 0.05),
                                           key: "ground")
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(1, 1, 1, 1), specular: 0.3, shininess: 24), key: "block")

        // A throwaway project for the conversation and the captioned sound.
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AcroDemo-menus5c-\(UUID().uuidString)", isDirectory: true)
        let project = try Project.create(at: folder.appendingPathComponent("Game"), name: "Menus5C")
        let database = AssetDatabase(project: project)
        _ = try database.createDialogue(DialogueAsset.decode(Data("""
            {"start": "a", "speakers": [{"id": "guard", "name": "Gate Guard", "color": "#E0A040"},
                                        {"id": "you", "name": "You", "color": "#6FC3FF"}],
             "nodes": [{"id": "a", "type": "line", "speaker": "guard", "text": "Halt! The road past the gate is closed tonight.", "next": "b"},
                       {"id": "b", "type": "line", "speaker": "you", "text": "Closed? On whose orders?", "next": "c"},
                       {"id": "c", "type": "line", "speaker": "guard", "text": "The captain's. Come back at dawn.", "next": "a"}]}
            """.utf8)), at: "Talk/gate.dialogue")
        let bell = try database.createSoundBuild(SoundBuild(caption: "[Bell tolls in the distance]", tags: ["bell"]), at: "Audio/bell.sfx")

        world.spawn(SceneEnvironment(ambientIntensity: 0.35, fogDensity: 0))
        world.spawn(Transform(rotation: .lookRotation(forward: -Vec3(0.3, 0.8, 0.4))), DirectionalLight(intensity: 1.2, shadowExtent: 20))
        world.spawn(Transform(position: Vec3(0, -0.5, 0), scale: Vec3(40, 1, 40)),
                    MeshRenderer(mesh: .cube, material: MaterialHandle("ground"), castsShadows: false))
        let colors: [Vec3] = [Vec3(0.8, 0.15, 0.1), Vec3(0.25, 0.65, 0.15), Vec3(0.75, 0.6, 0.1), Vec3(0.15, 0.35, 0.85)]
        for (i, color) in colors.enumerated() {
            var block = MeshRenderer(mesh: .cube, material: MaterialHandle("block"))
            block.tint = color
            world.spawn(Transform(position: Vec3(Float(i) * 1.4 - 2.1, 0.6, 0), scale: Vec3(1.1, 1.2, 1.1)), block)
        }
        world.spawn(Transform(position: Vec3(0, 1.7, 11)), Name("Menus5CCamera"), AudioListener(),
                    Camera(fovY: 50 * .pi / 180, near: 0.1, far: 200, clearColor: Vec4(0.35, 0.45, 0.6, 1)))
        // The guard talks in subtitles; the bell rings off to the right (no audio device needed:
        // the caption follows the emitter's playing flag).
        world.spawn(Transform(position: Vec3(-3, 0.9, 1)), Name("Gate Guard"),
                    DialoguePlayer(dialogue: "Talk/gate.dialogue", autoStart: true, subtitles: true))
        world.spawn(Transform(position: Vec3(14, 2, 4)), Name("Bell"), AudioEmitter(clip: "asset:\(bell)", loop: true, isPlaying: true))
        world.propagateTransforms()

        world.addDialogueSystem(assets: { [database] in database })
        layer = world.addGameUI(assets: { [database] in database }, in: ui.root)
        layer.menus.title = "Gatekeeper"
        layer.menus.version = "Acro demo · Roadmap 5C"
        layer.loadScene = { print("Menus5C: load scene \($0)") }
        layer.loadSave = { [world] game in
            _ = try? game.apply(to: world)
            print("Menus5C: loaded \(game.info.slot)")
        }
        layer.quit = { print("Menus5C: quit") }
        let saves = SaveGames(app: "AcroDemoMenus5C", directory: folder.appendingPathComponent("Saves"))
        layer.saveGames = saves
        try saves.save(slot: "save1", state: JSONValue.object([:]), world: world, sceneName: "Scenes/Town.scene", playtime: 754)
        try saves.save(slot: "quick", state: JSONValue.object([:]), world: world, sceneName: "Scenes/Gate.scene", playtime: 4330)

        var settings = GameSettings()
        settings.captions = true
        settings.highContrast = env["MENUS5C_CONTRAST"] == "1"
        if let size = env["MENUS5C_SUBTITLES"].flatMap(Float.init) { settings.subtitleSize = size }
        if let name = env["MENUS5C_COLORBLIND"], let mode = ColorblindMode(rawValue: name) {
            if env["MENUS5C_SIMULATE"] == "1" {
                simulate = ColorVisionFilter(mode, simulate: true)
            } else {
                settings.colorblind = mode
                simulate = nil
            }
        } else {
            simulate = nil
        }
        layer.applySettings(settings)
        if let simulate { PlayerDisplaySettings.current = PlayerDisplaySettings(colorVision: simulate) }

        switch env["MENUS5C_SCREEN"] ?? "main" {
        case "pause": layer.showPauseMenu()
        case "saves":
            layer.showPauseMenu()
            layer.showSaveSlots(saving: false)
        case "accessibility", "graphics", "audio":
            layer.showPauseMenu()
            let page = ["accessibility": "accessibility", "graphics": "graphicsSettings", "audio": "audioSettings"][env["MENUS5C_SCREEN"] ?? ""]
            layer.showSettings(page: page ?? "accessibility")
        case "none": break
        default: layer.showMainMenu()
        }
        // Let the conversation start before the first frame.
        world.update(dt: 1.0 / 60)
    }

    func update(engine: Engine, dt: Float, time t: Float) {
        if layer.input == nil { layer.input = engine.input }
        world.update(dt: Double(dt))
    }

    func willClose() {
        PlayerDisplaySettings.current = PlayerDisplaySettings()
        try? FileManager.default.removeItem(at: folder)
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        sceneRenderer.renderOffscreen(world: world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws { sceneRenderer.draw(pass) }

    func drawUI(_ list: UIDrawList) { ui.draw(into: list) }
}
