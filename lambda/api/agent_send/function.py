'''Sends one plain-text email for an agent, under the rules its owner put on
the agent's token.

Not a route. The mcp Lambda's send_message tool invokes it, and nothing else
may. It is a function of its own so that the one that reads mail and feeds,
and so handles text written by strangers, never holds the means to send: it
can only ask, and every rule is checked here, against the grant row, whatever
it asks.

The rules are the row's `send` map (agent_grants.validate_send), which only
the owner can set:

  * `from`: the one address mail goes out from. Checked again on every send
    to be an address the owner still has.
  * `to`: the only addresses it can go to, one per message. No Cc, no Bcc.
  * `daily_limit`: messages per UTC day.

The message is plain text with no attachments, and is marked Auto-Submitted
so that vacation replies and rules do not answer it.

Sending twice: the caller names each message with a `request_id`, and a repeat
of one that went out is answered without sending again for two days. When the
relay drops the connection part way, nobody can say whether it took the
message; the claim is then left to lapse, so a repeat is refused for a minute
and sends after that. Unlike /send, a claim or count that cannot be written
refuses the send, because the daily limit would mean nothing otherwise.

Event: {"user", "grant_id", "to", "subject", "text", "request_id",
"in_reply_to"?}. Result:
{"ok": true, "duplicate": bool, "remaining_today": N or null} or {"ok": false,
"error": "..."}, the error being fit to show the agent.
'''
import hashlib
import json
import re
import smtplib
import time
import uuid
from datetime import datetime, timezone
import boto3 # pylint: disable=import-error
from botocore.exceptions import ClientError # pylint: disable=import-error
from agent_grants import ( # pylint: disable=import-error
    grant_send,
    is_live,
    user_grants,
    validate_grant_id,
)
from compose import ( # pylint: disable=import-error
    compose_message,
    format_mailbox,
    sender_display_name,
    unauthorized_sender_response_or_none,
)
from helper import ( # pylint: disable=import-error
    CACHE_BUCKET,
    SMTP_HOST,
    get_mpw,
    upload_object,
)
import smtp_session # pylint: disable=import-error

MAX_SUBJECT_CHARS = 200
MAX_TEXT_CHARS = 50000
REQUEST_ID_RE = re.compile(r'^[A-Za-z0-9._:-]{1,128}\Z')
MESSAGE_ID_RE = re.compile(r'^<[!-;=?-~]{1,250}>\Z')
_HEADER_FORBIDDEN_RE = re.compile(r'[\x00-\x1f\x7f\x85\u2028\u2029]')
_TEXT_FORBIDDEN_RE = re.compile(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]')

# Claims and daily counts share the table /send keeps its own claims in.
STATE_TABLE = 'cabal-rate-limits'
CLAIM_SECONDS = 60          # longer than this function may run
REMEMBER_SECONDS = 2 * 86400
COUNT_SECONDS = 3 * 86400
SMTP_TIMEOUT_SECONDS = 15

APPEND_SENT_QUEUE = 'cabal-append-sent'
SENT_PENDING_PREFIX = 'sent-pending'

sqs = boto3.client('sqs')
_state_table = boto3.resource('dynamodb').Table(STATE_TABLE)


class Refused(Exception):
    '''A send that did not happen, with the reason to give the agent. `logged`
    replaces it in the log where the reason names an address.'''

    def __init__(self, reason, logged=None):
        super().__init__(reason)
        self.logged = logged or reason


class Uncertain(Exception):
    '''The relay went away after it may have taken the message.'''


def handler(event, _context):
    '''Checks the request against the grant's rules and sends it.'''
    outcome = 'sent'
    try:
        result = send_for_agent(event)
        if result['duplicate']:
            outcome = 'duplicate'
    except Refused as err:
        outcome = f'refused: {err.logged}'
        result = {'ok': False, 'error': str(err)}
    # Who and how it went; never the recipient, the subject or the text.
    print(json.dumps({'event': 'agent_send', 'user': event.get('user'),
                      'grant_id': event.get('grant_id'), 'outcome': outcome}))
    return result


def send_for_agent(event):
    '''Sends the message, or raises Refused.'''
    rules = send_rules(event.get('user'), event.get('grant_id'))
    message = checked_message(event, rules)
    claim = claim_key(event['grant_id'], message['request_id'])
    digest = message_digest(rules['from'], message)
    if not take_claim(claim, digest):
        return answer_repeat(claim, digest)
    count = count_key(event['grant_id'])
    try:
        used = take_from_allowance(count, rules['daily_limit'])
    except Refused:
        release(claim)
        raise
    msg = build_message(event['user'], event['grant_id'], rules['from'], message)
    try:
        submit(msg, rules['from'], message['to'])
    except Uncertain as err:
        # Claim and count stand: it may have gone.
        raise Refused(
            'The mail server went away part way, so the message may or may not have '
            'been sent. To try again, wait a minute and repeat the call with the '
            'same request_id.') from err
    except Exception as err:
        print(f'[agent_send] not sent: {type(err).__name__}: {err}')
        release(claim)
        give_back(count)
        raise Refused('The mail server did not accept the message, so it was not sent. '
                      'Try again later with the same request_id.') from err
    confirm(claim)
    queue_sent_copy(msg, event['user'])
    return {'ok': True, 'duplicate': False,
            'remaining_today': max(rules['daily_limit'] - used, 0)}


# --- The rules ---------------------------------------------------------------

def send_rules(user, grant_id):
    '''The `send` rules of a live grant of `user`'s, read from its row.'''
    try:
        validate_grant_id(grant_id)
    except ValueError as err:
        raise Refused('This agent cannot send mail.') from err
    row = next((item for item in user_grants(user or '')
                if item.get('grant_id') == grant_id), None) if user else None
    rules = grant_send(row) if is_live(row) else None
    if rules is None:
        raise Refused('This agent cannot send mail.')
    if unauthorized_sender_response_or_none(user, rules['from']):
        raise Refused('The address this agent sends from no longer belongs to its owner. '
                      'The owner has to fix the agent\'s sending settings.')
    return rules


def checked_message(event, rules):
    '''The validated parts of the message. `to` comes back as the owner wrote
    it, never as the agent did.'''
    wanted = event.get('to')
    to_addr = next((addr for addr in rules['to'] if isinstance(wanted, str)
                    and addr.casefold() == wanted.strip().casefold()), None)
    if to_addr is None:
        raise Refused('This agent can only write to: ' + ', '.join(rules['to']) + '.',
                      logged='recipient not on the list')
    subject, text, request_id = (event.get(key) for key in ('subject', 'text', 'request_id'))
    if not isinstance(subject, str) or not subject.strip():
        raise Refused('subject is required.')
    if len(subject) > MAX_SUBJECT_CHARS or _HEADER_FORBIDDEN_RE.search(subject):
        raise Refused(f'subject must be one line of at most {MAX_SUBJECT_CHARS} characters.')
    if not isinstance(text, str) or not text.strip():
        raise Refused('text is required.')
    if len(text) > MAX_TEXT_CHARS or _TEXT_FORBIDDEN_RE.search(text):
        raise Refused(f'text must be plain text of at most {MAX_TEXT_CHARS} characters.')
    if not isinstance(request_id, str) or not REQUEST_ID_RE.match(request_id):
        raise Refused('request_id is required: 1 to 128 letters, digits, and . _ : -')
    answers = event.get('in_reply_to')
    if answers is not None and (not isinstance(answers, str) or not MESSAGE_ID_RE.match(answers)):
        raise Refused('in_reply_to must be a message_id, like <abc@example.net>.')
    return {'to': to_addr, 'subject': subject.strip(), 'text': text,
            'request_id': request_id, 'in_reply_to': answers}


def build_message(user, grant_id, sender, message):
    '''The outbound message. Its Message-Id comes from the request_id, so a
    repeat that does go out twice is the same message to a mail client.'''
    local = hashlib.sha256(f'{grant_id}\n{message["request_id"]}'.encode()).hexdigest()[:40]
    answers = [message['in_reply_to']] if message['in_reply_to'] else []
    msg = compose_message(
        message['subject'], format_mailbox(sender_display_name(user), sender),
        {'to': message['to'], 'cc': '', 'bcc': '',
         'message_id': [f'<agent.{local}@{sender.rpartition("@")[2]}>'],
         'in_reply_to': answers, 'references': answers},
        message['text'], '')
    # RFC 3834: automatic mail, not to be answered automatically.
    msg['Auto-Submitted'] = 'auto-generated'
    return msg


# --- Once only, and so many a day --------------------------------------------

def claim_key(grant_id, request_id):
    '''The row that stands for one request_id of one grant.'''
    return f'agentsend#{grant_id}#{hashlib.sha256(request_id.encode()).hexdigest()}'


def count_key(grant_id):
    '''The row that counts a grant's messages today (UTC).'''
    day = datetime.fromtimestamp(time.time(), timezone.utc).date().isoformat()
    return f'agentsendcount#{grant_id}#{day}'


def message_digest(sender, message):
    '''Tells a repeat from a different message under a used request_id.'''
    parts = [sender, message['to'], message['subject'], message['text'],
             message['in_reply_to']]
    return hashlib.sha256(json.dumps(parts).encode()).hexdigest()


def is_condition_failure(err):
    '''True when a conditional write was refused by its condition.'''
    return err.response['Error']['Code'] == 'ConditionalCheckFailedException'


def take_claim(key, digest):
    '''Claims a request_id. False when it is already sent or being sent. Times
    are compared here because DynamoDB removes expired rows late.'''
    now = int(time.time())
    try:
        _state_table.put_item(
            Item={'pk': key, 'digest': digest, 'sent': False,
                  'claimed_until': now + CLAIM_SECONDS,
                  'expires_at': now + REMEMBER_SECONDS},
            ConditionExpression=('attribute_not_exists(pk) OR #e < :now '
                                 'OR (#s = :false AND #c < :now)'),
            ExpressionAttributeNames={'#e': 'expires_at', '#s': 'sent', '#c': 'claimed_until'},
            ExpressionAttributeValues={':now': now, ':false': False})
        return True
    except ClientError as err:
        if is_condition_failure(err):
            return False
        print(f'[agent_send] claim failed: {err}')
        raise Refused('The message was not sent: its sending record could not be '
                      'written. Try again shortly.') from err


def answer_repeat(key, digest):
    '''The answer to a request_id that is already claimed.'''
    try:
        row = _state_table.get_item(Key={'pk': key}, ConsistentRead=True).get('Item') or {}
    except ClientError as err:
        print(f'[agent_send] claim read failed: {err}')
        row = {}
    if row and row.get('digest') != digest:
        raise Refused('This request_id was already used for a different message. '
                      'Use a new one for a new message.')
    if row.get('sent') is True:
        return {'ok': True, 'duplicate': True, 'remaining_today': None}
    raise Refused('An earlier call with this request_id is still being sent. '
                  'Wait a minute, then repeat the call with the same request_id.')


def take_from_allowance(key, limit):
    '''Counts one message against today's limit and returns the new count.'''
    try:
        result = _state_table.update_item(
            Key={'pk': key},
            UpdateExpression='SET #e = :expires ADD #n :one',
            ConditionExpression='attribute_not_exists(#n) OR #n < :limit',
            ExpressionAttributeNames={'#e': 'expires_at', '#n': 'messages'},
            ExpressionAttributeValues={':expires': int(time.time()) + COUNT_SECONDS,
                                       ':one': 1, ':limit': limit},
            ReturnValues='UPDATED_NEW')
        return int(result['Attributes']['messages'])
    except ClientError as err:
        if is_condition_failure(err):
            raise Refused(f'This agent has sent its {limit} messages for today (UTC). '
                          'The message was not sent.') from err
        print(f'[agent_send] count failed: {err}')
        raise Refused('The message was not sent: today\'s count could not be '
                      'updated. Try again shortly.') from err


def give_back(key):
    '''Uncounts a message that did not go. Best effort: failing costs the
    agent one message of today's allowance.'''
    try:
        _state_table.update_item(
            Key={'pk': key}, UpdateExpression='ADD #n :back',
            ExpressionAttributeNames={'#n': 'messages'},
            ExpressionAttributeValues={':back': -1})
    except ClientError as err:
        print(f'[agent_send] WARN could not uncount: {err}')


def release(key):
    '''Drops the claim of a message that did not go, so it can be retried.
    Best effort: the claim lapses by itself in a minute.'''
    try:
        _state_table.delete_item(Key={'pk': key})
    except ClientError as err:
        print(f'[agent_send] WARN could not release the claim: {err}')


def confirm(key):
    '''Records that the message went. Tried twice, because without it a
    repeat after the claim lapses would send again.'''
    for _ in range(2):
        try:
            _state_table.update_item(
                Key={'pk': key}, UpdateExpression='SET #s = :true',
                ExpressionAttributeNames={'#s': 'sent'},
                ExpressionAttributeValues={':true': True})
            return
        except ClientError as err:
            print(f'[agent_send] WARN could not confirm the claim: {err}')


# --- Delivery ----------------------------------------------------------------

def submit(msg, sender, to_addr):
    '''Hands the message to smtp-out. Raises Uncertain when the connection
    fails once the message is under way, anything else when it was not sent.'''
    client = smtp_session.dial_smtp(SMTP_HOST)
    try:
        client.sock.settimeout(SMTP_TIMEOUT_SECONDS)
        client.login('master', get_mpw())
        try:
            client.send_message(msg, from_addr=sender, to_addrs=[to_addr])
        except (smtplib.SMTPResponseException, smtplib.SMTPRecipientsRefused,
                smtplib.SMTPNotSupportedError):
            raise
        except OSError as err:
            # SMTPServerDisconnected, a timeout, a reset.
            raise Uncertain(str(err)) from err
    finally:
        try:
            client.quit()
        except OSError:
            pass


def queue_sent_copy(msg, user):
    '''Stages the Sent copy for append_sent, as /send does. Best effort: the
    message has gone, and failing here loses only the copy.'''
    key = f'{SENT_PENDING_PREFIX}/{user}/{uuid.uuid4()}'
    try:
        upload_object(CACHE_BUCKET, key, 'message/rfc822', msg.as_string().encode())
        sqs.send_message(
            QueueUrl=sqs.get_queue_url(QueueName=APPEND_SENT_QUEUE)['QueueUrl'],
            MessageBody=json.dumps({'bucket': CACHE_BUCKET, 'key': key, 'user': user,
                                    'message_id': msg['Message-Id']}))
    except Exception as err:  # pylint: disable=broad-exception-caught
        print(f'[agent_send] WARN failed to queue the Sent copy: {err}')
