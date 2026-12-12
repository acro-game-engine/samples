import Engine

// The controls, read straight from the keyboard and gamepads. The names match the actions the
// playtests press (Playtests/*.playtest.json, "actions"), so an agent can play the level with
// `input.action {action: "jump"}`.

/// The platformer's input actions and their default sources.
public enum PlatformerInput {
    public static let left: [InputSource] = [.key(.a), .key(.left), .gamepadButton(.dpadLeft), .gamepadAxis(.leftStickX, .negative)]
    public static let right: [InputSource] = [.key(.d), .key(.right), .gamepadButton(.dpadRight), .gamepadAxis(.leftStickX, .positive)]
    public static let jump: [InputSource] = [.key(.space), .key(.w), .key(.up), .gamepadButton(.south)]

    /// The strongest of `sources` this frame (0...1).
    @MainActor public static func value(_ sources: [InputSource], in input: Input) -> Float {
        sources.reduce(0) { max($0, $1.value(in: input)) }
    }

    /// Whether any of `sources` is held past half strength.
    @MainActor public static func isDown(_ sources: [InputSource], in input: Input) -> Bool {
        value(sources, in: input) > 0.5
    }

    /// -1 (left) ... 1 (right).
    @MainActor public static func horizontal(in input: Input) -> Float {
        value(right, in: input) - value(left, in: input)
    }
}
