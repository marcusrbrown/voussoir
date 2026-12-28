# Roadmap

Voussoir is ready for daily use when everything up to "Release" is done.

## Our own engine build

The published engine carries Cra's team ID, bundle ID and Keychain item name ([0001](decisions/0001-engine.md)).

- Build it from Cra's sources with Voussoir's branding, in CI or on a rented Mac.
- Touch ID passkeys: needs that build, an Apple Developer team and Apple's browser passkey entitlement.

## Local API

A local, token-protected MCP server for Mothership and Panthea: list, open, read and close tabs; every action visible in the window.

## Daily comfort

- Settings: search engine, archive time, link rules, default space
- Peek for links from pinned tabs, tab previews in the switcher
- In WebKit tabs: ad blocking, and logins brought over from the same profile
- Private windows, downloads that survive a restart, crashed-page message
- Memory and speed measured against Chrome on the same pages, then a budget in CI

## Release

- An own name for the Keychain item, which needs our own engine build
- Developer ID signing, notarization, automatic updates, app icon
- Homebrew cask
