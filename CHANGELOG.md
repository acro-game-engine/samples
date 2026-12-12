# Changelog

Notable changes to the Acro samples are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Demo scene `firing6b` (engine Roadmap 6B): a firing range seen from the shooter's eyes with four weapons registered from `WeaponExamples` (pistol, assault rifle, pump shotgun, longbow) on a `Weapon` component driven by the weapons system's fire / aimDownSights / reload actions; targets with `Health`, a body and a head `Hurtbox` (×2), a 5 cm wall whose `Collider` stops hitscan rays and the bow's continuous-collision arrows, tracers and impacts from the weapon events, a crosshair that climbs with recoil and opens with the spread, and the ammo counter. Z / X / C / B or T pick the weapon (the number keys switch demo scenes); an attract loop fires each weapon until you take over.
- Demo scene `items5b` (engine Roadmap 5B): the MMO HUD kit's crafting window at a forge and an anvil with swords being smithed, bags with the weight carried and currencies, a chest and a pickup that grant real items; `ITEMS5B_WINDOW=vendor` shows the vendor window (an offer costing a currency, buyback), `=loot` the loot window with need / greed rolls.
- Demo scene `menus5c` (engine Roadmap 5C): the main menu, pause menu, save slots and settings pages over a scene with a subtitled conversation, a captioned bell and red, green, yellow and blue blocks. `MENUS5C_SCREEN` (main, pause, saves, graphics, audio, accessibility, none), `MENUS5C_CONTRAST=1` (high-contrast UI), `MENUS5C_COLORBLIND=<mode>` (correction filter) with `MENUS5C_SIMULATE=1` (simulation instead), `MENUS5C_SUBTITLES=<size>` (subtitle size factor).
- Demo scene `cloth` (engine Roadmap 6A): a flag on its pole and a long banner under a crossbar in the wind, and a character walking in place in a cape fitted to its shoulders, all simulated by the XPBD cloth solver. `CLOTH_WIND=<strength>` (default 1; 0 calm, 2 a gale), `CLOTH_CLIP=<clip>` (default walk); **W** cycles the wind.
- Demo scene `brain7b` (engine Roadmap 7B): five guards run the stock utility guard brain with Perception (sight cones tested against the walls, hearing, fading memory). A thief walks a loop and throws a bottle every 7 s (B throws one); the guards investigate the noise, chase what they see and search where they last saw it. Guards are colored by what they do; their cones by how aware they are. R resets.

### Changed
- The samples moved out of the Acro monorepo ([thenatespack/Acro](https://github.com/thenatespack/Acro), which has their earlier history) into this repository: Demo, SampleGame and its project (`Projects/SampleGame`), Orbfall, the WasmPlayer spike, and the scripts that use them (`render-scenes.sh`, `check-quicksave.sh`, `web-player.sh`, `wasm-size.sh`). The package depends on the [engine](https://github.com/acro-game-engine/engine) by path (`../engine`, or `ACRO_ENGINE`) when a checkout is there, else on its `main` branch on GitHub.
