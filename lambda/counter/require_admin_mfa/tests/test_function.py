'''Unit tests for the require_admin_mfa pre-token-generation trigger.

No pytest harness in this repo; run under the stdlib:

    python3 lambda/counter/require_admin_mfa/tests/test_function.py

boto3 is faked in sys.modules before import, so the suite needs no AWS
credentials and never touches the network. The module reads its flags
from the environment at import time, so each test reloads it with the
flag set it needs.
'''
import datetime
import importlib
import os
import sys
import types
import unittest

# function.py lives one directory up.
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# --- fake boto3 ---------------------------------------------------------------

ENROLL_CLIENT_ID = 'enroll-client-123'
NORMAL_CLIENT_ID = 'admin-client-456'
MCP_CLIENT_ID = 'mcp-client-789'
ENROLL_PARAM = '/cabal/mfa_enroll_client_id'
MCP_PARAM = '/cabal/mcp_client_id'


class _FakeCognito:
    '''admin_get_user backed by a user dict set per test.'''

    def __init__(self):
        self.user = {}
        self.error = None

    def admin_get_user(self, **_kwargs):
        if self.error:
            raise self.error
        return self.user


class _FakeSsm:
    '''get_parameter returning each parameter's canned value, or raising,
    per test; `calls` counts reads by parameter name.'''

    def __init__(self):
        self.values = {}
        self.error = None
        self.calls = {}

    def get_parameter(self, **kwargs):
        name = kwargs['Name']
        self.calls[name] = self.calls.get(name, 0) + 1
        if self.error:
            raise self.error
        return {'Parameter': {'Value': self.values[name]}}


class _FakeDynamo:
    '''get_item backed by a settings item set per test.'''

    def __init__(self):
        self.item = None
        self.error = None
        self.requests = []

    def get_item(self, **kwargs):
        self.requests.append(kwargs)
        if self.error:
            raise self.error
        return {'Item': self.item} if self.item is not None else {}


FAKE_COGNITO = _FakeCognito()
FAKE_SSM = _FakeSsm()
FAKE_DYNAMO = _FakeDynamo()

_boto3 = types.ModuleType('boto3')
_boto3.client = lambda name: {
    'cognito-idp': FAKE_COGNITO,
    'ssm': FAKE_SSM,
    'dynamodb': FAKE_DYNAMO,
}[name]
sys.modules['boto3'] = _boto3

import function  # pylint: disable=wrong-import-position


def _reload(**env):
    '''Reload the module under a fresh environment (flags are read at
    import time) and reset the fakes.'''
    defaults = {
        'ENFORCE_ADMIN_MFA': 'true',
        'ENFORCE_USER_MFA': 'true',
        'EXEMPT_USERS': 'master,dmarc',
        'GRACE_HOURS': '48',
        'MFA_ENROLL_CLIENT_PARAM': ENROLL_PARAM,
        'MCP_CLIENT_PARAM': MCP_PARAM,
        'ENFORCE_AGENT_ACCESS_TOGGLE': None,
    }
    defaults.update(env)
    for key in list(defaults):
        if defaults[key] is None:
            os.environ.pop(key, None)
            del defaults[key]
    os.environ.update(defaults)
    FAKE_COGNITO.user = {}
    FAKE_COGNITO.error = None
    FAKE_SSM.values = {ENROLL_PARAM: ENROLL_CLIENT_ID, MCP_PARAM: MCP_CLIENT_ID}
    FAKE_SSM.error = None
    FAKE_SSM.calls = {}
    FAKE_DYNAMO.item = None
    FAKE_DYNAMO.error = None
    FAKE_DYNAMO.requests = []
    importlib.reload(function)


def _event(username='claude', client_id=NORMAL_CLIENT_ID, groups=None,
           trigger='TokenGeneration_Authentication'):
    return {
        'userPoolId': 'us-east-1_test',
        'userName': username,
        'triggerSource': trigger,
        'callerContext': {'clientId': client_id},
        'request': {'groupConfiguration': {'groupsToOverride': groups or []}},
    }


def _user(mfa=None, created_hours_ago=100):
    created = (datetime.datetime.now(datetime.timezone.utc)
               - datetime.timedelta(hours=created_hours_ago))
    return {'UserMFASettingList': mfa or [], 'UserCreateDate': created}


class RequireAdminMfaTests(unittest.TestCase):
    '''Gate decisions across client, enrollment, and flag combinations.'''

    def test_enforced_unenrolled_normal_client_blocks(self):
        _reload()
        FAKE_COGNITO.user = _user()
        with self.assertRaises(Exception) as ctx:
            function.handler(_event(), None)
        # Cognito appends its own period when it wraps the message;
        # a trailing one here would render as "..".
        self.assertFalse(str(ctx.exception).endswith('.'))
        self.assertIn('multi-factor', str(ctx.exception))

    def test_enforced_unenrolled_enroll_client_passes(self):
        _reload()
        FAKE_COGNITO.user = _user()
        event = _event(client_id=ENROLL_CLIENT_ID)
        self.assertIs(function.handler(event, None), event)

    def test_enroll_client_pass_covers_admin_gate_too(self):
        _reload()
        FAKE_COGNITO.user = _user()
        event = _event(client_id=ENROLL_CLIENT_ID, groups=['admin'])
        self.assertIs(function.handler(event, None), event)

    def test_enrolled_user_passes_regardless_of_client(self):
        _reload()
        FAKE_COGNITO.user = _user(mfa=['SOFTWARE_TOKEN_MFA'])
        for client in (NORMAL_CLIENT_ID, ENROLL_CLIENT_ID):
            event = _event(client_id=client)
            self.assertIs(function.handler(event, None), event)

    def test_ssm_failure_keeps_blocking_then_recovers(self):
        _reload()
        FAKE_COGNITO.user = _user()
        FAKE_SSM.error = RuntimeError('throttled')
        with self.assertRaises(Exception):
            function.handler(_event(client_id=ENROLL_CLIENT_ID), None)
        # The failure must not be cached: once SSM answers, the same
        # container passes the enrollment client.
        FAKE_SSM.error = None
        event = _event(client_id=ENROLL_CLIENT_ID)
        self.assertIs(function.handler(event, None), event)

    def test_enroll_id_cached_after_success(self):
        _reload()
        FAKE_COGNITO.user = _user()
        for _ in range(3):
            with self.assertRaises(Exception):
                function.handler(_event(), None)
        self.assertEqual(FAKE_SSM.calls.get(ENROLL_PARAM), 1)

    def test_param_unset_blocks_without_ssm_call(self):
        _reload(MFA_ENROLL_CLIENT_PARAM=None)
        FAKE_COGNITO.user = _user()
        with self.assertRaises(Exception):
            function.handler(_event(client_id=ENROLL_CLIENT_ID), None)
        self.assertEqual(FAKE_SSM.calls.get(ENROLL_PARAM, 0), 0)

    def test_audit_mode_still_passes_unenrolled(self):
        _reload(ENFORCE_USER_MFA='false')
        FAKE_COGNITO.user = _user()
        event = _event()
        self.assertIs(function.handler(event, None), event)

    def test_grace_window_passes_before_enroll_check(self):
        _reload()
        FAKE_COGNITO.user = _user(created_hours_ago=1)
        event = _event()
        self.assertIs(function.handler(event, None), event)
        self.assertEqual(FAKE_SSM.calls.get(ENROLL_PARAM, 0), 0)

    def test_exempt_user_passes_without_lookup(self):
        _reload()
        FAKE_COGNITO.error = AssertionError('must not be called')
        event = _event(username='master')
        self.assertIs(function.handler(event, None), event)

    def test_lookup_failure_fails_open(self):
        _reload()
        FAKE_COGNITO.error = RuntimeError('throttled')
        event = _event()
        self.assertIs(function.handler(event, None), event)


def _enabled(value=True):
    return {'user': {'S': 'claude'}, 'sk': {'S': 'settings'}, 'enabled': {'BOOL': value}}


class AgentAccessGateTests(unittest.TestCase):
    '''The claude.ai connector's sign-ins and refreshes need agent access on.'''

    def setUp(self):
        _reload()
        FAKE_COGNITO.user = _user(mfa=['SOFTWARE_TOKEN_MFA'])

    def mcp_event(self, **kwargs):
        return _event(client_id=MCP_CLIENT_ID, **kwargs)

    def test_switch_on_passes(self):
        FAKE_DYNAMO.item = _enabled()
        event = self.mcp_event()
        self.assertIs(function.handler(event, None), event)
        request = FAKE_DYNAMO.requests[0]
        self.assertEqual(request['TableName'], 'cabal-agent-access')
        self.assertEqual(request['Key'], {'user': {'S': 'claude'}, 'sk': {'S': 'settings'}})
        self.assertTrue(request['ConsistentRead'])

    def test_switch_off_refuses_with_the_setting_named(self):
        FAKE_DYNAMO.item = _enabled(False)
        with self.assertRaises(function.AgentAccessOff) as ctx:
            function.handler(self.mcp_event(), None)
        self.assertIn('Allow agents', str(ctx.exception))
        self.assertFalse(str(ctx.exception).endswith('.'))

    def test_no_settings_row_is_off(self):
        with self.assertRaises(function.AgentAccessOff):
            function.handler(self.mcp_event(), None)

    def test_only_a_json_true_is_on(self):
        FAKE_DYNAMO.item = {'enabled': {'S': 'true'}}
        with self.assertRaises(function.AgentAccessOff):
            function.handler(self.mcp_event(), None)

    def test_refresh_is_refused_too(self):
        with self.assertRaises(function.AgentAccessOff):
            function.handler(self.mcp_event(trigger='TokenGeneration_RefreshTokens'), None)

    def test_other_clients_are_not_checked(self):
        FAKE_DYNAMO.error = AssertionError('must not be called')
        for client in (NORMAL_CLIENT_ID, ENROLL_CLIENT_ID, ''):
            event = _event(client_id=client)
            self.assertIs(function.handler(event, None), event)

    def test_audit_mode_logs_and_passes(self):
        _reload(ENFORCE_AGENT_ACCESS_TOGGLE='false')
        FAKE_COGNITO.user = _user(mfa=['SOFTWARE_TOKEN_MFA'])
        event = self.mcp_event()
        self.assertIs(function.handler(event, None), event)

    def test_any_value_but_false_enforces(self):
        for value in ('true', '', '0', 'no'):
            _reload(ENFORCE_AGENT_ACCESS_TOGGLE=value)
            FAKE_COGNITO.user = _user(mfa=['SOFTWARE_TOKEN_MFA'])
            with self.assertRaises(function.AgentAccessOff, msg=value):
                function.handler(self.mcp_event(), None)

    def test_a_failed_read_fails_open(self):
        FAKE_DYNAMO.error = RuntimeError('throttled')
        event = self.mcp_event()
        self.assertIs(function.handler(event, None), event)

    def test_unreadable_client_id_skips_the_gate_and_retries(self):
        FAKE_SSM.error = RuntimeError('throttled')
        event = self.mcp_event()
        self.assertIs(function.handler(event, None), event)
        self.assertEqual(FAKE_DYNAMO.requests, [])
        FAKE_SSM.error = None
        with self.assertRaises(function.AgentAccessOff):
            function.handler(self.mcp_event(), None)

    def test_param_unset_skips_the_gate(self):
        _reload(MCP_CLIENT_PARAM=None)
        FAKE_COGNITO.user = _user(mfa=['SOFTWARE_TOKEN_MFA'])
        event = self.mcp_event()
        self.assertIs(function.handler(event, None), event)
        self.assertEqual(FAKE_DYNAMO.requests, [])

    def test_exempt_users_skip_the_gate(self):
        FAKE_DYNAMO.error = AssertionError('must not be called')
        event = self.mcp_event(username='master')
        self.assertIs(function.handler(event, None), event)

    def test_switch_on_still_needs_mfa(self):
        FAKE_DYNAMO.item = _enabled()
        FAKE_COGNITO.user = _user()
        with self.assertRaises(function.AdminMfaRequired):
            function.handler(self.mcp_event(), None)


if __name__ == '__main__':
    unittest.main()
