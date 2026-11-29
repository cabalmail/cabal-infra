'''Removes one of the caller's agents.

docs/1.x/agent-access-settings-plan.md. Works on both kinds of agent that
get_agent_access lists:

- a minted token (16-hex `agent_id`): stamps revoked_at on its grant, exactly
  as revoke_agent_grant does. The token is refused from the next request.
- an OAuth agent (`oauth-<client id>`): stamps revoked_before on its row and
  moves the sessions it has seen to revoked_sessions. The authorizer refuses
  any token from those sessions, or from a sign-in at or before the stamp, from
  the next request. The agent's Cognito refresh token stays valid until it
  expires (Cognito revokes one only given the token itself), but every token
  it yields is refused, so the agent asks its user to sign in again; signing
  in again reconnects it. The row is kept, since the stamp is what holds the
  removal.

Body: {"agent_id": "..."}. Response: {"agent_id": "...", "revoked": true}.
'''
import time
from agent_access import ( # pylint: disable=import-error
    KIND_OAUTH,
    access_table,
    oauth_sk,
    parse_agent_id,
    user_rows,
)
from agent_grants import ( # pylint: disable=import-error
    caller,
    grants_table,
    json_object_body,
    response,
    user_grants,
)


def handler(event, _context):
    '''Removes the caller's agent named by agent_id.'''
    user = caller(event)
    body, error = json_object_body(event)
    if error:
        return error
    agent_id = body.get('agent_id')
    try:
        kind, agent = parse_agent_id(agent_id)
    except ValueError as err:
        return response(400, {'status': f'Invalid input: {err}'})
    now = int(time.time())
    if kind == KIND_OAUTH:
        return revoke_oauth(user, agent, agent_id, now)
    return revoke_token(user, agent, now)


def revoke_token(user, grant_id, now):
    '''Stamps revoked_at on the caller's grant.'''
    match = next((item for item in user_grants(user)
                  if item.get('grant_id') == grant_id), None)
    if match is None:
        return response(404, {'status': 'No such agent'})
    if not match.get('revoked_at'):
        grants_table().update_item(
            Key={'token_hash': match['token_hash']},
            UpdateExpression='SET revoked_at = :now',
            ConditionExpression='#u = :user',
            ExpressionAttributeNames={'#u': 'user'},
            ExpressionAttributeValues={':now': now, ':user': user},
        )
        print(f'[revoke_agent] user={user} agent={grant_id}')
    return response(200, {'agent_id': grant_id, 'revoked': True})


def revoke_oauth(user, client_id, agent_id, now):
    '''Stamps the caller's OAuth agent row as removed.'''
    _, oauth = user_rows(user)
    row = oauth.get(client_id)
    if row is None:
        return response(404, {'status': 'No such agent'})
    revoked_sessions = set(row.get('revoked_sessions') or set()) | set(row.get('sessions') or set())
    names = {'#rb': 'revoked_before'}
    values = {':now': now}
    update = 'SET #rb = :now'
    if revoked_sessions:
        names['#rs'] = 'revoked_sessions'
        values[':rs'] = revoked_sessions
        update += ', #rs = :rs'
    names['#s'] = 'sessions'
    update += ' REMOVE #s'
    access_table().update_item(
        Key={'user': user, 'sk': oauth_sk(client_id)},
        UpdateExpression=update,
        ConditionExpression='attribute_exists(sk)',
        ExpressionAttributeNames=names,
        ExpressionAttributeValues=values,
    )
    print(f'[revoke_agent] user={user} agent={agent_id}')
    return response(200, {'agent_id': agent_id, 'revoked': True})
