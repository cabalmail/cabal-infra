'''Unit tests for the RSS subscription and folder endpoints: subscribe
(canonicalization, reuse of a shared feed, autodiscovery, error mapping,
idempotence, revival of a dead-lettered feed, enqueue), unsubscribe (state
cleanup, purge on last subscriber), update_subscription (enums, notify
index attribute), list_subscriptions, and the folder CRUD (reparenting,
cycle refusal).

    python3 lambda/api/_shared/tests/test_rss_api_subscriptions.py
'''
import json
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rss_api_fakes as fx  # noqa: E402  pylint: disable=wrong-import-position

import rss_subscribe_core as core  # noqa: E402  pylint: disable=wrong-import-position
from rss_api import ApiError  # noqa: E402  pylint: disable=wrong-import-position
from rss_http import FetchError, FetchResult  # noqa: E402  pylint: disable=wrong-import-position
from rss_parse import ParseError, ParsedFeed  # noqa: E402  pylint: disable=wrong-import-position
import rss_url  # noqa: E402  pylint: disable=wrong-import-position

USER = 'alice'
HTML = b'<!doctype html><html><head><link rel="alternate" type="application/rss+xml" href="/feed.xml"></head><body></body></html>'


def call(module, **kw):
    response = module.handler(fx.event(USER, **kw), None)
    return response['statusCode'], json.loads(response['body'])


def overlapping(module, body, between=None):
    '''Two copies of one /rss_unsubscribe request, both past their read of
    the subscription before either deletes it: the first copy's state
    cleanup (its next step) runs the second copy to completion, then
    `between` if given. Returns [second copy's (status, body), first copy's
    (status, body)].'''
    real = module.delete_state
    started, inner = [], []

    def interleaved(user, feed_id):
        if not started:
            started.append(True)
            inner.append(call(module, body=body))
            if between:
                between()
        return real(user, feed_id)
    module.delete_state = interleaved
    try:
        outer = call(module, body=body)
    finally:
        module.delete_state = real
    return [inner[0], outer]


class Subscribe(unittest.TestCase):

    def setUp(self):
        self.tables = fx.reset_tables()
        fx.SQS.sent.clear()
        self.mod = fx.load_handler('rss_subscribe')
        core.FETCH_QUEUE_URL = 'https://sqs/queue'
        core.normalize_feed_url = lambda url: url.replace('http://', 'https://')
        self.fetches = []

        def fake_fetch(url, **_kw):
            self.fetches.append(url)
            if not self.responses:
                # The probe's www fallback fetches once more than the
                # scripted scenario; an unscripted www attempt fails.
                return FetchResult(status=404, url=url)
            response = self.responses.pop(0)
            if isinstance(response, Exception):
                raise response
            return response
        core.fetch = fake_fetch
        # No Public Suffix List on a bare interpreter: one label before a
        # one-label suffix is an apex.
        core.www_variant = lambda url: rss_url.www_variant(url, is_registrable=lambda h: h.count('.') == 1)
        core.redirect_target = lambda source, location: rss_url.redirect_target(
            source, location, is_registrable=lambda h: h.count('.') == 1)
        self.responses = []
        core.parse_feed = lambda body, ctype: self.parses.pop(0)
        self.parses = []

    def test_new_feed_creates_row_enqueues_and_subscribes(self):
        self.responses = [FetchResult(status=200, url='u', body=b'<rss/>', content_type='application/rss+xml')]
        self.parses = [ParsedFeed(feed_type='rss', title='T', site_url='https://site/')]
        status, body = call(self.mod, body={'url': 'http://example.com/feed'})
        self.assertEqual(status, 200)
        self.assertFalse(body['existing'])
        sub = body['subscription']
        self.assertEqual(sub['feed']['title'], 'T')
        self.assertEqual(sub['ordering_mode'], 'newest_first')
        self.assertTrue(sub['data_store_uuid'])
        feed = list(self.tables['cabal-rss-feed'].rows.values())[0]
        self.assertEqual((feed['canonical_url'], feed['owner_key'], feed['due_shard'], feed['subscriber_count']),
                         ('https://example.com/feed', '~shared', 'active', 1))
        self.assertEqual(json.loads(fx.SQS.sent[0]['MessageBody'])['feed_id'], feed['feed_id'])

    def test_existing_shared_feed_is_reused_without_fetch(self):
        self.tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'canonical_url': 'https://example.com/feed/',
                                                        'owner_key': '~shared', 'due_shard': 'active',
                                                        'subscriber_count': 1, 'title': 'Shared'}
        status, body = call(self.mod, body={'url': 'https://example.com/feed/'})
        self.assertEqual((status, body['subscription']['feed_id']), (200, 'f1'))
        self.assertEqual(self.fetches, [])
        self.assertEqual(self.tables['cabal-rss-feed'].rows[('f1',)]['subscriber_count'], 2)
        # Second subscribe by the same user is idempotent.
        status, body = call(self.mod, body={'url': 'https://example.com/feed/'})
        self.assertTrue(body['existing'])
        self.assertEqual(len(self.tables['cabal-rss-subscription'].rows), 1)

    def test_permanent_redirect_lands_on_the_existing_feed(self):
        # The user types /feed; the publisher 301s to /feed/, which another
        # subscriber already has. Only the server knows the two are one
        # object, and it just said so.
        self.tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'canonical_url': 'https://example.com/feed/',
                                                        'owner_key': '~shared', 'due_shard': 'active',
                                                        'subscriber_count': 1, 'title': 'Shared'}
        self.responses = [FetchResult(status=200, url='https://example.com/feed/', body=b'<rss/>',
                                      permanent_redirect_to='https://example.com/feed/')]
        self.parses = [ParsedFeed(feed_type='rss', title='ignored')]
        status, body = call(self.mod, body={'url': 'https://example.com/feed'})
        self.assertEqual((status, body['subscription']['feed_id']), (200, 'f1'))
        self.assertEqual(self.fetches, ['https://example.com/feed'])
        self.assertEqual(len(self.tables['cabal-rss-feed'].rows), 1)

    def test_dead_lettered_feed_is_revived(self):
        self.tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'canonical_url': 'https://example.com/feed/',
                                                        'owner_key': '~shared', 'subscriber_count': 0,
                                                        'consecutive_failure_count': 20, 'dead_lettered_at': 'x'}
        call(self.mod, body={'url': 'https://example.com/feed/'})
        feed = self.tables['cabal-rss-feed'].rows[('f1',)]
        self.assertEqual((feed['due_shard'], feed['consecutive_failure_count'], feed['subscriber_count']),
                         ('active', 0, 1))
        self.assertNotIn('dead_lettered_at', feed)
        self.assertEqual(len(fx.SQS.sent), 1)

    def test_autodiscovery_from_html(self):
        # The front page is HTML, so the probe tries the www form before
        # autodiscovering; here www 404s and the advertised feed wins.
        self.responses = [FetchResult(status=200, url='https://example.com/', body=HTML, content_type='text/html'),
                          FetchResult(status=404, url='https://www.example.com'),
                          FetchResult(status=200, url='u', body=b'<rss/>', content_type='application/rss+xml')]
        core.parse_feed = lambda body, ctype: (_ for _ in ()).throw(ParseError('html')) \
            if body == HTML else ParsedFeed(feed_type='rss', title='Found')
        status, body = call(self.mod, body={'url': 'https://example.com'})
        self.assertEqual(status, 200)
        # (the test's stand-in normalizer leaves the root path alone)
        self.assertEqual(self.fetches, ['https://example.com', 'https://www.example.com',
                                        'https://example.com/feed.xml'])
        self.assertEqual(body['subscription']['feed']['title'], 'Found')

    def test_www_only_publisher_becomes_canonical_on_www(self):
        # The Friendly Atheist: the apex path 404s, www serves the feed.
        self.responses = [FetchResult(status=404, url='https://example.com/feed'),
                          FetchResult(status=200, url='https://www.example.com/feed', body=b'<rss/>',
                                      content_type='application/rss+xml')]
        self.parses = [ParsedFeed(feed_type='rss', title='Www Only')]
        status, body = call(self.mod, body={'url': 'https://example.com/feed'})
        self.assertEqual(status, 200)
        self.assertEqual(self.fetches, ['https://example.com/feed', 'https://www.example.com/feed'])
        row = next(iter(self.tables['cabal-rss-feed'].rows.values()))
        self.assertEqual(row['canonical_url'], 'https://www.example.com/feed')
        # A second subscriber typing the apex form lands on the same row.
        response = self.mod.handler(fx.event('other', body={'url': 'https://example.com/feed'}), None)
        body2 = json.loads(response['body'])
        self.assertEqual((response['statusCode'], body2['subscription']['feed_id']),
                         (200, body['subscription']['feed_id']))
        self.assertEqual(len(self.tables['cabal-rss-feed'].rows), 1)

    def test_apex_without_dns_falls_back_to_www(self):
        # Construction Physics: the apex has no address record at all.
        self.responses = [FetchError('dns', 'no address'),
                          FetchResult(status=200, url='https://www.example.com/feed', body=b'<rss/>',
                                      content_type='application/rss+xml')]
        self.parses = [ParsedFeed(feed_type='rss', title='Www Dns Only')]
        status, _ = call(self.mod, body={'url': 'https://example.com/feed'})
        self.assertEqual(status, 200)
        row = next(iter(self.tables['cabal-rss-feed'].rows.values()))
        self.assertEqual(row['canonical_url'], 'https://www.example.com/feed')

    def test_apex_front_page_redirect_falls_back_to_www(self):
        # GitHub Status: the apex redirects every path to the www front page
        # (HTML); the www form of the path asked for serves the feed. The
        # retry must use that path, not the redirect target.
        self.responses = [FetchResult(status=200, url='https://www.example.com/', body=HTML, content_type='text/html',
                                      permanent_redirect_to='https://www.example.com/'),
                          FetchResult(status=200, url='https://www.example.com/feed', body=b'<rss/>',
                                      content_type='application/rss+xml')]
        core.parse_feed = lambda body, ctype: (_ for _ in ()).throw(ParseError('html')) \
            if body == HTML else ParsedFeed(feed_type='rss', title='Status')
        status, _ = call(self.mod, body={'url': 'https://example.com/feed'})
        self.assertEqual(status, 200)
        self.assertEqual(self.fetches, ['https://example.com/feed', 'https://www.example.com/feed'])
        row = next(iter(self.tables['cabal-rss-feed'].rows.values()))
        self.assertEqual(row['canonical_url'], 'https://www.example.com/feed')

    def test_apex_redirecting_to_www_keeps_www(self):
        self.responses = [FetchResult(status=200, url='https://www.example.com/feed', body=b'<rss/>',
                                      content_type='application/rss+xml',
                                      permanent_redirect_to='https://www.example.com/feed')]
        self.parses = [ParsedFeed(feed_type='rss', title='Moved')]
        status, _ = call(self.mod, body={'url': 'https://example.com/feed'})
        self.assertEqual(status, 200)
        row = next(iter(self.tables['cabal-rss-feed'].rows.values()))
        self.assertEqual(row['canonical_url'], 'https://www.example.com/feed')

    def test_error_mapping(self):
        cases = [
            ([FetchError('tls', 'x')], 'http://example.com/feed', 'not_https'),
            ([FetchError('blocked_address', 'x')], 'https://example.com/feed', 'unreachable'),
            ([FetchResult(status=401, url='u')], 'https://example.com/feed', 'needs_credentials'),
            ([FetchResult(status=404, url='u')], 'https://example.com/feed', 'feed_gone'),
            ([FetchResult(status=503, url='u')], 'https://example.com/feed', 'publisher_error'),
        ]
        for responses, url, code in cases:
            self.responses = list(responses)
            status, body = call(self.mod, body={'url': url})
            self.assertEqual((status, body['code']), (400, code), code)
        core.normalize_feed_url = lambda url: (_ for _ in ()).throw(core.FeedUrlError('bad'))
        self.assertEqual(call(self.mod, body={'url': 'ftp://x'})[1]['code'], 'invalid_url')

    def test_not_a_feed(self):
        self.responses = [FetchResult(status=200, url='u', body=b'<html><body>hi</body></html>', content_type='text/html')]
        core.parse_feed = lambda body, ctype: (_ for _ in ()).throw(ParseError('no'))
        self.assertEqual(call(self.mod, body={'url': 'https://example.com/x'})[1]['code'], 'not_a_feed')

    def test_unknown_folder(self):
        self.assertEqual(call(self.mod, body={'url': 'https://example.com/feed', 'folder_id': 'nope'})[0], 404)


class Unsubscribe(unittest.TestCase):

    def test_last_subscriber_purges_feed(self):
        tables = fx.reset_tables()
        fx.S3.deleted.clear()
        mod = fx.load_handler('rss_unsubscribe')
        tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'subscriber_count': 1, 'due_shard': 'active'}
        tables['cabal-rss-subscription'].rows[(USER, 's1')] = {'user': USER, 'subscription_id': 's1', 'feed_id': 'f1'}
        tables['cabal-rss-item'].rows[('f1', 'a#1')] = {'feed_id': 'f1', 'sort_key': 'a#1', 'content_s3_key': 'items/f1/1'}
        tables['cabal-rss-item'].rows[('f1', 'b#2')] = {'feed_id': 'f1', 'sort_key': 'b#2'}
        tables['cabal-rss-user-item-state'].rows[(f'{USER}#f1', 'a#1')] = {'user_feed': f'{USER}#f1', 'sort_key': 'a#1'}
        status, body = call(mod, body={'subscription_id': 's1'})
        self.assertEqual((status, body['feed_purged']), (200, True))
        self.assertEqual(tables['cabal-rss-item'].rows, {})
        self.assertEqual(tables['cabal-rss-feed'].rows, {})
        self.assertEqual(tables['cabal-rss-user-item-state'].rows, {})
        self.assertEqual(fx.S3.deleted[0][1], 'items/f1/1')

    def test_other_subscribers_keep_feed(self):
        tables = fx.reset_tables()
        mod = fx.load_handler('rss_unsubscribe')
        tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'subscriber_count': 2, 'due_shard': 'active'}
        tables['cabal-rss-subscription'].rows[(USER, 's1')] = {'user': USER, 'subscription_id': 's1', 'feed_id': 'f1'}
        tables['cabal-rss-item'].rows[('f1', 'a#1')] = {'feed_id': 'f1', 'sort_key': 'a#1'}
        _, body = call(mod, body={'subscription_id': 's1'})
        self.assertFalse(body['feed_purged'])
        self.assertEqual(tables['cabal-rss-feed'].rows[('f1',)]['subscriber_count'], 1)
        self.assertEqual(len(tables['cabal-rss-item'].rows), 1)
        self.assertEqual(call(mod, body={'subscription_id': 's1'})[0], 404)

    def test_overlapping_calls_detach_one_subscriber(self):
        tables = fx.reset_tables()
        mod = fx.load_handler('rss_unsubscribe')
        tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'subscriber_count': 2, 'due_shard': 'active'}
        tables['cabal-rss-subscription'].rows[(USER, 's1')] = {'user': USER, 'subscription_id': 's1', 'feed_id': 'f1'}
        tables['cabal-rss-subscription'].rows[('bob', 's2')] = {'user': 'bob', 'subscription_id': 's2', 'feed_id': 'f1'}
        tables['cabal-rss-item'].rows[('f1', 'a#1')] = {'feed_id': 'f1', 'sort_key': 'a#1'}
        results = overlapping(mod, {'subscription_id': 's1'})
        self.assertEqual(sorted(status for status, _ in results), [200, 404])
        done = next(body for status, body in results if status == 200)
        gone = next(body for status, body in results if status == 404)
        self.assertFalse(done['feed_purged'])
        self.assertEqual(gone['code'], 'unknown_subscription')
        self.assertEqual(tables['cabal-rss-feed'].rows[('f1',)]['subscriber_count'], 1)
        self.assertEqual(len(tables['cabal-rss-item'].rows), 1)
        self.assertIn(('bob', 's2'), tables['cabal-rss-subscription'].rows)
        self.assertNotIn((USER, 's1'), tables['cabal-rss-subscription'].rows)

    def test_overlapping_calls_on_last_subscriber_report_one_purge(self):
        tables = fx.reset_tables()
        mod = fx.load_handler('rss_unsubscribe')
        tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'subscriber_count': 1, 'due_shard': 'active'}
        tables['cabal-rss-subscription'].rows[(USER, 's1')] = {'user': USER, 'subscription_id': 's1', 'feed_id': 'f1'}
        tables['cabal-rss-item'].rows[('f1', 'a#1')] = {'feed_id': 'f1', 'sort_key': 'a#1'}
        results = overlapping(mod, {'subscription_id': 's1'})
        self.assertEqual(sorted(status for status, _ in results), [200, 404])
        self.assertTrue(next(body for status, body in results if status == 200)['feed_purged'])
        self.assertEqual(tables['cabal-rss-feed'].rows, {})
        self.assertEqual(tables['cabal-rss-item'].rows, {})

    def test_overlapping_calls_with_settings_write_detach_one_subscriber(self):
        tables = fx.reset_tables()
        mod = fx.load_handler('rss_unsubscribe')
        subs = tables['cabal-rss-subscription']
        tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'subscriber_count': 3, 'due_shard': 'active'}
        subs.rows[(USER, 's1')] = {'user': USER, 'subscription_id': 's1', 'feed_id': 'f1'}
        subs.rows[('bob', 's2')] = {'user': 'bob', 'subscription_id': 's2', 'feed_id': 'f1'}
        subs.rows[('carol', 's3')] = {'user': 'carol', 'subscription_id': 's3', 'feed_id': 'f1'}
        tables['cabal-rss-item'].rows[('f1', 'a#1')] = {'feed_id': 'f1', 'sort_key': 'a#1'}

        def settings_write():
            # A rename whose read came before the first delete lands after it.
            subs.update_item(Key={'user': USER, 'subscription_id': 's1'},
                             UpdateExpression='SET custom_title = :t',
                             ExpressionAttributeValues={':t': 'Renamed'})
        results = overlapping(mod, {'subscription_id': 's1'}, between=settings_write)
        self.assertEqual(sorted(status for status, _ in results), [200, 404])
        self.assertEqual(tables['cabal-rss-feed'].rows[('f1',)]['subscriber_count'], 2)
        self.assertEqual(len(tables['cabal-rss-item'].rows), 1)
        self.assertIn(('bob', 's2'), subs.rows)
        self.assertIn(('carol', 's3'), subs.rows)

    def test_row_gone_at_delete_leaves_feed_alone(self):
        # The read returns the row, but it is gone by the time the delete runs.
        tables = fx.reset_tables()
        mod = fx.load_handler('rss_unsubscribe')
        tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'subscriber_count': 1, 'due_shard': 'active'}
        tables['cabal-rss-subscription'].rows[('bob', 's2')] = {'user': 'bob', 'subscription_id': 's2', 'feed_id': 'f1'}
        tables['cabal-rss-item'].rows[('f1', 'a#1')] = {'feed_id': 'f1', 'sort_key': 'a#1'}
        real = mod.get_subscription
        mod.get_subscription = lambda _user, _sid: {'user': USER, 'subscription_id': 's1', 'feed_id': 'f1'}
        try:
            status, body = call(mod, body={'subscription_id': 's1'})
        finally:
            mod.get_subscription = real
        self.assertEqual((status, body.get('code')), (404, 'unknown_subscription'))
        self.assertEqual(tables['cabal-rss-feed'].rows[('f1',)]['subscriber_count'], 1)
        self.assertEqual(len(tables['cabal-rss-item'].rows), 1)


class UpdateSubscription(unittest.TestCase):

    def test_fields_and_notify_attribute(self):
        tables = fx.reset_tables()
        mod = fx.load_handler('rss_update_subscription')
        tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'title': 'T', 'due_shard': 'active'}
        tables['cabal-rss-subscription'].rows[(USER, 's1')] = {'user': USER, 'subscription_id': 's1', 'feed_id': 'f1'}
        tables['cabal-rss-folder'].rows[(USER, 'fo')] = {'user': USER, 'folder_id': 'fo', 'name': 'F'}
        status, body = call(mod, body={'subscription_id': 's1', 'notifications_enabled': True,
                                       'ordering_mode': 'oldest_first', 'folder_id': 'fo', 'custom_title': 'Mine'})
        self.assertEqual(status, 200)
        row = tables['cabal-rss-subscription'].rows[(USER, 's1')]
        self.assertEqual((row['notify_feed_id'], row['folder_key'], row['ordering_mode']), ('f1', 'fo#s1', 'oldest_first'))
        self.assertEqual(body['subscription']['custom_title'], 'Mine')
        call(mod, body={'subscription_id': 's1', 'notifications_enabled': False, 'folder_id': ''})
        row = tables['cabal-rss-subscription'].rows[(USER, 's1')]
        self.assertNotIn('notify_feed_id', row)
        self.assertEqual(row['folder_key'], '~root#s1')
        self.assertEqual(call(mod, body={'subscription_id': 's1', 'default_styling': 'fancy'})[1]['code'],
                         'invalid_default_styling')
        self.assertEqual(call(mod, body={'subscription_id': 's1'})[1]['code'], 'nothing_to_update')
        # Per-feed remote-content default: absent rows read as 'inherit'; the
        # three modes round-trip; anything else is rejected.
        _, listed = call(mod, body={'subscription_id': 's1', 'custom_title': 'Again'})
        self.assertEqual(listed['subscription']['default_remote_content'], 'inherit')
        status, body = call(mod, body={'subscription_id': 's1', 'default_remote_content': 'show'})
        self.assertEqual((status, body['subscription']['default_remote_content']), (200, 'show'))
        self.assertEqual(tables['cabal-rss-subscription'].rows[(USER, 's1')]['default_remote_content'], 'show')
        self.assertEqual(call(mod, body={'subscription_id': 's1', 'default_remote_content': 'always'})[1]['code'],
                         'invalid_default_remote_content')
        # The sticky filter pill: a row that never set it opens on Unread;
        # the three pills round-trip; a mail-only pill name is rejected.
        self.assertEqual(listed['subscription']['default_filter'], 'unread')
        status, body = call(mod, body={'subscription_id': 's1', 'default_filter': 'favorite'})
        self.assertEqual((status, body['subscription']['default_filter']), (200, 'favorite'))
        self.assertEqual(tables['cabal-rss-subscription'].rows[(USER, 's1')]['default_filter'], 'favorite')
        self.assertEqual(call(mod, body={'subscription_id': 's1', 'default_filter': 'flagged'})[1]['code'],
                         'invalid_default_filter')

    def test_applies_only_to_a_subscription_that_still_exists(self):
        # The row is removed after the handler reads it and before it
        # writes: the handler answers 404 and writes nothing.
        tables = fx.reset_tables()
        mod = fx.load_handler('rss_update_subscription')
        subs = tables['cabal-rss-subscription']
        tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'title': 'T', 'due_shard': 'active'}
        subs.rows[(USER, 's1')] = {'user': USER, 'subscription_id': 's1', 'feed_id': 'f1'}
        read = mod.get_subscription

        def read_then_remove(user, subscription_id):
            row = read(user, subscription_id)
            del subs.rows[(user, subscription_id)]
            return row
        mod.get_subscription = read_then_remove
        status, body = call(mod, body={'subscription_id': 's1', 'notifications_enabled': True,
                                       'custom_title': 'Mine'})
        self.assertEqual((status, body['code']), (404, 'unknown_subscription'))
        self.assertEqual(subs.rows, {})

    def test_row_without_feed_id_is_unknown(self):
        tables = fx.reset_tables()
        mod = fx.load_handler('rss_update_subscription')
        subs = tables['cabal-rss-subscription']
        subs.rows[(USER, 'bare')] = {'user': USER, 'subscription_id': 'bare', 'custom_title': 'Old'}
        status, body = call(mod, body={'subscription_id': 'bare', 'custom_title': 'New'})
        self.assertEqual((status, body['code']), (404, 'unknown_subscription'))
        self.assertEqual(subs.rows[(USER, 'bare')]['custom_title'], 'Old')

    def test_other_write_failures_still_fail(self):
        tables = fx.reset_tables()
        mod = fx.load_handler('rss_update_subscription')
        subs = tables['cabal-rss-subscription']
        subs.rows[(USER, 's1')] = {'user': USER, 'subscription_id': 's1', 'feed_id': 'f1'}

        def throttled(**_kwargs):
            raise fx.ClientError({'Error': {'Code': 'ProvisionedThroughputExceededException'}}, 'UpdateItem')
        subs.update_item = throttled
        try:
            status, _ = call(mod, body={'subscription_id': 's1', 'custom_title': 'Mine'})
        finally:
            del subs.update_item
        self.assertEqual(status, 500)


class Folders(unittest.TestCase):

    def test_crud_reparent_and_cycle(self):
        tables = fx.reset_tables()
        new, upd, dele, lst = (fx.load_handler(n) for n in
                               ('rss_new_folder', 'rss_update_folder', 'rss_delete_folder', 'rss_list_subscriptions'))
        _, top = call(new, body={'name': 'Top'})
        top_id = top['folder']['folder_id']
        _, child = call(new, body={'name': 'Child', 'parent_folder_id': top_id})
        child_id = child['folder']['folder_id']
        self.assertEqual(call(new, body={'name': ''})[1]['code'], 'invalid_name')
        self.assertEqual(call(upd, body={'folder_id': top_id, 'parent_folder_id': child_id})[1]['code'], 'cyclic_folder')
        _, renamed = call(upd, body={'folder_id': child_id, 'name': 'Kid', 'display_order': 3})
        self.assertEqual((renamed['folder']['name'], renamed['folder']['display_order']), ('Kid', 3))
        # A new folder's list opens on Unread; the pill sticks per folder.
        self.assertEqual((top['folder']['default_filter'], renamed['folder']['default_filter']), ('unread', 'unread'))
        _, filtered = call(upd, body={'folder_id': child_id, 'default_filter': 'all'})
        self.assertEqual(filtered['folder']['default_filter'], 'all')
        self.assertEqual(tables['cabal-rss-folder'].rows[(USER, child_id)]['default_filter'], 'all')
        self.assertEqual(call(upd, body={'folder_id': child_id, 'default_filter': 'starred'})[1]['code'],
                         'invalid_default_filter')
        # A new folder's list opens newest first; the order sticks per folder,
        # on its own (a body carrying only the order is an update).
        self.assertEqual(top['folder']['ordering_mode'], 'newest_first')
        _, ordered = call(upd, body={'folder_id': child_id, 'ordering_mode': 'oldest_day_newest_within'})
        self.assertEqual(ordered['folder']['ordering_mode'], 'oldest_day_newest_within')
        self.assertEqual(tables['cabal-rss-folder'].rows[(USER, child_id)]['ordering_mode'],
                         'oldest_day_newest_within')
        self.assertEqual(call(upd, body={'folder_id': child_id, 'ordering_mode': 'spiral'})[1]['code'],
                         'invalid_ordering_mode')
        tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'title': 'T', 'due_shard': 'active'}
        tables['cabal-rss-subscription'].rows[(USER, 's1')] = {'user': USER, 'subscription_id': 's1', 'feed_id': 'f1',
                                                                'folder_id': child_id, 'folder_key': f'{child_id}#s1'}
        tables['cabal-rss-subscription'].rows[(USER, 's2')] = {'user': USER, 'subscription_id': 's2', 'feed_id': 'f1',
                                                                'folder_id': '~root', 'folder_key': '~root#s2'}
        _, listing = call(lst)
        self.assertEqual(len(listing['folders']), 2)
        # A row written before folders had an order (or by an OPML import)
        # reads newest first.
        tables['cabal-rss-folder'].rows[(USER, 'legacy')] = {'user': USER, 'folder_id': 'legacy', 'name': 'L'}
        _, relisted = call(lst)
        legacy = next(f for f in relisted['folders'] if f['folder_id'] == 'legacy')
        self.assertEqual(legacy['ordering_mode'], 'newest_first')
        del tables['cabal-rss-folder'].rows[(USER, 'legacy')]
        self.assertEqual(listing['subscriptions'][0]['feed']['title'], 'T')
        # A root subscription is stored with the sentinel but is '' on the wire.
        self.assertEqual({s['subscription_id']: s['folder_id'] for s in listing['subscriptions']},
                         {'s1': child_id, 's2': ''})
        del tables['cabal-rss-subscription'].rows[(USER, 's2')]
        self.assertFalse(listing['subscriptions'][0]['feed']['dead_lettered'])
        _, deleted = call(dele, body={'folder_id': child_id})
        self.assertEqual((deleted['moved_subscriptions'], deleted['parent_folder_id']), (1, top_id))
        self.assertEqual(tables['cabal-rss-subscription'].rows[(USER, 's1')]['folder_id'], top_id)
        _, deleted = call(dele, body={'folder_id': top_id})
        self.assertEqual(tables['cabal-rss-subscription'].rows[(USER, 's1')]['folder_id'], '~root')
        self.assertEqual(tables['cabal-rss-folder'].rows, {})

    def test_list_skips_row_without_feed_id(self):
        tables = fx.reset_tables()
        lst = fx.load_handler('rss_list_subscriptions')
        tables['cabal-rss-feed'].rows[('f1',)] = {'feed_id': 'f1', 'title': 'T', 'due_shard': 'active'}
        subs = tables['cabal-rss-subscription']
        subs.rows[(USER, 's1')] = {'user': USER, 'subscription_id': 's1', 'feed_id': 'f1',
                                   'folder_id': '~root', 'folder_key': '~root#s1'}
        subs.rows[(USER, 'bare')] = {'user': USER, 'subscription_id': 'bare', 'custom_title': 'x'}
        status, listing = call(lst)
        self.assertEqual(status, 200)
        self.assertEqual([s['subscription_id'] for s in listing['subscriptions']], ['s1'])

    def test_delete_folder_moves_only_subscriptions_that_still_exist(self):
        tables = fx.reset_tables()
        new, dele = (fx.load_handler(n) for n in ('rss_new_folder', 'rss_delete_folder'))
        _, made = call(new, body={'name': 'F'})
        folder_id = made['folder']['folder_id']
        subs = tables['cabal-rss-subscription']
        for sid in ('s1', 's2'):
            subs.rows[(USER, sid)] = {'user': USER, 'subscription_id': sid, 'feed_id': 'f1',
                                      'folder_id': folder_id, 'folder_key': f'{folder_id}#{sid}'}
        # A row in the folder without feed_id is not a subscription.
        subs.rows[(USER, 'bare')] = {'user': USER, 'subscription_id': 'bare',
                                     'folder_id': folder_id, 'folder_key': f'{folder_id}#bare'}
        listed = dele.list_subscriptions

        def list_then_remove_s2(user):
            rows = listed(user)
            del subs.rows[(user, 's2')]
            return rows
        dele.list_subscriptions = list_then_remove_s2
        status, body = call(dele, body={'folder_id': folder_id})
        self.assertEqual((status, body['moved_subscriptions']), (200, 1))
        self.assertEqual(subs.rows[(USER, 's1')]['folder_id'], '~root')
        self.assertNotIn((USER, 's2'), subs.rows)
        self.assertEqual(subs.rows[(USER, 'bare')]['folder_id'], folder_id)


if __name__ == '__main__':
    unittest.main()
