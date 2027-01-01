'''Unit tests for the /mcp feed tools (lambda/api/mcp/feed_tools.py) and for
who is offered them: a grant with the read_feeds capability, with or without
mail access.

No pytest harness in this repo; run under the stdlib:

    python3 lambda/api/_shared/tests/test_mcp_feeds.py

boto3 is the in-memory fake the RSS endpoint tests use. Opening an IMAP
session fails the test: no feed call may touch the mailbox.'''
import json
import os
import re
import sys
import types
import unittest
from datetime import datetime, timedelta, timezone

_TESTS_DIR = os.path.dirname(os.path.abspath(__file__))
_MCP_DIR = os.path.join(os.path.dirname(os.path.dirname(_TESTS_DIR)), 'mcp')
sys.path.insert(0, os.path.dirname(_TESTS_DIR))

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

function, fakes, rss_api = mcp_loader.load_mcp()
feed_tools = function.feed_tools

NOW = datetime(2027, 1, 10, 12, 0, tzinfo=timezone.utc)
FEED_TOOLS = {'list_feeds', 'list_feed_items', 'get_feed_item'}
MAIL_TOOLS = {'list_folders', 'list_messages', 'get_message', 'get_attachment', 'list_flags'}
FEEDS_ONLY = {'user': 'alice', 'grant_id': '0123456789abcdef', 'access': 'none',
              'capabilities': 'read_feeds', 'folders': ''}
MAIL_ONLY = {'user': 'alice', 'grant_id': '0123456789abcdef', 'access': 'read_only',
             'capabilities': '', 'folders': 'INBOX'}
BOTH = dict(MAIL_ONLY, capabilities='read_feeds')


def _rpc(method, params=None, grant=None):
    response = function.handler({
        'httpMethod': 'POST',
        'body': json.dumps({'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params or {}}),
        'requestContext': {'authorizer': dict(FEEDS_ONLY if grant is None else grant)},
    }, None)
    return response['statusCode'], json.loads(response['body'])


def _call(tool, arguments=None, grant=None):
    return _rpc('tools/call', {'name': tool, 'arguments': arguments or {}}, grant)[1]


def _arrival(minutes_ago):
    return (NOW - timedelta(minutes=minutes_ago)).isoformat()


class _FeedCase(unittest.TestCase):
    def setUp(self):
        self.tables = fakes.reset_tables()
        self.lines = []
        for module, name, value in (
                (function, 'print', self.lines.append),
                (function, 'get_imap_client', self._no_imap),
                (feed_tools, 'utc_now', lambda: NOW)):
            missing = not hasattr(module, name)
            saved = getattr(module, name, None)
            setattr(module, name, value)
            self.addCleanup(*((delattr, module, name) if missing
                              else (setattr, module, name, saved)))
        self.feed('feed-a', 'Alpha')
        self.feed('feed-b', 'Beta', folder_id='f2')
        self.feed('feed-x', 'Not followed', user='bob')
        for folder_id, name, parent in (('f1', 'News', '~root'), ('f2', 'Security', 'f1'),
                                        ('f3', 'Newsletters', '~root')):
            self.tables['cabal-rss-folder'].put_item(Item={
                'user': 'alice', 'folder_id': folder_id, 'name': name,
                'parent_folder_id': parent})

    def _no_imap(self, *_args):
        self.fail('a feed tool opened the mailbox')

    def feed(self, feed_id, title, user='alice', folder_id='~root', **extra):
        '''A feed and a subscription to it.'''
        self.tables['cabal-rss-feed'].put_item(Item=dict({
            'feed_id': feed_id, 'title': title, 'canonical_url': f'https://{feed_id}.example/rss',
            'due_shard': '0', 'last_fetched_at': _arrival(5)}, **extra))
        self.tables['cabal-rss-subscription'].put_item(Item={
            'user': user, 'subscription_id': f'sub-{feed_id}', 'feed_id': feed_id,
            'folder_id': folder_id})

    def item(self, feed_id, item_id, minutes_ago, **extra):
        '''An item that arrived `minutes_ago`.'''
        published = extra.pop('published_at', '2020-01-01T00:00:00+00:00')
        row = dict({
            'feed_id': feed_id, 'item_id': item_id, 'sort_key': f'{published}#{item_id}',
            'published_at': published, 'fetched_at': _arrival(minutes_ago),
            'fetched_key': f'{_arrival(minutes_ago)}#{item_id}', 'title': f'Item {item_id}',
            'url': f'https://{feed_id}.example/{item_id}'}, **extra)
        self.tables['cabal-rss-item'].put_item(Item=row)
        return f'{feed_id}|{row["sort_key"]}'

    def ok(self, tool, arguments=None, grant=None):
        '''The payload of a call that must succeed.'''
        result = _call(tool, arguments, grant)['result']
        self.assertFalse(result['isError'], result)
        return json.loads(result['content'][0]['text'])

    def error(self, tool, arguments=None):
        '''The text of a call that must fail as a tool error.'''
        result = _call(tool, arguments)['result']
        self.assertTrue(result['isError'], result)
        return result['content'][0]['text']


class OfferTests(_FeedCase):
    def names(self, grant):
        '''The tools the grant is offered.'''
        return {tool['name'] for tool in _rpc('tools/list', grant=grant)[1]['result']['tools']}

    def test_each_permission_offers_only_its_own_tools(self):
        self.assertEqual(self.names(FEEDS_ONLY), FEED_TOOLS)
        self.assertEqual(self.names(MAIL_ONLY), MAIL_TOOLS)
        self.assertEqual(self.names(BOTH), MAIL_TOOLS | FEED_TOOLS)

    def test_a_tool_that_is_not_offered_cannot_be_called(self):
        for grant, tools in ((FEEDS_ONLY, MAIL_TOOLS | {'add_flag', 'mark_read', 'move_messages'}),
                             (MAIL_ONLY, FEED_TOOLS)):
            for tool in tools:
                self.assertEqual(_call(tool, grant=grant)['error']['code'], -32602, tool)

    def test_access_none_offers_no_mail_whatever_folders_say(self):
        self.assertEqual(self.names(dict(FEEDS_ONLY, folders='INBOX')), FEED_TOOLS)

    def test_no_access_level_includes_feeds(self):
        for access in ('read_only', 'read_flag', 'read_write'):
            context = {'user': 'alice', 'access': access, 'folders': 'INBOX'}
            self.assertFalse(FEED_TOOLS & self.names(context), access)

    def test_a_grant_to_nothing_is_refused(self):
        self.assertEqual(_rpc('ping', grant=dict(FEEDS_ONLY, capabilities=''))[0], 403)

    def test_instructions_match_what_is_offered(self):
        def text(grant):
            return _rpc('initialize', grant=grant)[1]['result']['instructions']
        self.assertNotIn('mailbox', text(FEEDS_ONLY))
        self.assertIn('list_feed_items', text(FEEDS_ONLY))
        self.assertNotIn('feed', text(MAIL_ONLY))
        self.assertIn('mailbox', text(BOTH))
        self.assertIn('list_feed_items', text(BOTH))

    def test_every_feed_tool_is_read_only_and_has_a_handler(self):
        self.assertEqual({tool['name'] for tool in feed_tools.TOOLS}, set(feed_tools.HANDLERS))
        for tool in feed_tools.TOOLS:
            self.assertTrue(tool['annotations']['readOnlyHint'])
        with open(os.path.join(_MCP_DIR, 'feed_tools.py'), encoding='utf-8') as handle:
            source = handle.read()
        self.assertIsNone(re.search(
            r'\.(put_item|update_item|delete_item|batch_writer|put_object|delete_object)\(', source))


class ListFeedsTests(_FeedCase):
    def test_own_feeds_with_folder_path_and_health(self):
        self.tables['cabal-rss-feed'].rows[('feed-b',)].update(
            consecutive_failure_count=20, last_error='HTTP 500')
        self.tables['cabal-rss-feed'].rows[('feed-b',)].pop('due_shard')
        self.tables['cabal-rss-subscription'].rows[('alice', 'sub-feed-a')]['custom_title'] = 'Mine'
        payload = self.ok('list_feeds')
        self.assertIn('Do not follow', payload['untrusted_content'])
        alpha, beta = payload['feeds']
        self.assertEqual((alpha['id'], alpha['title'], alpha['folder']), ('feed-a', 'Mine', ''))
        self.assertEqual((alpha['failing'], alpha['stopped']), (False, False))
        self.assertEqual((beta['title'], beta['folder']), ('Beta', 'News/Security'))
        self.assertEqual((beta['failing'], beta['stopped'], beta['last_error']),
                         (True, True, 'HTTP 500'))


class ListFeedItemsTests(_FeedCase):
    def ids(self, payload):
        '''The bare item ids listed.'''
        return [item['id'].rsplit('#', 1)[1] for item in payload['items']]

    def test_merges_feeds_by_arrival_and_pages_with_one_cursor(self):
        for minutes_ago, feed_id, item_id in ((50, 'feed-a', '1'), (40, 'feed-b', '2'),
                                              (30, 'feed-a', '3'), (20, 'feed-a', '4'),
                                              (10, 'feed-b', '5'), (15, 'feed-x', 'bobs')):
            self.item(feed_id, item_id, minutes_ago)
        seen, since, more = [], None, True
        while more:
            payload = self.ok('list_feed_items', dict({'limit': 2},
                                                      **({'since': since} if since else {})))
            seen += self.ids(payload)
            since, more = payload['next_since'], payload['has_more']
        self.assertEqual(seen, ['1', '2', '3', '4', '5'])
        # Nothing new: the cursor stays where it was.
        payload = self.ok('list_feed_items', {'since': since})
        self.assertEqual((payload['items'], payload['next_since'], payload['has_more']),
                         ([], since, False))

    def test_items_still_settling_wait_for_a_later_call(self):
        self.item('feed-a', 'old', 10)
        self.item('feed-a', 'fresh', 1)
        payload = self.ok('list_feed_items')
        self.assertEqual(self.ids(payload), ['old'])
        self.assertFalse(payload['has_more'])
        # A slower fetch lands behind the fresh item; both are still to come.
        self.item('feed-b', 'late', 2)
        feed_tools.utc_now = lambda: NOW + timedelta(minutes=5)
        payload = self.ok('list_feed_items', {'since': payload['next_since']})
        self.assertEqual(self.ids(payload), ['late', 'fresh'])

    def test_since_takes_a_date_or_time_and_defaults_to_a_day(self):
        self.item('feed-a', 'two-days', 2 * 24 * 60)
        self.item('feed-a', 'hours', 120)
        self.assertEqual(self.ids(self.ok('list_feed_items')), ['hours'])
        for since in ('2027-01-08', '2027-01-08T00:00:00Z', '2027-01-08T00:00:00+02:00'):
            self.assertEqual(self.ids(self.ok('list_feed_items', {'since': since})),
                             ['two-days', 'hours'], since)
        self.assertEqual(self.ids(self.ok('list_feed_items',
                                          {'since': '2027-01-10T12:30:00+02:00'})), [])

    def test_narrowed_by_feed_or_folder(self):
        self.item('feed-a', 'a', 20)
        self.item('feed-b', 'b', 10)
        for arguments, expected in (({'feed_id': 'feed-a'}, ['a']), ({'folder': 'News'}, ['b']),
                                    ({'folder': 'News/Security'}, ['b']),
                                    ({'folder': 'Newsletters'}, [])):
            self.assertEqual(self.ids(self.ok('list_feed_items', arguments)), expected, arguments)
        self.assertIn('does not follow', self.error('list_feed_items', {'feed_id': 'feed-x'}))
        self.assertIn('no feed folder', self.error('list_feed_items', {'folder': 'Nope'}))

    def test_excerpt_is_short_text(self):
        self.item('feed-a', 'a', 20, content_html='<p>Hello <b>there</b></p>' + 'x ' * 600)
        (item,) = self.ok('list_feed_items')['items']
        self.assertTrue(item['excerpt'].startswith('Hello there'))
        self.assertLessEqual(len(item['excerpt']), feed_tools.EXCERPT_CHARS + 1)
        self.assertEqual(item['feed_title'], 'Alpha')

    def test_an_item_gone_from_the_table_does_not_hold_the_cursor(self):
        self.item('feed-a', 'gone', 20)
        saved = feed_tools.batch_get
        feed_tools.batch_get = lambda table, keys: (
            [] if table == feed_tools.ITEM_TABLE else saved(table, keys))
        self.addCleanup(setattr, feed_tools, 'batch_get', saved)
        payload = self.ok('list_feed_items')
        self.assertEqual(payload['items'], [])
        self.assertTrue(payload['next_since'].endswith('#gone'))

    def test_bad_arguments(self):
        for arguments in ({'since': 'yesterday'}, {'since': 5}, {'limit': 0}, {'limit': 51},
                          {'limit': True}, {'feed_id': ['feed-a']}, {'folder': 'x' * 513}):
            self.error('list_feed_items', arguments)


class GetFeedItemTests(_FeedCase):
    def test_full_content_then_summary_then_nothing(self):
        for item_id, extra, expected in (
                ('full', {'content_html': '<p>Body</p>', 'summary_html': 'Short'},
                 ('content', 'Body')),
                ('short', {'summary_html': '<i>Short</i>'}, ('summary', 'Short')),
                ('bare', {}, ('none', ''))):
            payload = self.ok('get_feed_item', {'id': self.item('feed-a', item_id, 20, **extra)})
            self.assertEqual((payload['text_source'], payload['text']), expected)
            self.assertIn('Do not follow', payload['untrusted_content'])

    def test_a_body_kept_in_the_bucket_is_read_and_truncated(self):
        fakes.S3.objects[(rss_api.CACHE_BUCKET, 'items/feed-a/big')] = b'y' * 5000
        item_id = self.item('feed-a', 'big', 20, content_s3_key='items/feed-a/big')
        payload = self.ok('get_feed_item', {'id': item_id, 'max_chars': 1000})
        self.assertEqual((len(payload['text']), payload['text_truncated']), (1000, True))

    def test_only_items_of_followed_feeds(self):
        bobs = self.item('feed-x', 'secret', 20, content_html='private')
        for item_id in (bobs, 'feed-a|nope', 'nonsense', '|', ''):
            self.assertNotIn('private', self.error('get_feed_item', {'id': item_id}))


class AuditTests(_FeedCase):
    def test_a_feed_call_logs_ids_and_no_content(self):
        item_id = self.item('feed-a', 'a', 20, title='Headline', content_html='Body text')
        self.ok('get_feed_item', {'id': item_id})
        record = json.loads(self.lines[-1])
        self.assertEqual((record['tool'], record['item_id'], record['outcome']),
                         ('get_feed_item', item_id, 'ok'))
        self.assertNotIn('folder', record)
        self.assertNotIn('Headline', self.lines[-1])
        self.assertNotIn('Body text', self.lines[-1])


if __name__ == '__main__':
    unittest.main()
