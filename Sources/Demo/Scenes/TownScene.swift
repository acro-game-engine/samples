import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// A dense GridMap town in a forest, for GPU culling, hierarchical detail levels and impostors
/// (SceneRenderer+GPUCulling.swift, SceneRenderer+HLOD.swift, impostor.glsl).
///
/// The town is one `.gridmap` of three mesh build houses (729 of them on a 36 x 36 grid of 6 m
/// cells, a street every fourth row and column); each 6 x 6 chunk is an `HLODCluster`. Around it,
/// a forest of mesh build trees (the editor's Gnarled Tree) in 5 x 5 patches, each patch an
/// `HLODCluster` with a foliage `DrawDistance`. Houses and trees have detail levels ending in an
/// octahedral impostor. Everything is imported by an `AssetDatabase` in a temporary project and
/// registered up front (deterministic screenshots).
///
/// The camera starts in a street, where the nearest houses hide most of the town (GPU occlusion
/// culling), with the forest beyond (impostors, merged patches). The status line and, every 100
/// frames, the log give the objects drawn: the instances the screen pass draws after culling.
///
/// Environment: `TOWN_BASELINE=1` turns everything off for the before picture (no GPU culling,
/// no HLOD clusters, no draw distances, the old crossed-quad impostors), `TOWN_GPU_CULLING=0`,
/// `TOWN_HLOD=0` and `TOWN_DRAW_DISTANCE=0` turn off one each (`TOWN_OCCLUSION=0`: GPU culling
/// tests only the frustum), `TOWN_TREES=n` changes the
/// trees' spacing for about n trees, `TOWN_VIEW=street|edge|air|house` picks the starting view and `TOWN_DISTANCE` its distance, `TOWN_LOD_SCALE` multiplies the detail level distances,
/// `TOWN_IMPOSTOR=crossed|octahedral|none` picks the impostor kind.
final class TownScene: DemoScene {
    static let name = "town"
    static let summary = "dense GridMap town + forest: GPU occlusion culling, HLOD clusters, octahedral impostors, draw distances"

    private let world = World()
    private let sceneRenderer: SceneRenderer
    private let cameraEntity: Entity
    private var orbit: (eye: Vec3, target: Vec3)?
    private let view: String
    private var frameCount = 0
    private let baseline: Bool
    private let trees: Int
    private let houses: Int
    private static let skyColor = Vec3(0.62, 0.72, 0.85)
    /// Grid: cells of 6 m, 36 a side, a street every fourth row and column, chunks of 6 cells.
    private static let cell: Float = 6
    private static let cells = 36
    private static let half = Float(cells) * cell / 2

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        let device = renderer.device
        baseline = env["TOWN_BASELINE"] == "1"
        view = env["TOWN_VIEW"] ?? "street"
        sceneRenderer = try SceneRenderer(device: device, quality: renderer.quality)
        sceneRenderer.gpuCulling.enabled = !baseline && env["TOWN_GPU_CULLING"] != "0" && sceneRenderer.gpuCulling.enabled
        sceneRenderer.gpuCulling.occlusion = env["TOWN_OCCLUSION"] != "0"
        let hlod = !baseline && env["TOWN_HLOD"] != "0"
        sceneRenderer.detailDistanceScale = env["TOWN_LOD_SCALE"].flatMap(Float.init) ?? 1
        let drawDistances = !baseline && env["TOWN_DRAW_DISTANCE"] != "0"
        let impostor = env["TOWN_IMPOSTOR"] ?? (baseline ? "crossed" : nil)

        // Import the houses, the tree and the town.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TownScene-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try Project.create(at: root, name: "Town")
        let database = AssetDatabase(project: project)
        var ids: [AssetID] = []
        for (name, json) in Self.houseJSON {
            var build = try AssetJSON.decoder().decode(MeshBuild.self, from: Data(json.utf8))
            build.impostor = impostor
            ids.append(try database.createMeshBuild(build, at: "Models/\(name).meshbuild"))
        }
        var tree = try AssetJSON.decoder().decode(MeshBuild.self, from: Data(ForestScene.treeJSON.utf8))
        tree.impostor = impostor
        let treeID = try database.createMeshBuild(tree, at: "Models/Tree.meshbuild")
        ids.append(treeID)
        var map = Self.townMap()
        map.hlod = hlod
        let mapID = try database.createGridMap(map, at: "Maps/Town.gridmap")
        ids.append(mapID)
        database.refreshAsync()
        database.waitForAll()
        guard let townPrefab = database.prefab(AssetReference(mapID)), let treePrefab = database.prefab(AssetReference(treeID)) else {
            throw AssetError.unreadable("the town didn't import")
        }
        var textures: [String: GPUTexture] = [:]
        for id in ids {
            guard let record = database.record(id) else { continue }
            for object in record.objects {
                let reference = AssetReference(id, subAsset: object.id)
                switch object.kind {
                case .mesh:
                    if let mesh = database.mesh(reference) { try sceneRenderer.registerMesh(mesh, key: reference.description) }
                case .material:
                    guard let asset = database.material(reference) else { continue }
                    let material = try asset.material { texture in
                        if let made = textures[texture.description] { return made }
                        guard let data = database.texture(texture), case .rgba8(let image) = data.pixels else { return nil }
                        let made = try device.makeTexture(image: image, srgb: data.isSRGB, generateMipmaps: data.generatesMipmaps)
                        textures[texture.description] = made
                        return made
                    }
                    try sceneRenderer.registerMaterial(material, key: reference.description)
                default: break
                }
            }
        }

        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.27, 0.33, 0.17, 1), roughness: 0.95), key: "grass")
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.42, 0.4, 0.37, 1), roughness: 0.9), key: "street")
        cameraEntity = world.spawn(Transform.looking(from: Vec3(3, 2, -100), at: Vec3(3, 2, 0)),
                                   Camera(fovY: .pi / 3, near: 0.2, far: 1200, clearColor: Vec4(Self.skyColor, 1)))
        var environment = SceneEnvironment(skyColor: Vec3(0.55, 0.65, 0.85), ambientIntensity: 0.45, fogColor: Self.skyColor,
                                           fogDensity: 0.0025)
        environment.wind = .calm
        _ = world.spawn(environment)
        _ = world.spawn(Transform(rotation: .lookRotation(forward: -normalize(Vec3(0.45, 0.8, -0.35)))),
                        DirectionalLight(color: Vec3(1, 0.96, 0.88), intensity: 2.6))
        _ = world.spawn(Transform(position: Vec3(0, -0.5, 0), scale: Vec3(1200, 1, 1200)),
                        MeshRenderer(mesh: .cube, material: MaterialHandle("grass"), castsShadows: false))
        _ = world.spawn(Transform(position: Vec3(0, -0.49, 0), scale: Vec3(2 * Self.half + 12, 1, 2 * Self.half + 12)),
                        MeshRenderer(mesh: .cube, material: MaterialHandle("street"), castsShadows: false))
        if drawDistances { _ = world.spawn(DrawDistanceSettings()) }

        // The town, centered on the origin.
        let town = world.instantiate(townPrefab)
        for entity in town { world.add(Transform(position: Vec3(-Self.half, 0, -Self.half)), to: entity) }
        houses = map.cells.count

        // The forest: a band around the town, in patches of 5 x 5 trees.
        let wanted = env["TOWN_TREES"].flatMap(Int.init) ?? 900
        let inner = Self.half + 20, outer: Float = 300
        let spacing = max(((outer * outer * 4 - inner * inner * 4) / Float(max(wanted, 1))).squareRoot(), 4)
        var seed: UInt64 = 0x70_57
        func random() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float(seed >> 40) / Float(1 << 24)
        }
        let patchSize = 5 * spacing
        let patches = Int((2 * outer / patchSize).rounded(.up))
        var planted = 0
        for pz in 0..<patches {
            for px in 0..<patches {
                let origin = Vec3(-outer + Float(px) * patchSize, 0, -outer + Float(pz) * patchSize)
                var patch: Entity?
                for k in 0..<25 {
                    let x = origin.x + (Float(k % 5) + 0.5 + (random() - 0.5) * 0.6) * spacing
                    let z = origin.z + (Float(k / 5) + 0.5 + (random() - 0.5) * 0.6) * spacing
                    let turn = random(), size = random()
                    guard max(abs(x), abs(z)) > inner, max(abs(x), abs(z)) < outer else { continue }
                    if patch == nil {
                        let made = world.spawn(Transform(position: origin), Name("Patch \(px),\(pz)"))
                        if hlod { world.add(HLODCluster(), to: made) }
                        if drawDistances { world.add(DrawDistance(category: .foliage), to: made) }
                        patch = made
                    }
                    let tree = world.instantiate(treePrefab, under: patch).first!
                    world.add(Transform(position: Vec3(x, 0, z) - origin, rotation: Quat(angle: turn * 2 * .pi, axis: Vec3(0, 1, 0)),
                                        scale: Vec3(repeating: 0.8 + size * 0.45)), to: tree)
                    planted += 1
                }
            }
        }
        trees = planted
        world.propagateTransforms()
        print("town: \(houses) houses, \(trees) trees, \(baseline ? "baseline (no GPU culling, HLOD or draw distances; crossed impostors)" : "GPU culling \(sceneRenderer.gpuCulling.enabled ? "on" : "off"), HLOD \(hlod ? "on" : "off"), draw distances \(drawDistances ? "on" : "off")")")
    }

    /// The town's grid map: three houses on every cell but the streets, turned at random.
    private static func townMap() -> GridMap {
        var map = GridMap(cellSize: Vec3(cell, 4, cell), chunkSize: 6, collider: false, layers: ["houses"])
        map.pieces = houseJSON.map { name, _ in GridPiece(name: name, asset: "Models/\(name).meshbuild", collider: .none) }
        var seed: UInt64 = 0xC1_7E
        for z in 0..<cells {
            for x in 0..<cells where x % 4 != 0 && z % 4 != 0 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let pick = Int(seed >> 33) % 10
                let piece = pick < 5 ? "House" : pick < 9 ? "Tall House" : "Tower"
                map.cells.append(GridCell(at: GridCoord(x, 0, z), piece: piece, rotation: Int(seed >> 50) % 4 * 90))
            }
        }
        return map
    }

    var initialView: OrbitView {
        var orbit = switch view {
        case "air": OrbitView(yaw: .pi * 0.85, pitch: 0.45, distance: 330, target: Vec3(0, 0, 0))
        case "edge": OrbitView(yaw: .pi, pitch: 0.06, distance: 60, target: Vec3(3, 4, -Self.half - 40))
        // The corner house (cell 1, 1), from outside the town: for comparing detail level switches.
        case "house": OrbitView(yaw: .pi, pitch: 0.12, distance: 150, target: Vec3(-Self.half + 1.5 * Self.cell, 3, -Self.half + 1.5 * Self.cell))
        // Down the street at column 16.
        default: OrbitView(yaw: .pi, pitch: 0.02, distance: 40, target: Vec3(-Self.half + 16 * Self.cell + Self.cell / 2, 2.5, -40))
        }
        if let distance = ProcessInfo.processInfo.environment["TOWN_DISTANCE"].flatMap(Float.init) { orbit.distance = distance }
        return orbit
    }
    var lighting: Lighting { Lighting(fogColor: Self.skyColor) }

    /// Instances the screen pass draws after every kind of culling (GPU counts arrive a few frames late).
    private var objectsDrawn: Int {
        let list = sceneRenderer.stats.list
        let gpu = sceneRenderer.gpuCullingStats
        guard gpu.batches > 0 else { return list.opaque + list.transparent }
        return list.opaque - gpu.tested + gpu.drawn + list.transparent
    }

    var status: String {
        let s = sceneRenderer.stats.list, g = sceneRenderer.gpuCullingStats, w = sceneRenderer.prep.worldStats
        return "\(objectsDrawn) objects drawn of \(s.items) items (frustum \(s.culled), occluded \(g.occluded)), "
            + "\(w.hlodClusters) HLOD clusters for \(w.hlodMembersHidden) objects, \(w.beyondDrawDistance) past draw distance, "
            + "\(s.drawCalls) draws"
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        orbit = (orbitEye, target)
        return ViewCamera(eye: orbitEye, target: target, far: 1200)
    }

    func update(input: Input, dt: Float, time: Float) {
        world.update(dt: Double(dt))
        frameCount += 1
        if frameCount % 100 == 0 { print("town frame \(frameCount): \(status)") }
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

    /// Three houses for the town (6 m cells): a cottage, a two-storey house and a round tower.
    static let houseJSON: [(String, String)] = [
        ("House", #"""
        {"parts": [
          {"name":"Walls","shape":"box","position":[0,1.6,0],"size":[5,3.2,5],"color":[0.86,0.8,0.68],"roughness":0.9},
          {"name":"Roof","shape":"pyramid","position":[0,4.3,0],"size":[5.8,2.2,5.8],"color":[0.6,0.24,0.17],"roughness":0.8},
          {"name":"Door","shape":"box","position":[0,1,2.52],"size":[1,2,0.1],"color":[0.35,0.22,0.12]},
          {"name":"Window Left","shape":"box","position":[-1.5,1.9,2.52],"size":[0.9,0.9,0.1],"color":[0.22,0.28,0.36],"roughness":0.2},
          {"name":"Window Right","shape":"box","position":[1.5,1.9,2.52],"size":[0.9,0.9,0.1],"color":[0.22,0.28,0.36],"roughness":0.2},
          {"name":"Chimney","shape":"box","position":[1.4,4.9,-1.2],"size":[0.6,1.8,0.6],"color":[0.5,0.45,0.42]}
        ], "lod": true}
        """#),
        ("Tall House", #"""
        {"parts": [
          {"name":"Walls","shape":"box","position":[0,3,0],"size":[5.2,6,4.6],"color":[0.78,0.74,0.7],"roughness":0.9},
          {"name":"Roof","shape":"pyramid","position":[0,7.3,0],"size":[5.8,2.6,5.2],"color":[0.32,0.34,0.4],"roughness":0.7},
          {"name":"Door","shape":"box","position":[-1.2,1,2.32],"size":[1,2,0.1],"color":[0.3,0.18,0.1]},
          {"name":"Window Low","shape":"box","position":[1.2,1.8,2.32],"size":[1.1,1,0.1],"color":[0.22,0.28,0.36],"roughness":0.2},
          {"name":"Window High Left","shape":"box","position":[-1.2,4.4,2.32],"size":[1,1,0.1],"color":[0.22,0.28,0.36],"roughness":0.2},
          {"name":"Window High Right","shape":"box","position":[1.2,4.4,2.32],"size":[1,1,0.1],"color":[0.22,0.28,0.36],"roughness":0.2}
        ], "lod": true}
        """#),
        ("Tower", #"""
        {"parts": [
          {"name":"Walls","shape":"cylinder","position":[0,4.5,0],"size":[4.4,9,4.4],"segments":16,"color":[0.66,0.62,0.56],"roughness":0.95},
          {"name":"Roof","shape":"cone","position":[0,10.4,0],"size":[5,3.8,5],"segments":16,"color":[0.25,0.3,0.45],"roughness":0.6},
          {"name":"Door","shape":"box","position":[0,1.1,2.2],"size":[1.1,2.2,0.2],"color":[0.3,0.18,0.1]}
        ], "lod": true}
        """#),
    ]
}
