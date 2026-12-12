import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Facial blend shapes (Roadmap 8C): two Character Builder characters talk. Ava (the realistic
/// human) and Bo (the toy style) have face rigs (blend shapes for blinks, jaw, smiles, frowns,
/// brows and visemes); a `.dialogue` plays as subtitles from Ava's `DialoguePlayer`, and each
/// line's speaker lip-syncs it from its text (`FaceSystem`, matched by `Face.speaker`) while their
/// expressions change per line. Blend shapes are applied on the CPU before GPU skinning.
///
/// Environment: `FACE_TIME=<seconds>` starts the conversation that far in (default 0; the
/// screenshot run uses 2.0, mid-word), `FACE_VIEW=close` frames Ava's face alone. Keys: **R**
/// restarts the conversation, **X** cycles Ava's expression by hand.
private struct Face8CSceneError: Error {
    var message: String
}

final class Face8CScene: DemoScene {
    static let name = "face8c"
    static let summary = "Faces: blend shapes, expressions and dialogue lip sync on two Character Builder characters"

    private let world = World()
    private let sceneRenderer: SceneRenderer
    private let database: AssetDatabase
    private let root: URL
    private var cameraEntity = Entity.invalid
    private var orbit: (eye: Vec3, target: Vec3)?
    private var ava = Entity.invalid
    private var bo = Entity.invalid
    private let faces: FaceSystem
    private let shapes: BlendShapeSystem
    private var listener: DialogueListener?
    private var line = ""
    private var manual = 0
    private let fixedStep: Bool
    private let close: Bool
    private static let sky = Vec3(0.58, 0.66, 0.78)

    /// The expression each line's speaker wears (and the listener's).
    private static let moods: [String: (speaker: String, listener: String)] = [
        "hello": ("happy", "neutral"), "startled": ("surprised", "smile"), "river": ("smile", "neutral"),
        "work": ("sad", "frown"), "stay": ("happy", "smile"), "fine": ("smile", "happy"),
    ]

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        SkeletalAnimation.registerComponents()
        fixedStep = env["ENGINE_SCREENSHOT"] != nil
        close = env["FACE_VIEW"] == "close"

        root = FileManager.default.temporaryDirectory.appendingPathComponent("Face8CScene-\(UUID().uuidString)", isDirectory: true)
        let project = try Project.create(at: root, name: "Faces")
        database = AssetDatabase(project: project)
        var avaBuild = CharacterBuild(template: .humanoid)
        avaBuild.colors = CharacterColors(skin: Vec3(0.86, 0.66, 0.54), body: Vec3(0.55, 0.22, 0.25), legs: Vec3(0.2, 0.22, 0.3), eyes: Vec3(0.2, 0.35, 0.5))
        let avaID = try database.createCharacter(avaBuild, at: "Characters/ava.character")
        var boBuild = CharacterBuild(template: .humanoid)
        boBuild.style = .toy
        boBuild.colors = CharacterColors(skin: Vec3(0.55, 0.78, 0.6), body: Vec3(0.95, 0.7, 0.25), legs: Vec3(0.3, 0.3, 0.35), eyes: Vec3(0.1, 0.1, 0.12))
        let boID = try database.createCharacter(boBuild, at: "Characters/bo.character")
        let talk = DialogueAsset(start: "hello", speakers: [DialogueSpeaker(id: "ava", name: "Ava"), DialogueSpeaker(id: "bo", name: "Bo")], nodes: [
            DialogueNode(id: "hello", speaker: "ava", text: "Hello there! Lovely morning for a walk, isn't it?", next: "startled"),
            DialogueNode(id: "startled", speaker: "bo", text: "Oh! You startled me. I thought nobody came this way.", next: "river"),
            DialogueNode(id: "river", speaker: "ava", text: "I come here every day to watch the river.", next: "work"),
            DialogueNode(id: "work", speaker: "bo", text: "I wish I had time for that. Work, work, work.", next: "stay"),
            DialogueNode(id: "stay", speaker: "ava", text: "Then stay a while. Nobody will miss you for an hour.", next: "fine"),
            DialogueNode(id: "fine", speaker: "bo", text: "Fine, you win. Show me this famous river.", next: "end"),
            DialogueNode(id: "end", type: .end),
        ])
        _ = try database.createDialogue(talk, at: "Talk.dialogue")
        database.refreshAsync()
        database.waitForAll()
        sceneRenderer.assets = database

        cameraEntity = world.spawn(Transform.looking(from: Vec3(0, 1.6, 1.6), at: Vec3(0, 1.5, 0)),
                                   Camera(fovY: .pi / 6, near: 0.05, far: 100, clearColor: Vec4(Self.sky, 1)))
        world.spawn(Name("Environment"), SceneEnvironment(skyColor: Self.sky, groundColor: Vec3(0.32, 0.3, 0.26), ambientIntensity: 0.6,
                                                          fogColor: Self.sky, fogDensity: 0.01))
        world.spawn(Transform(rotation: .lookRotation(forward: -normalize(Vec3(0.3, 0.7, 0.9)))),
                    DirectionalLight(color: Vec3(1, 0.95, 0.88), intensity: 2.6, shadowExtent: 3, shadowCenter: Vec3(0, 1.2, 0)))
        world.spawn(Transform(rotation: .lookRotation(forward: -normalize(Vec3(-0.8, 0.3, 0.4)))),
                    DirectionalLight(color: Vec3(0.75, 0.82, 1), intensity: 0.7))
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.36, 0.42, 0.3, 1), roughness: 0.95), key: "face.ground")
        world.spawn(Transform(position: Vec3(0, -0.5, 0), scale: Vec3(30, 1, 30)), Name("Ground"),
                    MeshRenderer(mesh: .cube, material: MaterialHandle("face.ground"), castsShadows: false))

        // Ava on the left turned toward Bo on the right.
        let world = self.world, database = self.database
        func place(_ id: AssetID, at x: Float, yaw: Float) throws -> Entity {
            guard let prefab = database.prefab(AssetReference(id)), let placed = world.instantiate(prefab).first else {
                throw Face8CSceneError(message: "the character \(id) didn't import")
            }
            world.add(Transform(position: Vec3(x, 0, 0), rotation: Quat(angle: yaw, axis: Vec3(0, 1, 0))), to: placed)
            return placed
        }
        ava = try place(avaID, at: -0.32, yaw: 0.45)
        bo = try place(boID, at: 0.34, yaw: -0.5)
        world.add(DialoguePlayer(dialogue: "Talk.dialogue", autoStart: true, subtitles: true), to: ava)

        world.addSceneAnimationSystem(assets: { [database] in database })
        world.addDialogueSystem(assets: { [database] in database })
        shapes = world.addBlendShapes(assets: { [database] in database })
        faces = world.addFaces(assets: { [database] in database })
        world.propagateTransforms()

        // Faces lip-sync on their own; the demo only sets the moods.
        let ava = self.ava, bo = self.bo
        listener = world.dialogues?.onLine { [weak self] _, line in
            guard let self, let line else { return }
            self.line = "\(line.speakerID): \(line.text)"
            let mood = Self.moods[line.node] ?? ("neutral", "neutral")
            let (speaker, other) = line.speakerID == "ava" ? (ava, bo) : (bo, ava)
            self.world.modify(Face.self, for: speaker) { $0.expression = mood.speaker }
            self.world.modify(Face.self, for: other) { $0.expression = mood.listener }
        }
        let start = env["FACE_TIME"].flatMap(Float.init) ?? (fixedStep ? 2.0 : 0)
        for _ in 0..<Int(start * 60) { world.update(dt: 1.0 / 60) }
    }

    // The listener goes with the world (and the scene).
    deinit { try? FileManager.default.removeItem(at: root) }

    var initialView: OrbitView {
        close ? OrbitView(yaw: 0.45, pitch: 0.02, distance: 2, target: Vec3(-0.29, 1.6, 0.05))
              : OrbitView(yaw: 0, pitch: 0.05, distance: 2, target: Vec3(0, 1.5, 0))
    }
    var lighting: Lighting { Lighting(fogColor: Self.sky, shadowExtent: 3) }

    var status: String {
        let speaking = [("Ava", ava), ("Bo", bo)].filter { faces.isSpeaking($0.1) }.map(\.0)
        let expression = world.get(Face.self, for: ava)?.expression ?? "-"
        return "\(line.isEmpty ? "..." : line)  |  speaking: \(speaking.isEmpty ? "nobody" : speaking.joined(separator: ", ")), Ava \(expression) [X], restart [R], \(shapes.uploadedVertices) vertices updated"
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        // The demo's orbit stays 2 m out or more: come closer for faces.
        let orbitEye = target + (orbitEye - target) * (close ? 0.32 : 0.85)
        orbit = (orbitEye, target)
        return ViewCamera(eye: orbitEye, target: target, near: 0.03)
    }

    func update(input: Input, dt: Float, time: Float) {
        if input.wasPressed(.r) {
            _ = world.dialogues?.start(ava)
        }
        if input.wasPressed(.x) {
            let names = FaceExpressions.presetNames
            manual = (manual + 1) % names.count
            world.modify(Face.self, for: ava) { $0.expression = names[manual] }
        }
        // The conversation starts over a moment after it ends.
        if world.dialogues?.runner(for: ava) == nil, !faces.isSpeaking(bo) {
            _ = world.dialogues?.start(ava)
        }
        world.update(dt: fixedStep ? 1.0 / 60 : Double(dt))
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
