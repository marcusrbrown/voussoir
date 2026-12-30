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
- **Both kinds of MCP.** Revision 2026-07-28 has no handshake, and earlier ones open with `initialize`. The command answers both, without a library.

## Consequences

- Any program that runs as the user can use the browser while agents are on. It could also read the browser's files, so asking per program would add little.
- An agent's configuration is one line that stays the same, and its connection outlives the app's restarts.
- A page's text can try to instruct the agent that reads it. The tools tell the agent to treat it as information; keeping to that is up to the agent.
- A page that only an agent has read is unloaded after a minute.
