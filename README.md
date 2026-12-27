# Voussoir

A small, open-source, Mac-native browser to replace Arc.

> [!WARNING]
> Early development. There are no releases and it is not ready for daily use. Development builds use Chromium's mock keychain, so saved cookies and passwords are not protected by the macOS Keychain. Don't sign in with real accounts or import real logins.

## What it's for

- Spaces and profiles
- Favorites, pinned tabs and folders
- Today tabs that archive themselves
- Command bar
- A little window for links from other apps, and link routing
- Split view
- Ad blocking
- Chrome extensions
- Import from Arc

These are the goals, not a list of what works today.

No account and no telemetry. [Mothership](https://github.com/marcusrbrown/mothership) and [Panthea](https://github.com/marcusrbrown/panthea) will control it through a local API; it is not embedded in them.

## Building

You need an Apple silicon Mac, macOS 15 or later, and Swift 6.2 or later. The Command Line Tools are enough; Xcode is not required.

```sh
scripts/build-app.sh            # debug; or: scripts/build-app.sh release
open build/Voussoir.app
```

The first build downloads the pinned engine into `vendor/engine` and checks its SHA-256.

```sh
scripts/test.sh                 # unit tests (after the engine is downloaded)
scripts/engine-check.sh         # what the built app's engine can do
```

Data lives in `~/Library/Application Support/Voussoir`. Set `VOUSSOIR_DATA_DIR` to move all of it.

## Engine

Voussoir runs on the prebuilt Chromium framework from [Cra](https://github.com/crabrowser/cra) (MIT). [The engine decision](docs/decisions/0001-engine.md) records why, and what it costs. See [AGENTS.md](AGENTS.md) for the code layout and invariants.

## License

[MIT](LICENSE). Cra's license is in [ThirdParty/cra/LICENSE](ThirdParty/cra/LICENSE).
