# 0003: Agents

## Status

Accepted.

## Context

Mothership and Panthea, and any other agent on the Mac, should be able to use the browser the user has open: its tabs, with their logins. Such agents speak the Model Context Protocol (MCP).

Mothership serves its own tools on a loopback port with a token that changes at each launch, so an agent needs a bridge that looks both up. Any web page can also try to reach a loopback port.

## Decision

The agent starts `Voussoir --mcp`. That process speaks MCP on its standard input and output and asks the running app over a Unix socket, `agents.sock` in the data folder. Only the user's account can open the folder or the socket, and web pages cannot reach it.

- **Off by default.** The socket exists only while **Settings > Agents** is on.
- **All normal tabs, except in profiles the user hides.** A hidden tab, a private one and one that is gone get the same answer.
- **List, open, read, show and close.** Nothing is lost: closing archives a Today tab, and only unloads a pinned one.
- **Clicking and typing are a second switch**, also off by default, for any tab an agent can see. A bar on the page says who does what. Stop turns the switch off, so there is one state and it is in Settings.
- **Through Chromium's DevTools, with nothing put into the page.** An agent gets the accessibility tree's buttons, links and fields, each under Chromium's own number. The number carries the document's, so one from an earlier page is refused. Before a click, the app checks that the element is what lies there. Input goes through Chromium, so pages see it as the user's.
- **Pages stay out of sight.** Chromium drops clicks on a hidden page, so it takes the page for the one in front while an agent works on it, and for ten seconds after.
- **Both kinds of MCP.** Revision 2026-07-28 has no handshake, and earlier ones open with `initialize`. The command answers both, without a library.

## Consequences

- Any program that runs as the user can use the browser while agents are on. It could also read the browser's files, so asking per program would add little.
- An agent's configuration is one line that stays the same, and its connection outlives the app's restarts.
- A page's text can try to instruct the agent that reads it. The tools tell the agent to treat it as information; keeping to that is up to the agent.
- A page that only an agent has looked at is unloaded after five minutes. One it has worked on stays, with what it filled in.
- WebKit has no such interface, so agents can only read the tabs it draws.
- Choosing a file stays with the user: while an agent works on a page, that page can't open the file dialog.
- Menus are picked from by their text. Clicking one would open a window of macOS, which takes the user's mouse and keyboard.
- A frame from another site is not in the outline. An agent reaches it by place, from a picture.
