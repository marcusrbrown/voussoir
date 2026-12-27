# Voussoir agent instructions

## Read first

[README.md](README.md) for what this is, and the ADRs in [docs/decisions](docs/decisions) for architecture choices.

## Invariants

- `VoussoirCore` has no AppKit and no engine.
- Only `Page` and `Engine` touch engine types on the app's behalf. `EngineCheck` may read engine values to verify them.
- The vendored `CraEngine.h` stays byte-identical to upstream. It changes only through `scripts/update-engine.sh`.
- No account, no telemetry.
- Importers never write to the source browser.
- Private browsing data never goes into tests, logs, commits or issues.
- No code from GPL projects such as Nook, Ora, Helium or Rio: this is MIT.

## Layout

```text
Sources/
  VoussoirCore/   Models, importers, decisions
  Voussoir/       The app; Page.swift wraps an engine browser, Engine.swift starts and stops Chromium
  CraEngine/      Vendored engine header
Tests/            Unit tests for VoussoirCore
scripts/          Build, test, engine pin
ThirdParty/       Licenses
docs/decisions/   ADRs
```

## Commands

```sh
scripts/build-app.sh [debug|release]
scripts/test.sh
scripts/engine-check.sh
scripts/update-engine.sh [engine-tag]
open build/Voussoir.app
```

`VOUSSOIR_DATA_DIR` moves all data; use it to stay off your real profile.

## Verification

- `scripts/build-app.sh debug`
- `scripts/test.sh`
- `scripts/engine-check.sh` (opens the built app on a throwaway profile; required for engine, `Page` or `Engine` changes)

A successful build is not proof that the engine works.

## Fro Bot

Automation lives in [.github/workflows/fro-bot.yaml](.github/workflows/fro-bot.yaml). It reviews PRs and runs a daily report at 03:30 UTC; it also responds to `@fro-bot` mentions from owner/members/collaborators. Its PR review verdict is the required approval on `main`; PRs it skips (bot authors, forks) need an owner approval. It runs on Linux, so it cannot build Swift for macOS. Fro Bot never merges or pushes to `main`.
