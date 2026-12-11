import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// The MMO HUD kit (ACRO_NEEDS 27): the built-in `mmoHud` layout and its bags window on the game
/// UI layer, filled by a `GameplayHUD` from `MMOHUDShowcase`'s fight: the player (top left) in a
/// party of five, one dead and one low, the ogre it targets (casting Ground Slam, with the
/// player's debuffs on it) and its target, the player's buffs and debuffs, Frost Bolt casting
/// over the action bars (Fire Blast on cooldown, the rest under the global cooldown), floating
/// combat text, nameplates over every unit and the bags with the axe's tooltip compared to the
/// equipped sword.
///
/// `MMOHUD_UNITS=200` puts 200 mobs in the field (nameplates; default 50) and prints the HUD's
/// CPU time per frame (the gameplay HUD's update with the nameplate pass, and the UI's layout
/// and paint) every second; run with ENGINE_SCREENSHOT for the per-pass GPU times.
/// `MMOHUD_SCALE=1.25` sets the UI scale. `MMOHUD_KEYBINDS=1` opens the keybind screen over it
/// (ACRO_NEEDS 29; `=listen` waits for a key for Jump, `=gamepad` shows the gamepad tab,
/// `=conflict` binds B to Jump too so the warnings show); `MMOHUD_SETTINGS=1` opens the settings screen.
final class MMOHUDScene: DemoScene {
    static let name = "mmohud"
    static let summary = "MMO HUD kit: unit frames, party, cast bars, auras, action bars with cooldown sweeps, nameplates, bags and tooltips"

    private let showcase: MMOHUDShowcase
    private let sceneRenderer: SceneRenderer
    private let ui = UIContext.gameUI()
    private let hud: GameplayHUD
    private var time: Float = 0
    private var stage = 0
    private var frames = 0
    private var hudSeconds = 0.0
    private var paintSeconds = 0.0
    private var layoutSeconds = 0.0

    var uiContext: UIContext? { ui }
    var initialView: OrbitView { OrbitView(yaw: 0, pitch: 0.4, distance: 14, target: Vec3(0, 1.5, 9)) }
    var lighting: Lighting { Lighting(direction: normalize(Vec3(0.4, 0.8, -0.45)), intensity: 1.25, fogColor: Vec3(0.46, 0.56, 0.68), fogDensity: 0.012,
                                      shadowExtent: 40) }
    var status: String { "\(hud.nameplateStats.shown) nameplates" }

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        let units = env["MMOHUD_UNITS"].flatMap(Int.init) ?? 50
        showcase = MMOHUDShowcase(mobs: units)
        let world = showcase.world
        world.abilities.register(AbilityDefinition(name: "Smash", gcdCategory: "none", range: 60, effects: [.damage(64)]), as: "smash")
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(0.42, 0.5, 0.36, 1), checker: true, specular: 0.05),
                                           key: "ground")
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(1, 1, 1, 1), specular: 0.25, shininess: 24), key: "unit")
        _ = world.spawn(SceneEnvironment(fogColor: Vec3(0.46, 0.56, 0.68), fogDensity: 0.012))
        _ = world.spawn(Transform(rotation: .lookRotation(forward: -Vec3(0.4, 0.8, -0.45))), DirectionalLight(intensity: 1.25, shadowExtent: 40))
        _ = world.spawn(Transform(position: Vec3(0, -0.5, 30), scale: Vec3(140, 1, 140)),
                        MeshRenderer(mesh: .cube, material: MaterialHandle("ground"), castsShadows: false))
        // Units stand on the ground (the cube's center is half its height up).
        for entity in [showcase.player, showcase.ogre] + showcase.party + showcase.mobs {
            world.modify(Transform.self, for: entity) { $0.position.y = $0.scale.y * 0.5 }
        }
        world.propagateTransforms()

        let layer = world.addGameUI(assets: { nil }, in: ui.root)
        layer.automaticGameplayHUD = false
        layer.show(UIBuild.mmoHud)
        hud = GameplayHUD(world: world)
        hud.camera = showcase.camera
        hud.maxNameplates = max(units + 10, 60)
        hud.nameplateRange = 120
        if let scale = env["MMOHUD_SCALE"].flatMap(Float.init) { hud.uiScale = scale }
        layer.gameplayHUD = hud
        showcase.engage()
        hud.openWindow("bags")
        // The axe's tooltip (compared to the equipped sword) stays open for the screenshot.
        let axe = world.get(Inventory.self, for: showcase.player)?.containers.first?.slots.firstIndex { $0?.item == "greatAxe" } ?? 0
        if env["MMOHUD_CHAT"] == "1" {
            hud.closeWindow("bags")
            setUpChat()
        } else if env["MMOHUD_TOOLTIP"] != "0", env["MMOHUD_KEYBINDS"] == nil, env["MMOHUD_SETTINGS"] == nil {
            hud.openWindow("bags")?.pinnedTooltip = ("bagGrid", axe)
        }
        if env["MMOHUD_SETTINGS"] == "1" { layer.showSettings() }
        if let mode = env["MMOHUD_KEYBINDS"], mode != "0" {
            if mode == "conflict" { layer.keybinds.assign(.key(.b), to: KeybindRef("jump", .secondary), resolution: .keepBoth) }
            let screen = layer.showKeybinds()
            if mode == "gamepad" { screen.view.onEvent?(UIBuildEvent(name: "keybinds.gamepad", widget: "keybindsTabGamepad")) }
            if mode == "listen" { screen.listen("jump", column: 1) }
        }
    }

    // MARK: Chat (ACRO_NEEDS 28)

    private var chatFrames = -1

    /// `MMOHUD_CHAT=1`: the world's own social hub with the party logged in and a few channels of
    /// chat (an item link, a quest link, a whisper, a roll, CJK, emoji and Hebrew); then the edit
    /// box opens with a linked axe and an IME composition in progress, and the axe link's tooltip
    /// in the chat is pinned. (`MMOHUD_CHAT_LOG=1` opens the colored combat log window too.)
    private func setUpChat() {
        let world = showcase.world
        _ = world.social.startLocalHub()
        for entity in showcase.party { _ = world.social.login(entity) }
        _ = world.social.perform(.groupInvite, as: "doug", target: "Ilsa")
        _ = world.social.perform(.groupAccept, as: "ilsa")
        _ = world.social.perform(.groupInvite, as: "doug", target: "Brann")
        _ = world.social.perform(.groupAccept, as: "brann")
        let axe = world.items.definition("greatAxe").map { ChatLink.item($0) } ?? ChatLink.item(id: "greatAxe", name: "Great Axe of the Ogre")
        world.social.chat(.say, "Pull the ogre to the bridge, I'll hold it there.", from: "brann")
        world.social.chat(.party, "Mana at 40%, drinking after this pull. こんにちは! 😀", from: "ilsa")
        world.social.chat(.trade, "WTS \(axe.text), 5g or best offer", from: "mara", links: [axe])
        world.social.chat(.whisper, "Can you help with [Wolf Cull]? שלום", from: "tobin", to: "Doug", links: [.quest(id: "wolfCull", title: "Wolf Cull")])
        world.social.chat(.yell, "Ogre incoming!", from: "brann")
        world.social.chat(.say, "Use [Frost Nova] when it gets close.", from: "ilsa", links: [.ability(key: "frostNova", name: "Frost Nova")])
        world.social.roll(as: "doug", low: 1, high: 100)
        world.social.chat(.whisper, "on my way", from: "doug", to: "Tobin")
        chatFrames = 0
        if ProcessInfo.processInfo.environment["MMOHUD_CHAT_LOG"] == "1" { hud.openWindow("combatLog") }
    }

    private func updateChat(engine: Engine) {
        guard chatFrames >= 0 else { return }
        chatFrames += 1
        if chatFrames == 3 {
            hud.openChat(text: "WTS ")
            if let axe = showcase.world.items.definition("greatAxe"),
               let instance = showcase.world.get(Inventory.self, for: showcase.player)?.allItems.first(where: { $0.item.item == "greatAxe" })?.item {
                hud.insertChatLink(.item(id: axe.id, name: axe.name, quality: axe.quality.rawValue, instance: instance.id))
            }
            if let view = (showcase.world.gameUI?.views.first) {
                // The axe link in Mara's trade line: the first link with a tooltip.
                view.pinnedTooltip = ("chat", 0)
            }
        }
        // An IME composition in progress (marked text, as macOS's Japanese input shows it).
        if chatFrames >= 4, engine.input.isTextInputActive, engine.input.composition == nil {
            engine.input.setComposition("にほんご", selectedUTF16: 0..<4)
        }
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        let m = showcase.world.worldMatrix(of: showcase.camera)
        let eye = Vec3(m.c3.x, m.c3.y, m.c3.z)
        return ViewCamera(eye: eye, target: eye - Vec3(m.c2.x, m.c2.y, m.c2.z))
    }

    func update(engine: Engine, dt: Float, time t: Float) {
        time += dt
        let world = showcase.world
        // A scripted fight: the ogre starts Ground Slam, Frost Bolt starts after Fire Blast's
        // global cooldown, the ogre and Brann trade blows; then it loops.
        if stage == 0, time > 1.0 {
            stage = 1
            _ = world.cast("groundSlam", by: showcase.ogre, target: showcase.player)
        }
        if stage == 1, time > 1.55 {
            stage = 2
            showcase.castFrostBolt()
        }
        if stage == 2, time > 1.9 {
            stage = 3
            _ = world.cast("smash", by: showcase.mobs[0], target: showcase.player)
        }
        if stage == 3, time > 2.2 {
            stage = 4
            _ = world.cast("smash", by: showcase.mobs[1], target: showcase.player)
        }
        if stage == 4, time > 6 {
            stage = 0
            time = 0
            world.modify(Health.self, for: showcase.ogre) { $0.current = 3100 }
            world.modify(Health.self, for: showcase.player) { $0.current = 812 }
        }
        world.update(dt: Double(dt))
        updateChat(engine: engine)
        hudSeconds += hud.lastUpdateSeconds
        paintSeconds += ui.stats.paintTime
        layoutSeconds += ui.stats.layoutTime
        frames += 1
        if frames % 60 == 0 {
            let n = Double(frames)
            print(String(format: "MMOHUD %d units: %d nameplates (%d considered), HUD update %.3f ms, UI layout %.3f ms, UI paint %.3f ms per frame",
                         showcase.mobs.count, hud.nameplateStats.shown, hud.nameplateStats.candidates, hudSeconds / n * 1000,
                         layoutSeconds / n * 1000, paintSeconds / n * 1000))
            frames = 0
            hudSeconds = 0
            paintSeconds = 0
            layoutSeconds = 0
        }
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        sceneRenderer.renderOffscreen(world: showcase.world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws { sceneRenderer.draw(pass) }

    /// `MMOHUD_UI=0` draws no UI (the GPU time with and without it is what the HUD costs).
    private let drawsUI = ProcessInfo.processInfo.environment["MMOHUD_UI"] != "0"

    func drawUI(_ list: UIDrawList) { if drawsUI { ui.draw(into: list) } }
}
