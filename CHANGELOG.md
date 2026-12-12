# Changelog

Notable changes to the Acro samples are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Demo scene `items5b` (engine Roadmap 5B): the MMO HUD kit's crafting window at a forge and an anvil with swords being smithed, bags with the weight carried and currencies, a chest and a pickup that grant real items; `ITEMS5B_WINDOW=vendor` shows the vendor window (an offer costing a currency, buyback), `=loot` the loot window with need / greed rolls.
- Demo scene `menus5c` (engine Roadmap 5C): the main menu, pause menu, save slots and settings pages over a scene with a subtitled conversation, a captioned bell and red, green, yellow and blue blocks. `MENUS5C_SCREEN` (main, pause, saves, graphics, audio, accessibility, none), `MENUS5C_CONTRAST=1` (high-contrast UI), `MENUS5C_COLORBLIND=<mode>` (correction filter) with `MENUS5C_SIMULATE=1` (simulation instead), `MENUS5C_SUBTITLES=<size>` (subtitle size factor).
- Demo scene `cloth` (engine Roadmap 6A): a flag on its pole and a long banner under a crossbar in the wind, and a character walking in place in a cape fitted to its shoulders, all simulated by the XPBD cloth solver. `CLOTH_WIND=<strength>` (default 1; 0 calm, 2 a gale), `CLOTH_CLIP=<clip>` (default walk); **W** cycles the wind.

### Changed
- The samples moved out of the Acro monorepo ([thenatespack/Acro](https://github.com/thenatespack/Acro), which has their earlier history) into this repository: Demo, SampleGame and its project (`Projects/SampleGame`), Orbfall, the WasmPlayer spike, and the scripts that use them (`render-scenes.sh`, `check-quicksave.sh`, `web-player.sh`, `wasm-size.sh`). The package depends on the [engine](https://github.com/acro-game-engine/engine) by path (`../engine`, or `ACRO_ENGINE`) when a checkout is there, else on its `main` branch on GitHub.
