# Voussoir agent instructions

## Read first

[README.md](README.md) for what this is, [docs/roadmap.md](docs/roadmap.md) for what comes next, and the ADRs in [docs/decisions](docs/decisions) for architecture choices.

## Invariants

- `VoussoirCore` has no AppKit and no engine.
- A tab's `Page` is a `ChromiumPage` or a `WebKitPage`, and only `Session` picks which. `ChromiumPage` is the only type that holds an engine browser, `WebKitPage` the only one with a web view. `Engine`, `Extensions`, `PrivateSession` and `AppDelegate` call the engine's runtime; views and `BrowserModel` do not.
- `LoginStorage` changes Chromium's files only before the engine starts. Never read or print a decrypted value outside it, except in `Session.copyLogin` and the `SiteCookies.read` it uses, which hand a site's cookies to WebKit in memory.
- Windows share one `Session`: the tabs, the pages and what is saved. A `BrowserModel` is one window, with its own space and selected tabs. Every change to the workspace goes through `BrowserModel.edit`, which keeps the other windows, the pages and the saved file in step.
- The vendored `CraEngine.h` stays byte-identical to upstream. It changes only through `scripts/update-engine.sh`.
- No account, no telemetry.
- Importers never write to the source browser.
- A private window's `Session` has no file, and whatever one of its pages opens stays private.
- Agents get at tabs only through `AgentServer`, which asks `checkMayAct` before every step that changes a page, and at what `Workspace.agentTab`, `agentSpace` and `agentList` let them see.
- A row that does something on a click uses `activates`, so that the keyboard and VoiceOver can do it too. What only shows is also said, with `announce`.
- Private browsing data never goes into tests, logs, commits or issues.
- No code from GPL projects such as Nook, Ora, Helium or Rio: this is MIT.

## Layout

```text
Sources/
  VoussoirCore/   Models, importers, decisions
  Voussoir/       The app; ChromiumPage.swift and WebKitPage.swift are the two kinds of page, Engine.swift starts and stops Chromium,
                  Session.swift ties tabs to pages, BrowserModel.swift is one window's state,
                  AgentCommand.swift is `Voussoir --mcp`, AgentServer.swift answers it, AgentHands.swift works on the page, Updater.swift builds and installs updates with resources/update.sh, UICheck.swift and EngineCheck.swift are debug-only checks
  CraEngine/      Vendored engine header
Tests/            Unit tests for VoussoirCore
scripts/          Build, test, engine pin; draw-icon.swift draws the icon and docs/images
ThirdParty/       Licenses
docs/decisions/   ADRs
```

## Commands

```sh
scripts/build-app.sh [debug|release]
scripts/install-app.sh [app]
scripts/test.sh
scripts/check-app.sh
scripts/update-engine.sh [engine-tag]
swift scripts/draw-icon.swift
open build/Voussoir.app
```

`VOUSSOIR_DATA_DIR` moves all data except what WebKit tabs store, which stays in `~/Library/WebKit/dev.mrbro.voussoir` under identifiers of its own. Use it to stay off your real profile.

## Verification

- `scripts/build-app.sh debug`
- `scripts/test.sh`
- `scripts/check-app.sh` drives the built debug app on a throwaway profile, behind other windows, and leaves pictures in `build/check`. Look at them after a UI change. The app draws them itself: never use `screencapture`, which asks the user for permission. Nothing in it may take the keyboard from the app in front. With `CI` set, as on GitHub, it also presses an extension's button, which does.
- `scripts/build-app.sh` signs with this Mac's Apple Development certificate when there is one, and only such a build uses the Keychain. An ad hoc build uses Chromium's mock Keychain, which protects nothing: never sign in to real accounts in one.
- `scripts/check-app.sh --network` also installs the real uBlock Origin and plays a FairPlay test stream; run it for extension and streaming changes. No check signs in to a real service.
- `scripts/check-app.sh --full-screen` takes over the screen for some seconds: ask first when someone is using the Mac. Run it for changes to windows.

A successful build is not proof that the engine works. The checks do not cover real mouse and keyboard input, or extension popups when the window is on another desktop.

## Fro Bot

Automation lives in [.github/workflows/fro-bot.yaml](.github/workflows/fro-bot.yaml). It reviews PRs and runs a daily report at 03:30 UTC; it also responds to `@fro-bot` mentions from owner/members/collaborators. Its PR review verdict is the required approval on `main`; PRs it skips (bot authors, forks) need an owner approval. It runs on Linux, so it cannot build Swift for macOS. Fro Bot never merges or pushes to `main`.

The repository variables `FRO_BOT_MODEL_REVIEW` (PR reviews and PR comments), `FRO_BOT_MODEL_LIGHT` (issues and issue comments) and `FRO_BOT_MODEL_ACT` (schedule and dispatch) choose the model by kind of work. An unset one falls back to `FRO_BOT_MODEL`.
