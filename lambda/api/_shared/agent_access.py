'''Agent access settings: the per-user on/off switch for /mcp and the records
of the agents that signed in over OAuth (claude.ai custom connectors), kept in
cabal-agent-access.

docs/1.x/agent-access-settings-plan.md has the design. Two kinds of row share
the table, both under the owner's Cognito username (the hash key `user`):

- `sk = "settings"`: `enabled` (bool) and `updated_at`. A user without the
  row has agent access off. The /mcp authorizer refuses every credential of a
  user whose access is off, or whose settings cannot be read. Setting
  ENFORCE_AGENT_ACCESS_TOGGLE to "false" puts it back in audit mode, where it
  logs `would_block` and admits the request instead.
- `sk = "oauth#<client id>"`: one per OAuth app client the user has signed an
  agent in through. The authorizer creates it the first time it admits such a
  token, so a connector that predates the table appears without any step from
  its owner. It carries a label, an access level the owner may lower, when the
  agent last signed in (`connected_at`, the newest `auth_time` seen) and was
  last used, the sign-in sessions it has seen (`sessions`, Cognito's
  `origin_jti`, which a refresh keeps), and `revoked_before`. Removing the
  agent stamps `revoked_before` and moves `sessions` to `revoked_sessions`; a
  token from a removed session, or from a sign-in at or before the stamp, is
  refused. Either check alone would do if its claim behaves as documented;
  both are kept so a surprise in one does not reopen a removed agent. Cognito
  cannot revoke
  one client's refresh token without the token itself, so this is how one
  connection is cut off without signing the user out everywhere; signing in
  again from the agent reconnects it.

Minted `cbl_agt_` grants stay in cabal-agent-grants (agent_grants.py); the
endpoints that list, rename and remove agents present both kinds as one list,
told apart by `kind` and by the shape of `agent_id`.

Standard library and boto3 only, like agent_grants.py: the authorizer and the
management endpoints never open IMAP.
'''
import os
import re
import boto3  # pylint: disable=import-error
from boto3.dynamodb.conditions import Key  # pylint: disable=import-error
from agent_grants import (  # pylint: disable=import-error
    ACCESS_READ_FLAG,
    ACCESS_READ_ONLY,
    ACCESS_READ_WRITE,
    DEFAULT_FOLDERS,
    MAIL_ACCESS,
    capabilities_for,
)

ACCESS_TABLE = 'cabal-agent-access'
SETTINGS_SK = 'settings'
OAUTH_SK_PREFIX = 'oauth#'

KIND_TOKEN = 'token'
KIND_OAUTH = 'oauth'

# An OAuth agent's public id. A minted grant's id is 16 lowercase hex
# characters (agent_grants.validate_grant_id), so the two cannot collide.
OAUTH_AGENT_PREFIX = 'oauth-'
# Cognito app client ids are lowercase letters and digits (26 today); the
# bound is generous so a longer id from another issuer still fits.
_CLIENT_ID_RE = re.compile(r'^[a-z0-9]{1,128}$')
_GRANT_ID_RE = re.compile(r'^[0-9a-f]{16}$')

# The label an OAuth agent gets when the authorizer first records it. The
# owner can rename it. Every OAuth app client in the pool today is claude.ai's.
DEFAULT_OAUTH_LABEL = 'claude.ai'

# An OAuth agent's access level when first recorded: read and flag, which is
# what the connector had before this table existed. A token whose scopes
# allow more (mail.write) still gets no more until the owner raises the
# level, so connecting never grants moving or marking read on its own.
DEFAULT_OAUTH_ACCESS = ACCESS_READ_FLAG
SETTABLE_ACCESS = MAIL_ACCESS
# Narrowest first: an OAuth token gets the lower of its scopes' level and its
# row's.
_ACCESS_RANK = {ACCESS_READ_ONLY: 0, ACCESS_READ_FLAG: 1, ACCESS_READ_WRITE: 2}

_TABLE_CACHE = {}


def access_table():
    '''The cabal-agent-access table, created on first use so importing this
    module costs nothing in a test that never touches DynamoDB.'''
    if 'table' not in _TABLE_CACHE:
        _TABLE_CACHE['table'] = boto3.resource('dynamodb').Table(ACCESS_TABLE)
    return _TABLE_CACHE['table']


def toggle_enforced():
    '''True unless the authorizer has been put back in audit mode: it refuses
    users whose agent access is off, or cannot be read, unless
    ENFORCE_AGENT_ACCESS_TOGGLE is "false". Anything else, unset included,
    enforces, so a missing setting fails closed.'''
    return os.environ.get('ENFORCE_AGENT_ACCESS_TOGGLE', '').strip().lower() != 'false'


def oauth_sk(client_id):
    '''The sort key of the row for agents signed in through `client_id`.'''
    return OAUTH_SK_PREFIX + client_id


def oauth_agent_id(client_id):
    '''The public id of the OAuth agent row for `client_id`.'''
    return OAUTH_AGENT_PREFIX + client_id


def parse_agent_id(value):
    '''Returns (kind, id) for an agent id: (KIND_TOKEN, grant id) or
    (KIND_OAUTH, client id). Raises ValueError for anything else.'''
    if isinstance(value, str):
        if _GRANT_ID_RE.match(value):
            return KIND_TOKEN, value
        if value.startswith(OAUTH_AGENT_PREFIX):
            client_id = value[len(OAUTH_AGENT_PREFIX):]
            if _CLIENT_ID_RE.match(client_id):
                return KIND_OAUTH, client_id
    raise ValueError('agent_id is not a known agent id')


def validate_settable_access(value):
    '''An access level the owner may set on an OAuth agent.'''
    if value not in SETTABLE_ACCESS:
        raise ValueError(f'access must be one of: {", ".join(SETTABLE_ACCESS)}')
    return value


def validate_enabled(value):
    '''The on/off switch: a JSON boolean, nothing looser.'''
    if not isinstance(value, bool):
        raise ValueError('enabled must be true or false')
    return value


def user_rows(user):
    '''(settings row or None, {client id: OAuth agent row}) for `user`, in one
    Query of the user's partition. Raises whatever the read raises; the
    caller decides whether that fails open or closed.'''
    table = access_table()
    kwargs = {'KeyConditionExpression': Key('user').eq(user)}
    settings = None
    oauth = {}
    while True:
        page = table.query(**kwargs)
        for item in page.get('Items', []):
            sk = item.get('sk', '')
            if sk == SETTINGS_SK:
                settings = item
            elif sk.startswith(OAUTH_SK_PREFIX):
                oauth[sk[len(OAUTH_SK_PREFIX):]] = item
        if 'LastEvaluatedKey' not in page:
            return settings, oauth
        kwargs['ExclusiveStartKey'] = page['LastEvaluatedKey']


def is_enabled(settings):
    '''True when the settings row switches agent access on. No row is off.'''
    return bool(settings) and settings.get('enabled') is True


def _int_or_none(value):
    return int(value) if value is not None else None


def oauth_revoked(row, auth_time, session=None):
    '''True when a token from sign-in session `session` (its origin_jti), made
    at `auth_time`, is cut off by the row's removal. A token without an
    auth_time cannot be placed after the removal, so it counts as cut off.'''
    if not row or row.get('revoked_before') is None:
        return False
    if session is not None and session in (row.get('revoked_sessions') or set()):
        return True
    if auth_time is None:
        return True
    return int(auth_time) <= int(row['revoked_before'])


def oauth_is_live(row):
    '''True when the row's newest sign-in is not cut off by its removal.'''
    return not oauth_revoked(row, row.get('connected_at'))


def oauth_folders(row):
    '''The folders an OAuth agent covers: its row's, else INBOX.'''
    return sorted((row or {}).get('folders') or DEFAULT_FOLDERS)


def oauth_public_view(row):
    '''What a user may see of an OAuth agent row, in the shape the agent list
    shares with minted grants. `max_access` is the level its latest token's
    scopes allow (None until the authorizer has seen one since it started
    recording that): a level set above it applies only once the agent signs in
    again and picks up the wider scope.'''
    client_id = row['sk'][len(OAUTH_SK_PREFIX):]
    live = oauth_is_live(row)
    return {
        'agent_id': oauth_agent_id(client_id),
        'kind': KIND_OAUTH,
        'label': row.get('label') or DEFAULT_OAUTH_LABEL,
        'folders': oauth_folders(row),
        'access': row.get('access') or DEFAULT_OAUTH_ACCESS,
        'max_access': row.get('scope_access'),
        # No OAuth scope covers feeds, sending or verified messages; only
        # a minted token can have them.
        'feeds': False,
        'send': None,
        'verified': None,
        'created_at': _int_or_none(row.get('created_at')),
        'connected_at': _int_or_none(row.get('connected_at')),
        'expires_at': None,
        'last_used_at': _int_or_none(row.get('last_used_at')),
        'revoked': not live,
        'live': live,
    }


def token_public_view(grant_view):
    '''A minted grant's public view (agent_grants.public_view) in the shape
    the agent list shares with OAuth agents.'''
    view = dict(grant_view)
    view['agent_id'] = view.pop('grant_id')
    view['kind'] = KIND_TOKEN
    view['connected_at'] = view.get('created_at')
    # A minted token's level is the owner's alone; nothing caps it.
    view['max_access'] = None
    return view


def narrower_access(scope_access, row_access):
    '''The access an OAuth token gets: the lower of what its scopes allow and
    the level the owner set on the agent. No row (or an unknown level) leaves
    the scopes' level.'''
    if row_access not in _ACCESS_RANK:
        return scope_access
    return min(scope_access, row_access, key=lambda level: _ACCESS_RANK.get(level, -1))


def granted_capabilities(scope_access, row_access):
    '''The capabilities an OAuth token gets: those both its scopes' level and
    the owner's level grant. The same as capabilities_for(narrower_access())
    while levels nest; kept as an intersection so it stays right once a row
    can carry its own capability set.'''
    allowed = set(capabilities_for(scope_access))
    if row_access is not None:
        allowed &= set(capabilities_for(row_access))
    return tuple(cap for cap in capabilities_for(ACCESS_READ_WRITE) if cap in allowed)
