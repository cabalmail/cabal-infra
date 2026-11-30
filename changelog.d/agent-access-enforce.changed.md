- **Agent access switch enforced.** The `/mcp` authorizer now refuses
  every agent of a user whose agent access is off, or whose settings it
  can't read, instead of only logging `would_block`. Since the switch is
  off by default, each owner must turn on Settings > Agents > Allow
  agents before this deploys, or their agents stop. Setting
  `TF_VAR_ENFORCE_AGENT_ACCESS_TOGGLE` to `false` puts an environment back
  in audit mode. PR 3 of `docs/1.x/agent-access-settings-plan.md`.
