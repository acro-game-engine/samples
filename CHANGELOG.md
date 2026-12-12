# Changelog

Notable changes to the Acro samples are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Demo scene `firing6b` (engine Roadmap 6B): a firing range seen from the shooter's eyes with four weapons registered from `WeaponExamples` (pistol, assault rifle, pump shotgun, longbow) on a `Weapon` component driven by the weapons system's fire / aimDownSights / reload actions; targets with `Health`, a body and a head `Hurtbox` (×2), a 5 cm wall whose `Collider` stops hitscan rays and the bow's continuous-collision arrows, tracers and impacts from the weapon events, a crosshair that climbs with recoil and opens with the spread, and the ammo counter. Z / X / C / B or T pick the weapon (the number keys switch demo scenes); an attract loop fires each weapon until you take over.
- Demo scene `items5b` (engine Roadmap 5B): the MMO HUD kit's crafting window at a forge and an anvil with swords being smithed, bags with the weight carried and currencies, a chest and a pickup that grant real items; `ITEMS5B_WINDOW=vendor` shows the vendor window (an offer costing a currency, buyback), `=loot` the loot window with need / greed rolls.

### Changed
- The samples moved out of the Acro monorepo ([thenatespack/Acro](https://github.com/thenatespack/Acro), which has their earlier history) into this repository: Demo, SampleGame and its project (`Projects/SampleGame`), Orbfall, the WasmPlayer spike, and the scripts that use them (`render-scenes.sh`, `check-quicksave.sh`, `web-player.sh`, `wasm-size.sh`). The package depends on the [engine](https://github.com/acro-game-engine/engine) by path (`../engine`, or `ACRO_ENGINE`) when a checkout is there, else on its `main` branch on GitHub.
