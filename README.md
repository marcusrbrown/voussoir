<p align="center"><img src="docs/images/icon.png" width="128" height="128" alt=""></p>

# Voussoir

A small, open-source, Mac-native browser to replace Arc. A voussoir is one of the wedge-shaped stones that make an arch.

> [!WARNING]
> Early development. There are no releases and it is not ready for daily use. A build protects saved cookies and passwords with the macOS Keychain only when it is signed with a certificate, which `scripts/build-app.sh` does when this Mac has an Apple Development one (a free Apple account in Xcode is enough). Don't sign in to real accounts in an unsigned build.

## What works

- Spaces, each with its own profile (logins, cookies, extensions), color and icon
- Favorites, pinned tabs, nested folders, and Today tabs that archive themselves
- A command bar for addresses, searches, open tabs and the archive
- Control-Tab goes back to the tab you came from. With Control held, it shows the last five, from all spaces
- Split view with resizable panes
- A little window for links from other apps, which goes back to the app you came from when it closes, and rules that send links to a space
- Shift-click a link to look at it over the page you are on. Links that leave a pinned tab or favorite open that way by themselves, with a switch in Settings
- Link addresses and tooltips under the pointer, with a switch in Settings
- VoiceOver, Full Keyboard Access, and the macOS settings for contrast, transparency, motion and color
- Settings for the search engine, archiving and link rules
- Chrome extensions, Manifest V2 included, with toolbar buttons
- Ad blocking with uBlock Origin
- Netflix, Spotify, Disney+ and other protected streaming, in tabs drawn by WebKit, signed in as the profile is in its other tabs
- Several windows on the same tabs, which come back after a restart. **Window > Restore Window Order** puts full screen ones back between those of other apps, which restarts the Dock
- Private windows, with ad blocking, that leave no tabs, history or logins behind
- A local API for agents: use tabs over MCP, and click and type in them, once you allow it
- Downloads that go straight to the Downloads folder, in a list that is kept between launches
- Updates that Voussoir builds itself, for copies built and signed on your Mac
- Import of Arc's spaces, tabs, folders, splits, favorites, link rules and site icons, and in a signed build its logins, passwords, cards, history and site data

[Using Voussoir](docs/guide.md) explains where links open and lists the keyboard shortcuts.

Not yet: Touch ID passkeys, releases to download. [The roadmap](docs/roadmap.md) has the order.

No account and no telemetry. On its own, Voussoir contacts GitHub for uBlock Origin (unless ad blocking is off) and, where it can update itself, for the newest version (unless that is off), and the Chromium services that update extensions, certificate lists and Safe Browsing lists.

## Agents

Programs on the same Mac, such as [Mothership](https://github.com/marcusrbrown/mothership) and [Panthea](https://github.com/marcusrbrown/panthea), can use Voussoir through the [Model Context Protocol](https://modelcontextprotocol.io). It is off until you turn it on under **Settings > Agents**.

The agent starts Voussoir's own command, which asks the running app. In OpenCode:

```jsonc
{
  "mcp": {
    "servers": {
      "voussoir": {
        "type": "local",
        "command": ["/Applications/Voussoir.app/Contents/MacOS/Voussoir", "--mcp"]
      }
    }
  }
}
```

| Tool | What it does |
| --- | --- |
| `list_tabs` | Lists tabs, by title, address or space |
| `open_tab` | Opens an address behind the tab you are looking at |
| `read_tab` | Returns a page's text as you see it, loading the page if needed |
| `show_tab` | Selects a tab in the window you used last |
| `close_tab` | Archives a Today tab, or unloads a pinned one |
| `inspect_tab` | Lists what can be clicked or filled in on a page |
| `screenshot_tab` | Returns a picture of the part of a page that is in view |
| `click_tab`, `type_in_tab`, `press_key` | Act on a page as you would, also while it is out of sight |

**An agent you connect can read any page in your tabs, also where you are signed in.** Settings can keep whole profiles from agents. They never see private windows. A tab an agent has opened or read carries a mark in the sidebar until you go to it.

**Clicking and typing have a switch of their own, and an agent that uses them acts as you.** While one works on a page, a bar there says what it does. **Stop** on it, or **Tabs > Stop Agents** (⌥⌘.), turns the switch off at once. Agents can't choose files, and in tabs drawn by WebKit they can only read.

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
