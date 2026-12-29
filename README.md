<p align="center"><img src="docs/images/icon.png" width="128" height="128" alt=""></p>

# Voussoir

A small, open-source, Mac-native browser to replace Arc. A voussoir is one of the wedge-shaped stones that make an arch.

> [!WARNING]
> Early development. There are no releases and it is not ready for daily use. A build protects saved cookies and passwords with the macOS Keychain only when it is signed with a certificate, which `scripts/build-app.sh` does when this Mac has an Apple Development one (a free Apple account in Xcode is enough). Don't sign in to real accounts in an unsigned build.

## What works

- Spaces, each with its own profile (logins, cookies, extensions), color and icon
- Favorites, pinned tabs, nested folders, and Today tabs that archive themselves
- A command bar for addresses, searches, open tabs and the archive
- Split view with resizable panes
- A little window for links from other apps, and rules that send links to a space
- Settings for the search engine, archiving and link rules
- Chrome extensions, Manifest V2 included, with toolbar buttons
- Ad blocking with uBlock Origin
- Netflix, Spotify, Disney+ and other protected streaming, in tabs drawn by WebKit
- Several windows on the same tabs, which come back after a restart
- Private windows, with ad blocking, that leave no tabs, history or logins behind
- Downloads that go straight to the Downloads folder, in a list that is kept between launches
- Import of Arc's spaces, tabs, folders, splits, favorites, link rules and site icons, and in a signed build its logins, passwords, cards, history and site data

Not yet: Touch ID passkeys, automatic updates, the local API. [The roadmap](docs/roadmap.md) has the order.

No account and no telemetry. On its own, Voussoir contacts GitHub for uBlock Origin (unless ad blocking is off) and the Chromium services that update extensions, certificate lists and Safe Browsing lists.

[Mothership](https://github.com/marcusrbrown/mothership) and [Panthea](https://github.com/marcusrbrown/panthea) will control it through a local API; it is not embedded in them.

## Building

You need an Apple silicon Mac, macOS 15 or later, and Swift 6.2 or later. The Command Line Tools are enough; Xcode is not required.

```sh
scripts/build-app.sh            # debug; or: scripts/build-app.sh release
open build/Voussoir.app
```

`scripts/install-app.sh` builds a release and puts it in `/Applications`. Run it again for a newer one. It warns when the build has no certificate: such a build doesn't protect logins, so don't sign in to real accounts in it. **Voussoir > About Voussoir** shows the build's number, which is the time it was made.

The first build downloads the pinned engine into `vendor/engine` and checks its SHA-256.

```sh
scripts/test.sh                 # unit tests (after the engine is downloaded)
scripts/check-app.sh            # drives the built debug app; pictures go to build/check
```

Data lives in `~/Library/Application Support/Voussoir`. Set `VOUSSOIR_DATA_DIR` to move it. WebKit tabs keep their cookies and site data in `~/Library/WebKit/dev.mrbro.voussoir`; to be rid of those as well, delete that folder.

## Engine

Voussoir runs on the prebuilt Chromium framework from [Cra](https://github.com/crabrowser/cra) (MIT). [The engine decision](docs/decisions/0001-engine.md) records why, and what it costs. See [AGENTS.md](AGENTS.md) for the code layout and invariants.

## License

[MIT](LICENSE). Cra's license is in [ThirdParty/cra/LICENSE](ThirdParty/cra/LICENSE).
