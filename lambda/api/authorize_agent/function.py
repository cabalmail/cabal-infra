'''REQUEST authorizer for /mcp: admits a request carrying a live agent grant.

Phase A of docs/1.x/agent-mail-access-plan.md. Every other API route uses the
Cognito authorizer; this one exists because an AI assistant holds a
revocable, scope-limited credential instead of the user's Cognito session.

The request must carry `Authorization: Bearer <token>`, and the token is one
of two kinds:

- A minted grant token, `cbl_agt_...`. It is hashed and looked up; an unknown,
  revoked or expired grant is refused.
- A Cognito access token from the OAuth sign-in claude.ai's custom connectors
  run (agent_oauth.py). It is verified against the pool's signing keys and
  must have been issued to the MCP app client with the MCP read scope. Its
  folders are its agent row's (INBOX until the owner picks others), and its
  access level is the lower of what its scopes allow (read_only; read_flag
  with the flag scope; read_write with the write scope too) and the level the
  owner set on the agent.

Anything else, or a token that fails its check, is refused with 401
("Unauthorized" is the one exception message API Gateway turns into a 401
rather than a 500; the gateway response in mcp.tf adds the header that tells
an OAuth client where to sign in). A live credential yields an Allow for the
method being called, with the grant's identity and scope in the context the
/mcp Lambda reads: the user, the grant id, the access level, the capabilities
it grants (the write, feed and send tools the MCP server may offer), the
folders (none for a grant with no mail access) and the addresses it may send
from and to. API Gateway is configured not to cache the result, so revoking a minted grant
takes effect on the next request.

Both kinds then pass the owner's agent access settings (agent_access.py):
the per-user switch, which refuses every credential of a user whose access
is off or cannot be read (unless ENFORCE_AGENT_ACCESS_TOGGLE is "false",
audit mode, where it only logs `would_block`); and, for an OAuth
token, the agent's own record, which the authorizer creates on first use,
which can cut off sign-ins made before the owner removed the agent, and
which can lower the agent to read-only.
'''
import json
import time
from agent_grants import ( # pylint: disable=import-error
    grant_capabilities,
    grant_folders,
    grant_send,
    grant_verified,
    grants_table,
    is_live,
    is_token_shaped,
    token_hash,
)
from agent_access import ( # pylint: disable=import-error
    DEFAULT_OAUTH_ACCESS,
    DEFAULT_OAUTH_LABEL,
    access_table,
    granted_capabilities,
    is_enabled,
    narrower_access,
    oauth_folders,
    oauth_revoked,
    oauth_sk,
    toggle_enforced,
    user_rows,
)
from agent_oauth import ( # pylint: disable=import-error
    TokenRejected,
    looks_like_jwt,
    oauth_config,
    scope_access,
    session_id,
    verify_access_token,
)

# Write last_used_at at most this often per grant, so a busy agent costs one
# write a minute rather than one per request. The value is therefore accurate
# to the minute, which is all the user's "last used" column needs.
LAST_USED_RESOLUTION_SECONDS = 60


def handler(event, _context):
    '''Returns an IAM policy admitting the request, or raises Unauthorized.'''
    token = bearer_token(event)
    if token is not None and is_token_shaped(token):
        return grant_policy(event, token)
    if token is not None and looks_like_jwt(token):
        return oauth_policy(event, token)
    raise Exception('Unauthorized')  # pylint: disable=broad-exception-raised


def grant_policy(event, token):
    '''Admits a minted cbl_agt_ token whose grant is live.'''
    hashed = token_hash(token)
    item = grants_table().get_item(Key={'token_hash': hashed}).get('Item')
    now = int(time.time())
    if not is_live(item, now):
        print(f'[authorize_agent] refused grant_id={hashed[:16]} '
              f'reason={"unknown" if not item else "revoked or expired"}')
        raise Exception('Unauthorized')  # pylint: disable=broad-exception-raised
    access_settings_admit(item['user'], load_access_rows(item['user']), item['grant_id'])
    record_use(hashed, now)
    # Context values must be strings, numbers or booleans, so the folder
    # set travels comma-joined; folder names cannot contain a comma
    # (helper._FOLDER_NAME_RE).
    context = {
        'user': item['user'],
        'grant_id': item['grant_id'],
        'access': item['access'],
        'capabilities': ','.join(grant_capabilities(item)),
        # Empty for a grant with no mail access.
        'folders': ','.join(grant_folders(item)),
    }
    send = grant_send(item)
    if send:
        # Only for the tool's description; agent_send reads the row itself.
        context['send_from'] = send['from']
        context['send_to'] = ','.join(send['to'])
    verified = grant_verified(item)
    if verified:
        # Context values must be strings, and this one is a map of lists.
        context['verified'] = json.dumps(verified)
    return allow(event, item['user'], context)


def oauth_policy(event, token):
    '''Admits a Cognito access token from the MCP OAuth sign-in. Its folders
    come from the agent's row (INBOX without one); its access level is the
    lower of its scopes' and the row's. Before the row exists the row's
    default level stands in for it, so a first request never gets more than
    a recorded agent would.'''
    config = oauth_config()
    if config is None:
        print('[authorize_agent] refused oauth token reason=oauth not configured')
        raise Exception('Unauthorized')  # pylint: disable=broad-exception-raised
    try:
        claims = verify_access_token(token, config, int(time.time()))
    except TokenRejected as err:
        print(f'[authorize_agent] refused oauth token reason={err}')
        raise Exception('Unauthorized') from err  # pylint: disable=broad-exception-raised
    user = claims['username']
    client_id = claims['client_id']
    rows = load_access_rows(user)
    access_settings_admit(user, rows, f'oauth:{client_id}')
    row = rows[1].get(client_id) if rows is not None else None
    auth_time = claims_auth_time(claims)
    session = claims_session(claims)
    if oauth_revoked(row, auth_time, session):
        # The owner removed this agent after this sign-in. Enforced whatever
        # the toggle's mode: removal is an explicit act, not a default.
        print(f'[authorize_agent] refused oauth token reason=agent removed '
              f'user={user} client={client_id}')
        raise Exception('Unauthorized')  # pylint: disable=broad-exception-raised
    now = int(time.time())
    allowed = scope_access(claims, config)
    if rows is not None:
        record_oauth_use(user, client_id, row, (auth_time, session, allowed), now)
    row_access = (row.get('access') if row else None) or DEFAULT_OAUTH_ACCESS
    return allow(event, user, {
        'user': user,
        'grant_id': session_id(claims),
        'access': narrower_access(allowed, row_access),
        'capabilities': ','.join(granted_capabilities(allowed, row_access)),
        'folders': ','.join(oauth_folders(row)),
    })


def claims_auth_time(claims):
    '''The epoch second of the sign-in a token descends from, or None. Cognito
    keeps it across refreshes, which is what lets a removal stamp tell an old
    sign-in from a new one.'''
    value = claims.get('auth_time')
    if isinstance(value, bool) or not isinstance(value, int):
        return None
    return value


def claims_session(claims):
    '''The sign-in session a token descends from (Cognito's origin_jti, which a
    refresh keeps), or None.'''
    value = claims.get('origin_jti')
    return value if isinstance(value, str) and value else None


def load_access_rows(user):
    '''The user's agent access rows (agent_access.user_rows), or None when they
    cannot be read. access_settings_admit decides what None means.'''
    try:
        return user_rows(user)
    except Exception as err:  # pylint: disable=broad-exception-caught
        print(f'[authorize_agent] agent access settings unavailable user={user} '
              f'error={type(err).__name__}')
        return None


def access_settings_admit(user, rows, agent):
    '''Raises Unauthorized when the user's agent access is off, or cannot be
    read, which it is unless ENFORCE_AGENT_ACCESS_TOGGLE is "false". In that
    audit mode it logs what it would have
    refused and returns. `agent` names the credential in the log; it is never
    the token.'''
    if rows is None:
        reason = 'access settings unavailable'
    elif not is_enabled(rows[0]):
        reason = 'agent access off'
    else:
        return
    if toggle_enforced():
        print(f'[authorize_agent] refused user={user} agent={agent} reason={reason}')
        raise Exception('Unauthorized')  # pylint: disable=broad-exception-raised
    print(f'[authorize_agent] would_block user={user} agent={agent} reason={reason}')


def record_oauth_use(user, client_id, row, sign_in, now):
    '''Creates the OAuth agent's row on first use, and otherwise keeps its
    sign-in time, sessions, scope level and last use current (the last at
    most once a minute). `sign_in` is the token's (auth_time, origin_jti,
    level its scopes allow). Best-effort,
    like record_use: the row is a summary for the owner, and a failed write
    never refuses a request.'''
    try:
        if row is None:
            create_oauth_row(user, client_id, sign_in, now)
        else:
            refresh_oauth_row(user, client_id, row, sign_in, now)
    except Exception:  # pylint: disable=broad-exception-caught
        pass


def create_oauth_row(user, client_id, sign_in, now):
    '''Writes the row for an OAuth agent seen for the first time.'''
    auth_time, session, allowed = sign_in
    item = {
        'user': user,
        'sk': oauth_sk(client_id),
        'label': DEFAULT_OAUTH_LABEL,
        'access': DEFAULT_OAUTH_ACCESS,
        'scope_access': allowed,
        'created_at': now,
        'connected_at': auth_time if auth_time is not None else now,
        'last_used_at': now,
    }
    if session is not None:
        item['sessions'] = {session}
    access_table().put_item(Item=item, ConditionExpression='attribute_not_exists(sk)')
    print(f'[authorize_agent] recorded oauth agent user={user} client={client_id}')


def refresh_oauth_row(user, client_id, row, sign_in, now):
    '''Updates a known OAuth agent's row when this token brings a newer
    sign-in, a new session, a scope level other than the recorded one, or a
    last use more than a minute after the recorded one; otherwise writes
    nothing.'''
    auth_time, session, allowed = sign_in
    newer_sign_in = auth_time is not None and (
        row.get('connected_at') is None or auth_time > int(row['connected_at']))
    new_session = session is not None and session not in (row.get('sessions') or set())
    stale = (row.get('last_used_at') is None
             or int(row['last_used_at']) < now - LAST_USED_RESOLUTION_SECONDS)
    scope_changed = row.get('scope_access') != allowed
    if not (newer_sign_in or new_session or stale or scope_changed):
        return
    names = {'#lu': 'last_used_at'}
    values = {':now': now}
    update = 'SET #lu = :now'
    if scope_changed:
        names['#sa'] = 'scope_access'
        values[':scope'] = allowed
        update += ', #sa = :scope'
    if newer_sign_in:
        names['#ca'] = 'connected_at'
        values[':auth'] = auth_time
        update += ', #ca = :auth'
    if new_session:
        names['#s'] = 'sessions'
        values[':session'] = {session}
        update += ' ADD #s :session'
    elif newer_sign_in and session is not None:
        # A known session whose auth_time moved: Cognito did not keep
        # auth_time across a refresh. Removal still holds through
        # revoked_sessions, but say so, since revoked_before then cannot.
        print(f'[authorize_agent] auth_time moved within a session '
              f'user={user} client={client_id}')
    access_table().update_item(
        Key={'user': user, 'sk': oauth_sk(client_id)},
        UpdateExpression=update,
        ConditionExpression='attribute_exists(sk)',
        ExpressionAttributeNames=names,
        ExpressionAttributeValues=values,
    )


def allow(event, principal, context):
    '''An Allow policy for the method being called, carrying `context`.'''
    return {
        'principalId': principal,
        'policyDocument': {
            'Version': '2012-10-17',
            'Statement': [{
                'Action': 'execute-api:Invoke',
                'Effect': 'Allow',
                'Resource': event['methodArn'],
            }],
        },
        'context': context,
    }


def bearer_token(event):
    '''The bearer credential from the Authorization header, or None. Its kind
    is the caller's to check.'''
    headers = event.get('headers') or {}
    value = None
    for name, header in headers.items():
        if name.lower() == 'authorization':
            value = header
            break
    if not isinstance(value, str):
        return None
    scheme, _, token = value.strip().partition(' ')
    if scheme.lower() != 'bearer':
        return None
    return token.strip() or None


def record_use(hashed, now):
    '''Best-effort last_used_at update. A failure here never
    refuses a request: the counters are a summary for the user, not a gate.'''
    try:
        grants_table().update_item(
            Key={'token_hash': hashed},
            UpdateExpression='SET last_used_at = :now',
            ConditionExpression='attribute_not_exists(last_used_at) OR last_used_at < :cutoff',
            ExpressionAttributeValues={
                ':now': now,
                ':cutoff': now - LAST_USED_RESOLUTION_SECONDS,
            },
        )
    except Exception:  # pylint: disable=broad-exception-caught
        pass
