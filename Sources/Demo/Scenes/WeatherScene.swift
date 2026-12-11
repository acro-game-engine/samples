import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Weather (ACRO_NEEDS item 25): a yard of rough asphalt, stone and painted props under the
/// physically based sky, with a roofed shelter (whose floor stays dry and snow-free), a wall,
/// pillars, spheres and a low step. A global `WeatherVolume` gives the scene a `.weather` preset;
/// the renderer adds precipitation (culled under the roof by the occlusion map), splashes, wet
/// and puddled or snowed surfaces, fog, wind, darker clouds, lightning and blowing dust or ash.
///
/// Environment: `DEMO_WEATHER=<preset>` (rain, storm, snow, sandstorm, ashfall, fog, clear or a
/// zone: greyhollow, frostquill, paleReaches, saltpanFlats, blackglassWaste, temperate; `off` for no
/// weather; default rain), `DEMO_TIME=<hour>` (default 14), `DEMO_FLASH=1` freezes the weather clock at the peak
/// of a lightning flash with a bolt (storms), `DEMO_YAW`, `DEMO_PITCH`, `DEMO_DISTANCE`.
/// Keys: **W** cycles the presets, **[** / **]** an hour back / forward.
final class WeatherScene: DemoScene {
    static let name = "weather"
    static let summary = "Weather: rain with splashes and puddles, storms with lightning, snow cover, sandstorms, ash, fog (DEMO_WEATHER, DEMO_FLASH)"

    private let world: World
    private let sceneRenderer: SceneRenderer
    private let cameraEntity: Entity
    private let volumeEntity: Entity
    private let clockEntity: Entity
    private var presetIndex: Int
    private static let presets = ["rain", "storm", "snow", "sandstorm", "ashfall", "fog", "clear", "greyhollow", "frostquill",
                                  "paleReaches", "saltpanFlats", "blackglassWaste", "temperate"]
    /// A fixed start for the weather clock, so screenshots are reproducible.
    private static let epoch: Double = 1_800_000_000

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        let world = World()
        self.world = world
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        try sceneRenderer.registerMesh(.sphere(radius: 0.5, segments: 48, rings: 24), key: "sphere-hi")
        let materials: [(String, Material)] = [
            ("asphalt", Material(baseColor: Vec4(0.16, 0.16, 0.17, 1), roughness: 0.9)),
            ("stone", Material(baseColor: Vec4(0.5, 0.47, 0.43, 1), roughness: 0.8)),
            ("roof", Material(baseColor: Vec4(0.35, 0.16, 0.12, 1), roughness: 0.7)),
            ("wood", Material(baseColor: Vec4(0.4, 0.27, 0.16, 1), roughness: 0.75)),
            ("chrome", Material(baseColor: Vec4(0.95, 0.95, 0.95, 1), metallic: 1, roughness: 0.15)),
            ("paint", Material(baseColor: Vec4(0.12, 0.3, 0.6, 1), roughness: 0.45)),
            ("red", Material(baseColor: Vec4(0.7, 0.12, 0.08, 1), roughness: 0.6)),
            ("grass", Material(baseColor: Vec4(0.16, 0.24, 0.09, 1), roughness: 0.95)),
        ]
        for (key, material) in materials { try sceneRenderer.registerMaterial(material, key: key) }

        func box(_ name: String, _ center: Vec3, _ size: Vec3, _ material: String, shadows: Bool = true) {
            _ = world.spawn(Transform(position: center, scale: size), Name(name),
                            MeshRenderer(mesh: .cube, material: MaterialHandle(material), castsShadows: shadows))
        }
        _ = world.spawn(Transform(scale: Vec3(4000, 1, 4000)), Name("Ground"),
                        MeshRenderer(mesh: .plane, material: MaterialHandle("grass"), castsShadows: false))
        box("Yard", Vec3(0, 0.02, 0), Vec3(28, 0.04, 22), "asphalt", shadows: false)
        // The shelter: a roof on four posts over a patch of the yard, a crate under it.
        box("Roof", Vec3(-3, 3.1, -1), Vec3(6, 0.2, 4.5), "roof")
        for (x, z) in [(-5.7, -3.0), (-0.3, -3.0), (-5.7, 1.0), (-0.3, 1.0)] {
            box("Post", Vec3(Float(x), 1.5, Float(z)), Vec3(0.2, 3, 0.2), "wood")
        }
        box("Crate", Vec3(-3.6, 0.45, -1.4), Vec3(0.9, 0.9, 0.9), "wood")
        box("Wall", Vec3(4, 1.25, -5), Vec3(8, 2.5, 0.4), "stone")
        box("Step", Vec3(4, 0.15, -3.5), Vec3(6, 0.3, 1.4), "stone")
        box("Bench", Vec3(5, 0.45, 2), Vec3(2.4, 0.12, 0.6), "paint")
        box("Pillar", Vec3(-9, 2, -6), Vec3(1.2, 4, 1.2), "stone")
        box("Pillar", Vec3(10, 2.5, -9), Vec3(1.2, 5, 1.2), "stone")
        for (i, material) in ["chrome", "paint", "red"].enumerated() {
            _ = world.spawn(Transform(position: Vec3(Float(i) * 1.4 + 1.5, 0.5, 3.5)), Name("Sphere \(material)"),
                            MeshRenderer(mesh: MeshHandle("sphere-hi"), material: MaterialHandle(material)))
        }

        let yaw = env["DEMO_YAW"].flatMap(Float.init) ?? 0.35
        let pitch = env["DEMO_PITCH"].flatMap(Float.init) ?? 0.18
        let distance = env["DEMO_DISTANCE"].flatMap(Float.init) ?? 12
        let target = Vec3(-1, 1.2, -1)
        let eye = target + Vec3(sinf(yaw) * cosf(pitch), sinf(pitch), cosf(yaw) * cosf(pitch)) * distance
        cameraEntity = world.spawn(Transform.looking(from: eye, at: target), Camera(fovY: .pi / 3, near: 0.1, far: 20000, reversedZ: true))
        _ = world.spawn(Name("Environment"), SceneEnvironment(sky: .atmosphere, skyProfile: "preset:earth"))
        clockEntity = world.spawn(Name("Clock"), TimeOfDay(time: env["DEMO_TIME"].flatMap(Float.init) ?? 14, dayLength: 1440, speed: 0,
                                                            latitude: 40, dayOfYear: 172))
        _ = world.spawn(Name("Sun"), DirectionalLight(intensity: 3, shadowDistance: 80, shadowMaxDistance: 60, contactShadowLength: 0.05))
        _ = world.spawn(Name("Post-processing"), PostProcess(tonemapper: .aces, exposure: -0.4, bloom: true, bloomIntensity: 0.04))
        presetIndex = Self.presets.firstIndex { $0.lowercased() == (env["DEMO_WEATHER"] ?? "rain").lowercased() } ?? 0
        // DEMO_WEATHER=off: the same yard without weather (the baseline for GPU timings).
        volumeEntity = env["DEMO_WEATHER"] == "off" ? world.spawn(Name("Weather"))
            : world.spawn(Name("Weather"), WeatherVolume(profile: "preset:" + Self.presets[presetIndex], zone: "demo", isGlobal: true))

        let weather = world.weather
        var clock = Self.epoch
        if env["DEMO_FLASH"] == "1" {
            // The first flash with a bolt after the epoch, frozen near its first stroke's peak.
            let c = weather.conditions(at: eye, time: Self.epoch)
            var t = Self.epoch
            search: while t < Self.epoch + 3600 {
                for flash in weather.flashes(conditions: c, around: t) where flash.bolt && flash.distance < 2500
                    && -(flash.direction.x * sinf(yaw) + flash.direction.y * cosf(yaw)) > 0.85 {
                    clock = flash.time + 0.015
                    break search
                }
                t += 1
            }
        }
        let frozen = env["DEMO_FLASH"] == "1"
        let start = clock
        weather.clock = { [weak world] in frozen ? start : start + (world?.time.elapsed ?? 0) }
        world.addCameraWeatherSystem()
        world.propagateTransforms()
    }

    var initialView: OrbitView { OrbitView(yaw: 0.35, pitch: 0.18, distance: 12, target: Vec3(-1, 1.2, -1)) }

    var status: String {
        let c = sceneRenderer.weatherConditions
        // No %@: Strings aren't CVarArg without Foundation (WebAssembly builds).
        return "\(Self.presets[presetIndex]) [W]: \(c?.dominant ?? "none"), "
            + String(format: "wet %.2f snow %.2f", world.weather.surfaceWetness, world.weather.surfaceSnow)
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        world.add(Transform.looking(from: orbitEye, at: target), to: cameraEntity)
        return ViewCamera(eye: orbitEye, target: target)
    }

    func update(input: Input, dt: Float, time: Float) {
        if input.wasPressed(.w) {
            presetIndex = (presetIndex + 1) % Self.presets.count
            world.modify(WeatherVolume.self, for: volumeEntity) { $0.profile = "preset:" + Self.presets[presetIndex] }
            world.weather.settleSurfaces = true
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
