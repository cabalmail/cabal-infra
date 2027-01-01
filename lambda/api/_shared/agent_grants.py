'''Agent access grants: the token format, its hash, and the cabal-agent-grants
row shape shared by the grant-management endpoints and the /mcp authorizer.

Phase A of docs/1.x/agent-mail-access-plan.md. A grant is a bearer token
a user mints for an AI assistant. Only the token's SHA-256 is stored; the
plaintext is returned once, at mint time, and never again.

Deliberately depends on only boto3 (provided by the Lambda runtime) and the
standard library, like admin_limits.py: the grant endpoints and the authorizer
never open IMAP, so they must not pull in helper.py's imapclient import or its
module-load master-password fetch.
'''
import hashlib
import json
import re
import secrets
import time
import boto3  # pylint: disable=import-error
from boto3.dynamodb.conditions import Key  # pylint: disable=import-error

GRANTS_TABLE = 'cabal-agent-grants'
USER_INDEX = 'user-index'

TOKEN_PREFIX = 'cbl_agt_'
# 32 bytes of entropy, urlsafe-base64 (43 characters).
_TOKEN_BYTES = 32
_TOKEN_RE = re.compile(r'^cbl_agt_[A-Za-z0-9_-]{43}$')

# A grant id is the head of the token hash: enough to name a grant in a list
# or a revoke call, and useless for presenting the token.
_GRANT_ID_LEN = 16
_GRANT_ID_RE = re.compile(r'^[0-9a-f]{16}$')

ACCESS_READ_ONLY = 'read_only'
# Read, plus adding the user's own custom flags (palette slots) through the
# MCP add_flag tool; nothing else changes. The first step of Phase B.
ACCESS_READ_FLAG = 'read_flag'
# Read, flag, mark messages read or unread, and move them between the
# grant's folders. The rest of Phase B.
ACCESS_READ_WRITE = 'read_write'
MAIL_ACCESS = (ACCESS_READ_ONLY, ACCESS_READ_FLAG, ACCESS_READ_WRITE)
# No mail at all, for a grant that has only some other permission (feeds).
# Minted tokens only: an OAuth sign-in's scopes are for mail.
ACCESS_NONE = 'none'
MINTABLE_ACCESS = MAIL_ACCESS + (ACCESS_NONE,)

# What an agent may change, one name per kind of write. The MCP server gates
# each write tool on one of these, never on the access level itself, so a
# later per-capability setting (replying, forwarding, deleting...) can store
# its own set beside a level without anything else changing shape.
CAP_FLAG = 'flag'
CAP_MARK_READ = 'mark_read'
CAP_MOVE = 'move'
# Reading the owner's RSS feeds. Not a level's: a grant stores it on its own
# (`feeds`), beside whatever mail access it has.
CAP_READ_FEEDS = 'read_feeds'
# Sending plain-text mail under the rules in the grant's `send` map. Like
# feeds, stored on the grant rather than part of a level.
CAP_SEND = 'send'
# Reading only the messages that verify, under the grant's `verified` map.
CAP_READ_VERIFIED = 'read_verified'
# Each access level is a named preset of capabilities, widest last.
ACCESS_CAPABILITIES = {
    ACCESS_NONE: (),
    ACCESS_READ_ONLY: (),
    ACCESS_READ_FLAG: (CAP_FLAG,),
    ACCESS_READ_WRITE: (CAP_FLAG, CAP_MARK_READ, CAP_MOVE),
}

# Every grant used to be INBOX-only. A grant now names the folders it covers,
# and INBOX is still what one covers unless the owner picks others.
DEFAULT_FOLDERS = ('INBOX',)
MAX_GRANT_FOLDERS = 50
# The folders travel to the MCP Lambda comma-joined in the authorizer's
# context, which API Gateway caps with the rest of the authorizer response;
# this keeps them well inside it.
MAX_GRANT_FOLDERS_CHARS = 4000
# helper.validate_folder_name's rule, repeated because this module must not
# import helper (see the module docstring). No comma, which is what lets the
# list travel comma-joined.
_FOLDER_NAME_RE = re.compile(r'^[A-Za-z0-9 _\-./]+$')
_MAX_FOLDER_NAME_BYTES = 255

DEFAULT_EXPIRY_DAYS = 90
MAX_EXPIRY_DAYS = 365
MAX_ACTIVE_GRANTS = 10
MAX_LABEL_LEN = 64

DEFAULT_SEND_LIMIT = 20
MAX_SEND_LIMIT = 100
MAX_SEND_RECIPIENTS = 10
MAX_VERIFIED = 10
_USERNAME_RE = re.compile(r'^[A-Za-z0-9._@+-]{1,128}\Z')
_MAX_ADDRESS_LEN = 254
# Plain ASCII on purpose: it refuses the invisible characters an address can
# pick up when copied from a message, and has no comma, so a list of them can
# travel comma-joined in the authorizer's context.
_ADDRESS_RE = re.compile(
    r'^[A-Za-z0-9._%+=-]{1,64}@'
    r'(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}\Z')
ADDRESSES_TABLE = 'cabal-addresses'
_LABEL_FORBIDDEN_RE = re.compile(r'[\x00-\x1f\x7f]')

_TABLE_CACHE = {}


def grants_table():
    '''The cabal-agent-grants table, created on first use so importing this
    module costs nothing in a test that never touches DynamoDB.'''
    if 'table' not in _TABLE_CACHE:
        _TABLE_CACHE['table'] = boto3.resource('dynamodb').Table(GRANTS_TABLE)
    return _TABLE_CACHE['table']


def new_token():
    '''Returns a fresh plaintext grant token.'''
    return TOKEN_PREFIX + secrets.token_urlsafe(_TOKEN_BYTES)


def is_token_shaped(value):
    '''True when `value` has the exact shape new_token produces. Checked before
    any table read, so a JWT or other credential is refused without a lookup.'''
    return isinstance(value, str) and bool(_TOKEN_RE.match(value))


def token_hash(token):
    '''Hex SHA-256 of a token: the table's hash key.'''
    return hashlib.sha256(token.encode('ascii')).hexdigest()


def grant_id_for(hashed):
    '''The public id of the grant whose token hashes to `hashed`.'''
    return hashed[:_GRANT_ID_LEN]


def validate_grant_id(value):
    '''Returns `value` if it is a grant id, else raises ValueError.'''
    if not isinstance(value, str) or not _GRANT_ID_RE.match(value):
        raise ValueError('grant_id must be 16 lowercase hex characters')
    return value


def validate_label(value):
    '''A grant's user-chosen name, e.g. "Claude on my laptop".'''
    if not isinstance(value, str) or not value.strip():
        raise ValueError('label is required')
    value = value.strip()
    if len(value) > MAX_LABEL_LEN:
        raise ValueError(f'label is too long (max {MAX_LABEL_LEN} characters)')
    if _LABEL_FORBIDDEN_RE.search(value):
        raise ValueError('label contains control characters')
    return value


def validate_expiry_days(value):
    '''Days until the grant expires: 1 to MAX_EXPIRY_DAYS, default 90.'''
    if value is None:
        return DEFAULT_EXPIRY_DAYS
    if isinstance(value, bool) or not isinstance(value, int):
        raise ValueError('expires_in_days must be a whole number')
    if value < 1 or value > MAX_EXPIRY_DAYS:
        raise ValueError(f'expires_in_days must be between 1 and {MAX_EXPIRY_DAYS}')
    return value


def validate_access(value):
    '''The grant's mail access level: read_only (the default), read_flag,
    read_write or none.'''
    if value is None:
        return ACCESS_READ_ONLY
    if value not in MINTABLE_ACCESS:
        raise ValueError(f'access must be one of: {", ".join(MINTABLE_ACCESS)}')
    return value


def capabilities_for(access):
    '''The capabilities an access level grants; none for an unknown one.'''
    return tuple(ACCESS_CAPABILITIES.get(access, ()))


def validate_feeds(value):
    '''Whether the grant may read feeds: a JSON boolean, false unless given.'''
    if value is None:
        return False
    if not isinstance(value, bool):
        raise ValueError('feeds must be true or false')
    return value


def validate_address(value, field):
    '''One bare email address.'''
    if not isinstance(value, str) or not value:
        raise ValueError(f'{field} must be an email address')
    if len(value) > _MAX_ADDRESS_LEN or not _ADDRESS_RE.match(value):
        raise ValueError(f'{field} is not a plain email address: {value!a} (a copied '
                         'address can contain invisible characters; try typing it)')
    return value


def validate_send(value):
    '''The grant's sending rules, or None when it may not send (the default;
    false says the same, which is how an update takes the permission away).

    {"from": address, "to": [addresses], "daily_limit": N}. The limit counts
    messages per UTC day and is DEFAULT_SEND_LIMIT unless given.'''
    if value is None or value is False:
        return None
    if not isinstance(value, dict) or set(value) - {'from', 'to', 'daily_limit'}:
        raise ValueError('send must be false, or an object with from, to and daily_limit')
    sender = validate_address(value.get('from'), 'send.from')
    recipients = value.get('to')
    if not isinstance(recipients, list) or not recipients:
        raise ValueError('send.to must be a non-empty list of email addresses')
    if len(recipients) > MAX_SEND_RECIPIENTS:
        raise ValueError(f'send.to may list at most {MAX_SEND_RECIPIENTS} addresses')
    unique = {validate_address(addr, 'send.to').casefold(): addr for addr in recipients}
    limit = value.get('daily_limit', DEFAULT_SEND_LIMIT)
    if isinstance(limit, bool) or not isinstance(limit, int) or not 1 <= limit <= MAX_SEND_LIMIT:
        raise ValueError(f'send.daily_limit must be between 1 and {MAX_SEND_LIMIT}')
    return {'from': sender, 'to': sorted(unique.values()), 'daily_limit': limit}


def validate_verified(value):
    '''Whose messages the agent may read, or None when it reads none this way
    (the default; false takes the permission away in an update).

    {"at": the agent's own address, "users": [Cabalmail usernames],
    "addresses": [addresses they may write from]}.'''
    if value is None or value is False:
        return None
    if not isinstance(value, dict) or set(value) - {'at', 'users', 'addresses'}:
        raise ValueError('verified must be false, or an object with at, users and addresses')
    at_addr = validate_address(value.get('at'), 'verified.at')
    for field in ('users', 'addresses'):
        entries = value.get(field)
        if not isinstance(entries, list) or not 1 <= len(entries) <= MAX_VERIFIED:
            raise ValueError(f'verified.{field} must be a list of 1 to {MAX_VERIFIED}')
    for name in value['users']:
        if not isinstance(name, str) or not _USERNAME_RE.match(name):
            raise ValueError('verified.users must be Cabalmail usernames')
    addresses = {validate_address(addr, 'verified.addresses').casefold(): addr
                 for addr in value['addresses']}
    return {'at': at_addr, 'users': sorted(set(value['users'])),
            'addresses': sorted(addresses.values())}


def require_own_address(user, address, field):
    '''Raises ValueError unless `user` owns `address`. For the address an
    agent sends from, agent_send checks again on every message; this is so a
    mistake shows when the owner makes it.'''
    if 'addresses' not in _TABLE_CACHE:
        _TABLE_CACHE['addresses'] = boto3.resource('dynamodb').Table(ADDRESSES_TABLE)
    row = _TABLE_CACHE['addresses'].get_item(Key={'address': address}).get('Item') or {}
    # Slash-delimited: an address can be assigned to several users.
    if user not in (row.get('user') or '').split('/'):
        raise ValueError(f'{field} must be one of your own addresses')


def validate_scope(access, feeds, folders=None, send=None, verified=None):
    '''Refuses a combination that means nothing: a grant that reaches no mail,
    no feeds and cannot send, or folders on one that has no mail access. And
    one that defeats itself: verified messages only, plus the whole mailbox.'''
    if access != ACCESS_NONE:
        if verified:
            raise ValueError('verified needs access "none": a grant that can read the '
                             'mailbox sees messages that do not verify too')
        return
    if not feeds and not send and not verified:
        raise ValueError('access "none" needs feeds to be true, or send or verified')
    if folders is not None:
        raise ValueError('folders do not apply when access is "none"')


def grant_capabilities(item):
    '''The capabilities a grant row carries: its access level's, plus feeds,
    sending and verified messages.'''
    feeds = (CAP_READ_FEEDS,) if item.get('feeds') is True else ()
    send = (CAP_SEND,) if grant_send(item) else ()
    verified = (CAP_READ_VERIFIED,) if grant_verified(item) else ()
    return capabilities_for(item.get('access')) + feeds + send + verified


def grant_verified(item):
    '''A grant row's rules for verified messages, or None. They count only on a
    row with no mail access, and a map that is not whole is read as none.'''
    rules = (item or {}).get('verified')
    if not isinstance(rules, dict) or item.get('access') != ACCESS_NONE:
        return None
    if not all(rules.get(field) for field in ('at', 'users', 'addresses')):
        return None
    return {'at': rules['at'], 'users': list(rules['users']),
            'addresses': list(rules['addresses'])}


def grant_send(item):
    '''A grant row's sending rules in plain types, or None when it may not
    send. A map that is not whole is read as none.'''
    send = (item or {}).get('send')
    if not isinstance(send, dict) or not send.get('from') or not send.get('to'):
        return None
    return {'from': send['from'], 'to': list(send['to']),
            'daily_limit': int(send.get('daily_limit') or 0)}


def grant_folders(item):
    '''The mail folders a grant row covers: none without mail access, else
    the row's, else INBOX.'''
    if item.get('access') == ACCESS_NONE:
        return []
    return sorted(item.get('folders') or DEFAULT_FOLDERS)


def validate_folder(value):
    '''One folder name, `/`-separated as the clients show it.'''
    if not isinstance(value, str) or not value:
        raise ValueError('folder names must be non-empty strings')
    if len(value.encode('utf-8')) > _MAX_FOLDER_NAME_BYTES:
        raise ValueError('folder name is too long')
    if not _FOLDER_NAME_RE.match(value) or any(
            seg in ('', '.', '..') for seg in value.split('/')):
        raise ValueError(f'invalid folder name: {value!r}')
    return value


def validate_folders(value):
    '''The folders in scope: INBOX unless given. Names are checked for shape
    only; a folder that does not exist simply never shows up for the agent.'''
    if value is None:
        return list(DEFAULT_FOLDERS)
    if not isinstance(value, list) or not value:
        raise ValueError('folders must be a non-empty list')
    folders = sorted({validate_folder(folder) for folder in value})
    if len(folders) > MAX_GRANT_FOLDERS:
        raise ValueError(f'folders may list at most {MAX_GRANT_FOLDERS} folders')
    if len(','.join(folders)) > MAX_GRANT_FOLDERS_CHARS:
        raise ValueError('folders is too long')
    return folders


def is_live(item, now=None):
    '''True when a grant row is neither revoked nor expired.

    DynamoDB's TTL sweep can lag expiry by up to two days, so expiry is checked
    here rather than trusted to the row having been deleted.'''
    if not item or item.get('revoked_at'):
        return False
    now = int(time.time()) if now is None else now
    try:
        return int(item.get('expires_at', 0)) > now
    except (TypeError, ValueError):
        return False


def public_view(item, now=None):
    '''The fields of a grant row a user may see. Never the token hash.'''
    def _int_or_none(value):
        return int(value) if value is not None else None
    return {
        'grant_id': item.get('grant_id'),
        'label': item.get('label'),
        'folders': grant_folders(item),
        'access': item.get('access'),
        'feeds': item.get('feeds') is True,
        'send': grant_send(item),
        'verified': grant_verified(item),
        'created_at': _int_or_none(item.get('created_at')),
        'expires_at': _int_or_none(item.get('expires_at')),
        'last_used_at': _int_or_none(item.get('last_used_at')),
        'revoked': bool(item.get('revoked_at')),
        'live': is_live(item, now),
    }


def user_grants(user):
    '''Every grant row the user owns, live or not.'''
    table = grants_table()
    items = []
    kwargs = {
        'IndexName': USER_INDEX,
        'KeyConditionExpression': Key('user').eq(user),
    }
    while True:
        page = table.query(**kwargs)
        items.extend(page.get('Items', []))
        if 'LastEvaluatedKey' not in page:
            return items
        kwargs['ExclusiveStartKey'] = page['LastEvaluatedKey']


def response(status, body):
    '''API Gateway proxy response with a JSON body.'''
    return {'statusCode': status, 'body': json.dumps(body)}


def caller(event):
    '''The Cognito username of the caller of a grant-management endpoint.'''
    return event['requestContext']['authorizer']['claims']['cognito:username']


def json_object_body(event):
    '''Parses the request body as a JSON object, returning (body, error).

    An absent body is an empty object, since every field the grant endpoints
    read has a default or is checked by its own validator.'''
    raw = event.get('body')
    if not raw:
        return {}, None
    try:
        body = json.loads(raw)
    except (TypeError, json.JSONDecodeError):
        return None, response(400, {'status': 'Invalid input: request body is not valid JSON'})
    if not isinstance(body, dict):
        return None, response(400, {'status': 'Invalid input: request body must be a JSON object'})
    return body, None
