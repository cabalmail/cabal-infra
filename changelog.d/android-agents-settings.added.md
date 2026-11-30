- Android: **Agents in Settings.** A new Agents category shows the
  account's agent access switch and every agent that can reach the
  mailbox through the MCP server, minted tokens and claude.ai connectors
  alike, with when each was last used. An agent's page renames it, sets
  it to read only or read and flag, or removes it. Connecting Claude Code
  mints a token in the app and shows it once, with the `claude mcp add`
  command to copy; connecting claude.ai shows the connector's server URL
  and OAuth client ID, which the kit now reads from `config.json`'s
  `mcp_client_id`. PR 5 of `docs/1.x/agent-access-settings-plan.md`.
