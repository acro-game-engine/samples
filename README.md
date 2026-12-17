# Acro samples

Examples for the [Acro](https://github.com/acro-game-engine/engine) game engine:

| | |
|---|---|
| `Sources/Demo/` | **Demo**: the engine's feature and rendering scenes, one executable (`Demo --list` names them) |
| `Sources/SampleGame/`, `Projects/SampleGame/` | **SampleGame**: a small game as a game module, and its editor project (scenes, assets, playtests) |
| `Sources/Orbfall/` | **Orbfall**: a peg-clearing arcade game as a game module |
| `Projects/ActionTemplate/`, `Projects/PlatformerTemplate/` | **Project templates**: a third-person action game and a 2D platformer, each a complete project with its own game code package and playtests (the editor's New Project templates) |
| `Players/` | SampleGame's players with it linked in statically: `WebPlayer` (WebAssembly builds only), `IOSPlayer` (`ACRO_IOS_PLAYER=1`) and `AndroidPlayer` (`ENGINE_ANDROID=1`) |
| `Scripts/` | Scene renders, the quick-save check, the web player and its size check |

Its sibling repositories are [engine](https://github.com/acro-game-engine/engine) (the `Engine` library and `GameRunner`) and [editor](https://github.com/acro-game-engine/editor).

## The engine dependency

`Package.swift` uses a checkout of the engine beside this one (`../engine`) when there is one, or the folder in `ACRO_ENGINE`; otherwise it fetches the engine's `main` branch from GitHub. Cloning the three repositories side by side lets you change the engine and the samples together:

```sh
git clone https://github.com/acro-game-engine/engine
git clone https://github.com/acro-game-engine/samples
git clone https://github.com/acro-game-engine/editor   # for the editor
```

See the engine's README, "Building", for each platform's dependencies (Swift 6.4; on Linux, Vulkan and GLFW). On Windows the engine works only as a path dependency, so the side-by-side layout is needed there.

## Run the demo

```sh
swift run -c release Demo --list            # the scenes
swift run -c release Demo --scene shadows   # one scene, by name or number
swift run -c release Demo --help
```

Use release builds when you run anything: debug builds are much slower per frame.

## Run SampleGame

SampleGame and Orbfall are library targets that the editor and `GameRunner` build and link into a game module, then load.

In the editor (from the editor's checkout), open the project; its `Project.json` points back at this package (`"game": {"package": "../..", "target": "SampleGame"}`), so the editor builds the game code from here:

```sh
cd ../editor
swift run -c release Editor --project ../samples/Projects/SampleGame
```

Standalone, with the engine's `GameRunner`, from this folder:

```sh
swift run -c release GameRunner SampleGame Projects/SampleGame/Assets/Scenes/Main.scene
swift run -c release GameRunner SampleGame --check     # only load the module and exit
swift run -c release GameRunner Orbfall
```

On Linux, when the engine comes from GitHub (not `../engine`), SwiftPM drops the engine's unsafe flags, including the one that exports `GameRunner`'s symbols for game modules. Add it yourself: `swift run -c release -Xlinker --export-dynamic GameRunner SampleGame`.

## Project templates

`Projects/ActionTemplate` and `Projects/PlatformerTemplate` are the games the editor's New Project form (and `project.new {template: "action" | "platformer"}`) starts from. Each is a whole project like the ones the editor makes: `Project.json`, `Assets/`, `Playtests/`, and a Swift package of its own (`Package.swift`, `Sources/<Template>/`) with the game code as `Script`s. A new project gets a copy, with the code moved into its own target.

- **Action** (`Scenes/Title.scene`, then `Scenes/Arena.scene`): a Character Builder hero (a sword, a blaster, groomed hair, a cloth cape, foot and look IK, a ragdoll) with a third-person camera rig. WASD or the left stick moves (Shift walks), J / left mouse / pad west swings the sword, K / right mouse / right trigger fires the blaster (a `.weapon`), Q / pad north casts the Shockwave ability, Space jumps, Esc pauses. Three behavior-tree grunts chase and punch; they die into ragdolls. The HUD shows health, enemies left, ammo and the ability's cooldown. The game code is `ActionHero` and `Grunt`.
- **Platformer** (`Scenes/Main.scene`): pixel sprites, a tile-map level with one-way platforms on 2D physics, coins, spikes, a checkpoint and a goal star. A / D or the arrows run, Space jumps. The jump is tuned in `PlatformerPlayer`: coyote time, jump buffering, variable height and apex gravity.

The content comes from the engine's builder files (`.character`, `.meshbuild`, `.cloth`, `.groom`, `.weapon`, `.ability`, `.behavior`, `.ui`, `.sprite`, `.tilemap`), so edit those in the editor's builder tabs or as JSON. The scenes are written from them by a generator; after changing a builder file, regenerate the scenes, then run the playtests:

```sh
UPDATE_TEMPLATES=1 swift test --filter Template9BScenes
swift test --filter Template9B          # imports, script registries and every playtest of both templates
```

The samples package also builds the two game targets (`ActionTemplate`, `PlatformerTemplate`) for `TemplateTests`. To play one, open its folder in the editor, or run it headless with its playtests:

```sh
cd ../editor && swift run -c release Editor --project ../samples/Projects/PlatformerTemplate
swift run -c release GameRunner PlatformerTemplate --package Projects/PlatformerTemplate --playtest Projects/PlatformerTemplate/Playtests
```

## Scripts

- `Scripts/render-scenes.sh [quality] [output-dir]` renders every Demo scene on each available backend and checks that they match (`GOLDEN_DIR` compares with reference images using the engine's `Scripts/compare-golden.sh`).
- `Scripts/check-quicksave.sh [backend]` drives the `character` scene's quick save and load and checks that everything is put back.
- `Scripts/web-player.sh <game.pack>` builds `WebPlayer` with the Swift WebAssembly SDK (`ENGINE_WASM=1`) and serves it with the engine's web page (`Web/`); `--demo` serves the Demo's scenes instead. See the engine's `docs/WebInternals.md`.
- `Scripts/wasm-size.sh` builds the release browser player and checks its size budgets.

## License

See [LICENSE](LICENSE). The Demo's models have their own licenses: [Sources/Demo/Models/LICENSE.md](Sources/Demo/Models/LICENSE.md).

The Acro name, logo and app icon are trademarks of the Acro Team and are not covered by the MPL. Using them to refer to Acro, including "Made with Acro" credits, is welcome; see the [trademark policy](https://github.com/acro-game-engine/branding/blob/main/TRADEMARKS.md). The official logo files are in [acro-game-engine/branding](https://github.com/acro-game-engine/branding).
