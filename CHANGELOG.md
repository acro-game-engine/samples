# Changelog

Notable changes to the Acro samples are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Demo scene `steam7c` (engine Roadmap 7C): achievements and Steam without the SDK. Coins appear one by one and count as the `coins` stat; Collector unlocks at 10 (with progress on the way) and First Steps at once, each with the engine's achievement toast. Steam is the in-memory `FakeSteamBackend`: the status line shows the stats it stored, its rich presence and the saves mirrored to its cloud. `STEAM7C_RATE=<coins a second>`, `STEAM7C_UNLOCK=<id>` (e.g. `secretRoom`), `STEAM7C_DECK=1` (the Steam Deck UI scale); Space adds a coin, R resets.
- Demo scene `menus5c` (engine Roadmap 5C): the main menu, pause menu, save slots and settings pages over a scene with a subtitled conversation, a captioned bell and red, green, yellow and blue blocks. `MENUS5C_SCREEN` (main, pause, saves, graphics, audio, accessibility, none), `MENUS5C_CONTRAST=1` (high-contrast UI), `MENUS5C_COLORBLIND=<mode>` (correction filter) with `MENUS5C_SIMULATE=1` (simulation instead), `MENUS5C_SUBTITLES=<size>` (subtitle size factor).

### Changed
- The samples moved out of the Acro monorepo ([thenatespack/Acro](https://github.com/thenatespack/Acro), which has their earlier history) into this repository: Demo, SampleGame and its project (`Projects/SampleGame`), Orbfall, the WasmPlayer spike, and the scripts that use them (`render-scenes.sh`, `check-quicksave.sh`, `web-player.sh`, `wasm-size.sh`). The package depends on the [engine](https://github.com/acro-game-engine/engine) by path (`../engine`, or `ACRO_ENGINE`) when a checkout is there, else on its `main` branch on GitHub.
