'''Cognito pre-token-generation trigger gating tokens on MFA enrollment.

Phase 1 of docs/0.10.x/identity-iam-hardening-plan.md, extended to all
human users (the plan's deferred "TOTP-required for non-admins" open
question, resolved 2026-07): every non-exempt user must have an MFA
factor before tokens are issued. Two independently-flagged gates:

- ENFORCE_ADMIN_MFA: admin-group members. No grace window - admins are
  hand-placed and expected to enroll immediately.
- ENFORCE_USER_MFA: everyone else, with a GRACE_HOURS window from
  account creation so a new signup can reach the Security page and
  enroll before the gate hardens behind them.

Each gate is audit-by-default (anything but "true" logs would_block and
issues tokens); enrollment requires a signed-in session, so an
enforced, un-enrolled user cannot sign in through the normal app
client. The self-service escape hatch is a dedicated enrollment app
client (user_pool module, `mfa_enroll`): sign-ins through it are
passed for users with NO factor - short-lived tokens whose only
intended use is AssociateSoftwareToken / VerifySoftwareToken /
SetUserMFAPreference from the web app's locked-out setup flow. Users
who already hold a factor never reach the pass (they return early
above it), and Cognito itself still demands their TOTP during the auth
flow, so the enrollment client cannot be used to sidestep an enrolled
second factor. The client's id is read from SSM (MFA_ENROLL_CLIENT_PARAM)
rather than the environment because the pool -> trigger -> client ->
pool reference chain would otherwise be a Terraform cycle.

EXEMPT_USERS names the service and machine accounts that authenticate
with a password and can never enroll (see require_admin_mfa.tf for the
per-account rationale). Exempt sign-ins are passed silently - master
authenticates on every outbound send and would otherwise flood the log.

Fails open on unexpected errors (e.g. an AdminGetUser throttle): a
broken trigger must degrade to "no gate", never to "nobody can use
their mailbox". The trigger also runs on refresh, so enforcement bounds
already-signed-in sessions too.

The agent access gate (PR 4 of docs/1.x/agent-access-settings-plan.md)
runs first, and only for the claude.ai connector's app client
(cabal_mcp_client, whose id is read from SSM at MCP_CLIENT_PARAM for the
same cycle reason as the enrollment client). It refuses tokens to a user
whose agent access switch in cabal-agent-access is off, so the connector
fails at sign-in with a message naming the setting rather than at its
first tool call. A user with no settings row has access off. On refresh
the same refusal pauses an already-connected connector; Cognito keeps the
refresh token, so switching access back on resumes it. ENFORCE_AGENT_
ACCESS_TOGGLE matches the /mcp authorizer: anything but "false" enforces,
and "false" logs would_block instead. A failed read of the switch, or of
the client id, fails open here like the MFA lookup; the /mcp authorizer
still refuses that user's requests, so failing open only moves where the
connector stops.
'''
import datetime
import json
import os
import boto3  # pylint: disable=import-error

enforce_admin = os.environ.get('ENFORCE_ADMIN_MFA', '').lower() == 'true'
enforce_user = os.environ.get('ENFORCE_USER_MFA', '').lower() == 'true'
admin_group = os.environ.get('ADMIN_GROUP', 'admin')
exempt_users = {
    name.strip()
    for name in os.environ.get('EXEMPT_USERS', '').split(',')
    if name.strip()
}
grace_hours = int(os.environ.get('GRACE_HOURS', '48'))
enroll_client_param = os.environ.get('MFA_ENROLL_CLIENT_PARAM', '')
enforce_agent_access = (
    os.environ.get('ENFORCE_AGENT_ACCESS_TOGGLE', '').strip().lower() != 'false'
)
mcp_client_param = os.environ.get('MCP_CLIENT_PARAM', '')
agent_access_table = os.environ.get('AGENT_ACCESS_TABLE', 'cabal-agent-access')

cognito = boto3.client('cognito-idp')
ssm = boto3.client('ssm')
dynamodb = boto3.client('dynamodb')

# Lazily resolved app client ids, by SSM parameter name. Only successful
# lookups are cached (for the container lifetime); a transient SSM
# failure is retried on the next invocation instead of pinning a gate's
# client check to "unknown".
_client_ids = {}


def _client_id_from(param):
    '''The app client id stored at `param`, or '' when unconfigured or the
    SSM read fails.'''
    if param in _client_ids:
        return _client_ids[param]
    if not param:
        return ''
    try:
        value = ssm.get_parameter(Name=param)['Parameter']['Value']
    except Exception:  # pylint: disable=broad-exception-caught
        return ''
    _client_ids[param] = value
    return value


def _enroll_client_id():
    '''Id of the enrollment app client, or '' when unconfigured or the
    SSM read fails (the sign-in then blocks exactly as before).'''
    return _client_id_from(enroll_client_param)


class AdminMfaRequired(Exception):
    '''Raised in enforce mode for a user with no MFA factor. Cognito
    fails token issuance and surfaces the message to the client.'''


class AgentAccessOff(Exception):
    '''Raised for a claude.ai connector sign-in or refresh by a user whose
    agent access is off. Cognito fails token issuance and surfaces the
    message to the client.'''


def _log(action, event, gate='', detail=''):
    '''One structured line per decision, greppable in CloudWatch.'''
    print(json.dumps({
        'component': 'require_admin_mfa',
        'action': action,
        'gate': gate,
        'user': event.get('userName', ''),
        'triggerSource': event.get('triggerSource', ''),
        'enforce': _GATE_ENFORCED.get(gate, enforce_user)(),
        'detail': detail,
    }))


_GATE_ENFORCED = {
    'admin': lambda: enforce_admin,
    'user': lambda: enforce_user,
    'agent': lambda: enforce_agent_access,
}


def _agent_access_gate(event):
    '''Refuses (enforce) or logs (audit) a claude.ai connector token for a
    user whose agent access is off. Returns quietly for any other client,
    and when the client id or the switch cannot be read.'''
    client_id = (event.get('callerContext') or {}).get('clientId', '')
    if not client_id or client_id != _client_id_from(mcp_client_param):
        return
    try:
        item = dynamodb.get_item(
            TableName=agent_access_table,
            Key={
                'user': {'S': event.get('userName', '')},
                'sk': {'S': 'settings'},
            },
            ConsistentRead=True,
        ).get('Item') or {}
    except Exception as err:  # pylint: disable=broad-exception-caught
        _log('lookup_failed_open', event, 'agent', str(err))
        return
    if (item.get('enabled') or {}).get('BOOL') is True:
        return
    if enforce_agent_access:
        _log('blocked', event, 'agent', 'agent access off')
        # No trailing period, as for AdminMfaRequired.
        raise AgentAccessOff(
            'Agent access is off for this account. Turn on Allow agents '
            'in Cabalmail under Settings, Agents, then connect again'
        )
    _log('would_block', event, 'agent', 'agent access off')


def _within_grace(user):
    '''True while the account is younger than GRACE_HOURS - long enough
    for a new signup to sign in and enroll before the gate applies.'''
    created = user.get('UserCreateDate')
    if created is None:
        return False
    age = datetime.datetime.now(datetime.timezone.utc) - created
    return age < datetime.timedelta(hours=grace_hours)


def handler(event, _context):
    '''Pre-token-generation trigger: exempt service accounts pass
    silently; a claude.ai connector token then needs the user's agent
    access on; everyone is then looked up and blocked (enforce) or
    logged (audit) when no MFA factor is configured.'''
    username = event.get('userName', '')
    if username in exempt_users:
        return event
    _agent_access_gate(event)
    request = event.get('request') or {}
    groups = (request.get('groupConfiguration') or {}).get('groupsToOverride') or []
    gate = 'admin' if admin_group in groups else 'user'
    try:
        user = cognito.admin_get_user(
            UserPoolId=event['userPoolId'],
            Username=username,
        )
        mfa_settings = user.get('UserMFASettingList') or []
    except Exception as err:  # pylint: disable=broad-exception-caught
        # Fail open: a lookup hiccup must not lock everyone out.
        _log('lookup_failed_open', event, gate, str(err))
        return event
    if mfa_settings:
        return event
    if gate == 'user' and _within_grace(user):
        _log('grace_pass', event, gate)
        return event
    enforced = enforce_admin if gate == 'admin' else enforce_user
    if enforced:
        # Self-service escape hatch: a factorless sign-in through the
        # dedicated enrollment client passes, so the web app's
        # locked-out setup flow can associate and verify a TOTP.
        # Enrolled users returned above and never reach this pass.
        client_id = (event.get('callerContext') or {}).get('clientId', '')
        if client_id and client_id == _enroll_client_id():
            _log('enroll_pass', event, gate)
            return event
        _log('blocked', event, gate)
        # No trailing period: Cognito appends its own when it wraps
        # this in "PreTokenGeneration failed with error ...".
        raise AdminMfaRequired(
            'This account requires multi-factor authentication. '
            'Sign in on the web app to set up an authenticator, '
            'then try again'
        )
    _log('would_block', event, gate)
    return event
