'''Unit tests for agent access settings: the shared module (agent_access.py),
the four settings endpoints (get_agent_access, set_agent_access, update_agent,
revoke_agent), and what the /mcp authorizer (authorize_agent) does with them:
the per-user switch in audit and enforced mode, and the OAuth agent's row.

No pytest harness in this repo; run under the stdlib:

    python3 lambda/api/_shared/tests/test_agent_access.py

boto3 is faked in sys.modules before import and both tables are in-memory
fakes. OAuth token verification is stubbed here (test_agent_oauth.py pins it),
so these tests start from verified claims. The properties pinned are the ones
docs/1.x/agent-access-settings-plan.md calls load-bearing: access is off when
no settings row exists; audit mode never refuses; enforced mode refuses an off
or unreadable switch; switching off removes nothing; removing an OAuth agent
cuts off its existing sign-ins but not a later one; and an agent's own access
level can lower, never raise, what its token allows.'''
import importlib.util
import json
import os
import sys
import types
import unittest

os.environ.setdefault('AWS_REGION', 'us-east-1')

_TESTS_DIR = os.path.dirname(os.path.abspath(__file__))
_SHARED_DIR = os.path.dirname(_TESTS_DIR)
_API_DIR = os.path.dirname(_SHARED_DIR)
sys.path.insert(0, _SHARED_DIR)
sys.path.insert(0, _TESTS_DIR)

if 'boto3' not in sys.modules:
    _boto3 = types.ModuleType('boto3')
    _boto3.resource = lambda _name, **_kw: types.SimpleNamespace(
        Table=lambda _n: types.SimpleNamespace())
    _boto3.client = lambda _name, **_kw: types.SimpleNamespace()
    _boto3.session = types.SimpleNamespace(Config=lambda **_kw: None)
    sys.modules['boto3'] = _boto3

import agent_access_fakes  # noqa: E402  pylint: disable=wrong-import-position

if 'boto3.dynamodb.conditions' not in sys.modules:
    _conditions = types.ModuleType('boto3.dynamodb.conditions')
    _conditions.Key = agent_access_fakes.Key
    _dynamodb = types.ModuleType('boto3.dynamodb')
    _dynamodb.conditions = _conditions
    sys.modules['boto3.dynamodb'] = _dynamodb
    sys.modules['boto3.dynamodb.conditions'] = _conditions

import agent_access  # noqa: E402  pylint: disable=wrong-import-position
import agent_grants  # noqa: E402  pylint: disable=wrong-import-position


def _load(name):
    spec = importlib.util.spec_from_file_location(
        f'{name}_access_test_function', os.path.join(_API_DIR, name, 'function.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


authorize_agent = _load('authorize_agent')
get_agent_access = _load('get_agent_access')
set_agent_access = _load('set_agent_access')
update_agent = _load('update_agent')
revoke_agent = _load('revoke_agent')
new_agent_grant = _load('new_agent_grant')

NOW = 1_800_000_000
CLIENT_ID = 'mcpclient0000000000000000'
OAUTH_AGENT = f'oauth-{CLIENT_ID}'
SESSION = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
METHOD_ARN = 'arn:aws:execute-api:us-east-1:111111111111:abc123/prod/POST/mcp'
CONFIG = {'client_id': CLIENT_ID, 'flag_scope': 'cabal-mcp/mail.flag'}


class FakeGrantsTable:
    '''In-memory cabal-agent-grants: the calls new_agent_grant, user_grants,
    the authorizer and the two endpoints make.'''

    def __init__(self):
        self.rows = {}

    def get_item(self, Key):  # pylint: disable=invalid-name
        item = self.rows.get(Key['token_hash'])
        return {'Item': dict(item)} if item else {}

    def put_item(self, Item, ConditionExpression=None):  # pylint: disable=invalid-name,unused-argument
        self.rows[Item['token_hash']] = dict(Item)

    def query(self, IndexName, KeyConditionExpression, **_kw):  # pylint: disable=invalid-name
        assert IndexName == 'user-index'
        user = KeyConditionExpression.value
        return {'Items': [dict(r) for r in self.rows.values() if r['user'] == user]}

    def update_item(self, Key, UpdateExpression, ExpressionAttributeValues,  # pylint: disable=invalid-name
                    ConditionExpression=None, ExpressionAttributeNames=None):
        row = self.rows[Key['token_hash']]
        names = ExpressionAttributeNames or {}
        if ':user' in ExpressionAttributeValues and row['user'] != ExpressionAttributeValues[':user']:
            raise agent_access_fakes.ConditionalCheckFailed()
        if (ConditionExpression or '').startswith('attribute_not_exists(last_used_at)'):
            return
        body = UpdateExpression[len('SET '):]
        for clause in body.split(','):
            name, value = (side.strip() for side in clause.split('='))
            row[names.get(name, name)] = ExpressionAttributeValues[value]


def _cognito_event(user, body=None):
    return {
        'body': json.dumps(body) if body is not None else None,
        'requestContext': {'authorizer': {'claims': {'cognito:username': user}}},
    }


def _authorizer_event(token):
    return {'type': 'REQUEST', 'methodArn': METHOD_ARN,
            'headers': {'Authorization': f'Bearer {token}'}}


def _body(response):
    return response['statusCode'], json.loads(response['body'])


class _AccessCase(unittest.TestCase):
    def setUp(self):
        self.access = agent_access_fakes.FakeAccessTable()
        self.grants = FakeGrantsTable()
        agent_access._TABLE_CACHE['table'] = self.access  # pylint: disable=protected-access
        agent_grants._TABLE_CACHE['table'] = self.grants  # pylint: disable=protected-access
        self.addCleanup(agent_access._TABLE_CACHE.clear)  # pylint: disable=protected-access
        self.addCleanup(agent_grants._TABLE_CACHE.clear)  # pylint: disable=protected-access
        for module, name in ((agent_access, 'Key'), (agent_grants, 'Key')):
            saved = getattr(module, name)
            setattr(module, name, agent_access_fakes.Key)
            self.addCleanup(setattr, module, name, saved)
        self.now = NOW
        clock = types.SimpleNamespace(time=lambda: self.now)
        for module in (agent_grants, authorize_agent, get_agent_access, set_agent_access,
                       update_agent, revoke_agent, new_agent_grant):
            if hasattr(module, 'time'):
                saved = module.time
                module.time = clock
                self.addCleanup(setattr, module, 'time', saved)
        self.lines = []
        for module in (authorize_agent, set_agent_access, update_agent, revoke_agent,
                       new_agent_grant):
            module.print = self.lines.append
            self.addCleanup(delattr, module, 'print')
        saved_env = os.environ.get('ENFORCE_AGENT_ACCESS_TOGGLE')
        os.environ.pop('ENFORCE_AGENT_ACCESS_TOGGLE', None)
        self.addCleanup(lambda: os.environ.__setitem__('ENFORCE_AGENT_ACCESS_TOGGLE', saved_env)
                        if saved_env is not None
                        else os.environ.pop('ENFORCE_AGENT_ACCESS_TOGGLE', None))
        # OAuth verification is test_agent_oauth.py's; here a "token" is the
        # claims it verifies to.
        self.claims = {}
        for name, value in (
                ('oauth_config', lambda: CONFIG),
                ('verify_access_token', lambda token, _config, _now: self.claims[token]),
                ('looks_like_jwt', lambda token: token in self.claims),
                ('scope_access', lambda claims, _config: (
                    'read_write' if 'flag' in claims.get('scope', '')
                    and 'write' in claims.get('scope', '')
                    else 'read_flag' if 'flag' in claims.get('scope', '') else 'read_only')),
                ('session_id', lambda claims: f'oauth-{claims["origin_jti"]}')):
            saved = getattr(authorize_agent, name)
            setattr(authorize_agent, name, value)
            self.addCleanup(setattr, authorize_agent, name, saved)

    # --- helpers ---

    def audit(self):
        '''Puts the authorizer back in audit mode, which it is in only when
        ENFORCE_AGENT_ACCESS_TOGGLE is "false"; setUp leaves it unset, so a
        test enforces unless it calls this.'''
        os.environ['ENFORCE_AGENT_ACCESS_TOGGLE'] = 'false'

    def switch(self, enabled, user='alice'):
        '''Sets the user's agent access switch through its endpoint.'''
        return _body(set_agent_access.handler(_cognito_event(user, {'enabled': enabled}), None))

    def mint(self, user='alice', **body):
        '''Mints a token through new_agent_grant.'''
        body.setdefault('label', 'Laptop')
        return _body(new_agent_grant.handler(_cognito_event(user, body), None))[1]

    def oauth_token(self, name='tok', **overrides):
        '''Registers claims for a stand-in OAuth token and returns it.'''
        claims = {'username': 'alice', 'client_id': CLIENT_ID, 'origin_jti': SESSION,
                  'auth_time': self.now - 60, 'scope': 'cabal-mcp/mail.read cabal-mcp/mail.flag'}
        claims.update(overrides)
        token = f'{name}.x.y'
        self.claims[token] = {k: v for k, v in claims.items() if v is not None}
        return token

    def authorize(self, token):
        '''The authorizer's policy for the token.'''
        return authorize_agent.handler(_authorizer_event(token), None)

    def refused(self, token):
        '''Asserts the authorizer refuses the token.'''
        with self.assertRaises(Exception) as raised:
            self.authorize(token)
        self.assertEqual(str(raised.exception), 'Unauthorized')

    def oauth_row(self, user='alice'):
        '''The OAuth agent row the authorizer keeps.'''
        return self.access.row(user, f'oauth#{CLIENT_ID}')


# --- the shared module -------------------------------------------------------


class SharedModuleTests(unittest.TestCase):
    def test_parse_agent_id(self):
        self.assertEqual(agent_access.parse_agent_id('0123456789abcdef'),
                         ('token', '0123456789abcdef'))
        self.assertEqual(agent_access.parse_agent_id(OAUTH_AGENT), ('oauth', CLIENT_ID))
        for bad in (None, 7, '', '0123456789ABCDEF', '0123456789abcde', 'oauth-',
                    'oauth-UPPER', 'oauth-a/b', 'oauth-' + 'a' * 129, 'token-0123456789abcdef'):
            with self.assertRaises(ValueError, msg=repr(bad)):
                agent_access.parse_agent_id(bad)

    def test_enabled_must_be_a_real_boolean(self):
        self.assertIs(agent_access.validate_enabled(True), True)
        self.assertIs(agent_access.validate_enabled(False), False)
        for bad in ('true', 1, 0, None, 'false'):
            with self.assertRaises(ValueError):
                agent_access.validate_enabled(bad)

    def test_no_settings_row_is_off(self):
        self.assertFalse(agent_access.is_enabled(None))
        self.assertFalse(agent_access.is_enabled({'enabled': 'true'}))
        self.assertFalse(agent_access.is_enabled({'enabled': False}))
        self.assertTrue(agent_access.is_enabled({'enabled': True}))

    def test_settable_access_excludes_anything_wider(self):
        for good in ('read_only', 'read_flag', 'read_write'):
            self.assertEqual(agent_access.validate_settable_access(good), good)
        for bad in ('admin', 'READ_WRITE', 'read_write_delete', '', None):
            with self.assertRaises(ValueError):
                agent_access.validate_settable_access(bad)

    def test_narrower_access_never_widens(self):
        self.assertEqual(agent_access.narrower_access('read_flag', None), 'read_flag')
        self.assertEqual(agent_access.narrower_access('read_flag', 'read_only'), 'read_only')
        self.assertEqual(agent_access.narrower_access('read_only', 'read_flag'), 'read_only')
        self.assertEqual(agent_access.narrower_access('read_only', None), 'read_only')
        self.assertEqual(agent_access.narrower_access('read_write', 'read_flag'), 'read_flag')
        self.assertEqual(agent_access.narrower_access('read_flag', 'read_write'), 'read_flag')
        self.assertEqual(agent_access.narrower_access('read_write', 'read_write'), 'read_write')
        self.assertEqual(agent_access.narrower_access('read_write', 'admin'), 'read_write')

    def test_granted_capabilities_are_the_intersection(self):
        self.assertEqual(agent_access.granted_capabilities('read_write', 'read_write'),
                         ('flag', 'mark_read', 'move'))
        self.assertEqual(agent_access.granted_capabilities('read_flag', 'read_write'), ('flag',))
        self.assertEqual(agent_access.granted_capabilities('read_write', 'read_flag'), ('flag',))
        self.assertEqual(agent_access.granted_capabilities('read_write', 'read_only'), ())
        self.assertEqual(agent_access.granted_capabilities('read_only', 'read_write'), ())

    def test_oauth_revoked(self):
        self.assertFalse(agent_access.oauth_revoked(None, NOW))
        self.assertFalse(agent_access.oauth_revoked({}, NOW))
        row = {'revoked_before': NOW, 'revoked_sessions': {SESSION}}
        self.assertTrue(agent_access.oauth_revoked(row, NOW - 1))
        self.assertTrue(agent_access.oauth_revoked(row, NOW))
        self.assertFalse(agent_access.oauth_revoked(row, NOW + 1))
        self.assertTrue(agent_access.oauth_revoked(row, None))
        # A revoked session stays cut off even if its auth_time moved later.
        self.assertTrue(agent_access.oauth_revoked(row, NOW + 1, SESSION))
        self.assertFalse(agent_access.oauth_revoked(row, NOW + 1, 'another-session'))

    def test_toggle_enforced_unless_false(self):
        saved = os.environ.get('ENFORCE_AGENT_ACCESS_TOGGLE')
        try:
            for value, expected in (('true', True), ('false', False), ('FALSE', False),
                                    (' false ', False), ('0', True), ('', True), ('no', True)):
                os.environ['ENFORCE_AGENT_ACCESS_TOGGLE'] = value
                self.assertIs(agent_access.toggle_enforced(), expected, value)
            os.environ.pop('ENFORCE_AGENT_ACCESS_TOGGLE')
            self.assertTrue(agent_access.toggle_enforced())
        finally:
            if saved is None:
                os.environ.pop('ENFORCE_AGENT_ACCESS_TOGGLE', None)
            else:
                os.environ['ENFORCE_AGENT_ACCESS_TOGGLE'] = saved


# --- the settings endpoints ---------------------------------------------------


class SettingsEndpointTests(_AccessCase):
    def test_new_user_is_off_with_no_agents(self):
        status, body = _body(get_agent_access.handler(_cognito_event('alice'), None))
        self.assertEqual(status, 200)
        self.assertEqual(body, {'enabled': False, 'agents': []})

    def test_switch_on_and_off(self):
        self.assertEqual(self.switch(True), (200, {'enabled': True}))
        self.assertTrue(_body(get_agent_access.handler(_cognito_event('alice'), None))[1]['enabled'])
        self.assertEqual(self.switch(False), (200, {'enabled': False}))
        self.assertFalse(_body(get_agent_access.handler(_cognito_event('alice'), None))[1]['enabled'])
        self.assertIn('[set_agent_access] user=alice enabled=False', self.lines)

    def test_switch_is_per_user(self):
        self.switch(True, user='bob')
        self.assertFalse(_body(get_agent_access.handler(_cognito_event('alice'), None))[1]['enabled'])

    def test_switch_rejects_anything_but_a_boolean(self):
        for body in ({}, {'enabled': 'true'}, {'enabled': 1}, {'enabled': None}):
            response = set_agent_access.handler(_cognito_event('alice', body), None)
            self.assertEqual(response['statusCode'], 400, body)
        self.assertEqual(self.access.rows, {})

    def test_switching_off_removes_no_agent(self):
        grant = self.mint()
        self.switch(True)
        self.authorize(self.oauth_token())
        self.switch(False)
        agents = _body(get_agent_access.handler(_cognito_event('alice'), None))[1]['agents']
        self.assertEqual({a['agent_id']: a['live'] for a in agents},
                         {grant['grant_id']: True, OAUTH_AGENT: True})

    def test_list_merges_both_kinds_newest_first(self):
        self.now = NOW - 1000
        grant = self.mint()
        self.now = NOW
        self.switch(True)
        self.authorize(self.oauth_token())
        status, body = _body(get_agent_access.handler(_cognito_event('alice'), None))
        self.assertEqual(status, 200)
        token_view, oauth_view = body['agents'][1], body['agents'][0]
        self.assertEqual(oauth_view, {
            'agent_id': OAUTH_AGENT, 'kind': 'oauth', 'label': 'claude.ai',
            'folders': ['INBOX'], 'access': 'read_flag', 'max_access': 'read_flag',
            'feeds': False, 'send': None, 'verified': None, 'created_at': NOW,
            'connected_at': NOW - 60, 'expires_at': None,
            'last_used_at': NOW, 'revoked': False, 'live': True})
        self.assertIsNone(token_view['max_access'])
        self.assertEqual(token_view['agent_id'], grant['grant_id'])
        self.assertEqual(token_view['kind'], 'token')
        self.assertEqual(token_view['connected_at'], NOW - 1000)
        self.assertNotIn('grant_id', token_view)
        self.assertNotIn('token_hash', token_view)
        self.assertNotIn('token', token_view)
        self.assertNotIn('sessions', oauth_view)

    def test_list_shows_only_the_callers_agents(self):
        self.mint(user='bob')
        self.switch(True, user='bob')
        self.authorize(self.oauth_token(username='bob'))
        self.assertEqual(_body(get_agent_access.handler(_cognito_event('alice'), None))[1]['agents'], [])

    def test_rename_and_lower_an_oauth_agent(self):
        self.switch(True)
        self.authorize(self.oauth_token())
        status, view = _body(update_agent.handler(_cognito_event('alice', {
            'agent_id': OAUTH_AGENT, 'label': 'Claude (work)', 'access': 'read_only'}), None))
        self.assertEqual(status, 200)
        self.assertEqual((view['label'], view['access']), ('Claude (work)', 'read_only'))
        self.assertEqual(self.oauth_row()['label'], 'Claude (work)')
        # The token still carries the flag scope; the row holds it to read-only.
        policy = self.authorize(self.oauth_token('again'))
        self.assertEqual(policy['context']['access'], 'read_only')

    def test_raising_an_oauth_agent_does_not_exceed_its_scopes(self):
        token = self.oauth_token(scope='cabal-mcp/mail.read')
        self.switch(True)
        self.authorize(token)
        update_agent.handler(_cognito_event('alice', {
            'agent_id': OAUTH_AGENT, 'access': 'read_flag'}), None)
        self.assertEqual(self.authorize(token)['context']['access'], 'read_only')

    def test_full_access_needs_the_write_scope_and_the_row(self):
        write_scope = 'cabal-mcp/mail.read cabal-mcp/mail.flag cabal-mcp/mail.write'
        self.switch(True)
        # First use with the write scope still gets only the default level:
        # the row is created at read_flag, and the token never widens it.
        policy = self.authorize(self.oauth_token(scope=write_scope))
        self.assertEqual((policy['context']['access'], policy['context']['capabilities']),
                         ('read_flag', 'flag'))
        self.assertEqual(self.oauth_row()['scope_access'], 'read_write')
        status, view = _body(update_agent.handler(_cognito_event('alice', {
            'agent_id': OAUTH_AGENT, 'access': 'read_write'}), None))
        self.assertEqual((status, view['access'], view['max_access']),
                         (200, 'read_write', 'read_write'))
        policy = self.authorize(self.oauth_token('again', scope=write_scope))
        self.assertEqual((policy['context']['access'], policy['context']['capabilities']),
                         ('read_write', 'flag,mark_read,move'))
        # A token from before the write scope existed stays at read_flag, and
        # the row says so, so the screen can suggest reconnecting.
        policy = self.authorize(self.oauth_token('old', origin_jti='session-old'))
        self.assertEqual((policy['context']['access'], policy['context']['capabilities']),
                         ('read_flag', 'flag'))
        self.assertEqual(self.oauth_row()['scope_access'], 'read_flag')

    def test_folders_can_be_widened_for_either_kind(self):
        self.switch(True)
        grant = self.mint(access='read_write')
        self.authorize(self.oauth_token())
        for agent_id in (grant['grant_id'], OAUTH_AGENT):
            status, view = _body(update_agent.handler(_cognito_event('alice', {
                'agent_id': agent_id, 'folders': ['Lists/News', 'INBOX', 'Archive', 'INBOX']}),
                None))
            self.assertEqual((status, view['folders']), (200, ['Archive', 'INBOX', 'Lists/News']),
                             agent_id)
        policy = self.authorize(grant['token'])
        self.assertEqual(policy['context']['folders'], 'Archive,INBOX,Lists/News')
        self.assertEqual(policy['context']['capabilities'], 'flag,mark_read,move')
        policy = self.authorize(self.oauth_token('again'))
        self.assertEqual(policy['context']['folders'], 'Archive,INBOX,Lists/News')
        self.assertTrue(any('folders=Archive,INBOX,Lists/News' in line for line in self.lines))

    def test_update_a_token_agent(self):
        grant = self.mint(access='read_flag')
        status, view = _body(update_agent.handler(_cognito_event('alice', {
            'agent_id': grant['grant_id'], 'access': 'read_only'}), None))
        self.assertEqual(status, 200)
        self.assertEqual((view['agent_id'], view['access']), (grant['grant_id'], 'read_only'))
        self.switch(True)
        self.assertEqual(self.authorize(grant['token'])['context']['access'], 'read_only')

    def test_feeds_are_off_unless_asked_for(self):
        self.switch(True)
        for access in ('read_only', 'read_flag', 'read_write'):
            grant = self.mint(access=access)
            self.assertIs(grant['feeds'], False)
            self.assertNotIn('read_feeds', self.authorize(grant['token'])['context']['capabilities'])
        # A row minted before the permission existed has no `feeds` at all.
        for row in self.grants.rows.values():
            row.pop('feeds')
        self.assertNotIn('read_feeds', self.authorize(grant['token'])['context']['capabilities'])

    def test_a_feeds_only_token_reaches_no_mail(self):
        self.switch(True)
        grant = self.mint(access='none', feeds=True)
        self.assertEqual((grant['access'], grant['feeds'], grant['folders']), ('none', True, []))
        context = self.authorize(grant['token'])['context']
        self.assertEqual((context['access'], context['capabilities'], context['folders']),
                         ('none', 'read_feeds', ''))

    def test_feeds_and_mail_access_change_independently(self):
        self.switch(True)
        grant = self.mint(access='read_flag')
        def update(**changes):
            return _body(update_agent.handler(_cognito_event('alice', dict(
                changes, agent_id=grant['grant_id'])), None))
        self.assertIs(update(feeds=True)[1]['feeds'], True)
        context = self.authorize(grant['token'])['context']
        self.assertEqual((context['capabilities'], context['folders']),
                         ('flag,read_feeds', 'INBOX'))
        self.assertEqual(update(access='none')[1]['folders'], [])
        self.assertEqual(self.authorize(grant['token'])['context']['folders'], '')
        # Nothing may leave the token reaching neither mail nor feeds.
        self.assertEqual(update(feeds=False)[0], 400)
        self.assertEqual(update(folders=['INBOX'])[0], 400)
        self.assertEqual(update(access='read_only', feeds=False)[1]['folders'], ['INBOX'])
        self.assertEqual(self.authorize(grant['token'])['context']['capabilities'], '')

    def test_feeds_validation(self):
        for body in ({'access': 'none'}, {'access': 'none', 'feeds': False}, {'feeds': 'true'},
                     {'feeds': 1}, {'access': 'none', 'feeds': True, 'folders': ['INBOX']}):
            self.assertIn('Invalid input', self.mint(**body)['status'], body)
        self.switch(True)
        self.authorize(self.oauth_token())
        for body in ({'feeds': True}, {'feeds': False}, {'access': 'none'}):
            response = update_agent.handler(
                _cognito_event('alice', dict(body, agent_id=OAUTH_AGENT)), None)
            self.assertEqual(response['statusCode'], 400, body)

    def test_update_validation(self):
        self.switch(True)
        self.authorize(self.oauth_token())
        for body in ({'agent_id': OAUTH_AGENT}, {'agent_id': 'nope', 'label': 'x'},
                     {'agent_id': OAUTH_AGENT, 'access': 'admin'},
                     {'agent_id': OAUTH_AGENT, 'label': ''},
                     {'agent_id': OAUTH_AGENT, 'folders': []},
                     {'agent_id': OAUTH_AGENT, 'folders': 'INBOX'},
                     {'agent_id': OAUTH_AGENT, 'folders': ['../etc']},
                     {'agent_id': OAUTH_AGENT, 'folders': ['a,b']},
                     {'agent_id': OAUTH_AGENT, 'folders': [f'F{n}' for n in range(51)]}):
            response = update_agent.handler(_cognito_event('alice', body), None)
            self.assertEqual(response['statusCode'], 400, body)

    def test_update_or_remove_someone_elses_agent_is_not_found(self):
        grant = self.mint(user='bob')
        self.switch(True, user='bob')
        self.authorize(self.oauth_token(username='bob'))
        for handler, body in ((update_agent.handler, {'agent_id': grant['grant_id'], 'label': 'x'}),
                              (update_agent.handler, {'agent_id': OAUTH_AGENT, 'label': 'x'}),
                              (revoke_agent.handler, {'agent_id': grant['grant_id']}),
                              (revoke_agent.handler, {'agent_id': OAUTH_AGENT})):
            self.assertEqual(handler(_cognito_event('alice', body), None)['statusCode'], 404, body)
        self.assertIsNone(self.oauth_row('bob').get('revoked_before'))

    def test_removed_token_cannot_be_updated(self):
        grant = self.mint()
        revoke_agent.handler(_cognito_event('alice', {'agent_id': grant['grant_id']}), None)
        response = update_agent.handler(_cognito_event('alice', {
            'agent_id': grant['grant_id'], 'label': 'x'}), None)
        self.assertEqual(response['statusCode'], 409)

    def test_remove_a_token_agent(self):
        self.switch(True)
        grant = self.mint()
        self.assertEqual(_body(revoke_agent.handler(_cognito_event('alice', {
            'agent_id': grant['grant_id']}), None)), (200, {'agent_id': grant['grant_id'],
                                                           'revoked': True}))
        self.refused(grant['token'])

    def test_remove_validation(self):
        for body in ({}, {'agent_id': 'oauth-'}, {'agent_id': 42}):
            response = revoke_agent.handler(_cognito_event('alice', body), None)
            self.assertEqual(response['statusCode'], 400, body)


# --- the authorizer and the switch -------------------------------------------


class AuthorizerSwitchTests(_AccessCase):
    def test_audit_mode_admits_an_off_user_and_logs(self):
        self.audit()
        grant = self.mint()
        policy = self.authorize(grant['token'])
        self.assertEqual(policy['principalId'], 'alice')
        self.assertIn(f'[authorize_agent] would_block user=alice agent={grant["grant_id"]} '
                      'reason=agent access off', self.lines)
        self.authorize(self.oauth_token())
        self.assertIn(f'[authorize_agent] would_block user=alice agent=oauth:{CLIENT_ID} '
                      'reason=agent access off', self.lines)

    def test_audit_mode_admits_when_the_settings_read_fails(self):
        self.audit()
        grant = self.mint()
        self.access.fail_reads = True
        self.assertEqual(self.authorize(grant['token'])['principalId'], 'alice')
        self.assertEqual(self.authorize(self.oauth_token())['principalId'], 'alice')
        self.assertTrue(any('reason=access settings unavailable' in line for line in self.lines))
        self.assertEqual(self.access.puts, [])

    def test_enforced_refuses_an_off_user(self):
        grant = self.mint()
        self.refused(grant['token'])
        self.refused(self.oauth_token())
        self.assertIsNone(self.oauth_row())
        self.assertIn(f'[authorize_agent] refused user=alice agent={grant["grant_id"]} '
                      'reason=agent access off', self.lines)

    def test_enforced_refuses_when_the_settings_read_fails(self):
        self.switch(True)
        grant = self.mint()
        self.access.fail_reads = True
        self.refused(grant['token'])
        self.refused(self.oauth_token())

    def test_enforced_admits_an_on_user_and_switching_back_restores(self):
        grant = self.mint()
        token = self.oauth_token()
        self.switch(True)
        self.assertEqual(self.authorize(grant['token'])['principalId'], 'alice')
        self.assertEqual(self.authorize(token)['principalId'], 'alice')
        self.switch(False)
        self.refused(grant['token'])
        self.refused(token)
        self.switch(True)
        self.assertEqual(self.authorize(grant['token'])['principalId'], 'alice')
        self.assertEqual(self.authorize(token)['principalId'], 'alice')
        self.assertFalse(any('would_block' in line for line in self.lines))

    def test_the_switch_is_per_user(self):
        self.switch(True, user='bob')
        self.refused(self.mint()['token'])

    def test_no_log_line_carries_a_token(self):
        grant = self.mint()
        self.refused(grant['token'])
        self.switch(True)
        self.authorize(grant['token'])
        self.assertTrue(self.lines)
        self.assertFalse(any(grant['token'] in line for line in self.lines))


# --- the authorizer and the OAuth agent's row ----------------------------------


class AuthorizerOAuthRowTests(_AccessCase):
    def setUp(self):
        super().setUp()
        self.switch(True)

    def test_first_use_records_the_agent(self):
        policy = self.authorize(self.oauth_token())
        self.assertEqual(policy['context']['access'], 'read_flag')
        self.assertEqual(policy['context']['grant_id'], f'oauth-{SESSION}')
        row = self.oauth_row()
        self.assertEqual(row, {
            'user': 'alice', 'sk': f'oauth#{CLIENT_ID}', 'label': 'claude.ai',
            'access': 'read_flag', 'scope_access': 'read_flag', 'created_at': NOW,
            'connected_at': NOW - 60, 'last_used_at': NOW, 'sessions': {SESSION}})
        self.assertEqual(policy['context']['capabilities'], 'flag')
        self.assertEqual(policy['context']['folders'], 'INBOX')
        self.assertEqual(self.access.puts[-1]['sk'], f'oauth#{CLIENT_ID}')

    def test_last_used_is_written_at_most_once_a_minute(self):
        token = self.oauth_token()
        self.authorize(token)
        self.now += 30
        self.authorize(token)
        self.assertEqual(self.access.updates, [])
        self.now += 31
        self.authorize(token)
        self.assertEqual(len(self.access.updates), 1)
        self.assertEqual(self.oauth_row()['last_used_at'], NOW + 61)

    def test_a_new_sign_in_is_recorded(self):
        self.authorize(self.oauth_token())
        self.now += 10
        self.authorize(self.oauth_token('second', origin_jti='session-2', auth_time=self.now - 5))
        row = self.oauth_row()
        self.assertEqual(row['sessions'], {SESSION, 'session-2'})
        self.assertEqual(row['connected_at'], NOW + 5)

    def test_a_failed_write_never_refuses(self):
        self.access.fail_writes = True
        self.assertEqual(self.authorize(self.oauth_token())['principalId'], 'alice')

    def test_removal_cuts_off_existing_sign_ins_and_a_new_one_reconnects(self):
        token = self.oauth_token()
        self.authorize(token)
        self.now += 120
        status, body = _body(revoke_agent.handler(
            _cognito_event('alice', {'agent_id': OAUTH_AGENT}), None))
        self.assertEqual((status, body), (200, {'agent_id': OAUTH_AGENT, 'revoked': True}))
        row = self.oauth_row()
        self.assertEqual(row['revoked_before'], NOW + 120)
        self.assertEqual(row['revoked_sessions'], {SESSION})
        self.assertNotIn('sessions', row)
        self.refused(token)
        # A refresh within the removed session is refused even if Cognito
        # moved its auth_time past the removal.
        self.refused(self.oauth_token('refreshed', auth_time=self.now + 5))
        # A token with no auth_time cannot be placed after the removal.
        self.refused(self.oauth_token('undated', origin_jti='session-x', auth_time=None))
        self.assertIn(f'[authorize_agent] refused oauth token reason=agent removed '
                      f'user=alice client={CLIENT_ID}', self.lines)
        listed = _body(get_agent_access.handler(_cognito_event('alice'), None))[1]['agents']
        self.assertEqual((listed[0]['revoked'], listed[0]['live']), (True, False))
        # Signing in again after the removal reconnects the agent.
        self.now += 60
        fresh = self.oauth_token('fresh', origin_jti='session-3', auth_time=self.now - 10)
        self.assertEqual(self.authorize(fresh)['principalId'], 'alice')
        row = self.oauth_row()
        self.assertEqual(row['sessions'], {'session-3'})
        listed = _body(get_agent_access.handler(_cognito_event('alice'), None))[1]['agents']
        self.assertEqual((listed[0]['revoked'], listed[0]['live']), (False, True))

    def test_removal_is_enforced_in_audit_mode(self):
        self.audit()
        token = self.oauth_token()
        self.authorize(token)
        self.switch(False)
        revoke_agent.handler(_cognito_event('alice', {'agent_id': OAUTH_AGENT}), None)
        self.refused(token)

    def test_removing_twice_keeps_every_revoked_session(self):
        self.authorize(self.oauth_token())
        self.now += 10
        revoke_agent.handler(_cognito_event('alice', {'agent_id': OAUTH_AGENT}), None)
        self.now += 10
        self.authorize(self.oauth_token('b', origin_jti='session-2', auth_time=self.now - 1))
        self.now += 10
        revoke_agent.handler(_cognito_event('alice', {'agent_id': OAUTH_AGENT}), None)
        self.assertEqual(self.oauth_row()['revoked_sessions'], {SESSION, 'session-2'})


if __name__ == '__main__':
    unittest.main()
