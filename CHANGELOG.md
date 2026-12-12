# Changelog

Notable changes to the Acro samples are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Demo scene `menus5c` (engine Roadmap 5C): the main menu, pause menu, save slots and settings pages over a scene with a subtitled conversation, a captioned bell and red, green, yellow and blue blocks. `MENUS5C_SCREEN` (main, pause, saves, graphics, audio, accessibility, none), `MENUS5C_CONTRAST=1` (high-contrast UI), `MENUS5C_COLORBLIND=<mode>` (correction filter) with `MENUS5C_SIMULATE=1` (simulation instead), `MENUS5C_SUBTITLES=<size>` (subtitle size factor).

### Changed
- The samples moved out of the Acro monorepo ([thenatespack/Acro](https://github.com/thenatespack/Acro), which has their earlier history) into this repository: Demo, SampleGame and its project (`Projects/SampleGame`), Orbfall, the WasmPlayer spike, and the scripts that use them (`render-scenes.sh`, `check-quicksave.sh`, `web-player.sh`, `wasm-size.sh`). The package depends on the [engine](https://github.com/acro-game-engine/engine) by path (`../engine`, or `ACRO_ENGINE`) when a checkout is there, else on its `main` branch on GitHub.
