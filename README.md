# Acro samples

Examples for the [Acro](https://github.com/acro-game-engine/engine) game engine:

| | |
|---|---|
| `Sources/Demo/` | **Demo**: the engine's feature and rendering scenes, one executable (`Demo --list` names them) |
| `Sources/SampleGame/`, `Projects/SampleGame/` | **SampleGame**: a small game as a game module, and its editor project (scenes, assets, playtests) |
| `Sources/Orbfall/` | **Orbfall**: a peg-clearing arcade game as a game module |
| `Spikes/WasmPlayer/` | The browser player with SampleGame linked in (WebAssembly builds only) |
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

## Scripts

- `Scripts/render-scenes.sh [quality] [output-dir]` renders every Demo scene on each available backend and checks that they match (`GOLDEN_DIR` compares with reference images using the engine's `Scripts/compare-golden.sh`).
- `Scripts/check-quicksave.sh [backend]` drives the `character` scene's quick save and load and checks that everything is put back.
- `Scripts/web-player.sh <game.pack>` builds `WasmPlayer` with the Swift WebAssembly SDK (`ENGINE_WASM=1`) and serves it with the engine's web page (`Web/`); `--demo` serves the Demo's scenes instead. See the engine's `docs/wasm-spike.md`.
- `Scripts/wasm-size.sh` builds the release browser player and checks its size budgets.

## License

See [LICENSE](LICENSE). The Demo's models have their own licenses: [Sources/Demo/Models/LICENSE.md](Sources/Demo/Models/LICENSE.md).

The Acro name, logo and app icon are trademarks of The Acro Authors and are not covered by the MPL. Using them to refer to Acro, including "Made with Acro" credits, is welcome; see the [trademark policy](https://github.com/acro-game-engine/branding/blob/main/TRADEMARKS.md). The official logo files are in [acro-game-engine/branding](https://github.com/acro-game-engine/branding).
