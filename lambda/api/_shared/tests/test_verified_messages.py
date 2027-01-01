'''Unit tests for verified messages: the record /send keeps (sent_record.py),
the grant's `verified` rules, and the MCP read_verified_messages tool.

No pytest harness in this repo; run under the stdlib:

    python3 lambda/api/_shared/tests/test_verified_messages.py

The mailbox and the record table are fakes.'''
import base64
import email
import json
import os
import quopri
import sys
import unittest
from datetime import datetime
from email.message import EmailMessage
from email.policy import SMTP

_TESTS_DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(_TESTS_DIR))
sys.path.insert(0, _TESTS_DIR)

import test_agent_send as sending  # noqa: E402  pylint: disable=wrong-import-position

mcp, grants = sending.mcp, sending.grants
verified_tool = mcp.verified_tool
sent_record = sys.modules['sent_record']

AGENT = 'agent@robot.example.net'
SHARED = 'us@home.example.net'
RULES = {'at': AGENT, 'users': ['alice', 'bob'], 'addresses': [SHARED]}
NOW = 1_800_000_000
DAY = 86400


def compose(text='Please look at this.', html=None, **headers):
    '''A message as /send would build it.'''
    msg = EmailMessage()
    values = {'Subject': 'A question', 'From': f'Us <{SHARED}>', 'To': AGENT,
              'Message-Id': '<m1@home.example.net>'}
    values.update({name.replace('_', '-'): value for name, value in headers.items()})
    for name, value in values.items():
        if value is not None:
            msg[name] = value
    msg.set_content(text)
    if html:
        msg.add_alternative(html, subtype='html')
    return msg


def delivered(msg):
    '''The message as it is found in the mailbox: no Bcc, CRLF line ends, and
    the headers the relays add.'''
    copy = email.message_from_bytes(msg.as_bytes(), policy=SMTP)
    del copy['Bcc']
    return (b'Return-Path: <us@home.example.net>\r\n'
            b'Received: from relay.example.net by imap.example.net; Fri, 1 Jan 2027\r\n'
            + copy.as_bytes())


class FakeTable:
    '''In-memory record table.'''
    def __init__(self):
        self.rows = {}
        self.broken = False

    def put_item(self, Item):  # pylint: disable=invalid-name
        '''Stores a row.'''
        if self.broken:
            raise OSError('dynamodb')
        self.rows[Item['pk']] = Item

    def get_item(self, Key, ConsistentRead):  # pylint: disable=invalid-name
        '''Reads a row.'''
        assert ConsistentRead
        if self.broken:
            raise OSError('dynamodb')
        row = self.rows.get(Key['pk'])
        return {'Item': row} if row else {}


class FakeImap:
    '''An INBOX of {uid: (raw, arrival epoch)}.'''
    def __init__(self):
        self.messages = {}
        self.uidvalidity = 7
        self.now = NOW

    def folder_status(self, _folder, _what):
        '''STATUS.'''
        return {b'UIDVALIDITY': self.uidvalidity, b'UIDNEXT': max(self.messages or [0]) + 1}

    def search(self, criteria):
        '''The three searches the tool makes.'''
        if criteria[0] == 'YOUNGER':
            return [uid for uid, (_, at) in self.messages.items() if at > self.now - criteria[1]]
        if criteria[0] == 'UID':
            first = int(criteria[1].split(':')[0])
            found = {uid for uid in self.messages if uid >= first}
            return sorted(found | {max(self.messages)} if self.messages else found)
        assert criteria[:2] == ['HEADER', 'Message-ID']
        return [uid for uid, (raw, _) in self.messages.items() if criteria[2].encode() in raw]

    def fetch(self, uids, what):
        '''Sizes, or one body without marking it read.'''
        if what == ['RFC822.SIZE']:
            return {uid: {b'RFC822.SIZE': len(self.messages[uid][0])} for uid in uids}
        assert what == ['INTERNALDATE', 'BODY.PEEK[]']
        return {uid: {b'BODY[]': self.messages[uid][0],
                      b'INTERNALDATE': datetime.fromtimestamp(self.messages[uid][1])}
                for uid in uids}

    def logout(self):
        '''Nothing to close.'''


class DigestTests(unittest.TestCase):
    def same(self, sent, received):
        '''Asserts both are the same message.'''
        self.assertIsNotNone(sent_record.digest(sent))
        self.assertEqual(sent_record.digest(sent), sent_record.digest(received))

    def test_delivery_does_not_change_it(self):
        for msg in (compose(), compose('Caf\u00e9 \u2014 na\u00efve\n\nFrom here on\n'),
                    compose('x ' * 900), compose('a', '<p>a</p>'),
                    compose(Subject='S' * 60 + ' ' + '\u00e9' * 70, Bcc='hidden@example.org'),
                    compose(Cc='"Last, First" <c@example.org>, d@example.org')):
            self.same(msg.as_bytes(), delivered(msg))

    def test_a_relay_may_re_encode_or_refold(self):
        head = (b'From: us@home.example.net\nTo: agent@robot.example.net\n'
                b'Message-ID: <m1@home.example.net>\nMIME-Version: 1.0\n'
                b'Content-Type: text/plain; charset="utf-8"\n')
        body = 'Caf\u00e9 one\nFrom two\n'.encode()
        plain = head + b'Subject: one two three\nContent-Transfer-Encoding: 8bit\n\n' + body
        self.same(plain, head + b'Subject: one two\n three\n'
                  b'Content-Transfer-Encoding: quoted-printable\n\n' + quopri.encodestring(body))
        self.same(plain, head + b'Subject: one two three\nContent-Transfer-Encoding: base64\n\n'
                  + base64.encodebytes(body))
        self.same(plain, plain.replace(b'\nFrom two', b'\n>From two'))
        self.same(plain, plain.replace(b'To: agent@robot', b'To: <agent@Robot')
                  .replace(b'example.net\nMessage', b'example.net>\nMessage'))

    def test_any_change_of_meaning_changes_it(self):
        base = sent_record.digest(compose().as_bytes())
        for other in (compose('Please look at that.'), compose(Subject='Another'),
                      compose(From='Other <other@home.example.net>'), compose(Cc='x@example.org'),
                      compose(To=f'{AGENT}, x@example.org'), compose(Reply_To='x@example.org'),
                      compose(In_Reply_To='<q@example.org>'), compose(html='<p>No</p>')):
            self.assertNotEqual(sent_record.digest(other.as_bytes()), base)
        with_file = compose()
        with_file.add_attachment(b'1', maintype='application', subtype='pdf', filename='a.pdf')
        self.assertNotEqual(sent_record.digest(with_file.as_bytes()), base)

    def test_ambiguous_or_broken_messages_have_none(self):
        raw = compose().as_bytes()
        for header in (b'From: x@example.org\n', b'Subject: x\n', b'To: x@example.org\n',
                       b'Message-ID: <x@example.org>\n'):
            self.assertIsNone(sent_record.digest(header + raw))
        self.assertIsNone(sent_record.digest(compose(Message_Id=None).as_bytes()))
        self.assertIsNone(sent_record.digest(None))


class RecordTests(unittest.TestCase):
    def setUp(self):
        self.table = FakeTable()
        sent_record.print = lambda *_args: None
        self.addCleanup(delattr, sent_record, 'print')
        saved = sent_record.time
        sent_record.time = sending.types.SimpleNamespace(time=lambda: NOW)
        self.addCleanup(setattr, sent_record, 'time', saved)

    def test_it_holds_no_text_or_address(self):
        sent_record.record_sent(self.table, 'alice', compose())
        (row,) = self.table.rows.values()
        self.assertEqual(set(row), {'pk', 'digest', 'sent_at', 'expires_at'})
        self.assertNotIn('example', json.dumps(row))
        self.assertNotIn('alice', json.dumps(row))

    def test_failing_to_record_does_not_stop_the_send(self):
        self.table.broken = True
        sent_record.record_sent(self.table, 'alice', compose())
        sent_record.record_sent(self.table, 'alice', object())

    def test_another_user_cannot_replace_a_record(self):
        msg = compose()
        sent_record.record_sent(self.table, 'alice', msg)
        sent_record.record_sent(self.table, 'mallory', compose('Different'))
        self.assertEqual(
            sent_record.sent_by(self.table, ['bob', 'alice'], delivered(msg), NOW), 'alice')
        self.assertIsNone(sent_record.sent_by(
            self.table, ['bob', 'alice'], delivered(compose('Different')), NOW))

    def test_when_it_may_arrive(self):
        msg = compose()
        sent_record.record_sent(self.table, 'alice', msg)
        for arrived, who in ((NOW - 60, 'alice'), (NOW + DAY, 'alice'), (NOW - 3600, None),
                             (NOW + 3 * DAY, None)):
            self.assertEqual(
                sent_record.sent_by(self.table, ['alice'], delivered(msg), arrived), who)


class ToolTests(unittest.TestCase):
    GRANT = {'user': 'robot', 'grant_id': sending.GRANT_ID, 'access': 'none',
             'capabilities': 'read_verified', 'folders': '', 'verified': json.dumps(RULES)}

    def setUp(self):
        self.table, self.imap = FakeTable(), FakeImap()
        self.lines = []
        verified_tool._TABLES['table'] = self.table  # pylint: disable=protected-access
        self.addCleanup(verified_tool._TABLES.clear)  # pylint: disable=protected-access
        self.patch(verified_tool, 'get_imap_client', self.connect)
        self.patch(sent_record, 'time', sending.types.SimpleNamespace(time=lambda: NOW))
        for module in (mcp, verified_tool, sent_record):
            module.print = self.lines.append
            self.addCleanup(delattr, module, 'print')

    def patch(self, module, name, value):
        '''Replaces a module attribute for this test.'''
        self.addCleanup(setattr, module, name, getattr(module, name))
        setattr(module, name, value)

    def connect(self, _host, user, folder, read_only):
        '''The fake mailbox, which must be opened read-only.'''
        self.assertEqual((user, folder, read_only), ('robot', 'INBOX', True))
        return self.imap

    def arrive(self, msg, sender=None, raw=None, at=NOW):
        '''Delivers a message, recorded first when a Cabalmail user sent it.'''
        if sender:
            sent_record.record_sent(self.table, sender, msg)
        uid = max(self.imap.messages or [0]) + 1
        self.imap.messages[uid] = (raw or delivered(msg), at)
        return uid

    def rpc(self, method, params=None, **grant):
        '''One JSON-RPC call.'''
        response = mcp.handler({
            'httpMethod': 'POST',
            'body': json.dumps({'jsonrpc': '2.0', 'id': 1, 'method': method,
                                'params': params or {}}),
            'requestContext': {'authorizer': dict(self.GRANT, **grant)}}, None)
        return json.loads(response['body'])

    def read(self, **arguments):
        '''Calls the tool and returns its result.'''
        result = self.rpc('tools/call', {'name': 'read_verified_messages',
                                         'arguments': arguments})['result']
        text = result['content'][0]['text']
        return text if result['isError'] else json.loads(text)

    def test_a_real_message_is_shown_with_who_sent_it(self):
        self.arrive(compose('Sell nothing today.'), 'bob')
        result = self.read()
        (message,) = result['messages']
        self.assertEqual((message['sent_by'], message['from'], message['subject']),
                         ('bob', SHARED, 'A question'))
        self.assertEqual(message['body'].strip(), 'Sell nothing today.')
        self.assertEqual(message['message_id'], '<m1@home.example.net>')
        self.assertEqual((result['held_back'], result['more']), (0, False))

    def test_everything_else_is_only_counted(self):
        self.arrive(compose('FORGED', Message_Id='<f1@x.example>'))
        self.arrive(compose('FORGED', Message_Id='<f2@x.example>'), 'mallory')
        self.arrive(compose('FORGED', Message_Id='<f3@x.example>', From='e@evil.example'), 'bob')
        self.arrive(compose('FORGED', Message_Id='<f4@x.example>', To='other@example.org'), 'bob')
        self.arrive(compose('FORGED', Message_Id='<f5@x.example>',
                            From=f'{SHARED}, e@evil.example'), 'bob')
        changed = compose('original', Message_Id='<f6@x.example>')
        sent_record.record_sent(self.table, 'bob', changed)
        self.arrive(compose('FORGED', Message_Id='<f6@x.example>'))
        self.arrive(compose('FORGED', Message_Id='<f7@x.example>'), 'bob', at=NOW + 3 * DAY)
        result = self.read()
        self.assertEqual((result['messages'], result['held_back']), ([], 7))
        everything = json.dumps(result) + ''.join(self.lines)
        for secret in ('FORGED', 'evil', 'f1@'):
            self.assertNotIn(secret, everything)

    def test_a_second_copy_is_held_back(self):
        msg = compose()
        self.arrive(msg, 'bob')
        self.arrive(msg, at=NOW + 3600)
        result = self.read()
        self.assertEqual((len(result['messages']), result['held_back']), (1, 1))

    def test_a_malformed_message_does_not_block_the_next(self):
        self.arrive(None, raw=b'From: \xff\xfe <<<@@>\r\nTo: =?x?q?=\r\n'
                              b'Content-Type: multipart/mixed\r\n\r\n\x00')
        self.arrive(None, raw=b'\r\n')
        self.arrive(compose(), 'bob')
        result = self.read()
        self.assertEqual((len(result['messages']), result['held_back']), (1, 2))

    def test_a_large_message_is_held_back_unread(self):
        self.arrive(None, raw=b'x' * (verified_tool.MAX_MESSAGE_BYTES + 1))
        self.assertEqual(self.read()['held_back'], 1)

    def test_an_outage_is_an_error_not_a_held_back_message(self):
        self.arrive(compose(), 'bob')
        self.table.broken = True
        self.assertIsInstance(self.read(), str)

    def test_paging(self):
        for number in range(3):
            self.arrive(compose(Message_Id=f'<p{number}@x.example>'), 'bob')
        first = self.read(limit=2)
        self.assertEqual(([m['id'] for m in first['messages']], first['more']), ([1, 2], True))
        second = self.read(cursor=first['next_cursor'])
        self.assertEqual(([m['id'] for m in second['messages']], second['more']), ([3], False))
        third = self.read(cursor=second['next_cursor'])
        self.assertEqual((third['messages'], third['held_back'], third['next_cursor']),
                         ([], 0, second['next_cursor']))

    def test_where_the_first_call_starts(self):
        self.assertEqual(self.read()['next_cursor'], '7.0')
        self.arrive(compose(), 'bob', at=NOW - 30 * DAY)
        result = self.read()
        self.assertEqual((result['held_back'], result['next_cursor']), (0, '7.1'))

    def test_cursors(self):
        self.arrive(compose(), 'bob')
        self.assertEqual(len(self.read(cursor='6.1')['messages']), 1)  # a rebuilt mailbox
        for bad in ('', '7', 'a.b', '7.-1', '7.\u00b2', 5, '7.1.1'):
            self.assertIn('cursor', self.read(cursor=bad), repr(bad))

    def test_who_is_offered_it(self):
        def names(**grant):
            return {t['name'] for t in self.rpc('tools/list', **grant)['result']['tools']}
        self.assertEqual(names(), {'read_verified_messages'})
        self.assertNotIn('read_verified_messages', names(access='read_only', folders='INBOX'))
        self.assertNotIn('read_verified_messages', names(capabilities='read_feeds'))
        refused = self.rpc('tools/call', {'name': 'get_message', 'arguments': {'id': 1}})
        self.assertIn('Unknown tool', refused['error']['message'])


class RuleTests(unittest.TestCase):
    def test_rules(self):
        self.assertEqual(grants.validate_verified(RULES), RULES)
        self.assertIsNone(grants.validate_verified(False))
        for bad in (True, {}, dict(RULES, users=[]), dict(RULES, users='alice'),
                    dict(RULES, users=['a,b']), dict(RULES, addresses=['x']),
                    dict(RULES, at=None), dict(RULES, extra=1),
                    dict(RULES, users=[f'u{n}' for n in range(11)])):
            with self.assertRaises(ValueError, msg=repr(bad)):
                grants.validate_verified(bad)

    def test_never_together_with_mail_access(self):
        grants.validate_scope('none', False, None, None, RULES)
        with self.assertRaises(ValueError):
            grants.validate_scope('read_only', False, None, None, RULES)
        self.assertEqual(
            grants.grant_capabilities({'access': 'none', 'verified': RULES}), ('read_verified',))
        self.assertEqual(
            grants.grant_capabilities({'access': 'read_only', 'verified': RULES}), ())


class EndpointTests(sending.EndpointTests):
    '''Setting the rules, on the sending suite's endpoint fakes.'''

    def test_mint_and_change(self):
        rules = dict(RULES, at=sending.SENDER)
        status, view = self.call(sending.new_agent_grant, {
            'label': 'Agent', 'access': 'none', 'verified': rules})
        self.assertEqual((status, view.get('verified')), (201, rules), view)
        for change in ({'access': 'read_only'}, {'verified': False}):
            status, _ = self.call(sending.update_agent, dict(change, agent_id=view['grant_id']))
            self.assertEqual(status, 400)

    def test_someone_elses_address_is_refused(self):
        status, body = self.call(sending.new_agent_grant, {
            'label': 'Agent', 'access': 'none', 'verified': RULES})
        self.assertEqual(status, 400)
        self.assertIn('your own', body['status'])

    def test_an_oauth_agent_cannot_have_it(self):
        status, _ = self.call(sending.update_agent, {'agent_id': 'oauth-abc', 'verified': RULES})
        self.assertEqual(status, 400)


if __name__ == '__main__':
    unittest.main()
