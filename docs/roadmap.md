# Roadmap

Voussoir is ready for daily use when everything up to "Release" is done.

## Touch ID passkeys

- Sign with a provisioning profile that grants the app's own Keychain groups, which needs the paid Apple account ([0001](decisions/0001-engine.md)).
- Ask Apple for the browser passkey entitlement, for passkeys in iCloud Keychain.

## Daily comfort

- In WebKit tabs: ad blocking, and logins brought over from the same profile
- Memory and speed measured against Chrome on the same pages, then a budget in CI

## Release

- An own name for the Keychain item, which needs our own engine build
- Developer ID signing, notarization, and updates from GitHub releases with Sparkle, for Macs that did not build their copy ([0004](decisions/0004-updates.md))
- Homebrew cask
