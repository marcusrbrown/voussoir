# Roadmap

Voussoir is ready for daily use when everything up to "Release" is done.

## Next: safe logins

- Sign development builds with a stable identity, so Chromium can use the macOS Keychain instead of its mock one. Ad hoc signatures change on every build, and macOS would ask for access each time.
- Import cookies, passwords and history from Arc, per profile. Blocked until the Keychain is in use.

## Our own engine build

The published engine carries Cra's team ID, bundle ID and Keychain item name ([0001](decisions/0001-engine.md)).

- Build it from Cra's sources with Voussoir's branding, in CI or on a rented Mac.
- Touch ID passkeys: needs that build, an Apple Developer team and Apple's browser passkey entitlement.

## Streaming

The large services refuse Chromium's Widevine without a paid certification. Open them in a WebKit page instead, where Apple's FairPlay works: Netflix, Disney+, Prime Video, Spotify and similar.

## Local API

A local, token-protected MCP server for Mothership and Panthea: list, open, read and close tabs; every action visible in the window.

## Daily comfort

- Settings: search engine, archive time, link rules, default space
- Peek for links from pinned tabs, sidebar on hover while hidden, tab previews in the switcher
- Private windows, downloads that survive a restart, crashed-page message
- Memory and speed measured against Chrome on the same pages, then a budget in CI

## Release

- Developer ID signing, notarization, automatic updates, app icon
- Homebrew cask
