import Engine
import Foundation

// The things in the level the player touches. Each is a trigger `Collider2D` with one of these
// scripts; `PlatformerPlayer.onTriggerEnter2D` does what touching it means, so the rules live in
// one place. These scripts only animate their object and keep its state for playtests.

/// A coin: bobs in place until the player picks it up (worth `value` coins).
public struct Collectible: Script, Equatable, Sendable {
    public static var fieldHints: [String: FieldHints] {
        ["value": FieldHints(range: 1...100, step: 1), "bob": FieldHints(range: 0...1, step: 0.01, tooltip: "Meters up and down"),
         "collected": FieldHints(readOnly: true), "origin": FieldHints(tooltip: "Set when play starts")]
    }

    public var value = 1
    public var bob: Float = 0.08
    public var collected = false
    public var origin: Vec3?

    public init() {}

    public mutating func start(_ context: ScriptContext) {
        origin = context.transform.position
    }

    public mutating func update(_ context: ScriptContext) {
        guard let origin else { return }
        var transform = context.transform
        transform.position = origin + Vec3(0, bob * sin(context.time * 4 + origin.x), 0)
        context.transform = transform
    }
}

/// Spikes, saws, lava: touching it sends the player back to the last checkpoint.
public struct Hazard: Script, Equatable, Sendable {
    public init() {}
}

/// A flag that becomes the player's respawn point when touched.
public struct Checkpoint: Script, Equatable, Sendable {
    public static var fieldHints: [String: FieldHints] { ["reached": FieldHints(readOnly: true)] }

    public var reached = false
    /// The flag's tint once reached.
    public var reachedTint = Vec4(0.4, 1.4, 0.5, 1)

    public init() {}

    public mutating func update(_ context: ScriptContext) {
        guard reached, let sprite = context.get(Sprite.self), sprite.tint != reachedTint else { return }
        let tint = reachedTint
        context.modify(Sprite.self) { $0.tint = tint }
    }
}

/// The end of the level: touching it finishes the run (`PlatformerPlayer.finished`).
public struct Goal: Script, Equatable, Sendable {
    public static var fieldHints: [String: FieldHints] { ["reached": FieldHints(readOnly: true)] }

    public var reached = false
    /// Spins the goal star while it waits, faster once reached.
    public var spin: Float = 1.5

    public init() {}

    public mutating func update(_ context: ScriptContext) {
        let speed = reached ? spin * 6 : spin
        var transform = context.transform
        transform.rotation = Quat(angle: speed * context.dt, axis: Vec3(0, 1, 0)) * transform.rotation
        context.transform = transform
    }
}
