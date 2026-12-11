import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// The minimap and world map (ACRO_NEEDS 30) under the MMO HUD: two zone maps baked at startup
/// (`MapBaker`, the stylized look) from generated terrains with roads, a river, a lake, a village
/// and a flight route, drawn from their tile textures on the GPU. The player stands in the
/// village of the Vale with its party, quest givers ("!"), a turn-in ("?"), quest areas, a
/// vendor, a flight master and herb nodes around; it has explored part of the Vale (fog of war).
///
/// `WORLDMAP_OPEN=1` opens the world map window (M), `=continent` on the continent view;
/// `WORLDMAP_ROTATE=1` makes the minimap rotate with the player; `WORLDMAP_LIVE=1` registers no
/// zone, so the minimap shows the live top-down view instead; `WORLDMAP_HIDE=1` hides the
/// minimap (to compare GPU times). Prints the map's CPU cost per frame every second; run with
/// ENGINE_SCREENSHOT for the per-pass GPU times.
final class WorldMapScene: DemoScene {
    static let name = "worldmap"
    static let summary = "Minimap and world map: baked zone tiles on the GPU, markers by quest state, fog of war, flight routes"

    private let showcase: MMOHUDShowcase
    private let sceneRenderer: SceneRenderer
    private let ui = UIContext.gameUI()
    private let hud: GameplayHUD
    private let layer: GameUILayer
    private var tileTextures: [String: GPUTexture] = [:]
    private var zones: [String: MapZone] = [:]
    private var frames = 0
    private var mapSeconds = 0.0
    private var paintSeconds = 0.0
    private var hudSeconds = 0.0
    private let terrain: Terrain
    private var time: Float = 0

    var uiContext: UIContext? { ui }
    var initialView: OrbitView { OrbitView(yaw: 0, pitch: 0.4, distance: 14, target: Vec3(0, 1.5, 9)) }
    var lighting: Lighting { Lighting(direction: normalize(Vec3(0.4, 0.8, -0.45)), intensity: 1.25, fogColor: Vec3(0.55, 0.64, 0.74), fogDensity: 0.006,
                                      shadowExtent: 60) }
    var status: String { "\(hud.map.stats.markers) map markers" }

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        showcase = MMOHUDShowcase(mobs: 20)
        let world = showcase.world
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(0.45, 0.55, 0.34, 1), specular: 0.04), key: "ground")
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(1, 1, 1, 1), specular: 0.25, shininess: 24), key: "unit")
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(0.72, 0.6, 0.48, 1), specular: 0.1), key: "house")
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(0.25, 0.45, 0.62, 1), specular: 0.6, shininess: 60), key: "water")

        // The Vale: gentle hills around the village at the origin.
        var vale = Terrain.generated(size: Vec2(256, 256), resolution: 129, seed: 11, hilliness: 0.55)
        vale.heightRange = 22
        terrain = vale
        let base = vale.heightAt(x: 0, z: 0)
        let origin = Vec3(0, -base, 0)  // the village sits at y = 0
        func ground(_ x: Float, _ z: Float) -> Float { vale.heightAt(x: x, z: z) - base }
        let mesh = try sceneRenderer.registerMesh(vale.fullMesh(), key: "vale")
        _ = world.spawn(Transform(position: origin), MeshRenderer(mesh: mesh, material: MaterialHandle("ground"), castsShadows: false))
        let waterLevel: Float = -3.5
        _ = world.spawn(Transform(position: Vec3(0, waterLevel - 0.5, 0), scale: Vec3(256, 1, 256)),
                        MeshRenderer(mesh: .cube, material: MaterialHandle("water"), castsShadows: false))
        // Village houses.
        let houses: [(Float, Float, Float, Float, Float)] = [(-14, 6, 7, 5, 6), (-15, -9, 6, 6, 5), (14, -10, 8, 6, 7), (16, 8, 6, 5, 6), (-4, -18, 10, 7, 6)]
        var footprints: [MapBakeSource.Footprint] = []
        for (x, z, w, d, h) in houses {
            let y = ground(x, z)
            _ = world.spawn(Transform(position: Vec3(x, y + h / 2, z), scale: Vec3(w, h, d)), Name("House"),
                            MeshRenderer(mesh: .cube, material: MaterialHandle("house")))
            footprints.append(.init(bounds: MapBounds(minX: x - w / 2, minZ: z - d / 2, maxX: x + w / 2, maxZ: z + d / 2), top: y + h))
        }
        // Units stand on the ground.
        for entity in [showcase.player, showcase.ogre] + showcase.party + showcase.mobs {
            world.modify(Transform.self, for: entity) { $0.position.y = ground($0.position.x, $0.position.z) + $0.scale.y * 0.5 }
        }
        world.modify(Transform.self, for: showcase.camera) { $0.position.y += ground(0, -12) }
        // Spread the party out a little (the map shows them) and send one far away (on the rim).
        for (k, member) in showcase.party.dropFirst().enumerated() {
            let p = [Vec3(9, 0, -14), Vec3(-12, 0, 18), Vec3(4, 0, 24), Vec3(-150, 0, -90)][k]
            world.modify(Transform.self, for: member) { $0.position = Vec3(p.x, ground(p.x, p.z) + 0.5, p.z) }
        }
        // NPCs and nodes.
        func npc(_ name: String, _ x: Float, _ z: Float, _ extra: (Entity) -> Void = { _ in }) {
            let e = world.spawn(Transform(position: Vec3(x, ground(x, z) + 0.5, z)), Name(name),
                                MeshRenderer(mesh: .cube, material: MaterialHandle("unit"), tint: Vec3(0.9, 0.8, 0.4)))
            extra(e)
        }
        npc("Quartermaster Hale", -8, 4)
        npc("Old Brann", 12, -4)
        npc("Blacksmith", 6, 12) { world.add(Vendor(file: "Vendors/Blacksmith.vendor"), to: $0) }
        npc("Gryphon Master", -22, -2) { world.add(Tags("flightMaster"), to: $0) }
        for (k, p) in [Vec2(34, -30), Vec2(-40, 22), Vec2(48, 40), Vec2(-30, -45)].enumerated() {
            npc(k % 2 == 0 ? "Peacebloom" : "Copper Vein", p.x, p.y) { world.add(Tags(k % 2 == 0 ? "herb" : "ore"), to: $0) }
        }
        npc("Old Mine", 70, 55)
        npc("Waystone", 0, -60) { world.add(MapIcon(kind: "poi", label: "Waystone", track: true), to: $0) }
        world.quests.register([
            QuestDefinition(id: "supplies", title: "Supplies for Elmsbrook", giver: "Quartermaster Hale",
                            objectives: [QuestObjective(type: .collect, item: "linenCloth", count: 20)]),
            QuestDefinition(id: "lostShipment", title: "The Lost Shipment", turnIn: "Old Brann",
                            objectives: [QuestObjective(type: .event, text: "Shipment found", event: "shipment")]),
            QuestDefinition(id: "clearMine", title: "Clear the Old Mine", turnIn: "Old Brann",
                            objectives: [QuestObjective(type: .reach, text: "Old Mine scouted", area: "Old Mine", radius: 18)]),
        ])
        world.propagateTransforms()

        // Bake the two zones (the stylized look) from the terrains and the roads.
        let started = Date()
        let road = MapBakeSource.Stroke(points: [Vec2(-128, 30), Vec2(-60, 20), Vec2(-20, 2), Vec2(0, 0), Vec2(30, -15), Vec2(80, -60), Vec2(128, -70)],
                                        width: 5, kind: .road)
        let lane = MapBakeSource.Stroke(points: [Vec2(0, 0), Vec2(10, 30), Vec2(40, 50), Vec2(70, 55)], width: 3, kind: .road)
        let river = MapBakeSource.Stroke(points: [Vec2(-128, -110), Vec2(-80, -70), Vec2(-50, -60), Vec2(-20, -80), Vec2(20, -100), Vec2(60, -128)],
                                         width: 7, kind: .river)
        var valeSource = MapBakeSource(terrains: [.init(terrain: vale, origin: origin)], strokes: [road, lane, river], footprints: footprints,
                                       waterLevel: waterLevel)
        valeSource.labels = [MapLabel(text: "Elmsbrook", position: Vec2(0, -26), size: 18), MapLabel(text: "Old Mine", position: Vec2(70, 66)),
                             MapLabel(text: "Mirror Creek", position: Vec2(-60, -80))]
        valeSource.routes = [MapRoute(name: "Elmsbrook to Westwatch", points: [Vec2(-22, -2), Vec2(-90, 10), Vec2(-200, 40), Vec2(-300, 20)])]
        let valeBounds = MapBounds(minX: -128, minZ: -128, maxX: 128, maxZ: 128)
        let valeZone = MapBaker.bake(valeSource, bounds: valeBounds, tileSize: 256, zooms: 3, name: "Elmsbrook Vale", continent: "Eastlands")
        var west = Terrain.generated(size: Vec2(256, 256), resolution: 97, seed: 29, hilliness: 0.8)
        west.heightRange = 40
        var westSource = MapBakeSource(terrains: [.init(terrain: west, origin: Vec3(-256, origin.y - 4, 0))],
                                       strokes: [MapBakeSource.Stroke(points: [Vec2(-128, 30), Vec2(-200, 40), Vec2(-300, 20), Vec2(-384, 60)], width: 5)],
                                       waterLevel: waterLevel)
        westSource.labels = [MapLabel(text: "Westwatch", position: Vec2(-300, 6), size: 18)]
        let westZone = MapBaker.bake(westSource, bounds: MapBounds(minX: -384, minZ: -128, maxX: -128, maxZ: 128), tileSize: 256, zooms: 2,
                                     name: "Westfold", continent: "Eastlands")
        print(String(format: "WorldMap: baked 2 zones (%d tiles) in %.1f s", valeZone.tiles.count + westZone.tiles.count, Date().timeIntervalSince(started)))
        if let path = env["WORLDMAP_SAVE"] {
            try? valeZone.image(MapTileKey(zoom: 0, x: 0, y: 0))?.writePNG(to: URL(fileURLWithPath: path + "-vale-z0.png"))
            try? MapBaker.renderStylized(valeSource, bounds: valeBounds, side: 1024).writePNG(to: URL(fileURLWithPath: path + "-vale-full.png"))
        }
        if env["WORLDMAP_LIVE"] != "1" {
            zones = ["demo:vale": valeZone, "demo:west": westZone]
            world.maps.register(valeZone.info(asset: "demo:vale"))
            world.maps.register(westZone.info(asset: "demo:west"))
        }

        // The HUD with the minimap, and the world map window.
        layer = world.addGameUI(assets: { nil }, in: ui.root)
        layer.automaticGameplayHUD = false
        var build = UIBuild.mmoHud
        if let k = build.widgets.firstIndex(where: { $0.type == .minimap }) {
            if env["WORLDMAP_ROTATE"] == "1" { build.widgets[k].variant = "rotating" }
            if env["WORLDMAP_HIDE"] == "1" { build.widgets[k].hidden = true }
        }
        layer.show(build)
        hud = GameplayHUD(world: world)
        hud.camera = showcase.camera
        layer.gameplayHUD = hud
        let device = renderer.device
        layer.images = { [unowned self] path in
            if path.hasPrefix(UIBuildView.registeredTexturePrefix) {
                return sceneRenderer.registeredTexture(String(path.dropFirst(UIBuildView.registeredTexturePrefix.count)))
            }
            if let texture = tileTextures[path] { return texture }
            let parts = path.split(separator: "#")
            guard parts.count == 2, let zone = zones[String(parts[0])] else { return nil }
            let name = parts[1].dropFirst("tile_".count).split(separator: "_").compactMap { Int($0) }
            guard name.count == 3, let image = zone.image(MapTileKey(zoom: name[0], x: name[1], y: name[2])),
                  let texture = try? device.makeTexture(image: image, srgb: true) else { return nil }
            tileTextures[path] = texture
            return texture
        }
        showcase.engage()
        for id in ["lostShipment", "clearMine"] { _ = world.acceptQuest(id, by: showcase.player) }
        world.questEvent("shipment", by: showcase.player)
        // Explored: the village, the road east and the lane to the mine; a bit of Westfold.
        world.maps.revealRadius = 34
        for p in [Vec2(0, 0), Vec2(-20, 2), Vec2(-60, 20), Vec2(30, -15), Vec2(60, -40), Vec2(10, 30), Vec2(40, 50), Vec2(70, 55), Vec2(-110, 25),
                  Vec2(-150, 35), Vec2(-200, 40)] {
            world.revealMap(for: showcase.player, at: p, radius: 34)
        }
        world.add(MapDiscovery(zones: world.get(MapDiscovery.self, for: showcase.player)?.zones ?? [:]), to: showcase.player)
        world.modify(Transform.self, for: showcase.player) { $0.rotation = Quat(angle: 0.6, axis: Vec3(0, 1, 0)) }
        if let open = env["WORLDMAP_OPEN"], open != "0" {
            if open == "continent" { hud.map.worldMapView = "continent" }
            hud.openWindow("map")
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
        world.update(dt: Double(dt))
        mapSeconds += hud.map.stats.seconds
        hudSeconds += hud.lastUpdateSeconds
        paintSeconds += ui.stats.paintTime
        frames += 1
        if frames % 60 == 0 {
            let n = Double(frames)
            print(String(format: "WorldMap: %d markers, map values %.3f ms, whole HUD update %.3f ms, UI paint %.3f ms per frame (%d live renders)",
                         hud.map.stats.markers, mapSeconds / n * 1000, hudSeconds / n * 1000, paintSeconds / n * 1000, hud.map.stats.liveRenders))
            frames = 0
            mapSeconds = 0
            hudSeconds = 0
            paintSeconds = 0
        }
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        layer.renderMapView(renderer: sceneRenderer, frame: frame)
        sceneRenderer.renderOffscreen(world: showcase.world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws { sceneRenderer.draw(pass) }

    func drawUI(_ list: UIDrawList) { ui.draw(into: list) }
}
