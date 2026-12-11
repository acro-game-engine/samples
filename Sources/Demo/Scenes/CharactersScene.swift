import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Runtime characters (ACRO_NEEDS 31): races built from `CharacterAppearance`s and dressed from
/// `EquipmentVisuals`. `CHARACTERS_MODE`:
/// - `lineup` (default): the 8 built-in races × 2 body types (front row the first body type);
/// - `armor`: one character bare, then in the plate, leather and mage sets (helmets hide hair);
/// - `weapons`: sword and shield, then a greatsword, sheathed and drawn;
/// - `closeup`: the plate set's shoulder, neck and helmet up close (checking shells for clipping);
/// - `creator`: the character creator (preview and controls).
/// `CHARACTERS_TIMING=1` moves every slider of a character through 20 positions and prints the
/// build times. Keys: [B] toggles drawn weapons, [R] rebuilds.
final class CharactersScene: DemoScene {
    static let name = "characters"
    static let summary = "Runtime character creator: 8 races x 2 body types, armor that covers body regions, sheathed weapons"

    private let sceneRenderer: SceneRenderer
    private let world: World
    private let mode: String
    private var characters: [Entity] = []
    private var creator: CharacterCreator? { login?.creator }
    private var login: AcroLoginGame?
    private var drawn = false
    private var timingText = ""
    private var cameraEntity = Entity.invalid

    var uiContext: UIContext? { nil }

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        mode = env["CHARACTERS_MODE"] ?? "lineup"
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        let prepare = CharacterAssembler.prepare()
        print(String(format: "characters: base body built in %.0f ms", prepare * 1000))
        if mode == "creator" {
            // The account create screen itself (AcroLoginGame), opened without a login service.
            world = World()
        } else {
            world = World()
            world.addCharacterAppearances()
            world.registerEquipmentSamples()
            buildStage()
        }
        if env["CHARACTERS_TIMING"] == "1", mode != "creator" { measure() }
    }

    private func buildStage() {
        let sky = Vec3(0.55, 0.62, 0.74)
        cameraEntity = world.spawn(Transform.looking(from: Vec3(0, 1.5, 9), at: Vec3(0, 1, 0)), Camera(fovY: 0.6, near: 0.05, far: 200, clearColor: Vec4(sky, 1)))
        _ = world.spawn(SceneEnvironment(skyColor: sky, groundColor: Vec3(0.3, 0.27, 0.24), ambientIntensity: 0.45))
        _ = world.spawn(Transform(rotation: .lookRotation(forward: -Vec3(-0.4, 0.8, 0.7))),
                        DirectionalLight(color: Vec3(1, 0.96, 0.9), intensity: 2.2, shadowExtent: 9, shadowCenter: Vec3(0, 1, 0)))
        let floor = world.spawn(Transform(scale: Vec3(40, 1, 40)), Name("Floor"), MeshRenderer(mesh: .plane, tint: Vec3(0.42, 0.4, 0.38)))
        _ = floor
        let races = world.appearances.races
        func label(_ text: String, at p: Vec3) {
            _ = world.spawn(Transform(position: p), Name("Label"), TextMesh(text, size: 0.13, color: Vec3(1, 1, 1), outlineWidth: 0.12,
                                                                            outlineColor: Vec3(0.05, 0.05, 0.08), billboard: true))
        }
        func spawn(_ appearance: CharacterAppearance, at p: Vec3, yaw: Float = 0, equipment: EquipmentVisuals? = nil, text: String? = nil) {
            let e = world.spawn(Transform(position: p, rotation: Quat(angle: yaw, axis: Vec3(0, 1, 0))), Name(text ?? appearance.race), appearance)
            if let equipment { world.add(equipment, to: e) }
            characters.append(e)
            if let text { label(text, at: p + Vec3(0, 0.06, 0.4)) }
        }
        switch mode {
        case "armor", "closeup":
            var human = races["human"]!.defaultAppearance(id: "human", body: 0)
            human.hair = "long"
            human.facialHair = "beard"
            let sets: [(String, [String])] = [("Bare", []), ("Plate", CharacterEquipmentSamples.sets["plate"]!),
                                              ("Leather", CharacterEquipmentSamples.sets["leather"]!), ("Mage", CharacterEquipmentSamples.sets["mage"]!)]
            if mode == "closeup" {
                spawn(human, at: .zero, yaw: 0.5, equipment: CharacterEquipmentSamples.visuals(sets[1].1))
            } else {
                for (i, set) in sets.enumerated() {
                    spawn(human, at: Vec3(Float(i) * 1.1 - 1.65, 0, 0), equipment: CharacterEquipmentSamples.visuals(set.1), text: set.0)
                }
            }
        case "weapons":
            let human = races["human"]!.defaultAppearance(id: "human", body: 0)
            let orc = races["orc"]!.defaultAppearance(id: "orc", body: 0)
            let plate = CharacterEquipmentSamples.sets["plate"]!
            let swordAndBoard = plate + ["sword", "shield"]
            let great = CharacterEquipmentSamples.sets["leather"]! + ["greatsword"]
            spawn(human, at: Vec3(-1.8, 0, 0), yaw: 0.9, equipment: CharacterEquipmentSamples.visuals(swordAndBoard, drawn: false), text: "Sheathed")
            spawn(human, at: Vec3(-0.6, 0, 0), equipment: CharacterEquipmentSamples.visuals(swordAndBoard, drawn: true), text: "Drawn")
            spawn(orc, at: Vec3(0.6, 0, 0), yaw: 2.6, equipment: CharacterEquipmentSamples.visuals(great, drawn: false), text: "Sheathed")
            spawn(orc, at: Vec3(1.8, 0, 0), equipment: CharacterEquipmentSamples.visuals(great, drawn: true), text: "Drawn")
        case "faces":
            for (i, id) in RaceLibrary.builtInOrder.enumerated() {
                guard let race = races[id] else { continue }
                var a = race.defaultAppearance(id: id, body: i % 2)
                // Heads in one row: every character scaled to the same height.
                a.sliders["height"] = nil
                let e = world.spawn(Transform(position: Vec3(Float(i) * 0.6 - 2.1, 0, 0)), Name(id), a)
                characters.append(e)
                world.update(dt: 0)
                if let h = world.appearances.summary(of: e)?.height, h > 0 {
                    let s = 1.75 / h
                    world.modify(Transform.self, for: e) { $0.scale = Vec3(repeating: s) }
                }
            }
        default:
            for (i, id) in RaceLibrary.builtInOrder.enumerated() {
                guard let race = races[id] else { continue }
                let x = Float(i) * 1.25 - 4.6
                spawn(race.defaultAppearance(id: id, body: 0), at: Vec3(x, 0, 0.8), yaw: 0.25, text: "\(race.name) \(race.bodyTypes[0].name)")
                spawn(race.defaultAppearance(id: id, body: 1), at: Vec3(x + 0.62, 0, -0.8), yaw: -0.25, text: "\(race.name) \(race.bodyTypes[1].name)")
            }
        }
        world.update(dt: 0)
        world.propagateTransforms()
    }

    /// Slider build times for one character, every slider through 20 positions.
    private func measure() {
        guard let e = creator?.character ?? characters.first, var appearance = world.get(CharacterAppearance.self, for: e) else { return }
        var times: [Double] = []
        for name in CharacterAppearance.sliderNames {
            for k in 0...19 {
                appearance.sliders[name] = Float(k) / 19
                world.add(appearance, to: e)
                let start = Date()
                world.updateAppearances(dt: 0)
                times.append(Date().timeIntervalSince(start) * 1000)
            }
        }
        times.sort()
        let mean = times.reduce(0, +) / Double(times.count)
        timingText = String(format: "slider rebuild: %d builds, mean %.1f ms, median %.1f ms, p95 %.1f ms, max %.1f ms, %d triangles", times.count, mean,
                            times[times.count / 2], times[times.count * 95 / 100], times.last ?? 0, world.appearances.summary(of: e)?.triangles ?? 0)
        print("characters: \(timingText)")
    }

    var initialView: OrbitView {
        switch mode {
        case "armor": OrbitView(yaw: 0, pitch: 0.12, distance: 6.4, target: Vec3(0, 0.95, 0))
        case "weapons": OrbitView(yaw: 0.0, pitch: 0.12, distance: 6.6, target: Vec3(0, 1.0, 0))
        case "closeup": OrbitView(yaw: 0.9, pitch: 0.15, distance: 2, target: Vec3(0, 1.45, 0))
        case "faces": OrbitView(yaw: 0, pitch: 0.05, distance: 4.6, target: Vec3(0, 1.45, 0))
        default: OrbitView(yaw: 0, pitch: 0.2, distance: 12.5, target: Vec3(0, 0.8, 0))
        }
    }

    var status: String {
        let s = world.appearances
        // No %@: Strings aren't CVarArg without Foundation (WebAssembly builds).
        return String(format: "%d characters, last build %.1f ms", characters.count, s.lastBuildSeconds * 1000)
            + (timingText.isEmpty ? "" : " · " + timingText) + " [B] weapons"
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        orbit = (orbitEye, target)
        return ViewCamera(eye: orbitEye, target: target, near: 0.05)
    }
    private var orbit: (Vec3, Vec3)?

    private weak var currentEngine: Engine?

    func update(engine: Engine, dt: Float, time: Float) {
        currentEngine = engine
        let input = engine.input
        if mode == "creator" {
            if login == nil {
                let game = AcroLoginGame(login: AcroLoginClient(baseURL: "http://127.0.0.1:9"), title: "Acro") { _ in throw CancellationError() }
                try? game.setup(engine: engine)
                game.previewCreateScreen(realms: [AcroRealm(id: 1, name: "Emberfall", status: "online", population: 120, capacity: 2000)])
                let env = ProcessInfo.processInfo.environment
                if let race = env["CHARACTERS_RACE"], let c = game.creator, let r = c.races[race] {
                    var a = r.defaultAppearance(id: race, body: Int(env["CHARACTERS_BODY"] ?? "0") ?? 0)
                    if let preset = env["CHARACTERS_PRESET"].flatMap(Int.init), r.presets.indices.contains(preset) {
                        a = r.presets[preset].appearance
                        a.race = race
                    }
                    c.set(a)
                }
                login = game
                if env["CHARACTERS_TIMING"] == "1", let c = game.creator {
                    var times: [Double] = []
                    var a = c.appearance
                    for name in CharacterAppearance.sliderNames {
                        for k in 0...9 {
                            a.sliders[name] = Float(k) / 9
                            c.set(a)
                            let start = Date()
                            c.update(input: nil, dt: 0, aspect: 16.0 / 9, pointerFree: false)
                            times.append(Date().timeIntervalSince(start) * 1000)
                        }
                    }
                    times.sort()
                    timingText = String(format: "creator update after a slider change: median %.1f ms, p95 %.1f ms, max %.1f ms (%d changes)",
                                        times[times.count / 2], times[times.count * 95 / 100], times.last ?? 0, times.count)
                    print("characters: \(timingText)")
                }
            }
            login?.update(engine: engine, dt: dt)
            return
        }
        if input.wasPressed(.b) {
            drawn.toggle()
            for e in characters { world.modify(EquipmentVisuals.self, for: e) { $0.drawn = drawn } }
        }
        if input.wasPressed(.r) { for e in characters { world.buildAppearance(e) } }
        world.update(dt: Double(dt))
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        if let login {
            login.renderOffscreen(engine: engine, frame: frame)
            return
        }
        // The host's orbit camera drives the world camera.
        if let orbit, cameraEntity != .invalid {
            world.add(Transform.looking(from: orbit.0, at: orbit.1), to: cameraEntity)
            world.propagateTransforms()
        }
        sceneRenderer.renderOffscreen(world: world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}
    func drawUI(_ list: UIDrawList) { login?.ui.draw(into: list) }
    func draw(_ pass: RenderPass) throws {
        if let login, let engine = currentEngine { login.render(engine: engine, pass: pass) } else { sceneRenderer.draw(pass) }
    }
}
