import Engine
#if os(WASI)
import WASIFoundation
#else
import Foundation
#endif

/// Items, crafting and trading (Roadmap 5B) on the MMO HUD kit: the player stands at a forge and
/// an anvil with the default crafting window open (the starter recipe table: smelting, a sword
/// for coin, a pouch, a potion, a ring paid in Vale Tokens), a sword being smithed, the bags
/// showing the weight carried against the limit and the Vale Tokens currency. A chest beside it
/// grants real items when opened (`Container` with a `.loot`-style roll), and a pickup lies on the
/// ground. `ITEMS5B_WINDOW=vendor` shows the default vendor window instead (an offer costing a
/// currency, buyback), `=loot` the loot window with a need / greed roll for the ogre's axe.
final class ItemsScene: DemoScene {
    static let name = "items5b"
    static let summary = "Items: crafting at stations, weight limits, currencies, chests and pickups granting real items, vendor and loot windows"

    private let showcase: MMOHUDShowcase
    private let sceneRenderer: SceneRenderer
    private let ui = UIContext.gameUI()
    private let hud: GameplayHUD
    private var time: Float = 0

    var uiContext: UIContext? { ui }
    var initialView: OrbitView { OrbitView(yaw: 0, pitch: 0.4, distance: 14, target: Vec3(0, 1.5, 9)) }
    var lighting: Lighting { Lighting(direction: normalize(Vec3(0.4, 0.8, -0.45)), intensity: 1.25, fogColor: Vec3(0.46, 0.56, 0.68), fogDensity: 0.012,
                                      shadowExtent: 40) }
    var status: String {
        let world = showcase.world
        let job = world.craftingJob(of: showcase.player)
        return "carrying \(Int(world.inventoryWeight(of: showcase.player))) / \(Int(world.weightLimit(of: showcase.player)))"
            + (job.map { ", crafting \($0.recipe) \(Int($0.progress * 100))%" } ?? "")
    }

    init(renderer: Renderer) throws {
        let env = ProcessInfo.processInfo.environment
        showcase = MMOHUDShowcase(mobs: 6)
        let world = showcase.world
        let player = showcase.player
        // Starter recipes and the starter items they use (weights included).
        world.items.register(DataTable.starterItemTable.itemDefinitions.filter { world.items.definition($0.id) == nil })
        for recipe in DataTable.starterRecipeTable.recipes { world.crafting.register(recipe) }
        sceneRenderer = try SceneRenderer(device: renderer.device, quality: renderer.quality)
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(0.42, 0.5, 0.36, 1), checker: true, specular: 0.05),
                                           key: "ground")
        try sceneRenderer.registerMaterial(Material(shading: .blinnPhong, baseColor: Vec4(1, 1, 1, 1), specular: 0.25, shininess: 24), key: "unit")
        _ = world.spawn(SceneEnvironment(fogColor: Vec3(0.46, 0.56, 0.68), fogDensity: 0.012))
        _ = world.spawn(Transform(rotation: .lookRotation(forward: -Vec3(0.4, 0.8, -0.45))), DirectionalLight(intensity: 1.25, shadowExtent: 40))
        _ = world.spawn(Transform(position: Vec3(0, -0.5, 30), scale: Vec3(140, 1, 140)),
                        MeshRenderer(mesh: .cube, material: MaterialHandle("ground"), castsShadows: false))
        for entity in [player, showcase.ogre] + showcase.party + showcase.mobs {
            world.modify(Transform.self, for: entity) { $0.position.y = $0.scale.y * 0.5 }
        }
        // A forge and an anvil within reach, a chest and a herb pickup in front.
        let forge = world.spawn(Transform(position: Vec3(-1.8, 0.5, 1.5), scale: Vec3(1.2, 1, 1)), Name("Forge"),
                                CraftingStation(kind: "forge", range: 4), MeshRenderer(mesh: .cube, material: MaterialHandle("unit"), tint: Vec3(0.8, 0.35, 0.15)))
        let anvil = world.spawn(Transform(position: Vec3(1.6, 0.3, 1.5), scale: Vec3(0.9, 0.6, 0.5)), Name("Anvil"),
                                CraftingStation(kind: "anvil", range: 4), MeshRenderer(mesh: .cube, material: MaterialHandle("unit"), tint: Vec3(0.3, 0.3, 0.34)))
        _ = forge
        let chest = world.spawn(Transform(position: Vec3(0, 0.35, 3), scale: Vec3(1, 0.7, 0.6)), Name("Chest"), Interactable(),
                                Container(items: ["copperOre": 6, "peacebloom": 4], money: 250),
                                MeshRenderer(mesh: .cube, material: MaterialHandle("unit"), tint: Vec3(0.55, 0.38, 0.2)))
        _ = world.spawn(Transform(position: Vec3(-0.8, 0.1, 2.2), scale: Vec3(0.25, 0.2, 0.25)), Name("Peacebloom"), Interactable(action: .pickUp),
                        Pickup(item: "peacebloom", count: 2), MeshRenderer(mesh: .cube, material: MaterialHandle("unit"), tint: Vec3(0.9, 0.85, 0.4)))
        world.propagateTransforms()
        world.modify(Inventory.self, for: player) { $0.maxWeight = 60 }
        _ = world.grantItems([ItemGrant("copperBar", count: 9), ItemGrant("leatherStrip", count: 6), ItemGrant("emptyVial", count: 2)],
                             money: 0, currencies: ["valeTokens": 5, "honor": 120], to: player)
        // The chest opens into the bags through the World API (as the interaction system does).
        if let opened = world.openContainer(chest, by: player), opened.result.succeeded {
            world.modify(Container.self, for: chest) { $0.open = true; $0.items = [:]; $0.money = 0 }
        }

        let layer = world.addGameUI(assets: { nil }, in: ui.root)
        layer.automaticGameplayHUD = false
        layer.show(UIBuild.mmoHud)
        hud = GameplayHUD(world: world)
        hud.camera = showcase.camera
        layer.gameplayHUD = hud
        showcase.engage()
        switch env["ITEMS5B_WINDOW"] ?? "crafting" {
        case "vendor":
            let vendor = world.spawn(Transform(position: Vec3(2.5, 1, 2)), Name("Quartermaster"),
                                     Vendor(items: [VendorItem(item: "travelersPack", price: 2_500), VendorItem(item: "signetRing", currencies: ["valeTokens": 5]),
                                                    VendorItem(item: "healingPotion", price: 25, count: 5, stock: 3, restock: 600)]))
            if let pelt = world.get(Inventory.self, for: player)?.bagItems.first(where: { $0.item.item == "wolfPelt" })?.location {
                _ = world.sellToVendor(vendor, at: pelt, by: player)
            }
            hud.openVendor(vendor)
        case "loot":
            // The ogre dies with an epic axe the party rolls need / greed / pass for.
            world.loot.register(LootTable(entries: [LootEntry(item: "greatAxe"), LootEntry(item: "wolfPelt", count: LootRange(2)),
                                                    LootEntry(item: "copperOre", count: LootRange(3))], money: LootRange(1_500, 2_000)),
                                as: "Loot/Items5B Ogre.loot")
            var group = LootGroup(id: "party", members: ["doug", "brann", "ilsa", "tobin", "mara"])
            group.mode = .needBeforeGreed
            group.threshold = .rare
            world.setLootGroup(group)
            world.modify(Health.self, for: showcase.ogre) { $0.current = 0; $0.dead = true }
            world.modify(Transform.self, for: showcase.ogre) { $0.position = Vec3(0.5, 1.1, 4) }
            world.add(LootDropper(table: "Loot/Items5B Ogre.loot", tagger: "doug"), to: showcase.ogre)
            world.fillCorpseLoot(showcase.ogre)
            hud.openLoot(showcase.ogre)
        default:
            hud.openCrafting(anvil)
            _ = world.startCrafting("copperSword", quantity: 2, station: anvil, by: player)
        }
    }

    func camera(orbitEye: Vec3, target: Vec3) -> ViewCamera {
        let m = showcase.world.worldMatrix(of: showcase.camera)
        let eye = Vec3(m.c3.x, m.c3.y, m.c3.z)
        return ViewCamera(eye: eye, target: eye - Vec3(m.c2.x, m.c2.y, m.c2.z))
    }

    func update(engine: Engine, dt: Float, time t: Float) {
        time += dt
        showcase.world.update(dt: Double(dt))
    }

    func renderOffscreen(engine: Engine, frame: Frame) {
        sceneRenderer.renderOffscreen(world: showcase.world, engine: engine, frame: frame)
    }

    func drawShadowCasters(_ pass: RenderPass) {}

    func draw(_ pass: RenderPass) throws { sceneRenderer.draw(pass) }

    func drawUI(_ list: UIDrawList) { ui.draw(into: list) }
}
