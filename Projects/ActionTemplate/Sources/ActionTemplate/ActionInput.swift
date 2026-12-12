import Engine

// The controls, read straight from the keyboard, mouse and gamepads. The names match the actions
// the playtests press (Playtests/*.playtest.json, "actions"), so an agent can play the arena with
// `input.action {action: "melee"}`. The camera rig orbits with the mouse and the right stick
// (its own `orbitAction`), and Esc or the pad's Menu button opens the pause menu (`GameMenus`).

/// The action game's input actions and their default sources.
public enum ActionInput {
    public static let forward: [InputSource] = [.key(.w), .key(.up), .gamepadAxis(.leftStickY, .positive)]
    public static let back: [InputSource] = [.key(.s), .key(.down), .gamepadAxis(.leftStickY, .negative)]
    public static let left: [InputSource] = [.key(.a), .key(.left), .gamepadAxis(.leftStickX, .negative)]
    public static let right: [InputSource] = [.key(.d), .key(.right), .gamepadAxis(.leftStickX, .positive)]
    public static let walk: [InputSource] = [.key(.leftShift), .gamepadButton(.leftShoulder)]
    public static let jump: [InputSource] = [.key(.space), .gamepadButton(.south)]
    public static let melee: [InputSource] = [.key(.j), .mouseButton(.left), .gamepadButton(.west)]
    public static let fire: [InputSource] = [.key(.k), .mouseButton(.right), .gamepadAxis(.rightTrigger, .positive)]
    public static let reload: [InputSource] = [.key(.r), .gamepadButton(.east)]
    public static let ability: [InputSource] = [.key(.q), .gamepadButton(.north)]

    /// The strongest of `sources` this frame (0...1).
    @MainActor public static func value(_ sources: [InputSource], in input: Input) -> Float {
        sources.reduce(0) { max($0, $1.value(in: input)) }
    }

    /// Whether any of `sources` is held past half strength.
    @MainActor public static func isDown(_ sources: [InputSource], in input: Input) -> Bool {
        value(sources, in: input) > 0.5
    }

    /// The movement stick: x right, y forward, at most length 1.
    @MainActor public static func move(in input: Input) -> Vec2 {
        let v = Vec2(value(right, in: input) - value(left, in: input), value(forward, in: input) - value(back, in: input))
        let l = (v.x * v.x + v.y * v.y).squareRoot()
        return l > 1 ? v / l : v
    }
}

/// A button's press edge: `pressed` is true on the frame it goes down.
public struct ButtonEdge: Equatable, Sendable, Codable {
    public var held = false
    public init() {}

    /// Updates with this frame's state; true when it was just pressed.
    public mutating func pressed(_ down: Bool) -> Bool {
        defer { held = down }
        return down && !held
    }
}
