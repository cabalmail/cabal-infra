'''Unit tests for sending by agents: the `send` rules on a grant
(agent_grants.py and the mint and update endpoints), the agent_send Lambda
that enforces them, and the MCP send_message tool that asks it to.

No pytest harness in this repo; run under the stdlib:

    python3 lambda/api/_shared/tests/test_agent_send.py

Nothing is sent: the SMTP connection, the tables, S3 and SQS are fakes.'''
import base64
import importlib.util
import io
import json
import os
import smtplib
import sys
import types
import unittest
import zlib

_TESTS_DIR = os.path.dirname(os.path.abspath(__file__))
_API_DIR = os.path.dirname(os.path.dirname(_TESTS_DIR))
sys.path.insert(0, os.path.dirname(_TESTS_DIR))
sys.path.insert(0, _TESTS_DIR)

if 'imap_session' not in sys.modules:
    _imap_session = types.ModuleType('imap_session')
    _imap_session.open_imap_client = lambda *_a, **_kw: None
    sys.modules['imap_session'] = _imap_session
if 'imapclient.exceptions' not in sys.modules:
    _exceptions = types.ModuleType('imapclient.exceptions')
    _exceptions.IMAPClientError = type('IMAPClientError', (Exception,), {})
    _imapclient = types.ModuleType('imapclient')
    _imapclient.exceptions = _exceptions
    sys.modules['imapclient'] = _imapclient
    sys.modules['imapclient.exceptions'] = _exceptions

import mcp_loader  # noqa: E402  pylint: disable=wrong-import-position

mcp, _fakes, _ = mcp_loader.load_mcp()
send_tool = mcp.send_tool


def _load(name):
    '''A handler loaded under the RSS suites' boto3 fakes, which are taken out
    of sys.modules again afterwards (see mcp_loader).'''
    names = ('boto3', 'boto3.dynamodb', 'boto3.dynamodb.conditions', 'botocore',
             'botocore.exceptions', 'rss_api_fakes', 'compose', 'helper', 'agent_grants',
             'agent_access', 'smtp_session')
    saved = {key: sys.modules.pop(key, None) for key in names}
    try:
        importlib.import_module('rss_api_fakes')
        sys.modules['boto3'].client = lambda kind, **_kw: types.SimpleNamespace(
            get_parameter=lambda **_k: {'Parameter': {'Value': 'fake'}},
            exceptions=types.SimpleNamespace(ParameterNotFound=KeyError), kind=kind)
        tables = sys.modules['boto3'].resource
        sys.modules['boto3'].resource = lambda _n, **_kw: types.SimpleNamespace(
            Table=lambda _t: types.SimpleNamespace())
        try:
            spec = importlib.util.spec_from_file_location(
                f'{name}_for_send_tests', os.path.join(_API_DIR, name, 'function.py'))
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
            return module, sys.modules['agent_grants']
        finally:
            sys.modules['boto3'].resource = tables
    finally:
        for key, module in saved.items():
            if module is None:
                sys.modules.pop(key, None)
            else:
                sys.modules[key] = module


agent_send, grants = _load('agent_send')
new_agent_grant, mint_grants = _load('new_agent_grant')
update_agent, update_grants = _load('update_agent')

NOW = 1_800_000_000
GRANT_ID = '0123456789abcdef'
SENDER = 'alerts@agent.example.net'
FRIEND = 'friend@example.org'
OTHER = 'other@example.org'
RULES = {'from': SENDER, 'to': [FRIEND, OTHER], 'daily_limit': 3}


def chunk(kind, body=b''):
    '''One PNG chunk.'''
    return (len(body).to_bytes(4, 'big') + kind + body
            + zlib.crc32(kind + body).to_bytes(4, 'big'))


def png(width=2, height=1, extra=b''):
    '''A grayscale PNG, with `extra` bytes of text in it.'''
    header = width.to_bytes(4, 'big') + height.to_bytes(4, 'big') + bytes((8, 0, 0, 0, 0))
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'tEXt', b'k\0' + extra)
            + chunk(b'IDAT', zlib.compress(b'\0\x10\x20')) + chunk(b'IEND'))


def picture(data=None, alt='A chart'):
    '''One entry of `images`.'''
    return {'png': base64.b64encode(png() if data is None else data).decode(), 'alt': alt}


class FakeClientError(Exception):
    '''Stand-in for botocore's ClientError.'''
    def __init__(self, code):
        super().__init__(code)
        self.response = {'Error': {'Code': code, 'Message': code}}


class FakeState:
    '''In-memory cabal-rate-limits, with the three conditional writes
    agent_send makes. Their expressions are matched exactly, so changing one
    means changing what it does here too.'''
    CLAIM = 'attribute_not_exists(pk) OR #e < :now OR (#s = :false AND #c < :now)'
    COUNT = 'attribute_not_exists(#n) OR #n < :limit'

    def __init__(self):
        self.rows = {}
        self.fail = set()

    def _maybe_fail(self, operation):
        if operation in self.fail:
            raise FakeClientError('ProvisionedThroughputExceededException')

    def put_item(self, Item, ConditionExpression, **kwargs):  # pylint: disable=invalid-name
        self._maybe_fail('put')
        assert ConditionExpression == self.CLAIM
        now = kwargs['ExpressionAttributeValues'][':now']
        row = self.rows.get(Item['pk'])
        if row and row['expires_at'] >= now and (row['sent'] or row['claimed_until'] >= now):
            raise FakeClientError('ConditionalCheckFailedException')
        self.rows[Item['pk']] = dict(Item)

    def get_item(self, Key, ConsistentRead):  # pylint: disable=invalid-name
        assert ConsistentRead
        row = self.rows.get(Key['pk'])
        return {'Item': dict(row)} if row else {}

    def delete_item(self, Key):  # pylint: disable=invalid-name
        self.rows.pop(Key['pk'], None)

    def update_item(self, Key, UpdateExpression, **kwargs):  # pylint: disable=invalid-name
        values = kwargs['ExpressionAttributeValues']
        if UpdateExpression == 'SET #s = :true':
            self._maybe_fail('confirm')
            self.rows[Key['pk']]['sent'] = True
            return {}
        row = self.rows.setdefault(Key['pk'], {'messages': 0})
        if UpdateExpression == 'ADD #n :back':
            row['messages'] += values[':back']
            return {}
        self._maybe_fail('count')
        assert UpdateExpression == 'SET #e = :expires ADD #n :one'
        assert kwargs['ConditionExpression'] == self.COUNT
        if row['messages'] >= values[':limit']:
            raise FakeClientError('ConditionalCheckFailedException')
        row['messages'] += 1
        return {'Attributes': {'messages': row['messages']}}

    def counted(self):
        '''Messages counted, over every day.'''
        return sum(row.get('messages', 0) for row in self.rows.values())


class FakeSmtp:
    '''One submission connection.'''
    def __init__(self, sent, error=None):
        self.sent = sent
        self.error = error
        self.sock = types.SimpleNamespace(settimeout=lambda _s: None)

    def login(self, *_args):
        '''Accepts any login.'''

    def send_message(self, msg, from_addr, to_addrs):
        '''Records the message, or fails.'''
        if self.error is not None:
            raise self.error
        self.sent.append((msg, from_addr, to_addrs))

    def quit(self):
        '''Nothing to close.'''


class AgentSendTests(unittest.TestCase):
    def setUp(self):
        self.now = NOW
        self.state = FakeState()
        self.sent = []
        self.smtp_error = None
        self.dial_error = None
        self.owns = True
        self.row = {'user': 'alice', 'grant_id': GRANT_ID, 'access': 'none',
                    'expires_at': NOW * 2, 'send': dict(RULES)}
        self.queued = []
        self.lines = []
        clock = types.SimpleNamespace(time=lambda: self.now)
        self.patch(agent_send, 'time', clock)
        self.patch(grants, 'time', clock)
        self.patch(agent_send, '_state_table', self.state)
        self.patch(agent_send, 'ClientError', FakeClientError)
        self.patch(agent_send, 'user_grants',
                   lambda user: [dict(self.row)] if user == 'alice' else [])
        self.patch(agent_send, 'unauthorized_sender_response_or_none',
                   lambda _user, _addr: None if self.owns else {'statusCode': 500})
        self.patch(agent_send, 'sender_display_name', lambda _user: 'Helper')
        self.patch(agent_send, 'smtp_session', types.SimpleNamespace(dial_smtp=self.dial))
        self.patch(agent_send, 'upload_object', lambda *args: self.queued.append(args))
        self.patch(agent_send, 'sqs', types.SimpleNamespace(
            get_queue_url=lambda **_kw: {'QueueUrl': 'q'},
            send_message=lambda **kw: self.queued.append(kw)))
        agent_send.print = self.lines.append
        self.addCleanup(delattr, agent_send, 'print')

    def patch(self, module, name, value):
        '''Replaces a module attribute for this test.'''
        self.addCleanup(setattr, module, name, getattr(module, name))
        setattr(module, name, value)

    def dial(self, _host):
        '''The fake relay.'''
        if self.dial_error is not None:
            raise self.dial_error
        return FakeSmtp(self.sent, self.smtp_error)

    def send(self, **changes):
        '''Runs the handler on a good request with `changes`.'''
        event = {'user': 'alice', 'grant_id': GRANT_ID, 'to': FRIEND, 'subject': 'Hello',
                 'text': 'First line\nSecond line', 'request_id': 'r1'}
        event.update(changes)
        return agent_send.handler(event, None)

    def refused(self, reason, /, **changes):
        '''Asserts a request is refused, saying `reason`, and nothing is sent.'''
        before = len(self.sent)
        result = self.send(**changes)
        self.assertIs(result['ok'], False, changes)
        self.assertIn(reason, result['error'])
        self.assertEqual(len(self.sent), before)

    def test_sends_one_plain_message(self):
        result = self.send()
        self.assertEqual(result, {'ok': True, 'duplicate': False, 'remaining_today': 2})
        (msg, sender, recipients), = self.sent
        self.assertEqual((sender, recipients), (SENDER, [FRIEND]))
        self.assertEqual(msg['From'], f'Helper <{SENDER}>')
        self.assertEqual(msg['To'], FRIEND)
        self.assertIsNone(msg['Cc'])
        self.assertIsNone(msg['Bcc'])
        self.assertEqual(msg['Auto-Submitted'], 'auto-generated')
        self.assertEqual(msg.get_content_type(), 'text/plain')
        self.assertEqual(msg.get_content(), 'First line\nSecond line\n')
        self.assertEqual(len(self.queued), 2)

    def test_pictures_are_embedded(self):
        other = png(extra=b'other')
        text = 'Up <b>2%</b> & "more"\n  indented <img src="https://example.com/x.png">'
        result = self.send(text=text, images=[picture(alt='Up "2%" <i>'), picture(other)])
        self.assertTrue(result['ok'], result)
        msg = self.sent[0][0]
        self.assertEqual(msg['Auto-Submitted'], 'auto-generated')
        self.assertEqual(msg.get_content_type(), 'multipart/alternative')
        plain, related = msg.iter_parts()
        self.assertEqual(plain.get_content(),
                         f'{text}\n\n[Picture: Up "2%" <i>]\n[Picture: A chart]\n')
        self.assertEqual(related.get_content_type(), 'multipart/related')
        page, first, second = related.iter_parts()
        markup = page.get_content()
        self.assertIn('Up &lt;b&gt;2%&lt;/b&gt; &amp; &quot;more&quot;<br>  indented &lt;img',
                      markup)
        self.assertIn('alt="Up &quot;2%&quot; &lt;i&gt;"', markup)
        self.assertEqual(markup.count('<img'), 2)
        for part, data in ((first, png()), (second, other)):
            self.assertEqual(part.get_content_type(), 'image/png')
            self.assertEqual(part.get_content_disposition(), 'inline')
            self.assertEqual(part.get_content(), data)
            self.assertIn(f'src="cid:{part["Content-ID"].strip("<>")}"', markup)

    def test_no_pictures_is_plain_text(self):
        for number, images in enumerate((None, [])):
            self.assertTrue(self.send(images=images, request_id=f'r{number}')['ok'])
            self.assertEqual(self.sent[-1][0].get_content_type(), 'text/plain')

    def test_pictures_are_checked(self):
        whole = png()
        for bad in ('x', {}, [picture()] * 5):
            self.refused('images must be', images=bad)
        for bad in ('x', {'png': picture()['png']}, {'alt': 'x'},
                    dict(picture(), url='https://example.com/x.png')):
            self.refused('must have png and alt', images=[bad])
        for alt in (None, '', ' ', 'a\nb', 'x' * 201):
            self.refused('The alt of picture 2', images=[picture(), picture(alt=alt)])
        self.refused('larger than 300 KB', images=[picture(png(extra=b'x' * 300 * 1024))])
        header_only = whole[:whole.index(b'tEXt') - 4]
        for data in (b'', b'GIF89a', b'<svg/>', whole[:8], whole[:-1], whole + b'x',
                     whole + whole, whole.replace(b'IDAT', b'IDAX'), header_only,
                     header_only + chunk(b'IEND'), whole[:8] + whole[33:],
                     png(width=4097), png(height=0)):
            self.refused('not a base64-encoded PNG', images=[picture(data)])
        encoded = picture()['png']
        for value in (None, 5, 'data:image/png;base64,' + encoded, encoded + '\n', 'é'):
            self.refused('not a base64-encoded PNG', images=[{'png': value, 'alt': 'x'}])
        self.assertEqual(self.state.rows, {})

    def test_the_largest_pictures_fit_one_invocation(self):
        room = agent_send.MAX_IMAGE_BYTES - len(png())
        images = [picture(png(extra=b'x' * room))] * agent_send.MAX_IMAGES
        self.assertTrue(self.send(images=images)['ok'])
        self.assertLess(len(json.dumps(images)), 2_000_000)

    def test_a_request_id_names_the_pictures_too(self):
        self.send(images=[picture()])
        self.assertIs(self.send(images=[picture()])['duplicate'], True)
        self.refused('already used')
        self.refused('already used', images=[picture(alt='Another')])
        self.refused('already used', images=[picture(png(extra=b'y'))])

    def test_only_listed_recipients(self):
        self.refused('can only write to', to='stranger@example.com')
        for to_addr in (None, '', [FRIEND], f'{FRIEND}, stranger@example.com',
                        f'{FRIEND}\nBcc: stranger@example.com', f'<{FRIEND}>'):
            self.refused('can only write to', to=to_addr)
        self.assertTrue(self.send(to=' FRIEND@Example.org ')['ok'])
        self.assertEqual(self.sent[0][2], [FRIEND])

    def test_the_rules_come_from_the_row_not_the_request(self):
        self.assertTrue(self.send(send={'to': ['x@example.com']}, sender='x@example.com',
                                  daily_limit=99, send_from='x@example.com')['ok'])
        self.assertEqual(self.sent[0][1], SENDER)

    def test_only_a_live_grant_with_rules_of_that_user(self):
        self.refused('cannot send', user='bob')
        self.refused('cannot send', user=None)
        self.refused('cannot send', grant_id='fedcba9876543210')
        self.refused('cannot send', grant_id='oauth-abc')
        for changes in ({'send': None}, {'send': {'from': SENDER}}, {'revoked_at': NOW},
                        {'expires_at': NOW - 1}):
            saved = dict(self.row)
            self.row.update(changes)
            self.refused('cannot send')
            self.row = saved

    def test_the_sender_must_still_be_the_owners(self):
        self.owns = False
        self.refused('no longer belongs')

    def test_content_is_checked(self):
        for subject in (None, '', '  ', 'a\nBcc: x@example.com', 'a\rb', 'a\u2028b', 'x' * 201):
            self.refused('subject', subject=subject)
        for text in (None, '', ' \n', 'a\x00b', 'x' * 50001, ['x']):
            self.refused('text', text=text)
        for request_id in (None, '', 'a b', 'r1\n', 'x' * 129, 7):
            self.refused('request_id', request_id=request_id)
        self.assertEqual(self.state.rows, {})

    def test_a_repeat_is_not_sent_again(self):
        self.send()
        self.now += 3600
        self.assertEqual(self.send(), {'ok': True, 'duplicate': True, 'remaining_today': None})
        self.assertEqual(len(self.sent), 1)
        self.assertEqual(self.state.counted(), 1)

    def test_a_request_id_names_one_message(self):
        self.send()
        self.refused('already used', text='Something else')
        self.refused('already used', to=OTHER)

    def test_it_can_answer_in_a_thread(self):
        self.send(in_reply_to='<q1@example.org>')
        self.assertEqual(self.sent[0][0]['In-Reply-To'], '<q1@example.org>')
        self.assertEqual(self.sent[0][0]['References'], '<q1@example.org>')
        for bad in ('q1@example.org', '<a>\nBcc: x@example.com', '<a b>', '', 5):
            self.refused('in_reply_to', in_reply_to=bad, request_id='r2')

    def test_daily_limit(self):
        for number in range(3):
            self.assertTrue(self.send(request_id=f'r{number}')['ok'])
        self.refused('3 messages for today', request_id='r9')
        self.now += 86400
        self.assertTrue(self.send(request_id='r9')['ok'])

    def test_a_refusal_by_the_relay_costs_nothing_and_can_be_retried(self):
        self.smtp_error = smtplib.SMTPRecipientsRefused({FRIEND: (550, b'no')})
        self.refused('was not sent')
        self.smtp_error = None
        self.dial_error = OSError('refused')
        self.refused('was not sent')
        self.dial_error = None
        self.assertEqual(self.state.counted(), 0)
        self.assertEqual(self.send()['remaining_today'], 2)

    def test_a_lost_connection_is_reported_as_unknown(self):
        self.smtp_error = smtplib.SMTPServerDisconnected('gone')
        self.refused('may or may not')
        self.assertEqual(self.state.counted(), 1)
        self.smtp_error = None
        self.refused('still being sent')
        self.now += agent_send.CLAIM_SECONDS + 1
        self.assertTrue(self.send()['ok'])

    def test_nothing_is_sent_when_the_records_cannot_be_written(self):
        for operation in ('put', 'count'):
            self.state.fail = {operation}
            self.refused('was not sent')
        self.state.fail = set()
        self.assertTrue(self.send()['ok'])

    def test_a_failed_sent_copy_does_not_fail_the_send(self):
        self.patch(agent_send, 'upload_object', self.dial_raises)
        self.assertTrue(self.send()['ok'])

    def dial_raises(self, *_args):
        '''An S3 outage.'''
        raise OSError('s3')

    def test_the_log_has_no_message_content_or_recipient(self):
        self.send(subject='Private subject', text='Private text')
        self.refused('can only write to', to='stranger@example.com')
        logged = '\n'.join(self.lines)
        self.assertIn(GRANT_ID, logged)
        for secret in ('Private', 'stranger', FRIEND):
            self.assertNotIn(secret, logged)


class RuleTests(unittest.TestCase):
    def test_defaults_and_normal_form(self):
        self.assertIsNone(grants.validate_send(None))
        self.assertIsNone(grants.validate_send(False))
        self.assertEqual(
            grants.validate_send({'from': SENDER, 'to': [OTHER, FRIEND, FRIEND.upper()]}),
            {'from': SENDER, 'to': sorted([FRIEND.upper(), OTHER]), 'daily_limit': 20})

    def test_bad_rules(self):
        good = {'from': SENDER, 'to': [FRIEND]}
        for bad in (True, 'x', [], {}, {'from': SENDER}, {'to': [FRIEND]},
                    dict(good, to=[]), dict(good, to=FRIEND), dict(good, bcc=[OTHER]),
                    dict(good, to=[f'a{n}@example.org' for n in range(11)]),
                    dict(good, daily_limit=0), dict(good, daily_limit=101),
                    dict(good, daily_limit=True), dict(good, daily_limit='5')):
            with self.assertRaises(ValueError, msg=repr(bad)):
                grants.validate_send(bad)

    def test_addresses(self):
        for bad in ('friend@\u200bexample.org', 'friend@example\u200b.org', 'a,b@example.org',
                    'Friend <friend@example.org>', 'friend@example', 'friend', '',
                    'friend@example.org\n', 'friend@-example.org', 'a' * 65 + '@example.org'):
            with self.assertRaises(ValueError, msg=repr(bad)):
                grants.validate_address(bad, 'send.to')

    def test_scope_and_capabilities(self):
        send = dict(RULES)
        grants.validate_scope('none', False, None, send)
        with self.assertRaises(ValueError):
            grants.validate_scope('none', False, None, None)
        self.assertEqual(grants.grant_capabilities({'access': 'none', 'send': send}), ('send',))
        self.assertEqual(grants.grant_capabilities({'access': 'none', 'send': None}), ())


class EndpointTests(unittest.TestCase):
    '''Setting the rules: only the owner, and only with an own address.'''

    def setUp(self):
        self.saved = {}
        self.updates = []
        rows = self.saved
        grants_table = types.SimpleNamespace(
            put_item=lambda Item, **_kw: rows.update({Item['grant_id']: Item}),
            update_item=lambda **kw: self.updates.append(kw),
            query=lambda **_kw: {'Items': [dict(row) for row in rows.values()]})
        addresses = types.SimpleNamespace(get_item=lambda Key: {
            'Item': {'user': 'bob/alice'}} if Key['address'] == SENDER else {})
        for module in (mint_grants, update_grants):
            module._TABLE_CACHE.update(  # pylint: disable=protected-access
                {'table': grants_table, 'addresses': addresses})
            self.addCleanup(module._TABLE_CACHE.clear)  # pylint: disable=protected-access
        for module in (new_agent_grant, update_agent):
            module.print = lambda *_args: None
            self.addCleanup(delattr, module, 'print')

    @staticmethod
    def call(module, body):
        '''Calls an endpoint as alice.'''
        response = module.handler({
            'body': json.dumps(body),
            'requestContext': {'authorizer': {'claims': {'cognito:username': 'alice'}}},
        }, None)
        return response['statusCode'], json.loads(response['body'])

    def test_mint_and_change(self):
        status, view = self.call(new_agent_grant, {
            'label': 'Agent', 'access': 'none', 'send': {'from': SENDER, 'to': [FRIEND]}})
        self.assertEqual(status, 201, view)
        self.assertEqual(view['send'], {'from': SENDER, 'to': [FRIEND], 'daily_limit': 20})
        status, changed = self.call(update_agent, {
            'agent_id': view['grant_id'], 'send': {'from': SENDER, 'to': [OTHER]}})
        self.assertEqual((status, changed['send']['to']), (200, [OTHER]))
        # Taking away the only thing a token can do is refused; adding feeds
        # at the same time is not.
        status, _ = self.call(update_agent, {'agent_id': view['grant_id'], 'send': False})
        self.assertEqual(status, 400)
        status, changed = self.call(update_agent, {
            'agent_id': view['grant_id'], 'send': False, 'feeds': True})
        self.assertEqual((status, changed['send']), (200, None))

    def test_someone_elses_address_is_refused(self):
        rules = {'from': 'ceo@example.net', 'to': [FRIEND]}
        status, body = self.call(new_agent_grant, {'label': 'Agent', 'send': rules})
        self.assertEqual(status, 400)
        self.assertIn('your own', body['status'])
        self.assertEqual(self.saved, {})

    def test_a_token_minted_without_it_cannot_send(self):
        _, view = self.call(new_agent_grant, {'label': 'Agent'})
        self.assertIsNone(view['send'])
        self.assertNotIn('send', self.saved[view['grant_id']])

    def test_an_oauth_agent_cannot_have_it(self):
        status, body = self.call(update_agent, {
            'agent_id': 'oauth-abc', 'send': {'from': SENDER, 'to': [FRIEND]}})
        self.assertEqual(status, 400)
        self.assertIn('only be given to a token', body['status'])


class ToolTests(unittest.TestCase):
    GRANT = {'user': 'alice', 'grant_id': GRANT_ID, 'access': 'none', 'capabilities': 'send',
             'folders': '', 'send_from': SENDER, 'send_to': f'{FRIEND},{OTHER}'}
    ARGUMENTS = {'to': FRIEND, 'subject': 'Hello', 'text': 'Private text', 'request_id': 'r1'}

    def setUp(self):
        self.invoked = []
        self.answer = {'ok': True, 'duplicate': False, 'remaining_today': 2}
        self.extra = {}
        self.lines = []
        send_tool._CLIENT['client'] = self  # pylint: disable=protected-access
        self.addCleanup(send_tool._CLIENT.clear)  # pylint: disable=protected-access
        for module in (mcp, send_tool):
            module.print = self.lines.append
            self.addCleanup(delattr, module, 'print')

    def invoke(self, FunctionName, InvocationType, Payload):  # pylint: disable=invalid-name
        '''The fake Lambda client.'''
        assert InvocationType == 'RequestResponse'
        self.invoked.append((FunctionName, json.loads(Payload)))
        if isinstance(self.answer, Exception):
            raise self.answer
        return dict(self.extra, Payload=io.BytesIO(json.dumps(self.answer).encode()))

    def rpc(self, method, params=None, **grant):
        '''One JSON-RPC call under the grant with `grant` changes.'''
        response = mcp.handler({
            'httpMethod': 'POST',
            'body': json.dumps({'jsonrpc': '2.0', 'id': 1, 'method': method,
                                'params': params or {}}),
            'requestContext': {'authorizer': dict(self.GRANT, **grant)},
        }, None)
        return json.loads(response['body'])

    def call(self, arguments=None, **grant):
        '''Calls send_message.'''
        return self.rpc('tools/call', {'name': 'send_message',
                                       'arguments': arguments or self.ARGUMENTS}, **grant)

    def names(self, **grant):
        '''The tools a grant is offered.'''
        return {tool['name'] for tool in self.rpc('tools/list', **grant)['result']['tools']}

    def test_who_is_offered_it(self):
        self.assertEqual(self.names(), {'send_message'})
        mail = {'access': 'read_write', 'folders': 'INBOX'}
        self.assertNotIn('send_message', self.names(capabilities='flag,mark_read,move', **mail))
        self.assertIn('send_message', self.names(capabilities='send', **mail))
        self.assertIn('list_feeds', self.names(capabilities='read_feeds,send'))
        refused = self.call(capabilities='read_feeds')
        self.assertIn('Unknown tool', refused['error']['message'])
        self.assertEqual(self.invoked, [])

    def test_the_schema_lists_the_recipients(self):
        tool = self.rpc('tools/list')['result']['tools'][0]
        self.assertEqual(tool['inputSchema']['properties']['to']['enum'], [FRIEND, OTHER])
        self.assertIn(SENDER, tool['description'])

    def test_it_asks_as_the_authorized_grant(self):
        result = self.call(dict(self.ARGUMENTS, user='bob', grant_id='f' * 16, cc=[OTHER]))
        self.assertIs(result['result']['isError'], False)
        self.assertEqual(json.loads(result['result']['content'][0]['text']),
                         {'sent': True, 'already_sent': False, 'remaining_today': 2})
        (name, request), = self.invoked
        self.assertEqual(name, 'agent_send')
        self.assertEqual(request, dict(self.ARGUMENTS, user='alice', grant_id=GRANT_ID,
                                       in_reply_to=None))

    def test_pictures_are_passed_on(self):
        images = [picture()]
        self.call(dict(self.ARGUMENTS, images=images))
        self.assertEqual(self.invoked[0][1]['images'], images)
        self.assertNotIn(images[0]['png'], '\n'.join(self.lines))

    def test_the_schema_states_the_limits_agent_send_enforces(self):
        tool = self.rpc('tools/list')['result']['tools'][0]
        images = tool['inputSchema']['properties']['images']
        self.assertEqual(images['maxItems'], agent_send.MAX_IMAGES)
        fields = images['items']['properties']
        self.assertEqual(fields['alt']['maxLength'], agent_send.MAX_ALT_CHARS)
        self.assertIn(f'{agent_send.MAX_IMAGE_BYTES // 1024} KB', fields['png']['description'])
        self.assertIn(f'{agent_send.MAX_IMAGE_PIXELS} pixels', fields['png']['description'])

    def test_refusals_and_failures_are_tool_errors(self):
        self.answer = {'ok': False, 'error': 'No more today.'}
        result = self.call()['result']
        self.assertTrue(result['isError'])
        self.assertIn('No more today.', result['content'][0]['text'])
        self.extra = {'FunctionError': 'Unhandled'}
        self.assertIn('not known', self.call()['result']['content'][0]['text'])
        self.extra, self.answer = {}, OSError('timeout')
        self.assertIn('not known', self.call()['result']['content'][0]['text'])

    def test_the_audit_line(self):
        self.call()
        record = json.loads(self.lines[-1])
        self.assertEqual((record['tool'], record['request_id'], record['outcome']),
                         ('send_message', 'r1', 'ok'))
        for value in ('Private', FRIEND, 'Hello'):
            self.assertNotIn(value, '\n'.join(self.lines))


if __name__ == '__main__':
    unittest.main()
