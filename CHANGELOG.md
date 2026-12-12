# Changelog

Notable changes to the Acro samples are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Demo scene `brain7b` (engine Roadmap 7B): five guards run the stock utility guard brain with Perception (sight cones tested against the walls, hearing, fading memory). A thief walks a loop and throws a bottle every 7 s (B throws one); the guards investigate the noise, chase what they see and search where they last saw it. Guards are colored by what they do; their cones by how aware they are. R resets.

### Changed
- The samples moved out of the Acro monorepo ([thenatespack/Acro](https://github.com/thenatespack/Acro), which has their earlier history) into this repository: Demo, SampleGame and its project (`Projects/SampleGame`), Orbfall, the WasmPlayer spike, and the scripts that use them (`render-scenes.sh`, `check-quicksave.sh`, `web-player.sh`, `wasm-size.sh`). The package depends on the [engine](https://github.com/acro-game-engine/engine) by path (`../engine`, or `ACRO_ENGINE`) when a checkout is there, else on its `main` branch on GitHub.
