import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// NPC perception and utility AI (Roadmap 7B): five guards run the stock utility "guard" brain
/// (`Brain.preset(.guardian)`: patrol, investigate, search, chase and attack) with a
/// `Perception` each (a 100° sight cone tested for line of sight against the walls, hearing,
/// and a memory that fades over 8 s). A thief walks a loop through the yard and throws a bottle
/// every 7 seconds (B throws one now): guards hear it and go to look, spot the thief in their
/// cones, chase it, and when it slips out of sight search around where they last saw it until
/// they forget. A guard that reaches the thief catches it and it starts over.
/// The guards' color is what they do (green patrol, gold investigate, orange search, red
/// attack); their cones are tinted by awareness, with a line to what they remember. Seeded, so
/// a run repeats exactly. R resets.
final class Brain7BScene: DemoScene {
    static let name = "brain7b"
    static let summary = "NPC perception and utility AI: guards with sight cones, hearing and fading memory patrol, investigate noises, search and chase a thief"

    private var world = World()
    private var physics = PhysicsWorld()
    private let sceneRenderer: SceneRenderer
    private let debug = DebugDraw()
    private var guards: [Entity] = []
    private var bodies: [Entity] = []
    private var cameraEntity = Entity.invalid
    private var orbit: (eye: Vec3, target: Vec3)?
    private var thief = Entity.invalid
    private var thiefLeg = 0
    private var nextBottle: Float = 3
    private var clock: Float = 0
    private var caught = 0
    private static let brain = "brain7b.guard"
    private static let sky = Vec3(0.6, 0.68, 0.78)
    private static let route: [Vec3] = [Vec3(-17, 0, -17), Vec3(-2, 0, -4), Vec3(17, 0, -17), Vec3(17, 0, 17), Vec3(2, 0, 4), Vec3(-17, 0, 17)]
    private static let actionColors: [String: Vec3] = ["patrol": Vec3(0.35, 0.8, 0.4), "investigate": Vec3(1, 0.8, 0.25),
                                                       "search": Vec3(1, 0.5, 0.15), "attack": Vec3(0.95, 0.25, 0.2)]

    init(renderer: Renderer) throws {
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        sceneRenderer.debugDraw = debug
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.42, 0.44, 0.4, 1), checker: true, roughness: 0.9), key: "floor")
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(1, 1, 1, 1), roughness: 0.6), key: "matte")
        var brain = Brain.preset(.guardian)
        brain.randomness = 0.02
        BrainLibrary.register(brain, as: Self.brain)
        build()
    }

    /// (Re)creates the world.
    private func build() {
        world = World()
        physics = PhysicsWorld()
        world.addPhysics(physics)
        world.addBehaviorTrees(physics: { [unowned self] in physics })
        clock = 0
        nextBottle = 3
        thiefLeg = 0
        caught = 0

        cameraEntity = world.spawn(Transform.looking(from: Vec3(0, 34, 30), at: .zero), Camera(fovY: .pi / 3.5, near: 0.3, far: 300, clearColor: Vec4(Self.sky, 1)))
        _ = world.spawn(SceneEnvironment(skyColor: Self.sky, groundColor: Vec3(0.3, 0.28, 0.25), fogColor: Self.sky, fogDensity: 0.004))
        _ = world.spawn(Transform(rotation: .lookRotation(forward: -Vec3(0.4, 0.8, 0.3))), DirectionalLight(intensity: 1.5, shadowExtent: 40))
        _ = world.spawn(Transform(position: Vec3(0, -0.5, 0), scale: Vec3(48, 1, 48)),
                        MeshRenderer(mesh: .cube, material: MaterialHandle("floor"), castsShadows: false),
                        Collider(.box(Vec3(repeating: 0.5)), friction: 0.7))
        world.spawn(Name("Yard"), Transform(position: Vec3(0, 1, 0)), NavigationArea(size: Vec3(44, 6, 44)))
        // Walls the guards can't see through (and walk around).
        let walls: [(Vec3, Vec3)] = [(Vec3(-6, 1.25, -9), Vec3(8, 2.5, 0.6)), (Vec3(7, 1.25, 9), Vec3(8, 2.5, 0.6)),
                                     (Vec3(-10, 1.25, 4), Vec3(0.6, 2.5, 7)), (Vec3(11, 1.25, -4), Vec3(0.6, 2.5, 7)),
                                     (Vec3(0, 1.25, 0), Vec3(3, 2.5, 3))]
        for (center, size) in walls {
            _ = world.spawn(Transform(position: center, scale: size), MeshRenderer(mesh: .cube, material: MaterialHandle("matte"), tint: Vec3(0.6, 0.58, 0.55)),
                            Collider(.box(Vec3(repeating: 0.5)), friction: 0.6))
        }

        // The guards: the brain's patrol walks a 10 m square around each one's start.
        bodies = []
        let posts = [Vec3(-12, 0, -13), Vec3(12, 0, -12), Vec3(-13, 0, 12), Vec3(13, 0, 13), Vec3(-1, 0, 6)]
        guards = posts.enumerated().map { i, post in
            let guardian = world.spawn(Name("Guard \(i + 1)"), Transform(position: post, rotation: Quat(angle: Float(i) * 1.3, axis: Vec3(0, 1, 0))),
                                       BrainRunner(brain: Self.brain, speed: 2.2, radius: 0.4, seed: i + 1),
                                       Perception(sightRange: 13, fov: 100, memory: 8))
            let body = world.spawn(Transform(position: Vec3(0, 0.9, 0), scale: Vec3(0.6, 1.8, 0.6)), MeshRenderer(mesh: .cube, material: MaterialHandle("matte")))
            let nose = world.spawn(Transform(position: Vec3(0, 1.5, -0.4), scale: Vec3(0.2, 0.2, 0.3)), MeshRenderer(mesh: .cube, material: MaterialHandle("matte"), tint: Vec3(0.15, 0.15, 0.15)))
            _ = world.setParent(body, to: guardian)
            _ = world.setParent(nose, to: guardian)
            bodies.append(body)
            return guardian
        }
        thief = world.spawn(Name("Thief"), Transform(position: Self.route[0]), PerceptionTarget(visibility: 0.8))
        let cloak = world.spawn(Transform(position: Vec3(0, 0.8, 0), scale: Vec3(0.5, 1.6, 0.5)),
                                MeshRenderer(mesh: .cube, material: MaterialHandle("matte"), tint: Vec3(0.3, 0.35, 0.95)))
        _ = world.setParent(cloak, to: thief)
        world.propagateTransforms()
        world.bakeNavigation()
    }

    var initialView: OrbitView { OrbitView(yaw: 0.5, pitch: 0.85, distance: 48, target: Vec3(0, 0, 0)) }
    var lighting: Lighting { Lighting(fogColor: Self.sky) }
    var status: String {
        var counts: [String: Int] = [:]
        for g in guards { counts[world.brainState(of: g)?.action ?? "idle", default: 0] += 1 }
        let doing = counts.keys.sorted().map { "\(counts[$0]!) \($0)" }.joined(separator: ", ")
        return "\(guards.count) guards: \(doing); caught the thief \(caught)× [B throw a bottle, R reset]"
    }

    func update(input: Input, dt: Float, time: Float) {
        if input.wasPressed(.r) { build() }
        clock += dt
        moveThief(dt: dt)
        if input.wasPressed(.b) || clock >= nextBottle {
            nextBottle = clock + 7
            let here = position(thief)
            let ahead = Self.route[(thiefLeg + 1) % Self.route.count]
            let toward = length(ahead - here) > 0.1 ? normalize(ahead - here) : Vec3(1, 0, 0)
            world.reportSound(at: here + Vec3(-toward.z, 0, toward.x) * 6, loudness: 16, tag: "bottle")
        }
        world.update(dt: Double(dt))
        // Caught: a guard attacking within reach sends the thief back to the start.
        for g in guards where world.brainState(of: g)?.action == "attack" && length(flat(position(g) - position(thief))) < 1.6 {
            caught += 1
            thiefLeg = 0
            world.setWorldPosition(thief, Self.route[0])
            break
        }
        for (g, body) in zip(guards, bodies) {
            let color = Self.actionColors[world.brainState(of: g)?.action ?? ""] ?? Vec3(0.7, 0.7, 0.7)
            world.modify(MeshRenderer.self, for: body) { $0.tint = color }
        }
        drawPerception()
    }

    private func position(_ e: Entity) -> Vec3 {
        let c = world.worldMatrix(of: e).c3
        return Vec3(c.x, c.y, c.z)
    }

    private func flat(_ v: Vec3) -> Vec3 { Vec3(v.x, 0, v.z) }

    /// The thief walks its loop at 2.6 m/s.
    private func moveThief(dt: Float) {
        let here = position(thief)
        let goal = Self.route[(thiefLeg + 1) % Self.route.count]
        let offset = flat(goal - here)
        let step = 2.6 * dt
        if length(offset) <= step {
            thiefLeg = (thiefLeg + 1) % Self.route.count
            world.setWorldPosition(thief, goal)
        } else {
            world.setWorldPosition(thief, here + normalize(offset) * step)
        }
    }

    private func drawPerception() {
        debug.removeAll()
        let up = Vec3(0, 1, 0)
        for g in guards {
            guard let settings = world.get(Perception.self, for: g) else { continue }
            let state = world.perceptionState(of: g)
            let awareness = state?.awareness ?? 0
            let color: Vec4 = switch settings.level(awareness) {
            case 2: Vec4(1, 0.3, 0.25, 1)
            case 1: Vec4(1, 0.8, 0.25, 1)
            default: Vec4(0.45, 0.9, 0.45, 0.8)
            }
            let m = world.worldMatrix(of: g)
            let eye = Vec3(m.c3.x, m.c3.y + 0.1, m.c3.z)
            var forward = -Vec3(m.c2.x, 0, m.c2.z)
            forward = length(forward) > 1e-5 ? normalize(forward) : Vec3(0, 0, -1)
            let half = settings.fov * .pi / 360
            func direction(_ a: Float) -> Vec3 { Vec3(forward.x * cos(a) - forward.z * sin(a), 0, forward.x * sin(a) + forward.z * cos(a)) }
            var previous = eye + direction(-half) * settings.sightRange
            debug.line(eye, previous, color: color)
            for i in 1...16 {
                let p = eye + direction(-half + 2 * half * Float(i) / 16) * settings.sightRange
                debug.line(previous, p, color: color)
                previous = p
            }
            debug.line(eye, previous, color: color)
            if let top = state?.top {
                debug.line(eye + up, top.position + up * 0.1, color: color)
                debug.sphere(center: top.position + up * 0.1, radius: 0.25, color: color, segments: 10)
            }
        }
        let now = world.perception.clock
        for sound in world.perception.sounds where now - sound.time < 1.5 {
            debug.circle(center: sound.position + up * 0.05, normal: up, radius: sound.loudness, color: Vec4(0.45, 0.7, 1, Float(1 - (now - sound.time) / 1.5)), segments: 48)
        }
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        if let orbit {
            world.add(Transform.looking(from: orbit.eye, at: orbit.target), to: cameraEntity)
            world.propagateTransforms()
        }
        sceneRenderer.renderOffscreen(world: world, engine: engine, frame: frame)
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        orbit = (orbitEye, target)
        return ViewCamera(eye: orbitEye, target: target, near: 0.3)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws {
        sceneRenderer.draw(pass)
    }
}
