import Engine
import Foundation
import Testing
import ActionTemplate
import PlatformerTemplate

// Writes the templates' scenes from their builder files: the characters, sprites, tile map and
// the rest are JSON under each project's Assets/ (edit them there, or in the editor's builder
// tabs), and a scene holds whole copies of the prefabs it places (PrefabInstance.swift). So after
// changing a builder file, or an importer in the engine, run
//
//     UPDATE_TEMPLATES=1 swift test -j 4 --filter Template9BScenes
//
// to import the project (writing any missing .meta sidecars), rebuild Scenes/*.scene and the
// game target's ScriptRegistry.generated.swift, then the playtests to see that they still pass.

@MainActor
enum TemplateSceneWriter {
    /// Imports the project and opens its asset database (synchronously).
    static func database(for template: Template9B) throws -> AssetDatabase {
        let project = try Project.open(at: template.folder)
        let database = AssetDatabase(project: project)
        _ = database.refresh()
        _ = database.waitForAll()
        return database
    }

    /// A world that saves stable entity ids (scene files need them).
    static func newWorld() -> World {
        GamePlayer.registerEngineComponents()
        let world = World()
        world.assignsEntityIDs = true
        return world
    }

    /// Places the prefab at `path` (a `.character`, `.tilemap`, model or `.prefab`) as a linked instance.
    @discardableResult
    static func place(_ path: String, in world: World, database: AssetDatabase, name: String? = nil,
                      at position: Vec3 = .zero, rotation: Quat = .identity) throws -> Entity {
        let id = try #require(database.id(forPath: path), "no asset at \(path)")
        let reference = try #require(prefabReference(id, database: database), "\(path) has no prefab")
        let prefab = try #require(database.prefab(reference))
        let root = try world.instantiatePrefab(try prefab.template(prefabs: { database.prefab($0) }), reference: reference)
        world.modify(Transform.self, for: root) {
            $0.position = position
            $0.rotation = rotation
        }
        if let name { world.modify(Name.self, for: root) { $0.value = name } }
        return root
    }

    /// The asset's prefab: the main object when it is one, else its first prefab sub-asset.
    static func prefabReference(_ id: AssetID, database: AssetDatabase) -> AssetReference? {
        if database.prefab(AssetReference(id)) != nil { return AssetReference(id) }
        guard let object = database.record(id)?.objects.first(where: { $0.kind == .prefab }) else { return nil }
        return AssetReference(id, subAsset: object.id)
    }

    /// The flipbook clips of a `.sprite` file.
    static func spriteClips(_ path: String, in project: Project) throws -> [SpriteClip] {
        let sprite = try JSONDecoder().decode(PixelSprite.self, from: Data(contentsOf: project.url(forAssetPath: path)))
        return SpriteClip.clips(from: sprite.sheet())
    }

    static func save(_ world: World, to path: String, in project: Project) throws {
        world.propagateTransforms()
        let url = project.url(forAssetPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try world.save().write(to: url, options: .atomic)
    }

    static func reference(_ entity: Entity, in world: World) -> EntityRef {
        EntityRef(world.id(of: entity))
    }
}

// MARK: Platformer

@MainActor
enum PlatformerSceneWriter {
    /// Where things are, in tiles (1 m) from the level's bottom-left corner; Levels/Level1.tilemap
    /// is painted to match (ground at y 2, a step to y 4 at x 12-14, a pit at x 22-24, one-way
    /// platforms at x 29-32 (top y 4) and x 35-37 (top y 6), a block at x 44).
    static let start = Vec2(3, 2)
    static let coins: [Vec2] = [Vec2(6.5, 2.6), Vec2(9.5, 4.8), Vec2(13.5, 4.6), Vec2(30.5, 4.6), Vec2(36.5, 6.6), Vec2(44.5, 4.8)]
    static let spikes = Vec2(9.5, 2)
    static let checkpoint = Vec2(18.5, 2)
    static let goal = Vec2(56.5, 2.9)
    /// Sprites sit just in front of the tile map (z 0).
    static let spriteZ: Float = 0.2

    static func write() throws {
        let template = Template9B.platformer
        let database = try TemplateSceneWriter.database(for: template)
        let project = database.project
        let world = TemplateSceneWriter.newWorld()

        let sky = Vec3(0.36, 0.62, 0.86)
        world.spawn(Name("Main Camera"), Transform(position: Vec3(start.x + 5, 5, 16)),
                    Camera(fovY: 0.75, near: 0.1, far: 200, clearColor: Vec4(sky, 1)))
        world.spawn(Name("Sun"), Transform(rotation: Quat(angle: -0.6, axis: Vec3(1, 0, 0)) * Quat(angle: 0.3, axis: Vec3(0, 1, 0))),
                    DirectionalLight(intensity: 1.2, castsShadows: false))
        world.spawn(Name("Environment"), Transform(), SceneEnvironment(skyColor: sky, ambientIntensity: 0.9, fogColor: sky))

        try TemplateSceneWriter.place("Levels/Level1.tilemap", in: world, database: database, name: "Level")

        let heroClips = try TemplateSceneWriter.spriteClips("Sprites/Hero.sprite", in: project)
        let player = world.spawn(
            Name("Player"), Transform(position: Vec3(start.x, start.y, spriteZ)),
            Sprite(atlas: SpriteAtlasHandle("Sprites/Hero.sprite"), order: 10),
            SpriteAnimator(clips: heroClips, current: "idle"),
            RigidBody2D(.dynamic, gravityScale: 0, allowSleep: false, fixedRotation: true, interpolation: .on),
            Collider2D(.box(Vec2(0.3, 0.45)), offset: Vec2(0, 0.45), friction: 0),
            PlatformerPlayer())

        let coinClips = try TemplateSceneWriter.spriteClips("Sprites/Coin.sprite", in: project)
        for (i, position) in coins.enumerated() {
            world.spawn(Name("Coin \(i + 1)"), Transform(position: Vec3(position.x, position.y, spriteZ)),
                        Sprite(atlas: SpriteAtlasHandle("Sprites/Coin.sprite"), order: 5),
                        SpriteAnimator(clips: coinClips, current: "spin"),
                        Collider2D(.circle(radius: 0.35), isTrigger: true), Collectible())
        }
        world.spawn(Name("Spikes"), Transform(position: Vec3(spikes.x, spikes.y, spriteZ)),
                    Sprite(atlas: SpriteAtlasHandle("Sprites/Spikes.sprite"), order: 4),
                    Collider2D(.box(Vec2(0.4, 0.18)), offset: Vec2(0, 0.2), isTrigger: true), Hazard())
        world.spawn(Name("Checkpoint"), Transform(position: Vec3(checkpoint.x, checkpoint.y, spriteZ)),
                    Sprite(atlas: SpriteAtlasHandle("Sprites/Flag.sprite"), order: 3),
                    SpriteAnimator(clips: try TemplateSceneWriter.spriteClips("Sprites/Flag.sprite", in: project), current: "wave"),
                    Collider2D(.box(Vec2(0.5, 1)), offset: Vec2(0.3, 1), isTrigger: true), Checkpoint())
        world.spawn(Name("Goal"), Transform(position: Vec3(goal.x, goal.y, spriteZ), scale: Vec3(1.5, 1.5, 1)),
                    Sprite(atlas: SpriteAtlasHandle("Sprites/Star.sprite"), order: 6),
                    Collider2D(.box(Vec2(0.6, 1.2)), isTrigger: true), Goal())

        // The camera follows the player from the side, leading where it runs.
        world.spawn(Name("Camera Rig"), Transform(),
                    CameraRig(mode: .sideScroller, target: TemplateSceneWriter.reference(player, in: world), targetOffset: Vec3(0, 1.5, 0),
                              distance: 16, pitch: 4, sideDirection: Vec3(0, 0, 1), deadZone: Vec2(0.5, 1), lookAhead: 2.5,
                              collision: false))

        try TemplateSceneWriter.save(world, to: "Scenes/Main.scene", in: project)
    }
}

// MARK: Writing

@MainActor
@Suite(.serialized)
struct Template9BScenes {
    nonisolated static var updating: Bool { ProcessInfo.processInfo.environment["UPDATE_TEMPLATES"].map { !$0.isEmpty && $0 != "0" } ?? false }

    @Test(.enabled(if: updating)) func writePlatformerScenes() throws {
        try PlatformerSceneWriter.write()
        try ScriptRegistry.update(folder: Template9B.platformer.sources, target: Template9B.platformer.rawValue)
        _ = try TemplateSceneWriter.database(for: .platformer)
    }

    @Test(.enabled(if: updating)) func writeActionScenes() throws {
        try ActionSceneWriter.write()
        try ScriptRegistry.update(folder: Template9B.action.sources, target: Template9B.action.rawValue)
        _ = try TemplateSceneWriter.database(for: .action)
    }
}

// MARK: Action

@MainActor
enum ActionSceneWriter {
    /// The hero starts at the south end of the arena facing north (-Z), the grunts spread out
    /// ahead of it, nearest first.
    static let heroStart = Vec3(0, 0, 9)
    static let grunts: [Vec3] = [Vec3(-2.5, 0, 1), Vec3(3, 0, -3), Vec3(0, 0, -9)]
    /// Arena.meshbuild's solid parts as boxes (center, half size): floor, walls, pillars, crates.
    static let solids: [(name: String, center: Vec3, half: Vec3, yaw: Float)] = [
        ("Floor", Vec3(0, -0.25, 0), Vec3(16, 0.25, 16), 0),
        ("Wall North", Vec3(0, 0.7, -15.5), Vec3(16, 0.7, 0.5), 0), ("Wall South", Vec3(0, 0.7, 15.5), Vec3(16, 0.7, 0.5), 0),
        ("Wall West", Vec3(-15.5, 0.7, 0), Vec3(0.5, 0.7, 15), 0), ("Wall East", Vec3(15.5, 0.7, 0), Vec3(0.5, 0.7, 15), 0),
        ("Pillar", Vec3(-8, 1.75, -8), Vec3(0.6, 1.75, 0.6), 0), ("Pillar 2", Vec3(8, 1.75, -8), Vec3(0.6, 1.75, 0.6), 0),
        ("Pillar 3", Vec3(-8, 1.75, 8), Vec3(0.6, 1.75, 0.6), 0), ("Pillar 4", Vec3(8, 1.75, 8), Vec3(0.6, 1.75, 0.6), 0),
        ("Crate", Vec3(11, 0.6, 2), Vec3(0.6, 0.6, 0.6), 20), ("Crate 2", Vec3(-11, 0.5, -1), Vec3(0.5, 0.5, 0.5), -15),
    ]

    static func write() throws {
        let template = Template9B.action
        try writeStarterFiles(in: template.folder.appendingPathComponent("Assets", isDirectory: true))
        let database = try TemplateSceneWriter.database(for: template)
        let project = database.project
        try writeArena(database: database, project: project)
        try writeTitle(database: database, project: project)
    }

    /// The builder files made from the engine's presets, written once (edit them afterwards):
    /// the cape, the haircut and the title screen.
    static func writeStarterFiles(in assets: URL) throws {
        func write(_ data: Data, to path: String) throws {
            let url = assets.appendingPathComponent(path)
            guard !FileManager.default.fileExists(atPath: url.path) else { return }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
        var cape = try #require(ClothProfile.preset("cape"))
        cape.color = Vec3(0.55, 0.08, 0.1)
        try write(try AssetJSON.encode(cape), to: "Cloth/Cape.cloth")
        let hair = try #require(GroomBuild.preset("shortCrop"))
        try write(try AssetJSON.encode(hair), to: "Grooms/Hair.groom")
        var title = try #require(UIBuild.preset("mainMenu"))
        title.values["menu.title"] = .string("Action")
        title.values["menu.newGameScene"] = .string("Scenes/Arena.scene")
        try write(try AssetJSON.encode(title), to: "UI/Title.ui")
    }

    static func lighting(in world: World) {
        world.spawn(Name("Sun"), Transform(rotation: Quat(angle: 0.7, axis: Vec3(0, 1, 0)) * Quat(angle: -0.85, axis: Vec3(1, 0, 0))),
                    DirectionalLight(color: Vec3(1, 0.96, 0.9), intensity: 2.2, castsShadows: true))
        world.spawn(Name("Environment"), Transform(),
                    SceneEnvironment(skyColor: Vec3(0.5, 0.62, 0.8), groundColor: Vec3(0.2, 0.17, 0.14), ambientIntensity: 0.6))
    }

    /// The arena's model and a static box collider for each of its solid parts.
    static func arena(in world: World, database: AssetDatabase) throws {
        try TemplateSceneWriter.place("Models/Arena.meshbuild", in: world, database: database, name: "Arena")
        let colliders = world.spawn(Name("Arena Colliders"), Transform())
        for solid in solids {
            let box = world.spawn(Name(solid.name), Transform(position: solid.center, rotation: Quat(angle: solid.yaw * .pi / 180, axis: Vec3(0, 1, 0))),
                                  Collider(.box(halfExtents: solid.half)))
            _ = world.setParent(box, to: colliders)
        }
    }

    static func writeArena(database: AssetDatabase, project: Project) throws {
        let world = TemplateSceneWriter.newWorld()
        world.spawn(Name("Main Camera"), Transform(position: heroStart + Vec3(0, 2.5, 5)), Camera(fovY: 1.0, near: 0.05, far: 300))
        lighting(in: world)
        try arena(in: world, database: database)

        // The hero faces north (-Z), toward the grunts.
        let hero = try TemplateSceneWriter.place("Characters/Hero.character", in: world, database: database, name: "Hero",
                                                 at: heroStart, rotation: Quat(angle: .pi, axis: Vec3(0, 1, 0)))
        world.add(CharacterController(radius: 0.35, height: 1.8), to: hero)
        world.add(Weapon(weapon: "Weapons/Blaster.weapon", reserve: -1, aimHeight: 1.35, playerInput: false, useCamera: false), to: hero)
        world.add(Caster(abilities: [KnownAbility("Abilities/Shockwave.ability")], player: true), to: hero)
        world.add(ActionHero(), to: hero)
        let heroRef = TemplateSceneWriter.reference(hero, in: world)

        for (i, position) in grunts.enumerated() {
            let grunt = try TemplateSceneWriter.place("Characters/Grunt.character", in: world, database: database, name: "Grunt \(i + 1)",
                                                      at: position)
            world.add(CharacterController(radius: 0.4, height: 1.7), to: grunt)
            world.add(BehaviorTreeRunner(tree: "AI/Grunt.behavior", target: heroRef), to: grunt)
            world.add(Grunt(), to: grunt)
        }

        // A third-person camera behind the hero; the mouse and right stick orbit it.
        world.spawn(Name("Camera Rig"), Transform(),
                    CameraRig(mode: .thirdPerson, target: heroRef, targetOffset: Vec3(0, 1.5, 0), distance: 5, pitch: 18,
                              autoRecenter: false))
        world.spawn(Name("HUD"), Transform(), UILayoutPlayer(layout: "UI/HUD.ui"))
        try TemplateSceneWriter.save(world, to: "Scenes/Arena.scene", in: project)
    }

    /// The title screen: the main menu (New Game loads the arena) over the hero in the arena.
    static func writeTitle(database: AssetDatabase, project: Project) throws {
        let world = TemplateSceneWriter.newWorld()
        let eye = Vec3(1.6, 1.5, 3.2), look = Vec3(0, 1.1, 0)
        // A camera's view matrix is the inverse of its transform.
        world.spawn(Name("Main Camera"), Transform(matrix: Mat4.lookAt(eye: eye, target: look).inverse),
                    Camera(fovY: 0.8, near: 0.05, far: 300))
        lighting(in: world)
        try arena(in: world, database: database)
        try TemplateSceneWriter.place("Characters/Hero.character", in: world, database: database, name: "Hero",
                                      rotation: Quat(angle: 0.35, axis: Vec3(0, 1, 0)))
        world.spawn(Name("Main Menu"), Transform(), UILayoutPlayer(layout: "UI/Title.ui", focus: true))
        try TemplateSceneWriter.save(world, to: "Scenes/Title.scene", in: project)
    }
}
