import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Weapons and projectiles (Roadmap 6B) on a firing range, seen from the shooter's eyes. Four
/// weapons are registered in code from `WeaponExamples` (pistol, assault rifle, pump shotgun,
/// longbow; their ammo items cleared, so the `Weapon` component's endless reserve feeds them)
/// and the shooter is an entity with a `Weapon` component (`playerInput`) under
/// `world.addGameplay(input:physics:)`: the "weapons" system reads the fire / aimDownSights /
/// reload actions and aims along the camera. Targets have `Health`, a body `Hurtbox` and a head
/// `Hurtbox` (×2 damage); they show their health and stand up again after dying. A thin wall
/// (a 5 cm `Collider`) stands in front of one target: hitscan rays stop on it, and the bow's
/// arrows (physics bodies with continuous collision, dropping with gravity) stick in it instead
/// of tunnelling through. Tracers and impacts are drawn from the weapon events.
///
/// Keys: left mouse fires (drag or WASD / arrows to look), right mouse aims down sights (a
/// narrower cone), R reloads, Z / X / C / B pick the pistol, rifle, shotgun and bow (the number
/// keys switch demo scenes), T cycles them, H shows the hurtboxes, Backspace resets the range. Until you fire or pick a
/// weapon an attract loop shoots each weapon in turn (and under ENGINE_SCREENSHOT, which is
/// deterministic: fixed seeds and a fixed step).
final class FiringRangeScene: DemoScene {
    static let name = "firing6b"
    static let summary = "Weapons 6B: a firing range with a pistol, rifle, shotgun and bow; recoil, spread, head shots, projectiles stopped by a thin wall"

    private struct Target {
        var entity: Entity
        var label: Entity
        var deadFor: Float = 0
    }

    private static let weapons: [(key: String, path: String, definition: WeaponDefinition)] = [
        ("pistol", WeaponExamples.pistol), ("assaultRifle", WeaponExamples.assaultRifle), ("shotgun", WeaponExamples.shotgun),
        ("bow", WeaponExamples.bow),
    ].map { key, definition in
        var d = definition
        d.ammo.item = ""   // no inventory here: the Weapon component's reserve (-1: endless) feeds it
        return (key, "Weapons6B/\(key).weapon", d)
    }

    private static let sky = Vec3(0.62, 0.7, 0.8)
    private static let eyeHeight: Float = 1.6
    private static let fovY: Float = .pi / 3.2

    private let sceneRenderer: SceneRenderer
    private let debug = DebugDraw()
    private var world = World()
    private var physics = PhysicsWorld()
    private var gameplay: GameplaySystems?
    private var input: Input?
    private var shooter = Entity.invalid
    private var cameraEntity = Entity.invalid
    private var targets: [Target] = []
    private var selected = 1
    private var processed = 0
    private var hits = 0
    private var headShots = 0
    private var stopped = 0
    private var showHurtboxes = false
    /// The attract loop runs until the player fires or picks a weapon.
    private var attract = true
    private var clock: Float = 0
    private var look = (eye: Vec3(0, eyeHeight, 0), direction: Vec3(0, 0, -1))

    init(renderer: Renderer) throws {
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        sceneRenderer.debugDraw = debug
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.42, 0.4, 0.36, 1), checker: true, roughness: 0.9), key: "range.floor")
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(1, 1, 1, 1), roughness: 0.6), key: "range.matte")
        try sceneRenderer.registerMaterial(Material(baseColor: Vec4(0.8, 0.82, 0.86, 1), metallic: 1, roughness: 0.3), key: "range.steel")
    }

    // MARK: Building

    /// (Re)creates the range. `input` drives the player's weapon.
    private func build(input: Input?) {
        self.input = input
        world = World()
        physics = PhysicsWorld()
        world.addPhysics(physics)
        gameplay = world.addGameplay(input: input, physics: { [unowned self] in physics })
        for weapon in Self.weapons { world.weapons.register(weapon.definition, as: weapon.path) }
        processed = world.weapons.lastSequence
        hits = 0
        headShots = 0
        stopped = 0
        clock = 0
        attract = true
        selected = 1
        targets = []
        debug.removeAll()
        sceneRenderer.resetMotion()

        cameraEntity = world.spawn(Transform(position: look.eye), Camera(fovY: Self.fovY, near: 0.05, far: 200, clearColor: Vec4(Self.sky, 1)))
        // A rifle-ish shape at the lower right of the view.
        let gun = world.spawn(Transform(position: Vec3(0.22, -0.2, -0.45), scale: Vec3(0.05, 0.07, 0.42)), Name("Viewmodel"),
                              MeshRenderer(mesh: .cube, material: MaterialHandle("range.steel"), castsShadows: false))
        _ = world.setParent(gun, to: cameraEntity)
        _ = world.spawn(SceneEnvironment(skyColor: Self.sky, groundColor: Vec3(0.32, 0.3, 0.27), fogColor: Self.sky, fogDensity: 0.006))
        _ = world.spawn(Transform(rotation: .lookRotation(forward: -Vec3(0.4, 0.85, 0.3))),
                        DirectionalLight(intensity: 1.6, shadowExtent: 26, shadowCenter: Vec3(0, 1, -14)))
        box("Floor", at: Vec3(0, -0.5, -20), size: Vec3(30, 1, 60), material: "range.floor", tint: Vec3(1, 1, 1))
        // Lane dividers and a backstop.
        for x: Float in [-6, 6] { box("Divider", at: Vec3(x, 0.6, -18), size: Vec3(0.2, 1.2, 36), tint: Vec3(0.5, 0.42, 0.32)) }
        box("Backstop", at: Vec3(0, 3, -38), size: Vec3(12.4, 6, 1), tint: Vec3(0.45, 0.4, 0.34))
        box("Bench", at: Vec3(0, 0.5, -0.9), size: Vec3(3, 1, 0.5), tint: Vec3(0.5, 0.36, 0.24))
        // The thin wall: 5 cm of plywood in front of the right-hand target.
        box("Thin Wall", at: Vec3(3, 1.2, -13), size: Vec3(2.2, 2.4, 0.05), tint: Vec3(0.85, 0.75, 0.55))

        // The shooter: aims from 1.6 m above its feet along the camera.
        shooter = world.spawn(Transform(), Name("Shooter"),
                              Weapon(weapon: Self.weapons[selected].path, reserve: -1, aimHeight: Self.eyeHeight, playerInput: false, seed: 6))

        for (i, spot) in [Vec3(-3.5, 0, -9), Vec3(0, 0, -16), Vec3(3, 0, -17), Vec3(-1.5, 0, -28)].enumerated() {
            targets.append(spawnTarget("Target \(i + 1)", at: spot))
        }
        world.propagateTransforms()
        // Pre-roll into the bow's turn, so the first frame (and the screenshot) shows arrows in the thin wall.
        let step: Float = 1.0 / 60
        for _ in 0..<Int(14.2 / step) { advance(step) }
    }

    private func spawnTarget(_ name: String, at position: Vec3) -> Target {
        let root = world.spawn(Transform(position: position), Name(name), Health(max: 150, team: "targets"),
                               Hurtbox(shape: .capsule(from: Vec3(0, 0.3, 0), to: Vec3(0, 1.3, 0), radius: 0.32), region: "body"))
        let body = world.spawn(Transform(position: Vec3(0, 0.8, 0), scale: Vec3(0.64, 0.8, 0.64)), Name("Body"),
                               MeshRenderer(mesh: .capsule, material: MaterialHandle("range.matte"), tint: Vec3(0.85, 0.85, 0.82)))
        let head = world.spawn(Transform(position: Vec3(0, 1.65, 0)), Name("Head"),
                               Hurtbox(shape: .sphere(radius: 0.17), region: "head", multiplier: 2))
        let headMesh = world.spawn(Transform(scale: Vec3(repeating: 0.34)), Name("Head Mesh"),
                                   MeshRenderer(mesh: .sphere, material: MaterialHandle("range.matte"), tint: Vec3(0.9, 0.3, 0.25)))
        _ = world.setParent(body, to: root)
        _ = world.setParent(head, to: root)
        _ = world.setParent(headMesh, to: head)
        box("Stand", at: position + Vec3(0, 0.05, 0), size: Vec3(0.8, 0.1, 0.8), tint: Vec3(0.3, 0.3, 0.32))
        let label = world.spawn(Transform(position: position + Vec3(0, 2.2, 0)), Name("\(name) HP"),
                                TextMesh("150", size: 0.3, color: Vec3(1, 1, 1), emissiveColor: Vec3(0.3, 1, 0.4), emissiveStrength: 1.2,
                                         outlineWidth: 0.12, outlineColor: Vec3(0.05, 0.05, 0.08), billboard: true))
        return Target(entity: root, label: label)
    }

    @discardableResult
    private func box(_ name: String, at position: Vec3, size: Vec3, material: String = "range.matte", tint: Vec3) -> Entity {
        world.spawn(Transform(position: position, scale: size), Name(name),
                    MeshRenderer(mesh: .cube, material: MaterialHandle(material), tint: tint),
                    Collider(.box(Vec3(repeating: 0.5)), friction: 0.8))
    }

    // MARK: Playing

    private func select(_ index: Int) {
        selected = (index + Self.weapons.count) % Self.weapons.count
        world.modify(Weapon.self, for: shooter) { $0.weapon = Self.weapons[selected].path }
    }

    private func takeControl() {
        guard attract, input != nil else { return }
        attract = false
        world.setTrigger(false, for: shooter)
        world.modify(Weapon.self, for: shooter) { $0.playerInput = true }
    }

    /// The attract loop: each weapon for 4 s at its own target (the bow at the one behind the wall).
    private func runAttract() {
        let phase = Int(clock / 4) % Self.weapons.count
        if phase != selected { select(phase) }
        let t = clock.truncatingRemainder(dividingBy: 4)
        let aims = [targets[0], targets[1], targets[0], targets[2]]
        let target = world.worldMatrix(of: aims[phase].entity)
        let aimPoint = Vec3(target.c3.x, target.c3.y + (phase == 0 ? 1.62 : 1.0), target.c3.z)
        look.direction = normalize(aimPoint - look.eye)
        world.aimWeapon(shooter, origin: look.eye, direction: look.direction)
        let held: Bool
        switch Self.weapons[phase].key {
        case "assaultRifle": held = t > 0.3 && t < 2.6
        case "bow": held = t.truncatingRemainder(dividingBy: 1.6) < 1.0
        default: held = t.truncatingRemainder(dividingBy: 0.5) < 0.1
        }
        world.setTrigger(held, for: shooter)
    }

    private func advance(_ dt: Float) {
        clock += dt
        if attract { runAttract() }
        world.add(Transform.looking(from: look.eye, at: look.eye + look.direction), to: cameraEntity)
        world.propagateTransforms()
        debug.beginFrame(dt: dt)
        world.update(dt: Double(dt))
        drawEvents()
        for i in targets.indices {
            guard let health = world.get(Health.self, for: targets[i].entity) else { continue }
            if health.dead {
                targets[i].deadFor += dt
                if targets[i].deadFor > 2 {
                    world.modify(Health.self, for: targets[i].entity) { $0.current = $0.max; $0.dead = false }
                    targets[i].deadFor = 0
                }
            }
            world.modify(TextMesh.self, for: targets[i].label) { $0.text = health.dead ? "Down!" : String(format: "%.0f", health.current) }
        }
        // Rounds in flight.
        for projectile in world.weapons.projectilesInFlight {
            debug.sphere(center: projectile.position, radius: 0.05, color: Vec4(1, 0.85, 0.3, 1))
        }
        if showHurtboxes { CombatSystem.drawDebug(world, into: debug) }
    }

    /// Tracers to where each pellet stopped, impact marks, hit markers; counts hits and walls.
    private func drawEvents() {
        let events = Array(world.weapons.events(after: processed))
        processed = world.weapons.lastSequence
        var ends: [String: Vec3] = [:]
        for event in events where event.kind == .hit || event.kind == .impact { ends["\(event.shot).\(event.pellet)"] = event.point }
        for event in events {
            switch event.kind {
            case .fired:
                let weapon = world.weapons.definition(event.weapon)
                guard weapon?.delivery == .hitscan else { continue }
                let muzzle = event.origin + Vec3(0, -0.15, 0)
                for (pellet, direction) in event.directions.enumerated() {
                    let end = ends["\(event.shot).\(pellet)"] ?? event.origin + direction * min(weapon?.range ?? 60, 60)
                    debug.line(muzzle, end, color: Vec4(1, 0.9, 0.5, 0.8), duration: 0.08)
                }
            case .hit:
                hits += 1
                if event.region == "head" { headShots += 1 }
                debug.sphere(center: event.point, radius: 0.05, color: event.region == "head" ? Vec4(1, 0.2, 0.2, 1) : Vec4(1, 0.6, 0.2, 1), duration: 0.6)
            case .impact:
                if world.get(Name.self, for: event.entity ?? .invalid)?.value == "Thin Wall" { stopped += 1 }
                debug.sphere(center: event.point, radius: 0.06, color: Vec4(0.95, 0.95, 1, 1), duration: 4)
            default:
                break
            }
        }
    }

    // MARK: DemoScene

    var initialView: OrbitView { OrbitView(yaw: 0, pitch: 0, distance: 5, target: Vec3(0, Self.eyeHeight, 0)) }
    var lighting: Lighting { Lighting(fogColor: Self.sky, shadowExtent: 26) }

    var status: String {
        guard let s = world.weaponStatus(of: shooter) else { return "" }
        return "\(s.name) \(s.loaded)/\(s.magazine)\(s.reloading ? " reloading" : ""), \(hits) hits, \(headShots) head, \(stopped) stopped by the wall"
            + (attract ? " [attract: fire or Z/X/C/B to play]" : "")
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        // The orbit's view direction becomes the shooter's look (drag or WASD to aim).
        if !attract {
            let d = target - orbitEye
            if length(d) > 1e-4 { look.direction = normalize(d) }
        }
        return ViewCamera(eye: look.eye, target: look.eye + look.direction, fovY: Self.fovY, near: 0.05)
    }

    func update(engine: Engine, dt: Float, time: Float) {
        let input = engine.input
        if gameplay == nil { build(input: input) }
        if input.wasPressed(.left as MouseButton) { takeControl() }
        let picks: [Key] = [.z, .x, .c, .b]
        for (i, key) in picks.enumerated() where input.wasPressed(key) {
            takeControl()
            select(i)
        }
        if input.wasPressed(.t) {
            takeControl()
            select(selected + 1)
        }
        if input.wasPressed(.h) { showHurtboxes.toggle() }
        if input.wasPressed(.backspace) { build(input: input) }
        advance(dt)
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        sceneRenderer.renderOffscreen(world: world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws { sceneRenderer.draw(pass) }

    /// A crosshair whose gap is the spread cone, and the ammo counter.
    func drawUI(_ ui: UIDrawList) {
        let size = ui.size
        let status = world.weaponStatus(of: shooter)
        let pixelsPer = { (degrees: Float) in tanf(degrees * .pi / 180) / tanf(Self.fovY / 2) * size.y / 2 }
        // The crosshair climbs with the recoil (the camera doesn't kick: the shots do) and opens with the spread.
        let recoil = attract ? Vec2.zero : (status?.recoil ?? .zero)
        let center = Vec2(size.x / 2 + pixelsPer(recoil.y), size.y / 2 - pixelsPer(recoil.x))
        let cone = status?.spread ?? 0
        let gap = max(pixelsPer(cone), 4)
        let color = UIColor(1, 1, 1, 0.9)
        ui.drawLine(from: center + Vec2(gap, 0), to: center + Vec2(gap + 10, 0), width: 2, color: color)
        ui.drawLine(from: center - Vec2(gap, 0), to: center - Vec2(gap + 10, 0), width: 2, color: color)
        ui.drawLine(from: center + Vec2(0, gap), to: center + Vec2(0, gap + 10), width: 2, color: color)
        ui.drawLine(from: center - Vec2(0, gap), to: center - Vec2(0, gap + 10), width: 2, color: color)
        ui.drawText("Fire: left mouse (drag / WASD to look) · Aim: right mouse · Reload: R · Z X C B or T: weapon · H: hurtboxes",
                    at: Vec2(16, 12), size: 14, color: UIColor(1, 1, 1, 0.85))
        guard let status else { return }
        var line = "\(status.name)   \(status.loaded) / \(status.magazine)"
        if status.reloading { line += String(format: "   reloading %.0f%%", status.reloadProgress * 100) }
        if status.charging { line += String(format: "   draw %.0f%%", status.charge * 100) }
        ui.drawText(line, at: Vec2(16, size.y - 64), size: 22, color: .white)
        ui.drawText(String(format: "spread %.2f°   recoil %.1f° up   %d hits, %d head shots, %d stopped by the wall", cone, status.recoil.x,
                           hits, headShots, stopped), at: Vec2(16, size.y - 34), size: 14, color: UIColor(1, 1, 1, 0.75))
        if attract {
            ui.drawText("Attract loop: fire or pick a weapon to play", at: Vec2(size.x - 360, 34), size: 14, color: UIColor(1, 0.85, 0.4, 1))
        }
    }
}
