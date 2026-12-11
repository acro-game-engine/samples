import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// The physically based sky (`SkyMode.atmosphere`) with volumetric clouds, time of day and zone
/// tints: a wide plain with spheres and pillars near the camera, pillars at 150 m to 2 km and
/// mountains 3-9 km away (aerial perspective), a `TimeOfDay` driving the sun and moon, and two
/// `SkyVolume` zones 8 km west (the Pale Reaches, `preset:pale`) and east (the Blackglass Waste,
/// `preset:red`).
///
/// Environment: `DEMO_TIME=<hour>` (default 10), `DEMO_TIME_SPEED=<x>` (default 0: a still sky;
/// 1 runs a 24-minute day), `DEMO_SKY=<preset>` (the scene's profile: earth, clear, overcast,
/// stormy, pale, red, golden), `DEMO_ZONE=pale|red` (start inside a zone), `DEMO_PITCH=<radians>`
/// (looking up: negative), `DEMO_YAW=<radians>`, `DEMO_HEIGHT=<m>`. Keys: **[** / **]** an hour back / forward,
/// **T** runs the clock fast while held, **Z** cycles home / pale / red, **C** cycles the sky presets.
final class AtmosphereScene: DemoScene {
    static let name = "atmosphere"
    static let summary = "Physically based sky, volumetric clouds and cloud shadows, time of day, zone sky tints (DEMO_TIME, DEMO_SKY, DEMO_ZONE)"

    private let world = World()
    private let sceneRenderer: SceneRenderer
    private let cameraEntity: Entity
    private let environmentEntity: Entity
    private let clockEntity: Entity
    private var orbit: (eye: Vec3, target: Vec3)?
    private var zone = 0
    private static let zones: [(name: String, x: Float)] = [("home", 0), ("pale", -8000), ("red", 8000)]
    private var presetIndex: Int
    /// `DEMO_HEIGHT`: the eye's height in meters (default 2.5; a few hundred shows cloud shadows sweeping the plain).
    private let height = ProcessInfo.processInfo.environment["DEMO_HEIGHT"].flatMap(Float.init) ?? 2.5

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        try sceneRenderer.registerMesh(.sphere(radius: 0.5, segments: 64, rings: 32), key: "sphere-hi")
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.16, 0.24, 0.09, 1), roughness: 0.95), key: "grass")
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.55, 0.52, 0.48, 1), roughness: 0.8), key: "stone")
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.32, 0.3, 0.3, 1), roughness: 0.9), key: "rock")
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.97, 0.96, 0.94, 1), metallic: 1, roughness: 0.08), key: "chrome")
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.8, 0.8, 0.8, 1), roughness: 0.5), key: "white")
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.75, 0.1, 0.06, 1), roughness: 0.35), key: "red")

        _ = world.spawn(Transform(position: Vec3(0, 0, 0), scale: Vec3(60000, 1, 60000)), Name("Ground"),
                        MeshRenderer(mesh: .plane, material: MaterialHandle("grass"), castsShadows: false))
        for zone in Self.zones {
            let x = zone.x
            for (i, material) in ["chrome", "white", "red"].enumerated() {
                _ = world.spawn(Transform(position: Vec3(x + Float(i - 1) * 2.4, 1, 8), scale: Vec3(repeating: 2)), Name("Sphere \(material)"),
                                MeshRenderer(mesh: MeshHandle("sphere-hi"), material: MaterialHandle(material)))
            }
            // Pillars at growing distances (aerial perspective).
            for (i, distance) in [40, 150, 400, 900, 2000].enumerated() {
                let height = 6 + Float(distance) * 0.03
                _ = world.spawn(Transform(position: Vec3(x + Float(i % 2 == 0 ? -1 : 1) * (8 + Float(distance) * 0.12), height / 2, -Float(distance)),
                                          scale: Vec3(3 + Float(distance) * 0.01, height, 3 + Float(distance) * 0.01)),
                                Name("Pillar \(distance) m"), MeshRenderer(mesh: .cube, material: MaterialHandle("stone")))
            }
            // Mountains.
            for (i, m) in [(-2600, 3500, 1300), (900, 5200, 1700), (4200, 7400, 2200), (-6000, 8800, 2000), (6500, 4200, 900)].enumerated() {
                _ = world.spawn(Transform(position: Vec3(x + Float(m.0), 0, -Float(m.1)), scale: Vec3(Float(m.2) * 2.4, Float(m.2), Float(m.2) * 2.2)),
                                Name("Mountain \(i)"), MeshRenderer(mesh: .cone, material: MaterialHandle("rock"), castsShadows: false))
            }
        }

        cameraEntity = world.spawn(Transform.looking(from: Vec3(0, 2.5, 22), at: Vec3(0, 4, 0)),
                                   Camera(fovY: .pi / 3, near: 0.2, far: 40000, reversedZ: true))
        let presets = SkyPreset.allCases.map(\.rawValue)
        presetIndex = presets.firstIndex(of: env["DEMO_SKY"] ?? "earth") ?? 0
        environmentEntity = world.spawn(Name("Environment"), SceneEnvironment(
            sky: .atmosphere, skyProfile: "preset:" + presets[presetIndex]))
        let hour = env["DEMO_TIME"].flatMap(Float.init) ?? 10
        clockEntity = world.spawn(Name("Clock"), TimeOfDay(time: hour, dayLength: 1440, speed: env["DEMO_TIME_SPEED"].flatMap(Float.init) ?? 0,
                                                            latitude: 40, dayOfYear: 172))
        _ = world.spawn(Name("Sun"), DirectionalLight(intensity: 3, shadowDistance: 300, shadowMaxDistance: 200, contactShadowLength: 0.05))
        _ = world.spawn(Name("Post-processing"), PostProcess(tonemapper: .aces, exposure: -0.6, bloom: true, bloomIntensity: 0.03))
        // Zones: the Pale Reaches west, the Blackglass Waste east.
        _ = world.spawn(Name("Pale Reaches"), Transform(position: Vec3(-8000, 0, 0)),
                        SkyVolume(profile: "preset:pale", size: Vec3(6000, 4000, 30000), blendDistance: 1500))
        _ = world.spawn(Name("Blackglass Waste"), Transform(position: Vec3(8000, 0, 0)),
                        SkyVolume(profile: "preset:red", size: Vec3(6000, 4000, 30000), blendDistance: 1500))
        zone = Self.zones.firstIndex { $0.name == env["DEMO_ZONE"] } ?? 0
        world.addTimeOfDaySystem()
        world.propagateTransforms()
    }

    var initialView: OrbitView {
        let env = ProcessInfo.processInfo.environment
        return OrbitView(yaw: env["DEMO_YAW"].flatMap(Float.init) ?? 0, pitch: env["DEMO_PITCH"].flatMap(Float.init) ?? -0.08,
                         distance: 10, target: Vec3(0, 3, 0))
    }

    private var clock: TimeOfDay {
        get { world.get(TimeOfDay.self, for: clockEntity) ?? TimeOfDay() }
        set { world.add(newValue, to: clockEntity) }
    }

    var status: String {
        let c = clock
        let state = sceneRenderer.skyState
        // No %@: Strings aren't CVarArg without Foundation (WebAssembly builds).
        return String(format: "%02d:%02d [ / ] T, zone ", Int(c.time), Int(c.time.truncatingRemainder(dividingBy: 1) * 60))
            + "\(Self.zones[zone].name) [Z], sky \(SkyPreset.allCases[presetIndex].rawValue) [C], "
            + String(format: "sun %.1f°", c.sunElevation) + (state?.lightIsMoon == true ? ", moonlight" : "")
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        // Stand on the plain and look where the orbit controls point.
        let eye = Vec3(Self.zones[zone].x, height, 22)
        let look = eye + (target - orbitEye)
        orbit = (eye, look)
        return ViewCamera(eye: eye, target: look)
    }

    func update(input: Input, dt: Float, time: Float) {
        var c = clock
        if input.wasPressed(.leftBracket) { c.time = (c.time + 23).truncatingRemainder(dividingBy: 24) }
        if input.wasPressed(.rightBracket) { c.time = (c.time + 1).truncatingRemainder(dividingBy: 24) }
        if input.isDown(.t) { c = c.advanced(by: dt * 40) }
        clock = c
        if input.wasPressed(.z) { zone = (zone + 1) % Self.zones.count }
        if input.wasPressed(.c) {
            presetIndex = (presetIndex + 1) % SkyPreset.allCases.count
            world.modify(SceneEnvironment.self, for: environmentEntity) { $0.skyProfile = "preset:" + SkyPreset.allCases[presetIndex].rawValue }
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
