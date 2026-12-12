import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Achievements and Steam (Roadmap 7C): blocks rise from the ground one by one, each counting as
/// a coin picked up. The `coins` stat unlocks "Collector" at 10 (with progress popups on the way),
/// "First Steps" unlocks at once, and each unlock shows the engine's achievement toast. Steam is
/// the in-memory backend (`FakeSteamBackend`, no SDK needed): the status line shows what reached
/// its "server" and the rich presence it was given; a save mirrored to its cloud shows the cloud
/// side of `SaveGame`.
///
/// `STEAM7C_RATE=<coins a second>` (default 2) sets the pace; `STEAM7C_UNLOCK=<id>` unlocks one
/// more at start (`secretRoom`, the hidden one); `STEAM7C_DECK=1` acts as a Steam Deck (the
/// Deck's UI scale). Space adds a coin; R resets.
final class Steam7CScene: DemoScene {
    static let name = "steam7c"
    static let summary = "Achievements and Steam: stat and manual unlocks, the unlock toast, a fake Steam backend, cloud saves"

    private let world = World()
    private let sceneRenderer: SceneRenderer
    private let ui = UIContext.gameUI()
    private let layer: GameUILayer
    private let folder: URL
    private let achievements: Achievements
    private let backend: FakeSteamBackend
    private let steam: Steam
    private let rate: Double
    private var blocks: [Entity] = []
    private var sinceCoin = 0.0

    var uiContext: UIContext? { ui }
    var initialView: OrbitView { OrbitView(yaw: 0.35, pitch: 0.35, distance: 12, target: Vec3(0, 1, 0)) }
    var lighting: Lighting { Lighting(direction: normalize(Vec3(0.3, 0.8, 0.4)), intensity: 1.2, shadowExtent: 20) }
    var status: String {
        let unlocked = achievements.unlockedIDs.joined(separator: ", ")
        return "coins \(Int(achievements.stat("coins")))/10 · unlocked: \(unlocked.isEmpty ? "none" : unlocked)"
            + " · Steam stored \(backend.storeCount)x, coins \(backend.storedIntStats["coins"] ?? 0)"
            + " · presence \"\(backend.richPresence["status"] ?? "")\" · cloud \(backend.cloud.count) files"
    }

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        rate = max(env["STEAM7C_RATE"].flatMap(Double.init) ?? 2, 0.1)
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(0.5, 0.52, 0.5, 1), checker: true, specular: 0.05),
                                           key: "ground")
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(1, 0.8, 0.2, 1), specular: 0.6, shininess: 48), key: "coin")

        // A throwaway project with the starter achievements table (Collector needs 10 coins here).
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AcroDemo-steam7c-\(UUID().uuidString)", isDirectory: true)
        let project = try Project.create(at: folder.appendingPathComponent("Game"), name: "Steam7C")
        let database = AssetDatabase(project: project)
        var table = AchievementTable.starter
        if let i = table.rows.firstIndex(where: { $0.id == "collector" }) {
            table.rows[i].values["threshold"] = .int(10)
            table.rows[i].values["description"] = .string("Pick up 10 coins.")
        }
        _ = try database.createDataTable(table, at: AchievementTable.defaultPath)

        world.spawn(SceneEnvironment(ambientIntensity: 0.35, fogDensity: 0))
        world.spawn(Transform(rotation: .lookRotation(forward: -Vec3(0.3, 0.8, 0.4))), DirectionalLight(intensity: 1.2, shadowExtent: 20))
        world.spawn(Transform(position: Vec3(0, -0.5, 0), scale: Vec3(40, 1, 40)),
                    MeshRenderer(mesh: .cube, material: MaterialHandle("ground"), castsShadows: false))
        world.spawn(Transform(position: Vec3(0, 2, 12)), Name("Steam7CCamera"),
                    Camera(fovY: 50 * .pi / 180, near: 0.1, far: 200, clearColor: Vec4(0.2, 0.25, 0.35, 1)))
        world.propagateTransforms()

        // Achievements saved through SaveGame, mirrored to the fake Steam Cloud.
        let saves = SaveGames(app: "AcroDemoSteam7C", directory: folder.appendingPathComponent("Saves"))
        achievements = Achievements(definitions: try database.achievementDefinitions())
        achievements.store = SaveGameAchievementStore(saves: saves)
        backend = FakeSteamBackend(appID: 1000, achievements: ["firstSteps", "collector", "secretRoom"], intStats: ["coins"])
        backend.isSteamDeck = env["STEAM7C_DECK"] == "1"
        steam = Steam(backend: backend)
        steam.commitInterval = 2
        steam.connect(saves)
        try achievements.load()
        steam.connect(achievements)
        world.achievements = achievements
        steam.setScenePresence("Scenes/coins.scene")

        layer = world.addGameUI(assets: { [database] in database }, in: ui.root)
        layer.achievementToasts.settings = AchievementSettings(toastSeconds: 3)
        layer.achievementToasts.watch(achievements)
        if let scale = steam.recommendedUIScale {
            var settings = GameSettings()
            settings.uiScale = scale
            layer.applySettings(settings)
        }
        achievements.unlock("firstSteps")
        if let extra = env["STEAM7C_UNLOCK"], !extra.isEmpty { achievements.unlock(extra) }
        world.update(dt: 1.0 / 60)
    }

    private func addCoin() {
        achievements.addStat("coins")
        let n = blocks.count
        let angle = Float(n) * 0.9
        var coin = MeshRenderer(mesh: .cube, material: MaterialHandle("coin"))
        coin.tint = Vec3(1, 0.85, 0.3)
        blocks.append(world.spawn(Transform(position: Vec3(cos(angle) * 3, 0.4 + Float(n) * 0.15, sin(angle) * 3), scale: Vec3(0.5, 0.15, 0.5)), coin))
    }

    func update(engine: Engine, dt: Float, time t: Float) {
        if layer.input == nil { layer.input = engine.input }
        if engine.input.wasPressed(.space) { addCoin() }
        if engine.input.wasPressed(.r) {
            achievements.reset(stats: true)
            for block in blocks { world.despawn(block) }
            blocks = []
        }
        if achievements.stat("coins") < 12 {
            sinceCoin += Double(dt)
            if sinceCoin >= 1 / rate {
                sinceCoin = 0
                addCoin()
            }
        }
        for (i, block) in blocks.enumerated() {
            world.modify(Transform.self, for: block) { $0.rotation = Quat(angle: t * 2 + Float(i), axis: Vec3(0, 1, 0)) }
        }
        achievements.update(dt: Double(dt))
        steam.update(dt: Double(dt))
        world.update(dt: Double(dt))
    }

    func willClose() {
        steam.shutdown()
        try? FileManager.default.removeItem(at: folder)
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        sceneRenderer.renderOffscreen(world: world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws { sceneRenderer.draw(pass) }

    func drawUI(_ list: UIDrawList) { ui.draw(into: list) }
}
