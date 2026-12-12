import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Weather, Roadmap 9A: puddle reflections, wet characters, an indoor room without a roof and rain
/// on the lens. A flat asphalt yard after (or in) heavy rain, with bright props standing in the
/// puddles: screen-space reflections (`PostProcessSettings.screenSpaceReflections`) mirror them in
/// the standing water, the ripples wobbling the image; a humanoid (skin and clothes) and a shaggy
/// furred quadruped stand in the rain, darker and glossier where it reaches them, with a dry twin of
/// each under the shelter's roof; a walled courtyard marked as an indoor `WeatherVolume` (no roof
/// mesh) keeps its floor dry; the camera stands in the open, so drops land on its lens
/// (`PostProcessSettings.rainOnLens`).
///
/// Environment: `W9A_SSR=0` (no screen-space reflections: the puddles fall back to the sky),
/// `W9A_LENS=0` (no drops on the lens), `W9A_INDOOR=0` (the courtyard isn't indoors),
/// `W9A_CHARACTERS=0` (no characters), `W9A_VIEW=shelter` (the camera under the roof: the lens
/// stays dry), `W9A_VIEW=characters` (a close look at the open-air pair), `DEMO_WEATHER=<preset>`
/// (default rain; snow shows snow settling on the characters' shoulders and fur). Keys: **R**
/// reflections, **L** lens drops, **W** cycles rain, storm, snow and clear.
final class Weather9AScene: DemoScene {
    static let name = "weather9a"
    static let summary = "Weather 9A: puddles reflecting the scene (SSR), wet skin and fur, a roofless indoor room, rain on the lens"

    private let world = World()
    private let sceneRenderer: SceneRenderer
    private let library = AnimationLibrary()
    private let root: URL
    private var cameraEntity = Entity.invalid
    private var postEntity = Entity.invalid
    private var volumeEntity = Entity.invalid
    private var look = PostProcessSettings()
    private var presetIndex = 0
    private static let presets = ["rain", "storm", "snow", "clear"]
    private let view: String

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        view = env["W9A_VIEW"] ?? "yard"
        SkeletalAnimation.registerComponents()

        // The fur's groom, imported like a project's.
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Weather9AScene-\(UUID().uuidString)", isDirectory: true)
        let project = try Project.create(at: root, name: "Weather9A")
        let database = AssetDatabase(project: project)
        var shaggy = GroomBuild.preset("shaggyFur")!
        shaggy.rootColor = Vec3(0.2, 0.13, 0.09)
        shaggy.tipColor = Vec3(0.78, 0.6, 0.42)
        shaggy.length = 0.06
        let shaggyID = try database.createGroom(shaggy, at: "Grooms/Shaggy.groom")
        database.refreshAsync()
        database.waitForAll()
        sceneRenderer.assets = database

        try sceneRenderer.registerMesh(.sphere(radius: 0.5, segments: 48, rings: 24), key: "w9a.sphere")
        let materials: [(String, Material)] = [
            ("w9a.asphalt", Material(baseColor: Vec4(0.16, 0.16, 0.17, 1), roughness: 0.9)),
            ("w9a.stone", Material(baseColor: Vec4(0.5, 0.47, 0.43, 1), roughness: 0.8)),
            ("w9a.roof", Material(baseColor: Vec4(0.35, 0.16, 0.12, 1), roughness: 0.7)),
            ("w9a.wood", Material(baseColor: Vec4(0.4, 0.27, 0.16, 1), roughness: 0.75)),
            ("w9a.yellow", Material(baseColor: Vec4(0.85, 0.6, 0.08, 1), roughness: 0.5)),
            ("w9a.red", Material(baseColor: Vec4(0.75, 0.1, 0.06, 1), roughness: 0.55)),
            ("w9a.white", Material(baseColor: Vec4(0.85, 0.85, 0.82, 1), roughness: 0.6)),
            ("w9a.lamp", Material(baseColor: Vec4(1, 0.9, 0.7, 1), roughness: 0.5, emissiveColor: Vec3(1, 0.8, 0.5), emissiveStrength: 6)),
            ("w9a.grass", Material(baseColor: Vec4(0.16, 0.24, 0.09, 1), roughness: 0.95)),
        ]
        for (key, material) in materials { try sceneRenderer.registerMaterial(material, key: key) }

        func box(_ name: String, _ center: Vec3, _ size: Vec3, _ material: String) {
            _ = world.spawn(Transform(position: center, scale: size), Name(name), MeshRenderer(mesh: .cube, material: MaterialHandle(material)))
        }
        _ = world.spawn(Transform(scale: Vec3(4000, 1, 4000)), Name("Ground"),
                        MeshRenderer(mesh: .plane, material: MaterialHandle("w9a.grass"), castsShadows: false))
        box("Yard", Vec3(0, 0.02, 0), Vec3(30, 0.04, 24), "w9a.asphalt")
        // Props standing in the water, in front of the camera.
        box("Crate", Vec3(-1.2, 0.5, -1.5), Vec3(1, 1, 1), "w9a.yellow")
        box("Pillar", Vec3(1.6, 1.5, -3), Vec3(0.6, 3, 0.6), "w9a.white")
        box("Lamp post", Vec3(3.4, 1.6, -0.8), Vec3(0.12, 3.2, 0.12), "w9a.stone")
        box("Lamp", Vec3(3.4, 3.25, -0.8), Vec3(0.35, 0.25, 0.35), "w9a.lamp")
        _ = world.spawn(Transform(position: Vec3(0.3, 0.55, 0.4), scale: Vec3(repeating: 1.1)), Name("Ball"),
                        MeshRenderer(mesh: MeshHandle("w9a.sphere"), material: MaterialHandle("w9a.red")))
        // The shelter: a roof on posts.
        box("Roof", Vec3(-6.5, 3.1, 2), Vec3(5, 0.2, 4.5), "w9a.roof")
        for (x, z) in [(-8.8, 0.0), (-4.2, 0.0), (-8.8, 4.0), (-4.2, 4.0)] {
            box("Post", Vec3(Float(x), 1.5, Float(z)), Vec3(0.2, 3, 0.2), "w9a.wood")
        }
        // The courtyard: walls, no roof; indoors by its WeatherVolume.
        let court = Vec3(6.5, 0, -7)
        box("Court wall", court + Vec3(0, 1, -2.5), Vec3(6, 2, 0.3), "w9a.stone")
        box("Court wall", court + Vec3(-3, 1, 0), Vec3(0.3, 2, 5), "w9a.stone")
        box("Court wall", court + Vec3(3, 1, 0), Vec3(0.3, 2, 5), "w9a.stone")
        if env["W9A_INDOOR"] != "0" {
            _ = world.spawn(Name("Courtyard (indoor)"), Transform(position: court + Vec3(0, 1.4, 0)),
                            WeatherVolume(profile: "preset:clear", zone: "court", indoor: true, size: Vec3(5.7, 3, 4.7), blendDistance: 1))
        }

        // The characters: in the open by the camera, and dry twins under the roof.
        if env["W9A_CHARACTERS"] != "0" {
            let humanoid = CharacterRig(template: .humanoid)
            let quadruped = CharacterRig(template: .quadruped, proportions: CharacterProportions(height: 1.1, width: 1.15))
            let idle = CharacterClips.clip("idle", rig: humanoid).map { library.register($0, key: "w9a.idle") }
            let stand = CharacterClips.clip("idle", rig: quadruped).map { library.register($0, key: "w9a.stand") }
            let fur = GroomRenderer.material(ofGroom: shaggyID)
            spawnCharacter(humanoid, prefix: "w9a.humanoid", at: Vec3(-2.6, 0.04, 1.2), yaw: 0.5, clip: idle, grooms: [:])
            spawnCharacter(quadruped, prefix: "w9a.quadruped", at: Vec3(-1.4, 0.04, 2.6), yaw: 1.2, clip: stand,
                           grooms: [.body: fur, .legs: fur])
            spawnCharacter(humanoid, prefix: "w9a.humanoid", at: Vec3(-7.4, 0.04, 2.2), yaw: 0.9, clip: idle, grooms: [:])
            spawnCharacter(quadruped, prefix: "w9a.quadruped", at: Vec3(-5.6, 0.04, 2.8), yaw: 1.4, clip: stand,
                           grooms: [.body: fur, .legs: fur])
        }

        let camera: Transform = switch view {
        case "shelter": Transform.looking(from: Vec3(-6, 1.7, 3.5), at: Vec3(0, 1, -2))
        case "characters": Transform.looking(from: Vec3(0.6, 1.6, 4.6), at: Vec3(-2.1, 0.9, 1.6))
        default: Transform.looking(from: Vec3(1.5, 1.6, 6), at: Vec3(-0.5, 0.6, -2))
        }
        cameraEntity = world.spawn(camera, Camera(fovY: .pi / 3, near: 0.1, far: 20000, reversedZ: true))
        _ = world.spawn(Name("Environment"), SceneEnvironment(sky: .atmosphere, skyProfile: "preset:earth"))
        _ = world.spawn(Name("Clock"), TimeOfDay(time: env["DEMO_TIME"].flatMap(Float.init) ?? 15, dayLength: 1440, speed: 0,
                                                 latitude: 40, dayOfYear: 172))
        _ = world.spawn(Name("Sun"), DirectionalLight(intensity: 3, shadowDistance: 80, shadowMaxDistance: 60, contactShadowLength: 0.05))
        look = PostProcessSettings(tonemapper: .aces, exposure: -0.2, bloom: true, bloomIntensity: 0.04)
        look.screenSpaceReflections = env["W9A_SSR"] != "0"
        look.screenSpaceReflectionsDistance = 30
        look.rainOnLens = env["W9A_LENS"] == "0" ? 0 : 1
        postEntity = world.spawn(Name("Post-processing"), look)
        presetIndex = Self.presets.firstIndex { $0 == (env["DEMO_WEATHER"] ?? "rain").lowercased() } ?? 0
        volumeEntity = world.spawn(Name("Weather"), WeatherVolume(profile: "preset:" + Self.presets[presetIndex], zone: "w9a", isGlobal: true))
        // A fixed weather clock, so screenshots are reproducible.
        let start: Double = 1_800_000_000
        world.weather.clock = { [weak world] in start + (world?.time.elapsed ?? 0) }
        world.addCameraWeatherSystem()
        world.addAnimationSystem(library)
        world.propagateTransforms()
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// A character from `rig`: root, bones, skinned body meshes (with fur on `grooms`' regions) and an Animator playing `clip`.
    private func spawnCharacter(_ rig: CharacterRig, prefix: String, at position: Vec3, yaw: Float, clip: AnimationClipHandle?,
                                grooms: [CharacterRegion: MaterialHandle]) {
        let root = world.spawn(Transform(position: position, rotation: Quat(angle: yaw, axis: Vec3(0, 1, 0))), Name(prefix))
        var bones: [Entity] = []
        for bone in rig.bones {
            let e = world.spawn(Transform(position: bone.offset), Name(bone.name))
            world.setParent(e, to: bone.parent.map { bones[$0] } ?? root)
            bones.append(e)
        }
        for part in rig.bodyParts(segments: 16, smooth: true) {
            let key = "\(prefix).\(part.name)"
            _ = try? sceneRenderer.registerMesh(part.geometry, key: key)
            _ = try? sceneRenderer.registerMaterial(part.look.runtimeMaterial(region: rig.template.defaultColor(part.region)), key: key)
            let body = world.spawn(Transform(), Name("Body \(part.name)"),
                                   MeshRenderer(mesh: MeshHandle(key), material: MaterialHandle(key)),
                                   Skin(joints: bones, inverseBindMatrices: rig.inverseBindMatrices))
            if part.name == part.region.rawValue, let groom = grooms[part.region] { world.add(GroomRenderer(groom: groom), to: body) }
            world.setParent(body, to: root)
        }
        if let clip { world.add(Animator(targets: bones, restPose: rig.restPose, clip: clip), to: root) }
    }

    var initialView: OrbitView {
        switch view {
        // Under the roof, looking at the dry pair.
        case "shelter": OrbitView(yaw: 0, pitch: 0.12, distance: 3, target: Vec3(-6.4, 1.3, 0.5))
        case "characters": OrbitView(yaw: 0.6, pitch: 0.1, distance: 3.2, target: Vec3(-2.1, 0.9, 1.7))
        default: OrbitView(yaw: 0.3, pitch: 0.12, distance: 8.5, target: Vec3(-0.5, 0.6, -2))
        }
    }

    var status: String {
        let lens = String(format: "%.2f", sceneRenderer.weatherLensWetness)
        return "\(Self.presets[presetIndex]) [W], SSR \(look.screenSpaceReflections ? "on" : "off") [R], "
            + "lens drops \(look.rainOnLens > 0 ? "on" : "off") [L] (lens \(lens)), indoor volumes mapped: \(sceneRenderer.weatherIndoorVolumesMapped)"
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        world.add(Transform.looking(from: orbitEye, at: target), to: cameraEntity)
        return ViewCamera(eye: orbitEye, target: target)
    }

    func update(input: Input, dt: Float, time: Float) {
        if input.wasPressed(.r) { look.screenSpaceReflections.toggle() }
        if input.wasPressed(.l) { look.rainOnLens = look.rainOnLens > 0 ? 0 : 1 }
        if input.wasPressed(.w) {
            presetIndex = (presetIndex + 1) % Self.presets.count
            world.modify(WeatherVolume.self, for: volumeEntity) { $0.profile = "preset:" + Self.presets[presetIndex] }
            world.weather.settleSurfaces = true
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
