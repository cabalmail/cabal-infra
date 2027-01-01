'''Renames one of the caller's agents, or changes its access level, the
folders it covers, whether it may read feeds, or how it may send.

docs/1.x/agent-access-settings-plan.md. Works on both kinds of agent that
get_agent_access lists:

- a minted token (16-hex `agent_id`): its grant row's label, access, folders,
  feeds and send. Only a token can have access "none" (no mail), feeds or
  send. The
  authorizer reads them on every request, so a change applies to the next
  one. A revoked or expired grant cannot be changed.
- an OAuth agent (`oauth-<client id>`): its row's label, access and folders.
  The access level can only narrow what the agent's token scopes allow: an
  agent whose token carries the flag scope can be held to read_only, and one
  whose token lacks the write scope is never lifted to read_write, whatever
  its row says, until it signs in again with that scope.

Body: {"agent_id": "...", "label": "..."?, "access": "read_only" |
"read_flag" | "read_write" | "none"?, "folders": ["INBOX", ...]?, "feeds":
true | false?, "send": {"from", "to", "daily_limit"} | false?}; at least one of
label, access, folders, feeds and send. `send` replaces the whole set of rules,
and false takes the permission away. Response: the agent as get_agent_access shows it.
'''
import time
from agent_access import ( # pylint: disable=import-error
    KIND_OAUTH,
    access_table,
    oauth_public_view,
    oauth_sk,
    parse_agent_id,
    token_public_view,
    user_rows,
    validate_settable_access,
)
from agent_grants import ( # pylint: disable=import-error
    caller,
    grants_table,
    is_live,
    json_object_body,
    public_view,
    require_own_sender,
    response,
    user_grants,
    validate_access,
    validate_feeds,
    validate_folders,
    validate_label,
    validate_scope,
    validate_send,
)


def handler(event, _context):
    '''Applies the label and access changes to the caller's agent.'''
    user = caller(event)
    body, error = json_object_body(event)
    if error:
        return error
    try:
        kind, agent = parse_agent_id(body.get('agent_id'))
        changes = {}
        if body.get('label') is not None:
            changes['label'] = validate_label(body.get('label'))
        if body.get('access') is not None:
            changes['access'] = (validate_settable_access if kind == KIND_OAUTH
                                 else validate_access)(body.get('access'))
        if body.get('folders') is not None:
            # Stored as a string set on both kinds of row, as minting does.
            changes['folders'] = set(validate_folders(body.get('folders')))
        if body.get('feeds') is not None:
            if kind == KIND_OAUTH:
                raise ValueError('feeds can only be given to a token')
            changes['feeds'] = validate_feeds(body.get('feeds'))
        if body.get('send') is not None:
            if kind == KIND_OAUTH:
                raise ValueError('send can only be given to a token')
            changes['send'] = validate_send(body.get('send'))
            require_own_sender(user, changes['send'])
        if not changes:
            raise ValueError('nothing to change: give label, access, folders, feeds or send')
    except ValueError as err:
        return response(400, {'status': f'Invalid input: {err}'})
    if kind == KIND_OAUTH:
        return update_oauth(user, agent, changes)
    return update_token(user, agent, changes)


def _update_expression(changes):
    names = {f'#{key}': key for key in changes}
    values = {f':{key}': value for key, value in changes.items()}
    expression = 'SET ' + ', '.join(f'#{key} = :{key}' for key in changes)
    return expression, names, values


def _scope_suffix(changes):
    '''The new access level, feeds, sending and folders for the log line, so a widening
    is on record. Never the label, which the owner typed.'''
    parts = ''
    if 'access' in changes:
        parts += f' access={changes["access"]}'
    if 'feeds' in changes:
        parts += f' feeds={changes["feeds"]}'
    if 'send' in changes:
        parts += f' send={changes["send"] is not None}'
    if 'folders' in changes:
        parts += f' folders={",".join(sorted(changes["folders"]))}'
    return parts


def update_token(user, grant_id, changes):
    '''Changes a minted grant the caller owns.'''
    now = int(time.time())
    # Looked up through the caller's own rows, so another user's grant id is
    # indistinguishable from one that does not exist.
    match = next((item for item in user_grants(user)
                  if item.get('grant_id') == grant_id), None)
    if match is None:
        return response(404, {'status': 'No such agent'})
    if not is_live(match, now):
        return response(409, {'status': 'This agent was removed or has expired'})
    after = dict(match, **changes)
    try:
        validate_scope(after.get('access'), after.get('feeds') is True,
                       changes.get('folders'), after.get('send'))
    except ValueError as err:
        return response(400, {'status': f'Invalid input: {err}'})
    expression, names, values = _update_expression(changes)
    names['#u'] = 'user'
    values[':user'] = user
    grants_table().update_item(
        Key={'token_hash': match['token_hash']},
        UpdateExpression=expression,
        ConditionExpression='#u = :user',
        ExpressionAttributeNames=names,
        ExpressionAttributeValues=values,
    )
    match.update(changes)
    print(f'[update_agent] user={user} agent={grant_id} changed={",".join(sorted(changes))}'
          f'{_scope_suffix(changes)}')
    return response(200, token_public_view(public_view(match, now)))


def update_oauth(user, client_id, changes):
    '''Changes the caller's OAuth agent row.'''
    _, oauth = user_rows(user)
    row = oauth.get(client_id)
    if row is None:
        return response(404, {'status': 'No such agent'})
    expression, names, values = _update_expression(changes)
    access_table().update_item(
        Key={'user': user, 'sk': oauth_sk(client_id)},
        UpdateExpression=expression,
        ConditionExpression='attribute_exists(sk)',
        ExpressionAttributeNames=names,
        ExpressionAttributeValues=values,
    )
    row.update(changes)
    print(f'[update_agent] user={user} agent=oauth-{client_id} '
          f'changed={",".join(sorted(changes))}{_scope_suffix(changes)}')
    return response(200, oauth_public_view(row))
