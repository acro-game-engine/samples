import Engine

// The player: a dynamic `RigidBody2D` box whose velocity this script sets every physics step,
// with the gravity applied here rather than by the physics (the body's gravityScale is 0), so
// every part of the jump can be tuned:
//
// - the jump is given as a height and a time to reach it (`jumpHeight`, `timeToApex`), from
//   which the launch speed and gravity follow;
// - coyote time: a jump still works for `coyoteTime` seconds after running off a ledge;
// - jump buffering: a press up to `jumpBuffer` seconds before landing jumps on landing;
// - variable height: letting go of jump while rising cuts the speed (`jumpCut`);
// - apex gravity: gravity drops to `apexGravity` of itself near the top of a held jump (a short
//   hang that makes jumps easier to aim), and rises to `fallGravity` while falling;
// - acceleration and braking on the ground and in the air, and a terminal fall speed.
//
// It also keeps the level's state (coins, respawn point, the goal) and handles the triggers it
// touches: `Collectible`, `Hazard`, `Checkpoint` and `Goal` mark them. Debug state such as the
// last jump's peak height is plain fields too, so playtests can check the feel
// (Playtests/JumpFeel.playtest.json).

/// A side-on platformer character on 2D physics; see the notes at the top of the file.
public struct PlatformerPlayer: Script, Equatable, Sendable {
    public static var fieldHints: [String: FieldHints] {
        ["runSpeed": FieldHints(range: 0...30, step: 0.1, tooltip: "Top running speed, m/s"),
         "groundAcceleration": FieldHints(range: 0...400, step: 1, tooltip: "m/s² toward the top speed on the ground"),
         "groundBraking": FieldHints(range: 0...400, step: 1, tooltip: "m/s² to a stop on the ground with no input"),
         "airAcceleration": FieldHints(range: 0...400, step: 1, tooltip: "m/s² of steering in the air"),
         "jumpHeight": FieldHints(range: 0.1...20, step: 0.05, tooltip: "Meters a full (held) jump rises"),
         "timeToApex": FieldHints(range: 0.05...2, step: 0.01, tooltip: "Seconds to the top of a full jump"),
         "coyoteTime": FieldHints(range: 0...0.5, step: 0.01, tooltip: "Seconds after leaving a ledge that a jump still works"),
         "jumpBuffer": FieldHints(range: 0...0.5, step: 0.01, tooltip: "Seconds a jump press is remembered before landing"),
         "jumpCut": FieldHints(range: 0...1, step: 0.05, tooltip: "Upward speed kept when jump is let go while rising"),
         "apexGravity": FieldHints(range: 0...2, step: 0.05, tooltip: "Gravity multiplier near the top of a held jump"),
         "apexSpeed": FieldHints(range: 0...20, step: 0.1, tooltip: "Below this vertical speed (m/s) the jump counts as at its apex"),
         "fallGravity": FieldHints(range: 0.5...5, step: 0.05, tooltip: "Gravity multiplier while falling"),
         "maxFallSpeed": FieldHints(range: 1...100, step: 0.5, tooltip: "Terminal fall speed, m/s"),
         "killHeight": FieldHints(tooltip: "Falling below this y respawns the player"),
         "respawnPoint": FieldHints(tooltip: "Where the player respawns (the last checkpoint); set when play starts"),
         "coins": FieldHints(readOnly: true), "deaths": FieldHints(readOnly: true), "finished": FieldHints(readOnly: true),
         "isGrounded": FieldHints(readOnly: true), "jumps": FieldHints(readOnly: true),
         "coyoteJumps": FieldHints(readOnly: true, tooltip: "Jumps made in the air thanks to coyote time"),
         "bufferedJumps": FieldHints(readOnly: true, tooltip: "Jumps made from a press before landing"),
         "lastJumpHeight": FieldHints(readOnly: true, tooltip: "How high the last jump rose above its takeoff, m")]
    }

    // Tuning.
    public var runSpeed: Float = 7
    public var groundAcceleration: Float = 80
    public var groundBraking: Float = 100
    public var airAcceleration: Float = 50
    public var jumpHeight: Float = 3.2
    public var timeToApex: Float = 0.4
    public var coyoteTime: Float = 0.1
    public var jumpBuffer: Float = 0.12
    public var jumpCut: Float = 0.4
    public var apexGravity: Float = 0.5
    public var apexSpeed: Float = 2
    public var fallGravity: Float = 1.6
    public var maxFallSpeed: Float = 20
    public var killHeight: Float = -6
    /// Half the collider's width, for the ground probes at its two edges.
    public var halfWidth: Float = 0.3

    // Level state.
    public var respawnPoint: Vec2?
    public var coins = 0
    public var deaths = 0
    public var finished = false

    // Movement state.
    public var isGrounded = false
    public var facing: Float = 1
    public var jumps = 0
    public var coyoteJumps = 0
    public var bufferedJumps = 0
    public var lastJumpHeight: Float = 0
    var coyoteLeft: Float = 0
    var bufferLeft: Float = 0
    var jumpHeld = false
    var rising = false
    var pressedAirborne = false
    var takeoffY: Float = 0
    var peakY: Float = 0
    var move: Float = 0

    public init() {}

    /// The launch speed and gravity that reach `jumpHeight` in `timeToApex`.
    public var jumpSpeed: Float { 2 * jumpHeight / max(timeToApex, 0.01) }
    public var gravity: Float { 2 * jumpHeight / max(timeToApex * timeToApex, 0.0001) }

    public mutating func start(_ context: ScriptContext) {
        let p = context.transform.position
        if respawnPoint == nil { respawnPoint = Vec2(p.x, p.y) }
        // Gravity is ours (see the notes at the top of the file).
        context.modify(RigidBody2D.self) { $0.gravityScale = 0 }
    }

    /// Input is read every frame, so a press is never missed between physics steps.
    public mutating func update(_ context: ScriptContext) {
        guard !finished else {
            move = 0
            return
        }
        move = max(-1, min(1, PlatformerInput.horizontal(in: context.input)))
        let jumpDown = PlatformerInput.isDown(PlatformerInput.jump, in: context.input)
        if jumpDown && !jumpHeld {
            bufferLeft = jumpBuffer
            pressedAirborne = !isGrounded && coyoteLeft <= 0
        }
        jumpHeld = jumpDown
        if move != 0 { facing = move > 0 ? 1 : -1 }
        animate(context)
    }

    public mutating func fixedUpdate(_ context: ScriptContext) {
        let dt = context.dt
        guard dt > 0, var velocity = context.get(RigidBody2D.self)?.linearVelocity else { return }
        let position = context.transform.position

        isGrounded = velocity.y <= 0.01 && groundBelow(context, at: Vec2(position.x, position.y))
        if isGrounded {
            coyoteLeft = coyoteTime
            rising = false
        } else {
            coyoteLeft -= dt
        }

        // Running: accelerate toward the wanted speed, brake harder than you speed up.
        let target = move * runSpeed
        let rate = isGrounded ? (move == 0 ? groundBraking : groundAcceleration) : airAcceleration
        velocity.x = Self.approach(velocity.x, target, rate * dt)

        // Jumping: a buffered press and coyote time make the timing forgiving.
        if bufferLeft > 0 && coyoteLeft > 0 {
            if !isGrounded { coyoteJumps += 1 } else if pressedAirborne { bufferedJumps += 1 }
            pressedAirborne = false
            velocity.y = jumpSpeed
            jumps += 1
            bufferLeft = 0
            coyoteLeft = 0
            rising = true
            isGrounded = false
            takeoffY = position.y
            peakY = position.y
        } else {
            bufferLeft -= dt
        }
        // Let go while rising: a short hop.
        if rising && !jumpHeld && velocity.y > 0 {
            velocity.y *= jumpCut
            rising = false
        }
        if velocity.y <= 0 && rising { rising = false }

        // Gravity, also on the ground (it keeps the feet pressed to it; contacts take it out).
        var scale: Float = 1
        if !isGrounded {
            if velocity.y < 0 { scale = fallGravity }
            else if jumpHeld && rising && abs(velocity.y) < apexSpeed { scale = apexGravity }
        }
        velocity.y = max(velocity.y - gravity * scale * dt, -maxFallSpeed)
        if position.y > peakY { peakY = position.y }
        if jumps > 0 { lastJumpHeight = peakY - takeoffY }
        context.modify(RigidBody2D.self) { $0.linearVelocity = velocity }

        if position.y < killHeight { respawn(context) }
    }

    public mutating func onTriggerEnter2D(_ contact: ScriptContact, _ context: ScriptContext) {
        let other = contact.other
        let world = context.world
        guard world.isAlive(other) else { return }
        if let coin = world.get(Collectible.self, for: other), !coin.collected {
            world.modify(Collectible.self, for: other) { $0.collected = true }
            coins += coin.value
            context.destroy(other)
        } else if world.has(Hazard.self, for: other) {
            respawn(context)
        } else if world.has(Checkpoint.self, for: other) {
            let p = Transform(matrix: world.worldMatrix(of: other)).position
            respawnPoint = Vec2(p.x, p.y)
            world.modify(Checkpoint.self, for: other) { $0.reached = true }
        } else if world.has(Goal.self, for: other), !finished {
            finished = true
            world.modify(Goal.self, for: other) { $0.reached = true }
            context.log("Level complete: \(coins) coins, \(deaths) deaths")
        }
    }

    /// Back to the last checkpoint (or the start), standing still.
    @MainActor mutating func respawn(_ context: ScriptContext) {
        deaths += 1
        let point = respawnPoint ?? .zero
        var transform = context.transform
        transform.position = Vec3(point.x, point.y, transform.position.z)
        context.transform = transform
        context.modify(RigidBody2D.self) { $0.linearVelocity = .zero }
        rising = false
        bufferLeft = 0
        coyoteLeft = 0
    }

    /// Solid ground just under either bottom corner: a short ray down from each. Triggers and
    /// the player's own body don't count; a one-way platform does once the feet are above it.
    @MainActor func groundBelow(_ context: ScriptContext, at feet: Vec2) -> Bool {
        guard let physics = context.physics2D else { return false }
        let own = physics.body(for: context.entity).map { [$0] } ?? []
        let filter = QueryFilter2D(excluding: own)
        for x in [feet.x - halfWidth * 0.9, feet.x + halfWidth * 0.9] {
            if let hit = physics.raycast(from: Vec2(x, feet.y + 0.1), direction: Vec2(0, -1), maxDistance: 0.18, filter: filter),
               hit.distance > 0, hit.normal.y > 0.6 {
                return true
            }
        }
        return false
    }

    /// The sprite's clip and facing from the movement.
    @MainActor func animate(_ context: ScriptContext) {
        let velocity = context.get(RigidBody2D.self)?.linearVelocity ?? .zero
        let clip = !isGrounded ? (velocity.y > 0 ? "jump" : "fall") : (abs(velocity.x) > 0.5 ? "run" : "idle")
        context.modify(SpriteAnimator.self) { animator in
            if animator.current != clip, animator.clips.contains(where: { $0.name == clip }) { animator.play(clip) }
        }
        let flip = facing < 0
        if context.get(Sprite.self)?.flipX != flip { context.modify(Sprite.self) { $0.flipX = flip } }
    }

    static func approach(_ value: Float, _ target: Float, _ step: Float) -> Float {
        value < target ? min(value + step, target) : max(value - step, target)
    }
}
