# Contributing to the Acro samples

This repo holds the Demo, SampleGame (with its project in `Projects/SampleGame`), Orbfall and the web, iOS and Android players (`Players/`). Changes to the engine itself go to [acro-game-engine/engine](https://github.com/acro-game-engine/engine), and editor changes go to [acro-game-engine/editor](https://github.com/acro-game-engine/editor). Each has its own CONTRIBUTING.

## Set up

You need Swift 6.4 (Xcode 27 on macOS). Clone the engine next to this repo, so the package uses it by path:

```sh
git clone https://github.com/acro-game-engine/engine
git clone https://github.com/acro-game-engine/samples
cd samples
swift build
swift run -c release Demo
```

Without `../engine`, or without `ACRO_ENGINE` set to an engine checkout, SwiftPM fetches the engine's `main` branch.

## Making a change

- Follow the style of the surrounding code.
- Use release builds (`-c release`) when you run the Demo or measure performance.
- Check the samples still build with `swift build`. If you changed SampleGame, check it still loads as a game module: `GameRunner SampleGame --check`, built from the engine (see the README).
- There's no CI yet.

## Pull requests

1. Fork the repository and create a branch from `main`.
2. Make your change, and describe what it does and how you checked it.
3. Security problems: don't open a public issue; follow [SECURITY.md](SECURITY.md).
