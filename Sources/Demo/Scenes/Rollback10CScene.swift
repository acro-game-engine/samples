import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Rollback netcode (Roadmap 10C): a two-player brawler over a `RollbackSession`. You (blue, WASD
/// or the arrow keys to move, J to punch, K to throw, Space to jump) fight Ben (orange), a bot whose
/// game runs as a second peer in this process with its own world, connected through a simulated
/// network. Only inputs cross it: each peer predicts the other's input (its last one repeated),
/// and when the real one differs it restores the snapshot of that tick, physics included, and
/// resimulates to the present within the frame. Hits fire their flash once however often a tick
/// is run again (`world.emitEffect`). The HUD shows the ticks, rollbacks and what they cost, the
/// round trip, and the desync checker's state hashes.
///
/// Environment:
/// - `ROLLBACK10C_DELAY=<ticks>` input delay (default 2); `ROLLBACK10C_LATENCY=<ms>` one-way latency
///   (default 50), `ROLLBACK10C_JITTER=<ms>` (default 15) and `ROLLBACK10C_LOSS=<percent>` (default 3).
/// - `ROLLBACK10C_SYNCTEST=<ticks>`: no network; your game rolls back that many ticks after every tick
///   and resimulates them, comparing state hashes (a desync shows in the HUD with the entity and component).
/// - `ROLLBACK10C_DESYNC=1`: Ben's peer cheats at tick 600 (its world alone changes your health), with the
///   desync checker's debug mode on: both peers report the tick and the component.
/// - `ROLLBACK10C_PORT=<port>` and `ROLLBACK10C_PEER=<host:port>`: play another Demo over UDP instead of
///   the bot (`ROLLBACK10C_PLAYER=2` on one of the two).
/// - `ROLLBACK10C_BENCH=1`: prints the cost of snapshots and of rolling back 1-8 ticks, and quits.
/// - `ROLLBACK10C_SECONDS=<s>`: prints the status line after `s` seconds and quits (scripted checks).
final class Rollback10CScene: DemoScene {
    static let name = "rollback10c"
    static let summary = "Rollback netcode: a two-player brawler with input delay, prediction, rollback and a desync checker"

    /// One peer's game: its world (deterministic mode), physics, the fighters and the session.
    @MainActor final class Peer {
        let world = World()
        let physics = PhysicsWorld()
        var fighters: [Entity] = []
        var session: RollbackSession<PadInput>!
        /// Hit flashes by fighter (presentation, outside the simulation).
        var flashes: [Int: Float] = [:]
        var hitsShown = 0

        init(players: [RollbackPlayer], transport: (any NetTransport)?, settings: RollbackSettings, cheatAt: Int? = nil) {
            physics.interpolatesPoses = true
            world.addPhysics(physics)
            world.spawn(SceneEnvironment(ambientIntensity: 0.35, fogDensity: 0))
            world.spawn(Transform(rotation: .lookRotation(forward: -Vec3(0.3, 0.8, 0.4))), DirectionalLight(intensity: 1.2, shadowExtent: 20))
            world.spawn(Transform(position: Vec3(0, -0.5, 0), scale: Vec3(16, 1, 10)), Collider(.box(Vec3(8, 0.5, 5))),
                        MeshRenderer(mesh: .cube, material: MaterialHandle("ground"), castsShadows: false))
            for (x, z, sx, sz) in [(Float(0), Float(-5.25), Float(16), Float(0.5)), (0, 5.25, 16, 0.5), (-8.25, 0, 0.5, 10), (8.25, 0, 0.5, 10)] {
                world.spawn(Transform(position: Vec3(x, 0.5, z), scale: Vec3(sx, 1, sz)), Collider(.box(Vec3(sx / 2, 0.5, sz / 2))),
                            MeshRenderer(mesh: .cube, material: MaterialHandle("wall")))
            }
            for i in 0..<2 {
                fighters.append(world.spawn(Transform(position: Brawl.start(i)), Collider(.sphere(radius: 0.5), friction: 0.2),
                                            RigidBody(.dynamic, angularDamping: 8),
                                            MeshRenderer(mesh: .sphere, material: MaterialHandle("fighter"), tint: Brawl.color(i)),
                                            Rollback10CFighter(player: i)))
            }
            for i in 0..<8 {
                world.spawn(Transform(position: Vec3(Float(i % 4) * 1.1 - 1.65, 0.4 + Float(i / 4) * 0.8, Float(i / 4) * 0.3 - 2.5)),
                            Collider(.box(Vec3(0.35, 0.35, 0.35)), density: 0.5), RigidBody(.dynamic),
                            MeshRenderer(mesh: .cube, material: MaterialHandle("crate"), tint: Vec3(0.75, 0.6, 0.4)))
            }
            world.spawn(Rollback10CRound())
            session = RollbackSession<PadInput>(world: world, players: players, transport: transport, settings: settings)
            world.addSystem("rollback10c.brawl", stage: .fixedUpdate, before: "physics") { [unowned self] world in
                Brawl.tick(world, fighters: fighters) { self.session.input(of: $0) }
                if let cheatAt, world.currentTick == cheatAt {
                    world.modify(Rollback10CFighter.self, for: fighters[0]) { $0.health -= 7 }
                }
            }
            world.markRollbackSafe("rollback10c.brawl", reason: "reads inputs, components and world.random only")
            world.onEffect = { [unowned self] effect in
                guard effect.name == "hit", let entity = effect.entity, let i = fighters.firstIndex(of: entity) else { return }
                flashes[i] = 0.25
                hitsShown += 1
            }
        }

        func fighter(_ i: Int) -> Rollback10CFighter? { world.get(Rollback10CFighter.self, for: fighters[i]) }

        /// Presentation: fade hit flashes into the fighters' tints, stretch them while punching.
        func present(dt: Float) {
            for i in fighters.indices {
                let flash = max((flashes[i] ?? 0) - dt, 0)
                flashes[i] = flash
                let punching = (fighter(i)?.attack ?? 0) > 0
                world.modify(MeshRenderer.self, for: fighters[i]) {
                    $0.tint = flash > 0 ? Vec3(1, 1, 1) : Brawl.color(i) * (punching ? 1.3 : 1)
                }
            }
        }
    }

    private let sceneRenderer: SceneRenderer
    private var local: Peer
    private var bot: Peer?
    private var network: LoopbackNetwork?
    private var localPlayer = 0
    private var botFrame = 0
    private var syncTest: Int?
    private var settings: RollbackSettings
    private var conditions = LinkConditions()
    private var quitAfter: Double?
    private var elapsed = 0.0

    var initialView: OrbitView { OrbitView(yaw: 0, pitch: 0.85, distance: 15, target: Vec3(0, 0, 0.5)) }
    var lighting: Lighting { Lighting(direction: normalize(Vec3(0.3, 0.8, 0.4)), intensity: 1.2, shadowExtent: 20) }
    var wantsKeyboard: Bool { true }

    var status: String {
        let s = local.session!
        let delay = "delay \(settings.inputDelay)"
        let link = syncTest.map { "sync test \($0)" } ?? (network != nil
            ? "\(Int(conditions.latency * 1000))±\(Int(conditions.jitter * 1000)) ms \(Int(conditions.loss * 100))% loss" : "UDP")
        return "tick \(s.currentTick) · \(delay) · \(link) · rollbacks \(s.stats.rollbacks) · "
            + (s.desync.map { $0.summary } ?? "in sync (\(s.stats.hashChecks) hashes)")
    }

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        func number(_ key: String, _ fallback: Double) -> Double { env[key].flatMap(Double.init) ?? fallback }
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(0.42, 0.44, 0.48, 1), checker: true, specular: 0.05),
                                           key: "ground")
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(0.3, 0.32, 0.36, 1), specular: 0.1), key: "wall")
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(1, 1, 1, 1), specular: 0.5, shininess: 48), key: "fighter")
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(1, 1, 1, 1), specular: 0.1), key: "crate")

        settings = RollbackSettings(inputDelay: Int(number("ROLLBACK10C_DELAY", 2)), maxPrediction: 8, seed: 10, matchID: 0x10C)
        // The hit flashes tint `MeshRenderer`s per frame: presentation the simulation never reads, so the
        // state hash leaves it out (the desync checker found the flashes when it didn't).
        settings.hashIncludes = Brawl.simulationComponent
        let cheat = env["ROLLBACK10C_DESYNC"] == "1"
        if cheat {
            settings.desyncDebug = true
            settings.hashInterval = 1
        }
        if let ticks = env["ROLLBACK10C_SYNCTEST"].flatMap(Int.init), ticks > 0 {
            // One machine, both fighters local (Ben is the bot), rolling back `ticks` every tick.
            syncTest = ticks
            settings.syncTest = ticks
            local = Peer(players: [.local, .local], transport: nil, settings: settings)
        } else if let port = env["ROLLBACK10C_PORT"].flatMap(UInt16.init), let peerText = env["ROLLBACK10C_PEER"],
                  let (host, peerPort) = NetAddress.splitEndpoint(peerText, defaultPort: 7810) {
            // Two Demos over UDP: player 1 and player 2 (`ROLLBACK10C_PLAYER=2`).
            let socket = try UDPTransport(host: "0.0.0.0", port: port)
            let remote = try socket.peer(host: host, port: peerPort)
            localPlayer = env["ROLLBACK10C_PLAYER"] == "2" ? 1 : 0
            local = Peer(players: localPlayer == 0 ? [.local, .remote(remote)] : [.remote(remote), .local], transport: socket, settings: settings)
        } else {
            // You and the bot's peer on a simulated network.
            conditions = LinkConditions(latency: number("ROLLBACK10C_LATENCY", 50) / 1000, jitter: number("ROLLBACK10C_JITTER", 15) / 1000,
                                        loss: number("ROLLBACK10C_LOSS", 3) / 100)
            let network = LoopbackNetwork(conditions: conditions, seed: 10)
            let mine = network.makeEndpoint(), theirs = network.makeEndpoint()
            self.network = network
            local = Peer(players: [.local, .remote(theirs.id)], transport: mine, settings: settings)
            bot = Peer(players: [.remote(mine.id), .local], transport: theirs, settings: settings, cheatAt: cheat ? 600 : nil)
        }
        quitAfter = env["ROLLBACK10C_SECONDS"].flatMap(Double.init)
        if env["ROLLBACK10C_BENCH"] == "1" {
            Self.runBenchmark()
            // A benchmark run, not a quit from the main loop: leave without the engine's exit checks.
            fflush(stdout)
            _exit(0)
        }
    }

    /// The bot: walks at the other fighter, punches when close, throws now and then, jumps at random
    /// (from its own world, so from what it predicts).
    private static func botInput(_ peer: Peer, me: Int, frame: Int) -> PadInput {
        let world = peer.world
        guard let mine = world.get(Transform.self, for: peer.fighters[me])?.position,
              let target = world.get(Transform.self, for: peer.fighters[1 - me])?.position else { return PadInput() }
        var random = DeterministicRandom(seed: UInt64(frame / 20) &* 31 &+ 7)
        let toward = Vec2(target.x - mine.x, -(target.z - mine.z))
        let distance = Brawl.length2(toward)
        let wobble = Vec2(random.nextFloat(in: -0.6...0.6), random.nextFloat(in: -0.6...0.6))
        let stick = distance > 1.1 ? toward / distance + wobble : wobble
        var pressed: [Int] = []
        if distance < 1.5, random.chance(0.5) { pressed.append(Brawl.punch) }
        if distance > 4, random.chance(0.15) { pressed.append(Brawl.throwShot) }
        if random.chance(0.05) { pressed.append(Brawl.jump) }
        return PadInput(stick: stick, pressed: pressed)
    }

    func update(engine: Engine, dt: Float, time t: Float) {
        let input = engine.input
        let step = Double(min(dt, 0.1))
        var stick = Vec2.zero
        if input.isDown(.a) || input.isDown(.left as Key) { stick.x -= 1 }
        if input.isDown(.d) || input.isDown(.right as Key) { stick.x += 1 }
        if input.isDown(.w) || input.isDown(.up as Key) { stick.y += 1 }
        if input.isDown(.s) || input.isDown(.down as Key) { stick.y -= 1 }
        var pressed: [Int] = []
        if input.isDown(.j) { pressed.append(Brawl.punch) }
        if input.isDown(.k) { pressed.append(Brawl.throwShot) }
        if input.isDown(.space) { pressed.append(Brawl.jump) }
        let mine = PadInput(stick: Brawl.length2(stick) > 1 ? stick / Brawl.length2(stick) : stick, pressed: pressed)

        network?.now += step
        local.session.setLocalInput(mine)
        if syncTest != nil { local.session.setLocalInput(Self.botInput(local, me: 1, frame: botFrame), player: 1) }
        local.session.update(dt: step)
        if let bot {
            bot.session.setLocalInput(Self.botInput(bot, me: 1, frame: botFrame))
            bot.session.update(dt: step)
            bot.world.update(dt: step)
        }
        botFrame += 1
        local.present(dt: dt)
        local.world.update(dt: step)
        elapsed += step
        if let quitAfter, elapsed >= quitAfter {
            print("ROLLBACK10C status: " + status + " · hits shown \(local.hitsShown) · last rollback "
                  + String(format: "%d ticks %.2f ms", local.session.stats.lastRollbackTicks, local.session.stats.lastRollbackSeconds * 1000))
            fflush(stdout)
            _exit(0)
        }
    }

    // MARK: Benchmark

    /// Snapshot and rollback costs with this scene's world (two fighters, eight crates, walls), the
    /// bot playing both sides: rolls back 1, 2, 4 and 8 ticks 200 times each and prints the means.
    private static func runBenchmark() {
        var settings = RollbackSettings(seed: 3)
        settings.maxPrediction = 8
        settings.hashIncludes = Brawl.simulationComponent
        let peer = Peer(players: [.local, .local], transport: nil, settings: settings)
        for frame in 0..<600 {
            peer.session.setLocalInput(botInput(peer, me: 0, frame: frame + 1000), player: 0)
            peer.session.setLocalInput(botInput(peer, me: 1, frame: frame), player: 1)
            peer.session.update(dt: 1.0 / 60)
            peer.world.update(dt: 1.0 / 60)
        }
        func mean(_ ticks: Int) -> Double {
            (0..<200).compactMap { _ in peer.session.measureRollback(ticks: ticks) }.reduce(0, +) / 200
        }
        let tickCost = mean(1)
        var lines = ["ROLLBACK10C bench: \(peer.world.entityCount) entities, \(peer.physics.bodyCount) bodies, "
                     + "snapshot \(String(format: "%.1f", peer.session.stats.meanSnapshotSeconds * 1e6)) µs (mean of \(peer.session.stats.snapshots))"]
        for ticks in [1, 2, 4, 8] {
            let seconds = ticks == 1 ? tickCost : mean(ticks)
            lines.append("ROLLBACK10C bench: rollback of \(ticks) tick\(ticks == 1 ? "" : "s"): \(String(format: "%.3f", seconds * 1000)) ms")
        }
        let hashStart = monotonicNanoseconds()
        for _ in 0..<200 { _ = peer.world.stateHash() }
        lines.append("ROLLBACK10C bench: state hash \(String(format: "%.1f", Double(monotonicNanoseconds() &- hashStart) / 200 / 1000)) µs")
        for line in lines { print(line) }
    }

    func willClose() {
        local.session.stop()
        bot?.session.stop()
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        sceneRenderer.renderOffscreen(world: local.world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws { sceneRenderer.draw(pass) }

    func drawUI(_ ui: UIDrawList) {
        let s = local.session!
        func text(_ string: String, _ x: Float, _ y: Float, size: Float = 14, color: UIColor = UIColor(hex: 0xE8ECF4)) {
            ui.drawText(string, at: Vec2(x, y), size: size, color: color)
        }
        // Health bars.
        for i in 0..<2 {
            let health = Float(local.fighter(i)?.health ?? 0) / Float(Brawl.maxHealth)
            let x: Float = i == 0 ? 24 : ui.size.x - 344
            let c = Brawl.color(i)
            ui.fillRect(UIRect(x: x, y: 20, width: 320, height: 18), color: UIColor(hex: 0x10141D), radii: UICornerRadii(4))
            ui.fillRect(UIRect(x: x, y: 20, width: 320 * max(health, 0), height: 18), color: UIColor(c.x, c.y, c.z),
                        radii: UICornerRadii(4))
            let name = i == localPlayer ? "You" : (bot != nil || syncTest != nil ? "Ben (bot)" : "Player \(i + 1)")
            text("\(name) · \(local.fighter(i)?.wins ?? 0) wins", x, 42)
        }
        if let round = Brawl.round(in: local.world)?.round, round.over > 0 {
            text(round.winner == localPlayer ? "You win the round!" : "Round to \(round.winner == 0 ? "player 1" : "player 2")",
                 ui.size.x / 2 - 90, 80, size: 22)
        }
        // Netcode numbers.
        var lines = [
            "tick \(s.currentTick) · confirmed \(s.confirmedTick) · input delay \(settings.inputDelay) ticks",
            "rollbacks \(s.stats.rollbacks) · resimulated \(s.stats.resimulatedTicks) ticks · longest \(s.stats.maxRollbackTicks)",
            String(format: "last rollback %d ticks in %.2f ms · snapshot %.0f µs", s.stats.lastRollbackTicks, s.stats.lastRollbackSeconds * 1000,
                   s.stats.meanSnapshotSeconds * 1e6),
            "predicted ticks \(s.stats.predictedTicks) · stalls \(s.stats.stalledFrames) · time-sync waits \(s.stats.timeSyncWaits)",
            "round trip " + (s.roundTrip(of: 1 - localPlayer).map { "\(Int($0 * 1000)) ms" } ?? "-")
                + " · \(s.stats.packetsSent) packets, \(s.stats.bytesSent / max(s.stats.packetsSent, 1)) B each · hits shown \(local.hitsShown)",
        ]
        if let syncTest { lines.append("sync test: rolling back \(syncTest) ticks after every tick (\(s.stats.syncTestChecks) checks)") }
        lines.append(s.desync.map { "DESYNC: " + $0.summary } ?? "in sync: \(s.stats.hashChecks) state hashes matched")
        lines.append("move WASD / arrows · J punch · K throw · Space jump")
        for (i, line) in lines.enumerated() {
            text(line, 24, ui.size.y - 24 - Float(lines.count - i) * 20, size: 13,
                 color: line.hasPrefix("DESYNC") ? UIColor(hex: 0xFF6B6B) : UIColor(hex: 0xC8D0DC))
        }
    }
}

// MARK: The simulation

/// A fighter: health, the punch in progress, the cooldown before the next action, rounds won.
struct Rollback10CFighter: Component, Equatable {
    static let componentName = "Rollback10CFighter"
    var player: Int
    var health = Brawl.maxHealth
    var facing = Vec2(1, 0)
    var attack = 0
    var cooldown = 0
    var wins = 0
}

/// A thrown shot: who threw it, where it flies, ticks left.
struct Rollback10CShot: Component, Equatable {
    static let componentName = "Rollback10CShot"
    var owner: Int
    var velocity: Vec3
    var life = 70
}

/// The round: ticks left in the "round over" pause, and who won it.
struct Rollback10CRound: Component, Equatable {
    static let componentName = "Rollback10CRound"
    var over = 0
    var winner = -1
}

/// The brawler's rules: everything here reads only components, the tick's inputs and
/// `world.random`, so it resimulates identically (the session's sync test checks that).
@MainActor enum Brawl {
    static let punch = 0, throwShot = 1, jump = 2
    nonisolated static let maxHealth = 100

    /// The components the state hash covers: every serialized one but the renderer's.
    nonisolated static func simulationComponent(_ type: any Component.Type) -> Bool {
        type.isSerialized && type.componentName != MeshRenderer.componentName
    }

    nonisolated static func length2(_ v: Vec2) -> Float { (v.x * v.x + v.y * v.y).squareRoot() }

    /// The round entity and its state.
    static func round(in world: World) -> (entity: Entity, round: Rollback10CRound)? {
        var found: (Entity, Rollback10CRound)?
        world.query(Rollback10CRound.self) { entity, round in if found == nil { found = (entity, round) } }
        return found
    }

    static func start(_ player: Int) -> Vec3 { Vec3(player == 0 ? -4 : 4, 0.5, 1) }
    static func color(_ player: Int) -> Vec3 { player == 0 ? Vec3(0.25, 0.55, 1) : Vec3(1, 0.55, 0.2) }

    static func tick(_ world: World, fighters: [Entity], input: (Int) -> PadInput) {
        guard let (roundEntity, current) = round(in: world) else { return }
        var roundState = current
        if roundState.over > 0 {
            roundState.over -= 1
            if roundState.over == 0 { reset(world, fighters: fighters) }
            world.add(roundState, to: roundEntity)
            return
        }
        var shots: [(Int, Vec3, Vec3)] = []
        for (i, entity) in fighters.enumerated() {
            let pad = input(i)
            guard var fighter = world.get(Rollback10CFighter.self, for: entity),
                  let position = world.get(Transform.self, for: entity)?.position else { continue }
            let stick = pad.stick
            if length2(stick) > 0.2 { fighter.facing = stick / length2(stick) }
            let grounded = position.y < 0.56
            world.modify(RigidBody.self, for: entity) { body in
                let speed: Float = fighter.attack > 0 ? 1.5 : 5
                let target = Vec3(stick.x * speed, 0, -stick.y * speed)
                // Steer toward the stick (knockback fades instead of stopping dead).
                body.linearVelocity.x += (target.x - body.linearVelocity.x) * 0.25
                body.linearVelocity.z += (target.z - body.linearVelocity.z) * 0.25
                if pad.isPressed(jump), grounded, body.linearVelocity.y < 0.5 { body.linearVelocity.y = 5.5 }
            }
            if fighter.cooldown > 0 { fighter.cooldown -= 1 }
            if fighter.attack > 0 {
                fighter.attack -= 1
                if fighter.attack == 8 { land(world, attacker: i, fighters: fighters, from: position, facing: fighter.facing) }
            } else if fighter.cooldown == 0, pad.isPressed(punch) {
                fighter.attack = 12
                fighter.cooldown = 22
            } else if fighter.cooldown == 0, pad.isPressed(throwShot) {
                fighter.cooldown = 40
                let direction = Vec3(fighter.facing.x, 0, -fighter.facing.y)
                shots.append((i, position + direction * 0.8 + Vec3(0, 0.2, 0), direction * 9))
            }
            world.add(fighter, to: entity)
        }
        for (owner, position, velocity) in shots {
            world.spawn(Transform(position: position, scale: Vec3(repeating: 0.3)), Rollback10CShot(owner: owner, velocity: velocity),
                        MeshRenderer(mesh: .sphere, material: MaterialHandle("fighter"), tint: color(owner) * 1.4))
        }
        moveShots(world, fighters: fighters)
        // A knockout ends the round.
        for (i, entity) in fighters.enumerated() where (world.get(Rollback10CFighter.self, for: entity)?.health ?? 1) <= 0 {
            let winner = 1 - i
            world.modify(Rollback10CFighter.self, for: fighters[winner]) { $0.wins += 1 }
            world.emitEffect("knockout", entity: entity)
            roundState = Rollback10CRound(over: 150, winner: winner)
            world.add(roundState, to: roundEntity)
            break
        }
    }

    /// A punch lands on a fighter in front of the attacker within reach.
    private static func land(_ world: World, attacker: Int, fighters: [Entity], from position: Vec3, facing: Vec2) {
        for (j, other) in fighters.enumerated() where j != attacker {
            guard let p = world.get(Transform.self, for: other)?.position else { continue }
            let offset = p - position
            let flat = Vec2(offset.x, -offset.z)
            guard length2(flat) < 1.6, flat.x * facing.x + flat.y * facing.y > 0 else { continue }
            hit(world, fighters[j], damage: world.random.nextInt(in: 7...11), push: normalize(Vec3(offset.x, 0, offset.z)) * 6 + Vec3(0, 2.5, 0))
        }
    }

    private static func hit(_ world: World, _ target: Entity, damage: Int, push: Vec3) {
        world.modify(Rollback10CFighter.self, for: target) { $0.health -= damage }
        world.modify(RigidBody.self, for: target) { $0.linearVelocity = $0.linearVelocity + push }
        world.emitEffect("hit", entity: target, position: world.get(Transform.self, for: target)?.position ?? .zero, value: Float(damage))
    }

    private static func moveShots(_ world: World, fighters: [Entity]) {
        var done: [Entity] = []
        var hits: [(Entity, Vec3)] = []
        world.queryMutating(Rollback10CShot.self, Transform.self) { entity, shot, transform in
            shot.life -= 1
            transform.position = transform.position + shot.velocity * Float(world.fixedTimestep)
            if shot.life <= 0 || abs(transform.position.x) > 8 || abs(transform.position.z) > 5 { done.append(entity) }
            for (j, fighter) in fighters.enumerated() where j != shot.owner {
                guard let p = world.get(Transform.self, for: fighter)?.position, length(p - transform.position) < 0.65 else { continue }
                hits.append((fighter, normalize(shot.velocity) * 3 + Vec3(0, 1.5, 0)))
                done.append(entity)
            }
        }
        for (fighter, push) in hits { hit(world, fighter, damage: 5, push: push) }
        for entity in Set(done).sorted(by: { $0.index < $1.index }) { world.despawn(entity) }
    }

    private static func reset(_ world: World, fighters: [Entity]) {
        for (i, entity) in fighters.enumerated() {
            world.modify(Rollback10CFighter.self, for: entity) { fighter in
                fighter.health = maxHealth
                fighter.attack = 0
                fighter.cooldown = 30
            }
            world.add(Transform(position: start(i)), to: entity)
            world.modify(RigidBody.self, for: entity) { $0.linearVelocity = .zero }
        }
        var shots: [Entity] = []
        world.query(Rollback10CShot.self) { entity, _ in shots.append(entity) }
        for entity in shots { world.despawn(entity) }
    }
}
