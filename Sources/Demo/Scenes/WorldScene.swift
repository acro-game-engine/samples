import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// World streaming (ACRO_NEEDS item 19): a generated 4 x 4 km world (16 x 16 cells of 256 m:
/// forests, meadows and villages of built-in meshes, `WorldGenerator`) streamed around a rider
/// crossing it at 14 m/s (mount speed). Cells load on background threads (time-sliced on the main
/// thread in the browser), join the world under a per-frame budget, unload past their radius plus
/// hysteresis, and show colored proxy boxes out to 2 km where the main level isn't in. Each cell is
/// written as scene file bytes and decoded back in its job, which costs what a cooked cell costs.
///
/// At the end of the ride the scene prints the worst frame times (wall clock and CPU) and the
/// streamer's worst main-thread step, and with `WORLD_QUIT=1` quits.
///
/// Environment: `WORLD_SPEED=<m/s>` (default 14), `WORLD_RIDE=<x0,z0,x1,z1>` (default west to east
/// across the middle), `WORLD_FILES=0` (skip the scene file round trip), `WORLD_DENSITY=<x>`
/// (default 1), `WORLD_QUIT=1`, `WORLD_AT=<meters>` (start that far along, still: screenshots).
/// Keys: **Space** pauses the ride, **B** toggles cell borders.
final class WorldScene: DemoScene {
    static let name = "world"
    static let summary = "World streaming: a generated 4 x 4 km world ridden at 14 m/s (background loads, budgets, proxies)"

    private let world = World()
    private let sceneRenderer: SceneRenderer
    private let streamer: WorldStreamer
    private let cameraEntity: Entity
    private let layout = WorldGridLayout()
    private let generator: WorldGeneratorSettings
    private let speed: Float
    private let from: Vec3, to: Vec3
    private var traveled: Float
    private let quits: Bool
    private let still: Bool
    private var paused = false
    private var showsBorders = false
    private var finished = false
    private var frames = 0
    private var worstFrame = 0.0, worstFrameAt: Float = 0
    private var worstCPU = 0.0
    /// The streamer's slowest update during the ride (not the preload before the first frame).
    private var worstStreamer = 0.0
    private var over33 = 0
    private var frameTimes: [Double] = []
    private static let skyColor = Vec3(0.62, 0.72, 0.86)

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        GamePlayer.registerEngineComponents()
        speed = env["WORLD_SPEED"].flatMap(Float.init) ?? 14
        generator = WorldGeneratorSettings(seed: 7, cells: [16, 16], density: env["WORLD_DENSITY"].flatMap(Float.init) ?? 1)
        let ride = (env["WORLD_RIDE"] ?? "").split(separator: ",").compactMap { Float($0) }
        if ride.count == 4 {
            from = Vec3(ride[0], 0, ride[1])
            to = Vec3(ride[2], 0, ride[3])
        } else {
            from = Vec3(40, 0, 1660)
            to = Vec3(4056, 0, 2300)
        }
        traveled = env["WORLD_AT"].flatMap(Float.init) ?? 0
        still = env["WORLD_AT"] != nil
        quits = env["WORLD_QUIT"] == "1"

        let cells = WorldGeneratedCells(layout: layout, settings: generator, throughFiles: env["WORLD_FILES"] != "0")
        streamer = WorldStreamer(layout: layout, settings: WorldStreamingSettings(), source: cells)
        streamer.bounds = (WorldCell(0, 0), WorldCell(15, 15))

        cameraEntity = world.spawn(Transform(), Camera(fovY: .pi / 3, near: 0.2, far: 4000, clearColor: Vec4(Self.skyColor, 1)))
        _ = world.spawn(SceneEnvironment(skyColor: Vec3(0.55, 0.65, 0.85), ambientIntensity: 0.5, fogColor: Self.skyColor, fogDensity: 0.0009))
        _ = world.spawn(Transform(), DirectionalLight(color: Vec3(1, 0.96, 0.88), intensity: 2.4, direction: normalize(Vec3(-0.4, -0.8, 0.3)),
                                                      shadowExtent: 120, shadowDistance: 160))
        placeCamera()
        // The first frame shows a loaded world (what a game's loading screen covers).
        streamer.finish(world: world, sources: [riderPosition])
        world.propagateTransforms()
        print("world: \(streamer.loadedCells(level: 0).count) cells in at the start, \(streamer.stats.entities) entities, "
              + "loads on \(streamer.usesWorkers ? "worker threads" : "the main thread, time-sliced"); ride \(Int(rideLength)) m at \(speed) m/s")
    }

    private var rideLength: Float { length(to - from) }

    private var riderPosition: Vec3 {
        let t = rideLength > 0 ? min(traveled / rideLength, 1) : 0
        return from + (to - from) * t
    }

    private func placeCamera() {
        let position = riderPosition + Vec3(0, 3, 0)
        let ahead = normalize(to - from)
        world.add(Transform.looking(from: position, at: position + ahead * 60 + Vec3(0, -6, 0)), to: cameraEntity)
    }

    var lighting: Lighting { Lighting(fogColor: Self.skyColor) }

    var status: String {
        let s = streamer.stats
        return String(format: "%.0f / %.0f m, %d entities, %d loading, worst frame %.1f ms", traveled, rideLength, s.entities, s.loadsInFlight,
                      worstFrame * 1000)
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        let transform = world.get(Transform.self, for: cameraEntity) ?? Transform()
        let forward = transform.rotation * Vec3(0, 0, -1)
        return ViewCamera(eye: transform.position, target: transform.position + forward, far: 4000)
    }

    func update(engine: Engine, dt: Float, time: Float) {
        if engine.input.wasPressed(.space) { paused.toggle() }
        if engine.input.wasPressed(.b) { showsBorders.toggle() }
        if !paused && !still && !finished {
            traveled += speed * dt
            // Frame times, skipping the first few (shaders and pipelines warming up).
            frames += 1
            if frames > 10 {
                let frame = engine.stats.frameTime, cpu = engine.stats.updateTime + engine.stats.renderTime
                frameTimes.append(frame)
                if frame > worstFrame { worstFrame = frame; worstFrameAt = traveled }
                worstCPU = max(worstCPU, cpu)
                if frame > 1.0 / 30 {
                    over33 += 1
                    // What the slow frame was doing (the stats are the previous frame's).
                    let s = engine.stats, w = streamer.stats
                    print(String(format: "world: %.1f ms frame at %.0f m (update %.1f, render %.1f, GPU %.1f ms; streamer %.2f ms, +%d -%d entities)",
                                 frame * 1000, traveled, s.updateTime * 1000, s.renderTime * 1000, (s.gpuTime ?? 0) * 1000,
                                 w.lastMilliseconds, w.addedLastFrame, w.removedLastFrame))
                }
            }
            if traveled >= rideLength { finishRide(engine: engine) }
        }
        placeCamera()
        streamer.update(world: world, sources: [riderPosition])
        if !finished && !still { worstStreamer = max(worstStreamer, streamer.stats.lastMilliseconds) }
        world.update(dt: Double(dt))
    }

    private func finishRide(engine: Engine) {
        finished = true
        let sorted = frameTimes.sorted()
        let p99 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.99))]
        let mean = sorted.isEmpty ? 0 : sorted.reduce(0, +) / Double(sorted.count)
        let s = streamer.stats
        print(String(format: "world ride: %d frames over %.0f m at %.0f m/s; frame mean %.2f ms, p99 %.2f ms, worst %.2f ms at %.0f m; "
                     + "worst CPU (update + render) %.2f ms; frames over 33 ms: %d; streamer worst step %.2f ms; "
                     + "%d loads, %d entities added, %d removed",
                     frameTimes.count, rideLength, speed, mean * 1000, p99 * 1000, worstFrame * 1000, worstFrameAt, worstCPU * 1000, over33,
                     worstStreamer, s.loadsFinished, s.entitiesAdded, s.entitiesRemoved))
        if quits { engine.quit(reason: "the ride finished") }
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        sceneRenderer.debugDraw = engine.debugDraw
        if showsBorders { drawBorders(engine.debugDraw) }
        sceneRenderer.renderOffscreen(world: world, engine: engine, frame: frame)
    }

    /// The borders of the loaded cells, as debug lines (green: main level in, amber: proxy).
    private func drawBorders(_ draw: DebugDraw) {
        for (cell, level, state) in streamer.tracked where state == .loaded && level != 1 {
            let corner = layout.minCorner(of: cell), s = layout.cellSize
            let color = level == 0 ? Vec4(0.2, 1, 0.3, 1) : Vec4(1, 0.7, 0.2, 1)
            let y: Float = 0.3
            let points = [Vec3(corner.x, y, corner.y), Vec3(corner.x + s, y, corner.y), Vec3(corner.x + s, y, corner.y + s), Vec3(corner.x, y, corner.y + s)]
            for i in 0..<4 { draw.line(points[i], points[(i + 1) % 4], color: color) }
        }
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws {
        sceneRenderer.draw(pass)
    }
}
