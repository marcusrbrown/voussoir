# 0002: Protected streaming

## Status

Accepted.

## Context

Netflix, Spotify, Disney+ and similar services refuse a Chromium browser whose Widevine is not certified ("Verified Media Path"). Certification is a paid agreement with Google's partners that also covers the signing of every release ([Cra's notes](https://github.com/crabrowser/cra/blob/main/docs/protected-media.md) put it at about €10,000 to start).

The same services play in Safari with Apple's FairPlay. WebKit offers FairPlay to every Mac app, without an entitlement or a fee.

## Decision

A tab's page is drawn by one of two engines, picked by its address: WebKit for the services in `StreamingSites.swift`, Chromium for everything else. **View > Use Safari's Engine for This Site** changes it for any site.

- A link or an address that belongs to the other engine opens there in the same tab. The tab's back history does not move with it.
- A WebKit page stays in WebKit wherever its own links lead, because signing in often goes through another site and back.
- A popup that has an opener stays in the opener's engine, or the two could not talk to each other. A link to a new tab has none.
- The list has the services' players, not whole companies. Other sites sign people in through addresses such as `accounts.spotify.com`, and that has to finish in the engine it started in.

## Consequences

- Each profile has separate logins in WebKit. The first time a profile goes to a site there, the site's cookies are copied from its Chromium, so the user is signed in. **View > Copy Login to Safari's Engine** does it again. After that the two are separate: signing out in one does not reach the other.
- Only cookies go along. A service that keeps its login elsewhere, such as in the page's local storage, asks to sign in once more.
- WebKit doesn't encrypt its cookies, as in Safari, while Chromium's are protected by the Keychain. So only the cookies of the page's own host are copied, whatever path they are for, and only for sites that open in WebKit, not for the ones that sign the user in to them.
- Chrome extensions, uBlock Origin included, do not run in WebKit pages.
- WebKit does not say whether the user or a script started a download, so these tabs ask before each one.
- WebKit keeps its data in `~/Library/WebKit/dev.mrbro.voussoir`, outside `VOUSSOIR_DATA_DIR`. The identifier of each store comes from the profile and a number in the data folder (`webkit-stores`). A new data folder therefore starts signed out, but deleting one leaves its WebKit data behind.
- A few conveniences use private WebKit names, each behind a check that they exist: the speaker on a playing tab, Picture in Picture and the inspector.
