'''Mints an agent access grant: a bearer token an AI assistant presents to /mcp.

Phase A of docs/1.x/agent-mail-access-plan.md. The plaintext token is in
this response and nowhere else; the table keeps only its SHA-256.

Body (all optional): `label` (required in practice, e.g. "Claude on my
laptop"), `expires_in_days` (1-365, default 90), `folders` (default
["INBOX"]), `access` ("read_only", the default; "read_flag", which also lets
the agent add the user's own custom flags; or "read_write", which also lets
it mark messages read or unread and move them between its folders; or
"none", no mail at all, for a grant with only `feeds`, `send` or `verified`), `feeds` (true
lets the agent read the user's RSS feeds; default false), `send` ({"from":
address, "to": [addresses], "daily_limit": N} lets it send plain-text mail from
that one address of the user's to those addresses only; default none), `verified` ({"at": address,
"users": [usernames], "addresses": [addresses]} lets it read the messages those
users really sent to that address, and no other mail; default none).
'''
import time
from agent_grants import ( # pylint: disable=import-error
    ACCESS_NONE,
    MAX_ACTIVE_GRANTS,
    caller,
    grant_id_for,
    grants_table,
    is_live,
    json_object_body,
    new_token,
    public_view,
    require_own_address,
    response,
    token_hash,
    user_grants,
    validate_access,
    validate_expiry_days,
    validate_feeds,
    validate_folders,
    validate_label,
    validate_scope,
    validate_send,
    validate_verified,
)


def handler(event, _context):  # pylint: disable=too-many-locals
    '''Mints a grant for the caller and returns its token once.'''
    user = caller(event)
    body, error = json_object_body(event)
    if error:
        return error
    try:
        label = validate_label(body.get('label'))
        days = validate_expiry_days(body.get('expires_in_days'))
        access = validate_access(body.get('access'))
        feeds = validate_feeds(body.get('feeds'))
        send = validate_send(body.get('send'))
        verified = validate_verified(body.get('verified'))
        validate_scope(access, feeds, body.get('folders'), send, verified)
        if send:
            require_own_address(user, send['from'], 'send.from')
        if verified:
            require_own_address(user, verified['at'], 'verified.at')
        folders = validate_folders(body.get('folders'))
    except ValueError as err:
        return response(400, {'status': f'Invalid input: {err}'})

    now = int(time.time())
    live = [item for item in user_grants(user) if is_live(item, now)]
    if len(live) >= MAX_ACTIVE_GRANTS:
        return response(409, {
            'status': f'You already have {MAX_ACTIVE_GRANTS} active agent grants; '
                      'revoke one before minting another.',
        })

    token = new_token()
    hashed = token_hash(token)
    item = {
        'token_hash': hashed,
        'grant_id': grant_id_for(hashed),
        'user': user,
        'label': label,
        'access': access,
        'feeds': feeds,
        'created_at': now,
        'expires_at': now + days * 86400,
    }
    if access != ACCESS_NONE:
        # Left off otherwise: there are none to cover.
        item['folders'] = set(folders)
    if send is not None:
        item['send'] = send
    if verified is not None:
        item['verified'] = verified
    # The condition can only fail on a 256-bit collision, but a put that
    # silently replaced another user's row would hand them this caller's
    # grant, so it costs nothing to refuse.
    grants_table().put_item(
        Item=item, ConditionExpression='attribute_not_exists(token_hash)')
    view = public_view(item, now)
    print(f'[new_agent_grant] user={user} grant_id={item["grant_id"]} '
          f'access={access} feeds={feeds} send={send is not None} '
          f'verified={verified is not None} folders={",".join(view["folders"])} '
          f'expires_at={item["expires_at"]}')
    view['token'] = token
    view['mcp_url'] = mcp_url(event)
    return response(201, view)


def mcp_url(event):
    '''The /mcp endpoint on the API this request arrived through.'''
    context = event.get('requestContext') or {}
    domain = context.get('domainName')
    stage = context.get('stage')
    if not domain or not stage:
        return None
    return f'https://{domain}/{stage}/mcp'
