# 0001: Browser engine

## Status

Accepted.

## Context

Voussoir needs a Chromium engine that a small Swift app can embed, with Chrome extensions, H.264/AAC playback and Touch ID passkeys.

CEF (Chromium Embedded Framework) is the usual choice, but:

- Standard CEF builds leave out H.264 and AAC ([chromiumembedded/cef#3559](https://github.com/chromiumembedded/cef/issues/3559), open).
- Touch ID passkeys cannot use the app's keychain group ([cef#4407](https://github.com/chromiumembedded/cef/issues/4407), open).
- [Cra](https://github.com/crabrowser/cra) measured about 4 MB more browser-process memory per tab on CEF before it moved off CEF (its `docs/chromium-engine.md`).

Forking Cra, an MIT-licensed Arc replacement, is the other shortcut. It is too large a base for a slim browser.

## Decision

Use Cra's prebuilt Chromium framework: Chrome's own framework plus an embedding layer. Voussoir is its own app on top of it.

`scripts/engine.env` pins the engine release, its SHA-256 and the upstream commit the header comes from. `Sources/CraEngine/include/CraEngine.h` is that header, byte for byte. The app reaches the engine through `ChromiumPage.swift` and `Engine.swift`.

## Consequences

- The published framework has Cra's name and icon. `scripts/name-engine.py` puts Voussoir's on its pages when the app is built. What is compiled in stays: the file names of the framework and its helpers, and the `Cra Safe Storage` Keychain item.
- Touch ID passkeys should work with the published framework, which is not tried yet. It takes their Keychain group from the running app's `com.apple.application-identifier` entitlement. macOS accepts that only from an app with a provisioning profile, and one from a free Apple account expires after 7 days, so they need a paid account. Passkeys in iCloud Keychain also need Apple's approval for `com.apple.developer.web-browser.public-key-credential`.
- An engine of our own, from Cra's `scripts/build-chromium.sh`, would need about 45 GB of disk and, as Cra measured on an M2 Max, 2 to 4 hours for each build. Every Chromium update would be ours to build: Cra moved through six versions between 14 November and 18 December 2026.
- A build signed with a certificate uses the Keychain, under Cra's item name. An ad hoc build uses Chromium's mock keychain, because macOS would ask for access after every build: **it does not protect saved cookies and passwords.**
- Upstream publishes no build attestation. The pinned SHA-256 guarantees the download does not change, not how it was built.
- The interface is Cra's internal one and can change on any update. An update is a reviewed change that must pass the engine check.
- Upstream's `engine-*` tags mark its `main` at publishing time, before the matching source change merges, so a tag's own header can be older than its engine. `scripts/update-engine.sh` takes the header from the commit that moves upstream's own pin to that release.
- The engine keeps Manifest V2 extensions running, which Chrome removed, so the full uBlock Origin works.
- It includes H.264 and AAC, and Widevine at the level that needs no certification. The large streaming services ask for more, so they need another path.
- The fallback is CEF behind the same `Page` type.

## Evidence/links

`scripts/check-app.sh` on `engine-159.0.8154.113-33`, under Voussoir's own bundle ID, shows:

- page load and paint
- H.264 and AAC
- WebGL2
- separate profiles
- popups that keep their opener
- `navigator.webdriver` false
- a plain Chrome user agent
- a clean quit
