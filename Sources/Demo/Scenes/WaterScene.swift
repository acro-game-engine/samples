import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Water (Roadmap 5A): a sandy basin with a rocky islet under the physically based sky, filled
/// with a lake (`WaterBody` box) or surrounded by an ocean (`DEMO_WATER=ocean|storm|tropical`), a
/// river running down into it, and crates, a raft and barrels floating on the waves (`Buoyancy`).
/// The renderer draws the waves (Gerstner), refraction, depth color, screen-space reflections over
/// the sky, the sun's glint and foam on the shore.
///
/// Environment: `DEMO_WATER=<preset>` (lake, ocean, pond, river, tropical, storm, swamp; default
/// lake), `DEMO_TIME=<hour>` (default 15), `DEMO_RIVER=0` leaves the river out, `DEMO_YAW`,
/// `DEMO_PITCH`, `DEMO_DISTANCE`. Keys: **W** cycles the presets, **[** / **]** an hour back / forward.
final class WaterScene: DemoScene {
    static let name = "water"
    static let summary = "Water: Gerstner waves, refraction, depth color, reflections, shore foam, a river and floating crates (DEMO_WATER)"

    private let world: World
    private let sceneRenderer: SceneRenderer
    private let physics: PhysicsWorld
    private let cameraEntity: Entity
    private let waterEntity: Entity
    private let clockEntity: Entity
    private var presetIndex: Int
    private static let presets = ["lake", "ocean", "tropical", "storm", "pond", "river", "swamp"]
    private static let seaPresets: Set<String> = ["ocean", "tropical", "storm"]

    /// The basin's ground height at (x, z), meters (the terrain's surface).
    static func ground(_ x: Float, _ z: Float) -> Float {
        let r = (x * x + z * z).squareRoot()
        var h = -5 + 10 * powf(min(max((r - 22) / 48, 0), 1), 1.4)
        // A rocky islet off center.
        let ix = x - 14, iz = z + 12
        h += 6.5 * expf(-(ix * ix + iz * iz) / 40)
        // The river's channel from the north-west rim.
        let along = (x + z) * 0.7071, across = (x - z) * 0.7071
        if along < -20 { h = min(h, -0.8 + max(abs(across + 6) - 4, 0) * 0.8 + (-20 - along) * 0.04) }
        // Ripples in the sand.
        h += 0.15 * sinf(x * 0.9 + sinf(z * 0.3) * 2) * sinf(z * 0.7)
        return h
    }

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        let world = World()
        self.world = world
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)

        // The basin: one terrain chunk sampled from `ground`.
        var terrain = Terrain(size: Vec2(200, 200), resolution: 201, heightRange: 24, chunkCells: 200)
        terrain.normalizeData()
        for j in 0..<terrain.resolution {
            for i in 0..<terrain.resolution {
                let p = terrain.position(x: i, z: j)
                let h = (Self.ground(p.x, p.y) + 8) / terrain.heightRange
                terrain.heightData[j * terrain.resolution + i] = UInt16(min(max(h, 0), 1) * 65535)
            }
        }
        try sceneRenderer.registerMesh(terrain.chunkMesh(0, 0), key: "basin")
        try sceneRenderer.registerMesh(.sphere(radius: 0.5, segments: 32, rings: 16), key: "ball")
        let materials: [(String, Material)] = [
            ("sand", Material(baseColor: Vec4(0.62, 0.55, 0.42, 1), roughness: 0.95)),
            ("crate", Material(baseColor: Vec4(0.45, 0.3, 0.17, 1), roughness: 0.8)),
            ("buoy", Material(baseColor: Vec4(0.8, 0.15, 0.08, 1), roughness: 0.5)),
            ("raft", Material(baseColor: Vec4(0.55, 0.42, 0.28, 1), roughness: 0.85)),
            ("stone", Material(baseColor: Vec4(0.42, 0.4, 0.37, 1), roughness: 0.85)),
        ]
        for (key, material) in materials { try sceneRenderer.registerMaterial(material, key: key) }
        _ = world.spawn(Transform(position: Vec3(0, -8, 0)), Name("Basin"), MeshRenderer(mesh: MeshHandle("basin"), material: MaterialHandle("sand")))
        _ = world.spawn(Transform(position: Vec3(-30, 3.2, 26), scale: Vec3(3, 4, 2.5)), Name("Rock"),
                        MeshRenderer(mesh: .cube, material: MaterialHandle("stone")))
        _ = world.spawn(Transform(position: Vec3(6, 0.4, 20), scale: Vec3(0.4, 4, 0.4)), Name("Post"),
                        MeshRenderer(mesh: .cube, material: MaterialHandle("raft")))

        presetIndex = Self.presets.firstIndex { $0 == (env["DEMO_WATER"] ?? "lake").lowercased() } ?? 0
        waterEntity = world.spawn(Transform(position: .zero), Name("Water"), Self.body(Self.presets[presetIndex]))
        if env["DEMO_RIVER"] != "0" {
            // Down the channel from the rim into the lake.
            let points = (0...8).map { i -> Vec3 in
                let along = -95 + Float(i) * 9.5
                let x = (along + 6) * 0.7071 + sinf(Float(i) * 0.8) * 2, z = (along - 6) * 0.7071
                return Vec3(x, max(Self.ground(x, z) + 0.6, 0.0) + (i == 8 ? 0 : 0.05), z)
            }
            _ = world.spawn(Transform(), Name("River"), WaterBody(profile: "preset:river", shape: .river, width: 7, points: points, priority: 1))
        }

        // Things floating: crates, a raft and buoys.
        physics = PhysicsWorld()
        physics.interpolatesPoses = true
        world.addPhysics(physics)
        func floater(_ name: String, _ p: Vec3, _ size: Vec3, _ material: String, density: Float, yaw: Float = 0) {
            _ = world.spawn(Transform(position: p, rotation: Quat(angle: yaw, axis: Vec3(0, 1, 0)), scale: size), Name(name),
                            MeshRenderer(mesh: .cube, material: MaterialHandle(material)),
                            Collider(.box(halfExtents: Vec3(0.5, 0.5, 0.5)), density: density), RigidBody(.dynamic), Buoyancy())
        }
        floater("Crate", Vec3(-4, 0.3, 6), Vec3(1, 1, 1), "crate", density: 450, yaw: 0.4)
        floater("Crate", Vec3(-1.5, 0.3, 9), Vec3(0.8, 0.8, 0.8), "crate", density: 500, yaw: 1.1)
        floater("Crate", Vec3(3, 0.3, 4), Vec3(1.2, 1.2, 1.2), "crate", density: 600, yaw: 2)
        floater("Raft", Vec3(1, 0.1, 12), Vec3(3, 0.35, 2), "raft", density: 550, yaw: -0.3)
        for (i, p) in [Vec3(-8, 0.2, 2), Vec3(8, 0.2, 9), Vec3(-2, 0.2, -2)].enumerated() {
            _ = world.spawn(Transform(position: p, scale: Vec3(0.7, 0.7, 0.7)), Name("Buoy \(i)"),
                            MeshRenderer(mesh: MeshHandle("ball"), material: MaterialHandle("buoy")),
                            Collider(.sphere(radius: 0.5), density: 300), RigidBody(.dynamic), Buoyancy(linearDrag: 1.5))
        }

        let yaw = env["DEMO_YAW"].flatMap(Float.init) ?? 2.9
        let pitch = env["DEMO_PITCH"].flatMap(Float.init) ?? 0.16
        let distance = env["DEMO_DISTANCE"].flatMap(Float.init) ?? 22
        let target = Vec3(0, 0.5, 4)
        let eye = target + Vec3(sinf(yaw) * cosf(pitch), sinf(pitch), cosf(yaw) * cosf(pitch)) * distance
        cameraEntity = world.spawn(Transform.looking(from: eye, at: target), Camera(fovY: .pi / 3, near: 0.1, far: 20000, reversedZ: true))
        _ = world.spawn(Name("Environment"), SceneEnvironment(sky: .atmosphere, skyProfile: "preset:earth"))
        clockEntity = world.spawn(Name("Clock"), TimeOfDay(time: env["DEMO_TIME"].flatMap(Float.init) ?? 15, dayLength: 1440, speed: 0,
                                                            latitude: 40, dayOfYear: 172))
        _ = world.spawn(Name("Sun"), DirectionalLight(intensity: 3, shadowDistance: 120, shadowMaxDistance: 100, contactShadowLength: 0.05))
        _ = world.spawn(Name("Post-processing"), PostProcess(tonemapper: .aces, exposure: -0.4, bloom: true, bloomIntensity: 0.04))
        // Waves on a fixed clock from the start, so screenshots are reproducible.
        world.water.clock = { [weak world] in Float((world?.time.elapsed ?? 0) + 30) }
        world.propagateTransforms()
    }

    static func body(_ preset: String) -> WaterBody {
        seaPresets.contains(preset) ? WaterBody(profile: "preset:" + preset, shape: .ocean)
            : WaterBody(profile: "preset:" + preset, shape: .box, size: Vec2(200, 200))
    }

    var initialView: OrbitView {
        let env = ProcessInfo.processInfo.environment
        return OrbitView(yaw: env["DEMO_YAW"].flatMap(Float.init) ?? 2.9, pitch: env["DEMO_PITCH"].flatMap(Float.init) ?? 0.16,
                         distance: env["DEMO_DISTANCE"].flatMap(Float.init) ?? 22, target: Vec3(0, 0.5, 4))
    }

    var status: String {
        "\(Self.presets[presetIndex]) [W], bodies drawn \(sceneRenderer.waterBodies.count)"
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        world.add(Transform.looking(from: orbitEye, at: target), to: cameraEntity)
        return ViewCamera(eye: orbitEye, target: target)
    }

    func update(input: Input, dt: Float, time: Float) {
        if input.wasPressed(.w) {
            presetIndex = (presetIndex + 1) % Self.presets.count
            world.add(Self.body(Self.presets[presetIndex]), to: waterEntity)
        }
        if var c = world.get(TimeOfDay.self, for: clockEntity) {
            if input.wasPressed(.leftBracket) { c.time = (c.time + 23).truncatingRemainder(dividingBy: 24) }
            if input.wasPressed(.rightBracket) { c.time = (c.time + 1).truncatingRemainder(dividingBy: 24) }
            world.add(c, to: clockEntity)
        }
        world.update(dt: Double(dt))
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        world.propagateTransforms()
        sceneRenderer.renderOffscreen(world: world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws {
        sceneRenderer.draw(pass)
    }
}
