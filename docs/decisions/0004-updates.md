# 0004: Updates

## Status

Accepted. For copies that were built on the Mac they run on.

## Context

There are no releases yet, so a new version means pulling, building and installing by hand. A hosted update needs the signing certificate in CI, and for other people's Macs a paid Apple Developer account. macOS lets a new version read the saved logins only when it is signed like the old one.

## Decision

Voussoir builds its updates itself, from the newest commit on `main` that has passed CI.

- **Only where that works.** The copy is a release, signed with a certificate whose key is on this Mac. Any other copy asks nobody and shows no setting.
- **Looks every four hours,** a minute after the start, and on **Check for Updates**. It asks GitHub without an account, and sends the commit it was built from for a comparison.
- **Never leaves a test build by itself.** A commit that is not on `main` is one. **Check for Updates** goes back to `main`.
- **Builds in a checkout of its own,** `Updates/source` in the data folder, with none of the user's git settings, at background priority. The first build takes some minutes, later ones about one.
- **Takes only a build with the same signature** and the right commit. It is for the copy that asked for it: another one that uses the same data folder leaves it alone, until it builds an update of its own.
- **Installs when the app quits,** as the last thing the process does. The new app and the old one change places in one step, so there is always a whole app. It never restarts by itself.

## Consequences

- What passes CI on `main` runs on this Mac without another look. Branch protection and the review are what stands before that.
- It takes about 1 GB of disk, and Xcode or its command line tools.
- The app has to be on the volume of the data folder, in a folder that the user can write in. Settings says so when it is not.
- When the engine does not shut down cleanly, the update waits for the next quit.
- The replaced copy is deleted when the new one starts, so going back means building an older commit by hand.
- Macs that did not build their copy get nothing from this. They need releases that are signed and hosted, for which Sparkle is the plan. The button, the setting and the row in the sidebar can stay.
