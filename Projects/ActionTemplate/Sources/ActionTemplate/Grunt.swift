import Engine
import Foundation

// An enemy: a Character Builder character (Characters/Grunt.character: hurtboxes, a punch
// hitbox, a ragdoll, foot and look IK) run by a behavior tree (AI/Grunt.behavior: chase the hero
// when near, punch when close). The tree steers the `CharacterController` and plays the
// Animator's `attack` state, whose hitbox track deals the damage. This script does what the tree
// leaves to the body:
//
// - faces where it walks, or the hero while it stands and fights (the tree's own turning is off,
//   `turnSpeed: 0`, because trees turn -Z toward their goal and characters face +Z);
// - feeds the walk / run blend (`speed`);
// - stops the tree and the feet when it dies; `Health.ragdollOnDeath` turns the body into a
//   ragdoll.

/// A behavior-tree enemy's body; see the notes at the top of the file.
public struct Grunt: Script, Equatable, Sendable {
    public static var fieldHints: [String: FieldHints] {
        ["turnRate": FieldHints(range: 0...40, step: 0.5, tooltip: "How fast it turns, radians a second"),
         "faceRange": FieldHints(range: 0...20, step: 0.5, tooltip: "Standing within this many meters of its target, it turns to face it"),
         "health": FieldHints(readOnly: true), "dead": FieldHints(readOnly: true), "attacks": FieldHints(readOnly: true)]
    }

    public var turnRate: Float = 8
    public var faceRange: Float = 3
    public var health: Float = 0
    public var dead = false
    public var attacks = 0
    var yaw: Float?

    public init() {}

    public mutating func update(_ context: ScriptContext) {
        guard let life = context.get(Health.self) else { return }
        health = life.current
        if dead { return }
        if life.dead {
            dead = true
            context.modify(BehaviorTreeRunner.self) { $0.isRunning = false }
            context.modify(CharacterController.self) { $0.moveVelocity = .zero }
            context.log("\(context.get(Name.self)?.value ?? "Grunt") is down")
            return
        }
        if let state = context.get(BehaviorTreeState.self) {
            attacks += state.events.filter { $0.name == "attack" }.count
        }
        let velocity = flat(context.get(CharacterController.self)?.moveVelocity ?? .zero)
        context.modify(Animator.self) { $0.setFloat("speed", length(velocity)) }
        var wanted: Vec3?
        if length(velocity) > 0.2 {
            wanted = velocity
        } else if let target = context.world.resolve(context.get(BehaviorTreeRunner.self)?.target ?? .none) {
            let offset = flat(Transform(matrix: context.world.worldMatrix(of: target)).position - context.transform.position)
            if length(offset) <= faceRange { wanted = offset }
        }
        guard let wanted, length(wanted) > 1e-3 else { return }
        var current = yaw ?? {
            let f = context.transform.rotation * Vec3(0, 0, 1)
            return atan2(f.x, f.z)
        }()
        var delta = atan2(wanted.x, wanted.z) - current
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        let step = turnRate * context.dt
        current += max(-step, min(step, delta))
        yaw = current
        context.transform.rotation = Quat(angle: current, axis: Vec3(0, 1, 0))
    }
}
