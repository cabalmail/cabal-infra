'''Switches the caller's agent access on or off.

docs/1.x/agent-access-settings-plan.md. Off pauses every agent, minted or
signed in over OAuth, without removing any: switching back on restores them
as they were. The /mcp authorizer reads the switch on every request, so the
change applies to the next one (unless ENFORCE_AGENT_ACCESS_TOGGLE on
authorize_agent is "false", audit mode, where it only logs).

Body: {"enabled": true | false}. Response: {"enabled": bool}.
'''
import time
from agent_access import SETTINGS_SK, access_table, validate_enabled # pylint: disable=import-error
from agent_grants import caller, json_object_body, response # pylint: disable=import-error


def handler(event, _context):
    '''Writes the caller's settings row.'''
    user = caller(event)
    body, error = json_object_body(event)
    if error:
        return error
    try:
        enabled = validate_enabled(body.get('enabled'))
    except ValueError as err:
        return response(400, {'status': f'Invalid input: {err}'})
    access_table().put_item(Item={
        'user': user,
        'sk': SETTINGS_SK,
        'enabled': enabled,
        'updated_at': int(time.time()),
    })
    print(f'[set_agent_access] user={user} enabled={enabled}')
    return response(200, {'enabled': enabled})
