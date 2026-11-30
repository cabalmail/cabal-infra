- **Agents can mark mail read or unread and move it.** A new access
  level, `read_write` ("Full access" in the apps), adds two MCP tools:
  `mark_read`, which adds or removes `\Seen` and nothing else, and
  `move_messages`, which moves messages between two folders the agent
  covers. An agent's folders (INBOX by default) can now be widened for
  minted and claude.ai agents alike through `update_agent`, and minted
  with `agent-grant.py --folder`. claude.ai gets a third OAuth scope,
  `cabal-mcp/mail.write`; a connector signed in before it needs to
  reconnect to reach Full access. The authorizer now hands the MCP Lambda
  a capability list (`flag`, `mark_read`, `move`) derived from the access
  level, and each write tool is gated on its capability. Phase B of
  `docs/1.x/agent-mail-access-plan.md`.
