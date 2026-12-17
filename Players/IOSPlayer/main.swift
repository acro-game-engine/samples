// The iOS player (the engine's docs/iOS.md): the `main.swift` an exported game's player has, with
// SampleGame linked in statically, for the iOS Simulator. Only part of the package with
// ACRO_IOS_PLAYER=1. On iOS `GamePlayer.main` starts the app (UIKit owns the run loop) and runs
// the game from a display link once its window scene connects.
//
//   Editor --cook Projects/SampleGame --platform ios --out /tmp/pack
//   ../engine/Scripts/ios-sim-smoke.sh --package . --product IOSPlayer --pack /tmp/pack/SampleGame.pack
// The iOS export does all of this from the project (engine docs/iOS.md "Exporting"):
//   Editor --build-game Projects/SampleGame --platform ios --run
import Engine
@_extern(c, "acro_module_v1") func gameModuleEntry(_ module: UnsafeMutableRawPointer) -> Int32
GamePlayer.main(module: { gameModuleEntry($0) })
