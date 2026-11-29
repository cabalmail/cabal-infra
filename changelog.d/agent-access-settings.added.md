- **Agent access settings, server side.** A per-user switch for MCP
  agent access and a per-agent list, in the new `cabal-agent-access`
  table, behind four Cognito endpoints: `get_agent_access`,
  `set_agent_access`, `update_agent` and `revoke_agent`. The list merges
  minted tokens with OAuth agents such as the claude.ai connector, which
  `authorize_agent` records on first use. Removing an OAuth agent refuses
  every token from its existing sign-ins until the owner signs in again;
  an agent's access level can lower, never raise, what its token allows.
  The switch is off by default and, until
  `TF_VAR_ENFORCE_AGENT_ACCESS_TOGGLE` is `true`, only logs
  `would_block`. PR 1 of `docs/1.x/agent-access-settings-plan.md`.
