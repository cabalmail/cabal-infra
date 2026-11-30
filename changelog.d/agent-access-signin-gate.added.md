- **claude.ai sign-ins need agent access on.** The pool's
  pre-token-generation trigger now refuses a sign-in or token refresh
  through the claude.ai connector's client while the user's agent access
  is off, with a message that names Settings > Agents, so the connector
  stops at sign-in instead of failing on its first tool call. Switching
  access back on lets the connector refresh again. It shares
  `TF_VAR_ENFORCE_AGENT_ACCESS_TOGGLE` with the `/mcp` authorizer. PR 4
  of `docs/1.x/agent-access-settings-plan.md`.
