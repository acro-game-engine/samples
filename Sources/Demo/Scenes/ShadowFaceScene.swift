import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Sun shadows on a close-up of a mesh build figure: the cascaded shadow of the chin on the neck,
/// the nose on the lip, the ears. `SHADOWFACE_BUILD=<file.meshbuild>` is the model (the editor's
/// Realistic Human example saved to a file); without it, a stand-in head of spheres and a capsule.
/// `SHADOWFACE_EYE=x,y,z` and `SHADOWFACE_TARGET=x,y,z` move the camera, `SHADOWFACE_SUN=x,y,z`
/// is the direction toward the sun, `SHADOWFACE_FOV` the vertical field of view in degrees,
/// `SHADOWFACE_LAMBDA` the cascade split lambda, `SHADOWFACE_CONTACT` the sun's contact shadow
/// length in meters (0: off), `SHADOWFACE_BIAS` its shadow bias, and `SHADOWFACE_TRANSMISSION=t` gives the figure's skin-colored
/// parts the skin preset with that transmission.
final class ShadowFaceScene: DemoScene {
    static let name = "shadowface"
    static let summary = "sun shadows on a face close-up (chin on neck, nose, ears); SHADOWFACE_BUILD=<.meshbuild>"

    private let world = World()
    private let sceneRenderer: SceneRenderer
    private let cameraEntity: Entity
    private let eye: Vec3
    private let target: Vec3

    private static func vector(_ key: String) -> Vec3? {
        guard let text = ProcessInfo.processInfo.environment[key] else { return nil }
        let v = text.split(separator: ",").compactMap { Float($0.trimmingCharacters(in: .whitespaces)) }
        return v.count == 3 ? Vec3(v[0], v[1], v[2]) : nil
    }

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        let device = renderer.device
        sceneRenderer = try SceneRenderer(device: device, quality: renderer.quality)
        eye = Self.vector("SHADOWFACE_EYE") ?? Vec3(0.22, 1.6, -0.5)
        target = Self.vector("SHADOWFACE_TARGET") ?? Vec3(0, 1.53, -0.04)
        let fov = env["SHADOWFACE_FOV"].flatMap(Float.init) ?? 40
        cameraEntity = world.spawn(Transform.looking(from: eye, at: target),
                                   Camera(fovY: fov * .pi / 180, near: 0.05, far: 500, clearColor: Vec4(0.55, 0.65, 0.8, 1)))

        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.8, 0.6, 0.49, 1), roughness: 0.55), key: "skin")
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.35, 0.36, 0.38, 1), roughness: 0.9), key: "floor")
        if let path = env["SHADOWFACE_BUILD"] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("ShadowFace-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let project = try Project.create(at: root, name: "ShadowFace")
            let database = AssetDatabase(project: project)
            let build = try AssetJSON.decoder().decode(MeshBuild.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            let importStart = Date()
            let id = try database.createMeshBuild(build, at: "Models/Figure.meshbuild")
            database.refreshAsync()
            database.waitForAll()
            print(String(format: "shadowface: figure imported in %.2f s", Date().timeIntervalSince(importStart)))
            guard let prefab = database.prefab(AssetReference(id)), let record = database.record(id) else {
                throw AssetError.unreadable("the figure didn't import")
            }
            var textures: [String: GPUTexture] = [:]
            for object in record.objects {
                let reference = AssetReference(id, subAsset: object.id)
                switch object.kind {
                case .mesh:
                    if let mesh = database.mesh(reference) { try sceneRenderer.registerMesh(mesh, key: reference.description) }
                case .material:
                    guard let asset = database.material(reference) else { continue }
                    var material = try asset.material { texture in
                        if let made = textures[texture.description] { return made }
                        guard let data = database.texture(texture), case .rgba8(let image) = data.pixels else { return nil }
                        let made = try device.makeTexture(image: image, srgb: data.isSRGB, generateMipmaps: data.generatesMipmaps)
                        textures[texture.description] = made
                        return made
                    }
                    // SHADOWFACE_TRANSMISSION=t: the figure's skin-colored parts get the skin preset with that transmission.
                    let c = material.baseColor
                    if let t = env["SHADOWFACE_TRANSMISSION"].flatMap(Float.init), c.x > c.y, c.y > c.z, c.x > 0.6, c.x - c.z > 0.2, c.x - c.z < 0.45 {
                        var skin = Material.skin(.light)
                        skin.baseColor = c
                        skin.subsurface?.transmission = t
                        material = skin
                    }
                    try sceneRenderer.registerMaterial(material, key: reference.description)
                default: break
                }
            }
            world.instantiate(prefab)
        } else {
            try sceneRenderer.registerMesh(.sphere(radius: 0.5, segments: 64, rings: 40), key: "sphere")
            func part(_ position: Vec3, _ scale: Vec3) {
                _ = world.spawn(Transform(position: position, scale: scale), MeshRenderer(mesh: MeshHandle("sphere"), material: MaterialHandle("skin")))
            }
            part(Vec3(0, 1.64, 0), Vec3(0.17, 0.23, 0.2))  // head
            part(Vec3(0, 1.53, -0.045), Vec3(0.1, 0.07, 0.1))  // jaw
            part(Vec3(0, 1.42, 0.0), Vec3(0.11, 0.2, 0.11))  // neck
            part(Vec3(0, 1.64, -0.105), Vec3(0.03, 0.05, 0.04))  // nose
            part(Vec3(0, 1.25, 0), Vec3(0.42, 0.18, 0.22))  // shoulders
        }

        _ = world.spawn(SceneEnvironment(skyColor: Vec3(0.55, 0.65, 0.85), groundColor: Vec3(0.2, 0.18, 0.15), ambientIntensity: 0.4))
        let sun = Self.vector("SHADOWFACE_SUN") ?? Vec3(-0.35, 0.85, -0.4)
        _ = world.spawn(Transform(rotation: .lookRotation(forward: -normalize(sun))),
                        Self.sunLight(env))
        _ = world.spawn(Transform(position: Vec3(0, -0.05, 0), scale: Vec3(40, 0.1, 40)),
                        MeshRenderer(mesh: .cube, material: MaterialHandle("floor")))
        world.propagateTransforms()
    }

    /// The sun: the component's defaults unless `SHADOWFACE_LAMBDA` / `SHADOWFACE_CONTACT` set the
    /// cascade split / contact shadow length.
    private static func sunLight(_ env: [String: String]) -> DirectionalLight {
        var light = DirectionalLight(color: Vec3(1, 0.95, 0.88), intensity: 2.6)
        if let lambda = env["SHADOWFACE_LAMBDA"].flatMap(Float.init) { light.cascadeSplitLambda = lambda }
        if let length = env["SHADOWFACE_CONTACT"].flatMap(Float.init) { light.contactShadowLength = length }
        if let bias = env["SHADOWFACE_BIAS"].flatMap(Float.init) { light.shadowBias = bias }
        return light
    }

    var initialView: OrbitView { OrbitView(yaw: 0, pitch: 0, distance: length(eye - target), target: target) }
    var status: String { "" }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera { ViewCamera(eye: eye, target: self.target, near: 0.05, far: 500) }

    func update(input: Input, dt: Float, time: Float) { world.update(dt: Double(dt)) }

    func renderOffscreen(engine: Engine, frame: Frame) {
        sceneRenderer.renderOffscreen(world: world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws { sceneRenderer.draw(pass) }
}
