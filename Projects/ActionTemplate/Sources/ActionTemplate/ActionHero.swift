import Engine
import Foundation

// The player: a Character Builder character (Characters/Hero.character: a sword and a blaster
// on its hands, a groomed haircut, a cloth cape, foot and look IK, a ragdoll, hurtboxes and a
// sword hitbox) walked by a `CharacterController`. Each frame this script
//
// - moves it relative to the camera (the scene's third-person `CameraRig` orbits with the mouse
//   and the right stick), running by default and walking with Shift, turning toward where it
//   goes, and jumping;
// - picks the nearest living enemy within `lockRange` as a soft lock, which attacks turn to face;
// - melee: the Animator's `attack` trigger plays the swing, and the character's hitbox track
//   (the sword, during the swing) deals the damage through the combat system;
// - ranged: aims the `Weapon` (Weapons/Blaster.weapon, Roadmap 6B) at the locked enemy's chest
//   and holds its trigger while fire is held; the weapons system fires, reloads and points the
//   aim IK;
// - the ability: casts Abilities/Shockwave.ability (a cone in front: damage and knockback);
// - keeps the HUD's values (UI/HUD.ui) and notices winning (every enemy down) and losing.
//
// Enemies die into ragdolls on their own (`Health.ragdollOnDeath`); see Grunt.swift for them.

/// The arena's hero; see the notes at the top of the file.
public struct ActionHero: Script, Equatable, Sendable {
    public static var fieldHints: [String: FieldHints] {
        ["runSpeed": FieldHints(range: 0...15, step: 0.1, tooltip: "Running speed, m/s"),
         "walkSpeed": FieldHints(range: 0...15, step: 0.1, tooltip: "Speed while walk is held, m/s"),
         "turnRate": FieldHints(range: 0...40, step: 0.5, tooltip: "How fast it turns toward where it moves, radians a second"),
         "lockRange": FieldHints(range: 0...50, step: 0.5, tooltip: "Enemies within this many meters can be locked on to"),
         "faceRange": FieldHints(range: 0...50, step: 0.5, tooltip: "Melee and the ability turn to face the locked enemy within this range"),
         "ability": FieldHints(tooltip: "The .ability the ability button casts"),
         "health": FieldHints(readOnly: true), "enemiesLeft": FieldHints(readOnly: true), "lockTarget": FieldHints(readOnly: true),
         "swings": FieldHints(readOnly: true), "shots": FieldHints(readOnly: true), "casts": FieldHints(readOnly: true),
         "won": FieldHints(readOnly: true), "defeated": FieldHints(readOnly: true), "paused": FieldHints(readOnly: true)]
    }

    // Tuning.
    public var runSpeed: Float = 5.5
    public var walkSpeed: Float = 2.2
    public var turnRate: Float = 12
    public var lockRange: Float = 16
    public var faceRange: Float = 4
    public var ability = "Abilities/Shockwave.ability"

    // State (read-only in the inspector; the playtests check these).
    public var health: Float = 0
    public var enemiesLeft = 0
    public var lockTarget = ""
    public var swings = 0
    public var shots = 0
    public var casts = 0
    public var won = false
    public var defeated = false
    public var paused = false

    var yaw: Float?
    var meleeButton = ButtonEdge()
    var abilityButton = ButtonEdge()
    var reloadButton = ButtonEdge()
    var jumpButton = ButtonEdge()
    var firing = false

    public init() {}

    public mutating func start(_ context: ScriptContext) {
        let forward = context.transform.rotation * Vec3(0, 0, 1)
        yaw = atan2(forward.x, forward.z)
        refreshHUD(context)
    }

    public mutating func update(_ context: ScriptContext) {
        let world = context.world
        let me = context.entity
        paused = world.gameUI?.menuController.isPaused ?? false
        guard let life = context.get(Health.self) else { return }
        health = life.current
        let enemies = Self.enemies(of: me, in: world)
        enemiesLeft = enemies.count
        if !won && enemiesLeft == 0 {
            won = true
            context.log("Arena cleared")
        }
        if life.dead && !defeated {
            defeated = true
            context.log("Defeated")
        }
        defer { refreshHUD(context) }
        guard !paused, !defeated else {
            stop(context)
            return
        }

        let input = context.input
        let position = context.transform.position
        let target = enemies.filter { length(flat($0.position - position)) <= lockRange }
            .min { length($0.position - position) < length($1.position - position) }
        lockTarget = target.flatMap { world.get(Name.self, for: $0.entity)?.value } ?? ""

        // Attacks.
        let attacking = context.get(Animator.self)?.currentState == "attack"
        if meleeButton.pressed(ActionInput.isDown(ActionInput.melee, in: input)) && !attacking {
            if let target, length(flat(target.position - position)) <= faceRange { face(target.position, context) }
            context.modify(Animator.self) { $0.setTrigger("attack") }
            swings += 1
        }
        if abilityButton.pressed(ActionInput.isDown(ActionInput.ability, in: input)) {
            if let target, length(flat(target.position - position)) <= faceRange + 2 { face(target.position, context) }
            if world.cast(ability, by: me).failure == nil {
                casts += 1
            }
        }
        let fireDown = ActionInput.isDown(ActionInput.fire, in: input)
        if fireDown {
            // Aim from the chest at the locked enemy's chest, else straight ahead.
            let eye = position + Vec3(0, 1.35, 0)
            var direction = context.transform.rotation * Vec3(0, 0, 1)
            if let target {
                face(target.position, context)
                direction = target.position + Vec3(0, 1.0, 0) - eye
            }
            world.aimWeapon(me, origin: eye, direction: direction)
        }
        if fireDown != firing {
            firing = fireDown
            world.setTrigger(fireDown, for: me)
        }
        if reloadButton.pressed(ActionInput.isDown(ActionInput.reload, in: input)) { world.reloadWeapon(me) }

        // Moving, relative to the camera; standing still mid-swing.
        let stick = ActionInput.move(in: input)
        let (cameraForward, cameraRight) = Self.cameraAxes(in: world, fallback: context.transform.rotation * Vec3(0, 0, 1))
        var direction = cameraForward * stick.y + cameraRight * stick.x
        if attacking { direction = .zero }
        let speed = ActionInput.isDown(ActionInput.walk, in: input) ? walkSpeed : runSpeed
        let velocity = direction * speed
        if length(direction) > 0.05 {
            turn(toward: atan2(direction.x, direction.z), context)
        }
        let jump = jumpButton.pressed(ActionInput.isDown(ActionInput.jump, in: input))
        context.modify(CharacterController.self) {
            $0.moveVelocity = velocity
            if jump { $0.jump = true }
        }
        context.modify(Animator.self) { $0.setFloat("speed", length(velocity)) }
        if jump { context.modify(Animator.self) { $0.setTrigger("jump") } }
    }

    /// Counts shots from the weapon's event log (the weapons system fires them).
    public mutating func lateUpdate(_ context: ScriptContext) {
        shots = context.world.weapons.events.filter { $0.kind == .fired && $0.shooter == context.entity }.count
    }

    // MARK: Helpers

    /// Living units on other teams.
    @MainActor static func enemies(of me: Entity, in world: World) -> [(entity: Entity, position: Vec3)] {
        let team = world.get(Health.self, for: me)?.team ?? ""
        var found: [(entity: Entity, position: Vec3)] = []
        world.query(Health.self) { entity, health in
            guard entity != me, !health.dead, health.current > 0, health.team != team else { return }
            found.append((entity, Transform(matrix: world.worldMatrix(of: entity)).position))
        }
        return found
    }

    /// The live camera's forward and right on the ground.
    @MainActor static func cameraAxes(in world: World, fallback: Vec3) -> (forward: Vec3, right: Vec3) {
        var camera: Entity?
        world.query(Camera.self) { entity, _ in if camera == nil { camera = entity } }
        var forward = fallback
        if let camera {
            let m = world.worldMatrix(of: camera)
            forward = -Vec3(m.c2.x, m.c2.y, m.c2.z)
        }
        forward = flat(forward)
        forward = length(forward) > 1e-4 ? normalize(forward) : Vec3(0, 0, 1)
        return (forward, Vec3(-forward.z, 0, forward.x))
    }

    @MainActor mutating func face(_ point: Vec3, _ context: ScriptContext) {
        let d = flat(point - context.transform.position)
        guard length(d) > 1e-3 else { return }
        yaw = atan2(d.x, d.z)
        context.transform.rotation = Quat(angle: yaw ?? 0, axis: Vec3(0, 1, 0))
    }

    @MainActor mutating func turn(toward wanted: Float, _ context: ScriptContext) {
        var current = yaw ?? wanted
        var delta = wanted - current
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        let step = turnRate * context.dt
        current += max(-step, min(step, delta))
        yaw = current
        context.transform.rotation = Quat(angle: current, axis: Vec3(0, 1, 0))
    }

    @MainActor func stop(_ context: ScriptContext) {
        context.modify(CharacterController.self) { $0.moveVelocity = .zero }
        context.modify(Animator.self) { $0.setFloat("speed", 0) }
        if firing { context.world.setTrigger(false, for: context.entity) }
    }

    @MainActor func refreshHUD(_ context: ScriptContext) {
        guard let ui = context.world.gameUI else { return }
        let world = context.world
        if let life = context.get(Health.self) {
            ui.set("health", Int(life.current.rounded(.up)))
            ui.set("maxHealth", Int(life.max))
        }
        ui.set("enemies", enemiesLeft)
        if let status = world.weaponStatus(of: context.entity) {
            ui.set("ammo", status.reloading ? "reloading" : "\(status.loaded)")
            ui.set("magazine", status.magazine)
        }
        let cooldown = world.cooldownRemaining(ability, of: context.entity)
        ui.set("shockwave", cooldown > 0 ? String(format: "%.1f s", cooldown) : "Ready")
        ui.set("message", won ? "Arena cleared!" : defeated ? "Defeated" : "")
    }
}

/// `v` on the ground plane.
func flat(_ v: Vec3) -> Vec3 { Vec3(v.x, 0, v.z) }
