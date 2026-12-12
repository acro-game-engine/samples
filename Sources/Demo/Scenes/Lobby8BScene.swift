import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Lobbies (Roadmap 8B): two players in a session game's lobby. You create it and the engine's
/// default lobby screen (the "lobby" preset) shows its join code, the members, ready states and
/// chat; a second local player ("Ben", a bot) joins by the code, says hello and readies up. Ready
/// up yourself (the Ready button, or R), then Start Match (or S): both players get the match and
/// their cubes walk into the arena. Each member is a cube on the ring: green when ready, taller for
/// the host.
///
/// The lobby service is the rendezvous server's lobby logic on a loopback network in this process.
/// `LOBBY8B_RENDEZVOUS=<host:port>` uses a real one instead (`GameRunner rendezvous`), over UDP
/// with NAT punch-through, and no bot: run the demo twice, the second with `LOBBY8B_JOIN=<code>`.
/// `LOBBY8B_MIGRATE=1` shows host migration: Ben creates and hosts, you join, and once the
/// match runs Ben leaves; you become the host and restart the match from the session data (the
/// round goes on). `LOBBY8B_AUTOSTART=1` readies and starts without input.
final class Lobby8BScene: DemoScene {
    static let name = "lobby8b"
    static let summary = "Lobbies: join code, members, ready states, chat, match start and host migration (default lobby screen)"

    private let world = World()
    private let sceneRenderer: SceneRenderer
    private let ui = UIContext.gameUI()
    private let layer: GameUILayer
    private let lobby: Lobby
    private let screen: LobbyScreen
    private var bot: Lobby?
    private let service: LoopbackLobbyService?
    private var punch: PunchTransport?
    private let migrate: Bool
    private let autostart: Bool
    private var cubes: [UInt64: Entity] = [:]
    private var botTime = 0.0
    private var botSaidHello = false
    private var botLeft = false
    private var round = 1
    private var log: [String] = []

    var uiContext: UIContext? { ui }
    var initialView: OrbitView { OrbitView(yaw: 0.4, pitch: 0.45, distance: 16, target: Vec3(0, 1, 0)) }
    var lighting: Lighting { Lighting(direction: normalize(Vec3(0.3, 0.8, 0.4)), intensity: 1.2, shadowExtent: 20) }
    var status: String {
        guard let state = lobby.state else { return "not in a lobby · " + (log.last ?? "") }
        let members = state.members.map { ($0.id == state.hostID ? "★" : "") + $0.name + ($0.isReady ? "✓" : "") }.joined(separator: " ")
        let match = state.match.map { "match \($0.address) epoch \($0.epoch)" } ?? (state.phase == .inGame ? "waiting for the new host" : "open")
        return "code \(state.code) · \(members) · \(match) · round \(state.sessionData["round"] ?? "-") · \(log.last ?? "")"
    }

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        migrate = env["LOBBY8B_MIGRATE"] == "1"
        autostart = env["LOBBY8B_AUTOSTART"] == "1"
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(0.45, 0.47, 0.5, 1), checker: true, specular: 0.05),
                                           key: "ground")
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(1, 1, 1, 1), specular: 0.4, shininess: 32), key: "member")

        world.spawn(SceneEnvironment(ambientIntensity: 0.35, fogDensity: 0))
        world.spawn(Transform(rotation: .lookRotation(forward: -Vec3(0.3, 0.8, 0.4))), DirectionalLight(intensity: 1.2, shadowExtent: 20))
        world.spawn(Transform(position: Vec3(0, -0.5, 0), scale: Vec3(30, 1, 30)),
                    MeshRenderer(mesh: .cube, material: MaterialHandle("ground"), castsShadows: false))
        world.spawn(Transform(position: Vec3(0, 2, 12)), Name("Lobby8BCamera"),
                    Camera(fovY: 50 * .pi / 180, near: 0.1, far: 200, clearColor: Vec4(0.18, 0.22, 0.3, 1)))

        if let rendezvous = env["LOBBY8B_RENDEZVOUS"], let (host, port) = NetAddress.splitEndpoint(rendezvous, defaultPort: 7790),
           let address = try NetAddress.resolve(host: host, port: port).first {
            // A real rendezvous server: the lobby and the game share one UDP socket.
            let socket = try UDPTransport(host: address.family == .ipv4 ? "0.0.0.0" : "::", port: 0)
            let punch = PunchTransport(socket: socket, rendezvous: address)
            self.punch = punch
            service = nil
            lobby = Lobby(backend: NetLobbyBackend(transport: punch.lobbyChannel, server: punch.lobbyServer), playerName: env["USER"] ?? "You")
        } else {
            var options = LobbyServer.Options()
            options.seed = 8
            let service = LoopbackLobbyService(options: options)
            self.service = service
            lobby = service.makeLobby(playerName: "You")
            bot = service.makeLobby(playerName: "Ben")
        }
        world.lobby = lobby

        layer = world.addGameUI(assets: { nil }, in: ui.root)
        screen = layer.showLobby(lobby)
        screen.createSettings = LobbySettings(name: "Lobby 8B", maxMembers: 4, mode: "Cubes")
        screen.matchAddress = { [weak self] in
            guard let self else { return nil }
            return punch.map { PunchToken.matchAddress($0.token) } ?? "loopback:arena"
        }
        screen.onMatchStarted = { [weak self] match in self?.log.append("match started at \(match.address) (epoch \(match.epoch))") }

        if migrate, let bot {
            bot.create(LobbySettings(name: "Ben's lobby", maxMembers: 4, mode: "Cubes"))
        } else if let code = env["LOBBY8B_JOIN"], !code.isEmpty {
            lobby.join(code: code)
        } else {
            lobby.create(screen.createSettings)
        }
        if let punch { lobby.setMemberData(PunchTransport.lobbyKey, PunchToken.text(punch.token)) }
        world.update(dt: 1.0 / 60)
    }

    /// The local bot: joins (or hosts), says hello, readies up; in the migration demo it starts
    /// the match and leaves a few seconds into it.
    private func updateBot(dt: Double) {
        guard let bot else { return }
        botTime += dt
        for event in bot.update(dt: dt) {
            if case .entered(let state) = event, migrate { lobby.join(code: state.code) }
        }
        if !migrate, bot.state == nil, botTime > 0.6, let code = lobby.code { bot.join(code: code); botTime = 0 }
        guard let state = bot.state else { return }
        if !botSaidHello, botTime > 0.8 {
            botSaidHello = true
            bot.sendChat(migrate ? "My lobby: ready up and I'll start" : "Hi! Ready when you are")
        }
        if botTime > 1.6, bot.localMember?.isReady == false { bot.setReady(true) }
        if migrate, bot.isHost, state.phase == .open, state.allReady {
            bot.setSessionData("round", "1")
            bot.startMatch(address: "loopback:ben")
        }
        if migrate, !botLeft, state.match != nil, botTime > 6 {
            botLeft = true
            bot.sendChat("Gotta go, it's yours")
            bot.leave()
        }
    }

    func update(engine: Engine, dt: Float, time t: Float) {
        if layer.input == nil { layer.input = engine.input }
        let step = Double(dt)
        service?.update(dt: step)
        updateBot(dt: step)
        if let punch { _ = punch.receive() }  // no game server here: drains game datagrams
        for event in lobby.update(dt: step) {
            switch event {
            case .hostChanged(_, let new) where new == lobby.localMemberID:
                // Host migration: carry the match on from the session data.
                round = (Int(lobby.state?.sessionData["round"] ?? "") ?? 1) + 1
                log.append("you host now: restarting at round \(round)")
                if lobby.state?.phase == .inGame {
                    lobby.setSessionData("round", String(round))
                    lobby.startMatch(address: "loopback:you")
                }
            case .failed(let error):
                log.append("failed: \(error)")
            case .chat(let line):
                log.append("\(line.name): \(line.text)")
            default:
                break
            }
        }
        if !ui.wantsKeyboard {
            if engine.input.wasPressed(.r) { lobby.toggleReady() }
            if engine.input.wasPressed(.s), lobby.isHost, let address = screen.matchAddress?() { lobby.startMatch(address: address) }
        }
        if autostart, let state = lobby.state {
            if lobby.localMember?.isReady == false { lobby.setReady(true) }
            if lobby.isHost, state.phase == .open, state.allReady, let address = screen.matchAddress?() { lobby.startMatch(address: address) }
        }
        screen.update()
        updateCubes(time: t)
        world.update(dt: step)
    }

    private func updateCubes(time t: Float) {
        let state = lobby.state
        let members = state?.members ?? []
        for (id, entity) in cubes where !members.contains(where: { $0.id == id }) {
            world.despawn(entity)
            cubes[id] = nil
        }
        let inGame = state?.match != nil
        for (i, member) in members.enumerated() {
            let entity = cubes[member.id] ?? {
                let made = world.spawn(Transform(), MeshRenderer(mesh: .cube, material: MaterialHandle("member")))
                cubes[member.id] = made
                return made
            }()
            let angle = Float(i) / Float(max(members.count, 1)) * 2 * .pi
            let radius: Float = inGame ? 1.5 : 5
            let height: Float = member.id == state?.hostID ? 1.6 : 1
            let bounce: Float = inGame ? abs(sin(t * 4 + Float(i))) * 0.6 : 0
            world.modify(Transform.self, for: entity) {
                $0.position = $0.position + (Vec3(cos(angle) * radius, height / 2 + bounce, sin(angle) * radius) - $0.position) * 0.1
                $0.scale = Vec3(0.8, height, 0.8)
                $0.rotation = Quat(angle: inGame ? t * 2 : 0, axis: Vec3(0, 1, 0))
            }
            world.modify(MeshRenderer.self, for: entity) {
                $0.tint = member.isReady ? Vec3(0.3, 0.9, 0.4) : Vec3(0.6, 0.6, 0.65)
            }
        }
    }

    func willClose() {
        lobby.leave()
        bot?.leave()
        service?.update(dt: 0.05)
        world.lobby = nil
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        sceneRenderer.renderOffscreen(world: world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws { sceneRenderer.draw(pass) }

    func drawUI(_ list: UIDrawList) { ui.draw(into: list) }
}
