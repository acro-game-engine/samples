import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Screen-space lighting (Roadmap 8A): a room open to the south, where the low sun lays a bright
/// patch on a red wall, a glossy wooden floor and a few objects. Screen-space indirect light
/// (`PostProcessSettings.screenSpaceGI`) carries the red wall's light onto the floor, the white
/// ball and the ceiling; ambient occlusion (`ambientOcclusion`, GTAO) darkens the corners, the
/// contact under the bench and the cabinet; screen-space reflections (`screenSpaceReflections`)
/// mirror the room in the floor, blurred on the rougher panel, falling back to the room's
/// reflection probe where the ray leaves the screen. An irradiance volume and the reflection
/// probe (baked in the first frame) light what the screen can't see.
///
/// Environment variables turn each effect off for comparisons: `SS8A_AO=0`, `SS8A_GI=0`,
/// `SS8A_SSR=0`, `SS8A_PROBES=0` (all four: `SS8A_ALL=0`); `SS8A_VIEW=floor` looks along the floor
/// at the far wall. Keys: **O** ambient occlusion, **G** indirect light, **R** reflections,
/// **P** the probes. Off on the low quality preset (`--quality low`).
final class ScreenSpace8AScene: DemoScene {
    static let name = "screenspace8a"
    static let summary = "screen-space GI, ambient occlusion (GTAO) and reflections with probe fallback (Roadmap 8A)"

    private let world = World()
    private let sceneRenderer: SceneRenderer
    private var cameraEntity = Entity.invalid
    private var postEntity = Entity.invalid
    private var probeEntities: [Entity] = []
    private var look = PostProcessSettings()
    private var probesOn = true

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        func flag(_ name: String) -> Bool { env[name] != "0" && env["SS8A_ALL"] != "0" }
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        probesOn = flag("SS8A_PROBES")

        func material(_ key: String, _ color: Vec3, metallic: Float = 0, roughness: Float) throws {
            try sceneRenderer.registerMaterial(Material(baseColor: Vec4(color, 1), metallic: metallic, roughness: roughness), key: key)
        }
        try material("ss8a.wall", Vec3(0.75, 0.73, 0.7), roughness: 0.9)
        try material("ss8a.red", Vec3(0.85, 0.06, 0.04), roughness: 0.85)
        try material("ss8a.ceiling", Vec3(0.82, 0.82, 0.8), roughness: 0.95)
        try material("ss8a.floor", Vec3(0.42, 0.27, 0.16), roughness: 0.08)
        try material("ss8a.white", Vec3(0.85, 0.85, 0.85), roughness: 0.6)
        try material("ss8a.blue", Vec3(0.1, 0.22, 0.6), roughness: 0.5)
        try material("ss8a.chrome", Vec3(0.95, 0.94, 0.92), metallic: 1, roughness: 0.05)
        try material("ss8a.panel", Vec3(0.25, 0.25, 0.27), metallic: 1, roughness: 0.3)
        try material("ss8a.ground", Vec3(0.32, 0.36, 0.24), roughness: 0.95)

        let view = env["SS8A_VIEW"] == "floor"
            ? Transform.looking(from: Vec3(1.5, 0.9, 4.2), at: Vec3(-1.5, 0.6, -4.2))
            : Transform.looking(from: Vec3(4.2, 1.7, 3.8), at: Vec3(-1.6, 0.8, -3.0))
        cameraEntity = world.spawn(view, Camera(fovY: .pi / 2.8, near: 0.05, far: 200))
        var environment = SceneEnvironment(sky: .procedural, environmentIntensity: 1)
        environment.proceduralSky.sunIntensity = 12
        _ = world.spawn(Name("Environment"), environment)
        // A low sun from the south-east, through the open side onto the red north wall and the floor.
        _ = world.spawn(Name("Sun"), Transform(rotation: .lookRotation(forward: -normalize(Vec3(0.45, 0.42, 1)))),
                        DirectionalLight(color: Vec3(1, 0.93, 0.82), intensity: 3, shadowExtent: 10, shadowCenter: Vec3(0, 1.5, -1)))
        look = PostProcessSettings(tonemapper: .aces, exposure: -0.7,
                                   ambientOcclusion: flag("SS8A_AO"), ambientOcclusionIntensity: 1.5, ambientOcclusionRadius: 0.7,
                                   screenSpaceGI: flag("SS8A_GI"), screenSpaceGIIntensity: 1, screenSpaceGIDistance: 5,
                                   screenSpaceReflections: flag("SS8A_SSR"), screenSpaceReflectionsMaxRoughness: 0.5)
        postEntity = world.spawn(Name("Post-processing"), look)

        buildRoom()
        if probesOn { spawnProbes() }
        world.propagateTransforms()
    }

    private func box(_ name: String, center: Vec3, size: Vec3, material: String) {
        _ = world.spawn(Name(name), Transform(position: center, scale: size), MeshRenderer(mesh: .cube, material: MaterialHandle(material)))
    }

    /// The room: 10 x 3.2 x 8 m inside, open to the south (+z), the north wall red.
    private func buildRoom() {
        box("Ground", center: Vec3(0, -0.55, 4), size: Vec3(60, 1, 60), material: "ss8a.ground")
        box("Floor", center: Vec3(0, -0.1, 0), size: Vec3(10.4, 0.2, 8.4), material: "ss8a.floor")
        box("Ceiling", center: Vec3(0, 3.35, -0.6), size: Vec3(10.4, 0.3, 7.2), material: "ss8a.ceiling")
        box("North wall", center: Vec3(0, 1.6, -4.1), size: Vec3(10.4, 3.2, 0.2), material: "ss8a.red")
        box("West wall", center: Vec3(-5.1, 1.6, 0), size: Vec3(0.2, 3.2, 8.4), material: "ss8a.wall")
        box("East wall", center: Vec3(5.1, 1.6, -2.4), size: Vec3(0.2, 3.2, 3.6), material: "ss8a.wall")

        box("Bench", center: Vec3(-1.2, 0.25, -3.4), size: Vec3(2.4, 0.5, 0.6), material: "ss8a.white")
        box("Cabinet", center: Vec3(-4.5, 0.7, -1.2), size: Vec3(0.8, 1.4, 1.8), material: "ss8a.blue")
        box("Column", center: Vec3(-3.4, 1.6, -3.4), size: Vec3(0.6, 3.2, 0.6), material: "ss8a.wall")
        box("Panel", center: Vec3(-4.98, 1.6, 1.4), size: Vec3(0.04, 1.6, 2.4), material: "ss8a.panel")
        _ = world.spawn(Name("White ball"), Transform(position: Vec3(0.6, 0.55, -3.0), scale: Vec3(repeating: 1.1)),
                        MeshRenderer(mesh: .sphere, material: MaterialHandle("ss8a.white")))
        _ = world.spawn(Name("Chrome ball"), Transform(position: Vec3(-1.6, 0.45, -0.8), scale: Vec3(repeating: 0.9)),
                        MeshRenderer(mesh: .sphere, material: MaterialHandle("ss8a.chrome")))
        box("Block", center: Vec3(1.8, 0.4, -1.4), size: Vec3(0.8, 0.8, 0.8), material: "ss8a.white")
    }

    private func spawnProbes() {
        probeEntities = [
            world.spawn(Name("Room irradiance"), Transform(position: Vec3(0, 1.6, 0)),
                        IrradianceVolume(size: Vec3(10.2, 3.4, 8.2), countX: 5, countY: 2, countZ: 4, blendDistance: 0.1)),
            world.spawn(Name("Room reflection"), Transform(position: Vec3(0, 1.6, 0)),
                        ReflectionProbe(size: Vec3(10.4, 3.6, 8.4), blendDistance: 0.3, projectionSize: Vec3(10, 3.2, 8),
                                        captureOffset: Vec3(0, -0.3, 0))),
        ]
    }

    var initialView: OrbitView { OrbitView(yaw: 0, pitch: 0.1, distance: 8, target: Vec3(0, 1.2, 0)) }

    var status: String {
        func mark(_ on: Bool) -> String { on ? "on" : "off" }
        let s = sceneRenderer.screenSpaceStatus
        return "AO \(mark(look.ambientOcclusion)) [O], GI \(mark(look.screenSpaceGI)) [G], SSR \(mark(look.screenSpaceReflections)) [R], "
            + "probes \(mark(probesOn)) [P]; running: \(s.ambientOcclusion ? "AO " : "")\(s.indirectLight ? "GI " : "")"
            + "\(s.reflections ? "SSR " : "")at \(s.gridWidth)x\(s.gridHeight)"
    }

    /// The camera stays where the scene puts it; the orbit controls are ignored.
    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        let t = world.get(Transform.self, for: cameraEntity) ?? Transform()
        return ViewCamera(eye: t.position, target: t.position + t.rotation * Vec3(0, 0, -1))
    }

    func update(input: Input, dt: Float, time: Float) {
        if input.wasPressed(.o) { look.ambientOcclusion.toggle() }
        if input.wasPressed(.g) { look.screenSpaceGI.toggle() }
        if input.wasPressed(.r) { look.screenSpaceReflections.toggle() }
        if input.wasPressed(.p) {
            probesOn.toggle()
            if probesOn { spawnProbes() } else { probeEntities.forEach { world.despawn($0) } }
        }
        world.add(look, to: postEntity)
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
