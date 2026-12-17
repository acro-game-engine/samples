// The Android player (the engine's docs/Android.md): the entry point an exported game's Android library
// has, with SampleGame linked in statically. Only part of the package with ENGINE_ANDROID=1, as a
// shared library (libAndroidPlayer.so) that NativeActivity loads. `GamePlayer.androidMain`
// registers the module and runs the game from `Engine.runApp` with the pack the APK carries.
//
//   Editor --cook Projects/SampleGame --platform macos --gpu astc --out /tmp/pack
//   PACKAGE=. PRODUCT=AndroidPlayer APP_ID=dev.acro.samplegame PACK=/tmp/pack/SampleGame.pack \
//       ../engine/Scripts/android-emulator-smoke.sh
//
// The editor's Android export generates the same entry point for any project and packages, signs,
// installs and runs it (the engine's docs/Android.md "Exporting"):
//
//   Editor --build-game Projects/SampleGame --platform android --run --seconds 60 --screenshot /tmp/sg.png
import Engine
#if os(Android)
@_extern(c, "acro_module_v1") func gameModuleEntry(_ module: UnsafeMutableRawPointer) -> Int32

/// NativeActivity → ANativeActivity_onCreate (the engine's CAndroid glue) → here, on the main thread.
@_cdecl("acro_android_main")
public func androidMain() {
    GamePlayer.androidMain(module: { gameModuleEntry($0) })
}
#endif
