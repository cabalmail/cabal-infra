'''Returns the caller's agent access settings: whether agent access is on, and
every agent that can reach /mcp on their behalf, newest first.

docs/1.x/agent-access-settings-plan.md. The list merges the two kinds of
agent: minted bearer tokens (cabal-agent-grants, `kind: "token"`) and agents
signed in over OAuth, such as a claude.ai connector (cabal-agent-access,
`kind: "oauth"`). Each carries an `agent_id` that update_agent and
revoke_agent take. Never returns token material.

Response: {"enabled": bool, "agents": [{agent_id, kind, label, access,
folders, created_at, connected_at, expires_at, last_used_at, revoked,
live}, ...]}.
'''
import time
from agent_access import ( # pylint: disable=import-error
    is_enabled,
    oauth_public_view,
    token_public_view,
    user_rows,
)
from agent_grants import caller, public_view, response, user_grants # pylint: disable=import-error


def handler(event, _context):
    '''Returns {"enabled": ..., "agents": [...]} for the caller.'''
    user = caller(event)
    now = int(time.time())
    settings, oauth = user_rows(user)
    agents = [token_public_view(public_view(item, now)) for item in user_grants(user)]
    agents.extend(oauth_public_view(row) for row in oauth.values())
    agents.sort(key=lambda agent: agent['connected_at'] or agent['created_at'] or 0,
                reverse=True)
    return response(200, {'enabled': is_enabled(settings), 'agents': agents})
