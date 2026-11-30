# Agent Access Settings — Planning Document

Status: **done**: all five PRs have merged. Follows the
[agent mail access plan](./agent-mail-access-plan.md), whose Phase A put an
MCP server at `POST /mcp` with two ways in: bearer tokens minted with
`scripts/agent-grant.py`, and claude.ai's OAuth sign-in. Neither is visible
or controllable from a client today.

## Progress

| PR | What | State |
|---|---|---|
| 1 | Server side: `cabal-agent-access` table, four endpoints, the authorizer reads the switch in audit mode and keeps a row per OAuth agent | Done (#2635) |
| 2 | Apple: Agents screen in Settings; `config.json` carries `mcp_client_id` for the claude.ai steps | Done (#2636) |
| 3 | Enforce the switch: `ENFORCE_AGENT_ACCESS_TOGGLE` defaults to on | Done (#2637) |
| 4 | Pre-token-generation gate: refuse a claude.ai sign-in or refresh while the switch is off | Done (#2646) |
| 5 | Android: Agents screen in Settings | Done (#2648) |

The web and Linux clients are out of scope.

## Goal

A screen in each native client's settings where the mailbox owner can:

1. switch agent access on or off for their account;
2. see every agent that can reach their mailbox, whichever way it connected;
3. connect a new agent (mint a token for Claude Code and similar clients, or
   follow the claude.ai sign-in);
4. rename an agent, lower it to read-only, or remove it.

## Decisions

These four defaults were confirmed on 2026-11-29:

1. **Apple first**, then Android.
2. **Off by default** for every user, including users with agents today. The
   switch is a per-user row; no row means off.
3. **Off pauses, it does not delete.** Switching off refuses every agent's
   requests; switching back on restores them exactly as they were. Removal is
   a separate, per-agent act.
4. **Each agent has its own access level**, `read_only` or `read_flag`. For an
   OAuth agent the level can only narrow what its token's scopes allow.

## Design

### Data

`cabal-agent-access`, hash key `user`, range key `sk`:

- `sk = "settings"`: `{enabled: bool, updated_at}`.
- `sk = "oauth#<client id>"`: one row per OAuth app client the user has
  signed in through (today only `cabal_mcp_client`, i.e. claude.ai):
  `{label, access, created_at, connected_at, last_used_at, sessions,
  revoked_before, revoked_sessions}`. `sessions` holds the `origin_jti` of
  every sign-in seen since the last removal.

Minted tokens stay in `cabal-agent-grants`; their label and access are edited
there. The table is outside the backup plan for the same reason as
`cabal-agent-grants`: a restore could undo a removal.

### Endpoints (Cognito-authorized, like the grant endpoints)

| Route | Body | Does |
|---|---|---|
| `GET /get_agent_access` | | `{enabled, agents: [...]}`, both kinds merged, newest first. Each agent has `agent_id`, `kind` (`token` or `oauth`), label, access, folders, dates, `revoked`, `live`. |
| `POST /set_agent_access` | `{enabled}` | Writes the switch. |
| `POST /update_agent` | `{agent_id, label?, access?}` | Renames or changes the level of either kind. |
| `POST /revoke_agent` | `{agent_id}` | Removes either kind. |

Minting stays on `new_agent_grant`, which the screen calls for "connect a
token agent". A token agent's `agent_id` is its 16-hex grant id; an OAuth
agent's is `oauth-<client id>`.

### The authorizer

On every request, after the credential itself checks out, `authorize_agent`
queries the user's partition once (settings plus OAuth rows) and then:

- **Switch off, or the read failed:** refuses with 401. With
  `ENFORCE_AGENT_ACCESS_TOGGLE` set to `false` (audit mode, the default until
  PR 3) it logs `would_block user=... agent=... reason=...` and carries on
  instead. Any other value, unset included, enforces, so a missing setting
  fails closed.
- **OAuth token:** refuses it when its row was removed after its sign-in (its
  `origin_jti` is in `revoked_sessions`, or its `auth_time` is at or before
  `revoked_before`). This holds in audit mode too, since removal is an
  explicit act. A token whose session is new and whose sign-in came after the
  removal is admitted, so signing in again reconnects the agent.
- **OAuth token, first use:** writes the row (label `claude.ai`, access
  `read_flag`), so an existing connector shows up in the list without anyone
  touching it. Later uses refresh `connected_at`, `sessions` and, at most once
  a minute, `last_used_at`. These writes are best-effort.
- **Access level:** an OAuth token gets the narrower of its scopes and its
  row's level.

### Why removal works this way for OAuth

Cognito revokes a refresh token only when handed the token itself, which only
claude.ai holds, and `AdminUserGlobalSignOut` would sign the user out of every
client. So removal is enforced at the authorizer instead: the row's stamp
refuses every access token from a removed sign-in, the refresh token becomes
useless, and claude.ai asks the user to sign in again. Both checks are kept
because they cover each other's gap: `revoked_sessions` holds even if
Cognito moves `auth_time` on a refresh (the authorizer logs
`auth_time moved within a session` if it sees that), and `revoked_before`
covers a session the authorizer never saw.

## Rollout

1. **PR 1** deploys in audit mode. Nothing is refused that was admitted
   before, except an OAuth agent the owner removes through the new endpoint.
   Code that reaches the Lambda before the table or its IAM exists reads as
   "unavailable" and is admitted.
2. **PR 2** ships the Apple screen, which is how each user switches access
   on before step 3. Until PR 3 the switch is recorded but not enforced, so
   in that window turning it off does not yet stop an agent, though the
   screen's wording says it does.
3. Before **PR 3**, each user with an agent switches access on; the
   `would_block` lines in `/cabal/lambda/authorize_agent` show who has not.
   Enforcing before that cuts those agents off, since off is the default.
   PR 3 makes enforcing the default; `TF_VAR_ENFORCE_AGENT_ACCESS_TOGGLE=false`
   puts an environment back in audit mode if it has to be undone.
4. **PR 4** stops claude.ai signing in at all while the switch is off, so the
   connector fails at sign-in with a clear message rather than at the first
   tool call. It lives in `require_admin_mfa`, the pool's one
   pre-token-generation trigger, and applies only to `cabal_mcp_client`,
   whose id it reads from SSM (`/cabal/mcp_client_id`) because the trigger
   cannot reference a client of its own pool. It refuses refreshes too, which
   pauses a connected connector without spending its refresh token. A failed
   read fails open there, since the authorizer already refuses it.

## Open items

- Confirm on stage that Cognito keeps `auth_time` and `origin_jti` across a
  refresh-token grant. Removal holds either way (see above), but `connected_at`
  is only accurate if `auth_time` is kept.
- In audit mode a failed settings read also skips the removal check. Once the
  switch is enforced, a failed read refuses, so PR 3 closes this except in an
  environment set back to audit mode.
