import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Cloth (Roadmap 6A): a flag on its pole and a long banner under a crossbar snapping in the wind,
/// and a character wearing a cape, all simulated by the XPBD cloth solver at the fixed step
/// (`World.addClothSimulation`). The cloths come from `.cloth` files imported like a project's
/// (the flag and banner are their preview prefabs); the cape is the character's `cloth` hook, fitted
/// to its shoulders, skinned to the chest and kept off the body by capsules on its bones.
///
/// Environment: `CLOTH_WIND=<strength>` (default 1; 0 calm, 2 a gale), `CLOTH_CLIP=<clip>` (the
/// character's stock clip, default walk: walking in place). Keys: **W** cycles the wind 0 / 1 / 2.
private struct ClothSceneError: Error {
    var message: String
}

final class ClothScene: DemoScene {
    static let name = "cloth"
    static let summary = "Cloth: XPBD flag, banner and a character's cape in the wind (pins, tethers, body capsules)"

    private let world = World()
    private let sceneRenderer: SceneRenderer
    private let database: AssetDatabase
    private let root: URL
    private let cloth: ClothSystem
    private var cameraEntity = Entity.invalid
    private var environmentEntity = Entity.invalid
    private var orbit: (eye: Vec3, target: Vec3)?
    private var wind: Float
    private static let sky = Vec3(0.6, 0.7, 0.84)

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        SkeletalAnimation.registerComponents()
        wind = env["CLOTH_WIND"].flatMap(Float.init) ?? 1

        // The cloths and the character, imported like a project's.
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ClothScene-\(UUID().uuidString)", isDirectory: true)
        let project = try Project.create(at: root, name: "Cloth")
        database = AssetDatabase(project: project)
        let flagID = try database.createCloth(ClothProfile.preset("flag")!, at: "Cloth/Flag.cloth")
        var banner = ClothProfile.preset("banner")!
        banner.color = Vec3(0.86, 0.68, 0.18)
        let bannerID = try database.createCloth(banner, at: "Cloth/Banner.cloth")
        _ = try database.createCloth(ClothProfile.preset("cape")!, at: "Cloth/Cape.cloth")
        var knight = CharacterBuild()
        knight.cloth = ["cape": "Cloth/Cape.cloth"]
        knight.defaultClip = env["CLOTH_CLIP"] ?? "walk"
        let knightID = try database.createCharacter(knight, at: "Knight.character")
        database.refreshAsync()
        database.waitForAll()
        sceneRenderer.assets = database

        cameraEntity = world.spawn(Transform.looking(from: Vec3(0, 1.6, 6), at: Vec3(0, 1.2, 0)),
                                   Camera(fovY: .pi / 3.4, near: 0.05, far: 200, clearColor: Vec4(Self.sky, 1)))
        var environment = SceneEnvironment(skyColor: Self.sky, groundColor: Vec3(0.3, 0.28, 0.24), ambientIntensity: 0.55,
                                           fogColor: Self.sky, fogDensity: 0.01)
        environment.wind = Wind(direction: Vec3(1, 0, -0.35), strength: wind, gustiness: 0.6)
        environmentEntity = world.spawn(Name("Environment"), environment)
        world.spawn(Transform(rotation: .lookRotation(forward: -normalize(Vec3(0.4, 0.85, 0.6)))),
                    DirectionalLight(color: Vec3(1, 0.96, 0.9), intensity: 2.4, shadowExtent: 6, shadowCenter: Vec3(0, 1, 0)))
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.34, 0.4, 0.27, 1), roughness: 0.95), key: "cloth.ground")
        world.spawn(Transform(position: Vec3(0, -0.5, 0), scale: Vec3(40, 1, 40)), Name("Ground"),
                    MeshRenderer(mesh: .cube, material: MaterialHandle("cloth.ground"), castsShadows: false))

        // The flag on its pole (left), the banner under its crossbar (right).
        let world = self.world, database = self.database
        func place(_ id: AssetID, at position: Vec3, yaw: Float) throws {
            guard let prefab = database.prefab(AssetReference(id)), let placed = world.instantiate(prefab).first else {
                throw ClothSceneError(message: "the cloth preview \(id) didn't import")
            }
            world.add(Transform(position: position, rotation: Quat(angle: yaw, axis: Vec3(0, 1, 0))), to: placed)
        }
        try place(flagID, at: Vec3(-2.6, 0, -1), yaw: 0)
        try place(bannerID, at: Vec3(2.4, 0, -1.4), yaw: -0.3)

        // The knight in its cape, walking in place, its back three quarters to the camera.
        guard let prefab = database.prefab(AssetReference(knightID)), let character = world.instantiate(prefab).first else {
            throw ClothSceneError(message: "Knight.character didn't import")
        }
        world.add(Transform(position: Vec3(0, 0, 0.4), rotation: Quat(angle: .pi * 0.8, axis: Vec3(0, 1, 0))), to: character)

        world.addSceneAnimationSystem(assets: { [database] in database })
        cloth = world.addClothSimulation(assets: { [database] in database })
        world.propagateTransforms()
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var initialView: OrbitView { OrbitView(yaw: 0.25, pitch: 0.12, distance: 6.4, target: Vec3(0, 1.2, -0.4)) }
    var lighting: Lighting { Lighting(fogColor: Self.sky, shadowExtent: 6) }

    var status: String {
        String(format: "wind %g [W], %d cloths, %.2f ms a frame", wind, cloth.simulatedCount, cloth.lastStepSeconds * 1000)
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        orbit = (orbitEye, target)
        return ViewCamera(eye: orbitEye, target: target, near: 0.05)
    }

    func update(input: Input, dt: Float, time: Float) {
        if input.wasPressed(.w) {
            wind = wind >= 2 ? 0 : wind + 1
            world.modify(SceneEnvironment.self, for: environmentEntity) { $0.wind.strength = wind }
        }
        world.update(dt: Double(dt))
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        if let orbit {
            world.add(Transform.looking(from: orbit.eye, at: orbit.target), to: cameraEntity)
            world.propagateTransforms()
        }
        sceneRenderer.renderOffscreen(world: world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws {
        sceneRenderer.draw(pass)
    }
}
