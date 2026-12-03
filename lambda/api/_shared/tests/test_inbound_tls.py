'''Unit tests for helper.parse_inbound_tls, its Received-chain fallback
received_inbound_tls, and their place in envelope_dict: the
X-Cabal-Inbound-TLS stamp the imap tier writes at delivery
(docker/shared/cabal-transport-stamp.py, docs/inbound-tls.md), or for older
mail the top of the Received chain, becomes the `inbound_tls` badge model the
clients render.

No pytest harness in this repo; run under the stdlib:

    python3 lambda/api/_shared/tests/test_inbound_tls.py

helper.py's third-party imports (boto3, botocore, imap_session) are faked in
sys.modules before import, so the suite needs no AWS access and never dials
an IMAP server.'''
import os
import sys
import types
import unittest
from unittest import mock

os.environ.setdefault('AWS_REGION', 'us-east-1')
os.environ.setdefault('CONTROL_DOMAIN', 'test.example.com')

_SHARED = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, _SHARED)


class _FakeSSMExceptions:
    class ParameterNotFound(Exception):
        pass


class _FakeSSM:
    exceptions = _FakeSSMExceptions

    def get_parameter(self, Name=None, **_kwargs):  # pylint: disable=invalid-name
        if Name == '/cabal/maintenance/imap':
            raise _FakeSSMExceptions.ParameterNotFound()
        return {"Parameter": {"Value": "fake-master-password"}}


class _FakeResource:
    def Table(self, _name):  # pylint: disable=invalid-name
        return types.SimpleNamespace()


_boto3 = types.ModuleType("boto3")
_boto3.resource = lambda _name, **_kw: _FakeResource()
_boto3.client = lambda name, **_kw: _FakeSSM() if name == 'ssm' else types.SimpleNamespace()
_boto3.session = types.SimpleNamespace(Config=lambda **_kw: None)
sys.modules.setdefault('boto3', _boto3)

_botocore = types.ModuleType("botocore")
_botocore_exceptions = types.ModuleType("botocore.exceptions")


class _ClientError(Exception):
    pass


_botocore_exceptions.ClientError = _ClientError
_botocore.exceptions = _botocore_exceptions
sys.modules.setdefault('botocore', _botocore)
sys.modules.setdefault('botocore.exceptions', _botocore_exceptions)

_imap_session = types.ModuleType("imap_session")
_imap_session.open_imap_client = lambda *_a, **_kw: None
sys.modules.setdefault('imap_session', _imap_session)


import helper  # noqa: E402  pylint: disable=wrong-import-position
from email.parser import HeaderParser  # noqa: E402  pylint: disable=wrong-import-position,wrong-import-order

_HEADER_KEY = helper.ENVELOPE_HEADER_FIELDS_KEY.encode()


def _parse(stamp):
    return helper.parse_inbound_tls(
        HeaderParser().parsestr(f'X-Cabal-Inbound-TLS: {stamp}\r\n'))


class ParseInboundTlsTest(unittest.TestCase):
    '''The stamp's three outcomes, and what is not a stamp.'''

    def test_plaintext_is_a_red_badge(self):
        self.assertEqual(_parse('none'), {"tls": False, "badge": "plaintext"})

    def test_tls13_has_no_badge(self):
        self.assertEqual(
            _parse('version=TLSv1.3; cipher=TLS_AES_256_GCM_SHA384; bits=256'),
            {"tls": True, "version": "TLSv1.3", "cipher": "TLS_AES_256_GCM_SHA384",
             "bits": 256, "badge": None})

    def test_below_tls13_is_weak(self):
        for version in ('TLSv1.2', 'TLSv1.1', 'TLSv1', 'SSLv3'):
            with self.subTest(version=version):
                parsed = _parse(f'version={version}; cipher=ECDHE-RSA-AES256-GCM-SHA384; bits=256')
                self.assertEqual(parsed['badge'], 'weak')
                self.assertEqual(parsed['version'], version)

    def test_short_keys_are_weak_even_on_tls13(self):
        self.assertEqual(
            _parse('version=TLSv1.3; cipher=TLS_AES_128_GCM_SHA256; bits=128')['badge'], None)
        self.assertEqual(
            _parse('version=TLSv1.3; cipher=SOMETHING_SMALL; bits=112')['badge'], 'weak')

    def test_a_later_tls_version_is_not_weak(self):
        self.assertIsNone(_parse('version=TLSv1.4; cipher=X; bits=256')['badge'])

    def test_folded_stamp_is_read(self):
        parsed = helper.parse_inbound_tls(HeaderParser().parsestr(
            'X-Cabal-Inbound-TLS: version=TLSv1.2;\r\n cipher=AES; bits=256\r\n'))
        self.assertEqual(parsed['badge'], 'weak')

    def test_no_stamp_is_none(self):
        self.assertIsNone(helper.parse_inbound_tls(HeaderParser().parsestr('Subject: x\r\n')))

    def test_unrecognised_stamps_are_none(self):
        for stamp in ('None', 'plaintext', 'version=TLSv1.3', 'version=TLSv1.3; bits=256',
                      'version=TLSv1.3; cipher=a;b; bits=256', 'version=QUIC; cipher=X; bits=256',
                      'version=TLSv1.3; cipher=X; bits=256; extra=1'):
            with self.subTest(stamp=stamp):
                self.assertIsNone(_parse(stamp))


# Received chains as Dovecot returns the partial section (CRLF, folded),
# shaped on what stage delivered; hostnames and addresses are placeholders.
def _chain(*fields):
    return ''.join(fields).replace('\n', '\r\n').encode()


IMAP_FROM_OLD_SMTP_IN = (
    'Received: from ip-10-64-17-201.ec2.internal (ip-10-64-17-201.ec2.internal [10.64.17.201])\n'
    '\tby ip-10-64-19-172.ec2.internal (8.18.2/8.18.2) with ESMTPS id 681GA7EP014614\n'
    '\t(version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 bits=256 verify=NO)\n'
    '\tfor <a@b.example.com>; Tue, 1 Sep 2026 16:10:07 GMT\n')
OLD_SMTP_IN_TLS12 = (
    'Received: from probe.invalid (h.example.org [192.0.2.7] (may be forged))\n'
    '\tby ip-10-64-17-201.ec2.internal (8.18.2/8.18.2) with ESMTPS id 681GA1FB006277\n'
    '\t(version=TLSv1.2 cipher=ECDHE-ECDSA-CHACHA20-POLY1305 bits=256 verify=NO)\n'
    '\tfor <a@b.example.com>; Tue, 1 Sep 2026 16:10:07 GMT\n')
OLD_SMTP_IN_PLAIN = (
    'Received: from mta.example.org (mta.example.org [192.0.2.9])\n'
    '\tby ip-10-64-17-201.ec2.internal (8.18.2/8.18.2) with ESMTP id 681GA1FB006278\n'
    '\tfor <a@b.example.com>; Tue, 1 Sep 2026 16:10:07 GMT\n')
# Prod's smtp-out delivering to stage over the internet (2026-09-29).
IMAP_FROM_OLD_SMTP_IN_2 = (
    'Received: from ip-10-64-17-131.ec2.internal (ip-10-64-17-131.ec2.internal [10.64.17.131])\n'
    '\tby ip-10-64-28-224.ec2.internal (8.18.2/8.18.2) with ESMTPS id 68T2c061009502\n'
    '\t(version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 bits=256 verify=NO)\n'
    '\tfor <a@b.example.com>; Tue, 29 Sep 2026 02:38:00 GMT\n')
PROD_SMTP_OUT_TO_OLD_SMTP_IN = (
    'Received: from smtp-out.example.net (smtp.example.net [192.0.2.10])\n'
    '\tby ip-10-64-17-131.ec2.internal (8.18.2/8.18.2) with ESMTPS id 68T2bsxl004181\n'
    '\t(version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 bits=256 verify=NO)\n'
    '\tfor <a@b.example.com>; Tue, 29 Sep 2026 02:37:59 GMT\n')
PROD_SMTP_OUT_LOOPBACK = (
    'Received: from ip-10-0-13-112.ec2.internal (localhost [127.0.0.1])\n'
    '\tby smtp-out.example.net (8.18.2/8.18.2) with ESMTP id 68T2bnJP085276\n'
    '\tfor <a@b.example.com>; Tue, 29 Sep 2026 02:37:49 GMT\n')
# Mail between two Cabalmail addresses: smtp-out relays it straight to imap,
# and the hop below is smtp-out's loopback, plaintext by design.
IMAP_FROM_SMTP_OUT = (
    'Received: from smtp-out.example.net (ip-10-64-1-79.ec2.internal [10.64.1.79])\n'
    '\tby ip-10-64-45-62.ec2.internal (8.18.2/8.18.2) with ESMTPS id 67I6Yqts000707\n'
    '\t(version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 bits=256 verify=NO)\n'
    '\tfor <a@b.example.com>; Tue, 18 Aug 2026 06:34:52 GMT\n')
SMTP_OUT_LOOPBACK = (
    'Received: from ip-10-64-1-79.ec2.internal (localhost [127.0.0.1])\n'
    '\tby smtp-out.example.net (8.18.2/8.18.2) with ESMTP id 67I6YpMk003274\n'
    '\tfor <a@b.example.com>; Tue, 18 Aug 2026 06:34:51 GMT\n')
# smtp-in under its MX name, delivered by an imap without the stamp filter
# (the deploy window, or a failed filter).
IMAP_FROM_NEW_SMTP_IN = IMAP_FROM_OLD_SMTP_IN.replace(
    'from ip-10-64-17-201.ec2.internal (', 'from smtp-in.example.net (', 1)
NEW_SMTP_IN_PLAIN = OLD_SMTP_IN_PLAIN.replace(
    'by ip-10-64-17-201.ec2.internal', 'by smtp-in.example.net')


class ReceivedFallbackTest(unittest.TestCase):
    '''received_inbound_tls on the chains mail was delivered with.'''

    def test_old_inbound_tls12_is_weak(self):
        self.assertEqual(
            helper.received_inbound_tls(_chain(IMAP_FROM_OLD_SMTP_IN, OLD_SMTP_IN_TLS12)),
            {"tls": True, "version": "TLSv1.2", "cipher": "ECDHE-ECDSA-CHACHA20-POLY1305",
             "bits": 256, "badge": "weak"})

    def test_old_inbound_plaintext(self):
        self.assertEqual(
            helper.received_inbound_tls(_chain(IMAP_FROM_OLD_SMTP_IN, OLD_SMTP_IN_PLAIN)),
            {"tls": False, "badge": "plaintext"})

    def test_prod_to_stage_tls13_has_no_badge(self):
        built = helper.received_inbound_tls(_chain(
            IMAP_FROM_OLD_SMTP_IN_2, PROD_SMTP_OUT_TO_OLD_SMTP_IN, PROD_SMTP_OUT_LOOPBACK))
        self.assertEqual(built['version'], 'TLSv1.3')
        self.assertIsNone(built['badge'])

    def test_unstamped_mail_through_renamed_smtp_in(self):
        self.assertEqual(
            helper.received_inbound_tls(_chain(IMAP_FROM_NEW_SMTP_IN, NEW_SMTP_IN_PLAIN)),
            {"tls": False, "badge": "plaintext"})

    def test_internal_mail_has_no_badge(self):
        # Negative control for the hop rule: reading the second field
        # without it would call smtp-out's loopback hop plaintext.
        self.assertIsNone(helper.received_inbound_tls(_chain(IMAP_FROM_SMTP_OUT, SMTP_OUT_LOOPBACK)))

    def test_other_regions_task_hostnames(self):
        chain = _chain(IMAP_FROM_OLD_SMTP_IN, OLD_SMTP_IN_PLAIN).replace(
            b'.ec2.internal', b'.us-west-2.compute.internal')
        self.assertEqual(helper.received_inbound_tls(chain)['badge'], 'plaintext')

    def test_imported_mail_is_not_read(self):
        chain = _chain(
            'Received: from mail-sor-f41.google.com (mail-sor-f41.google.com. [209.85.220.41])\n'
            '\tby mx.google.com with SMTPS id abc\n\tfor <a@example.com>;\n',
            'Received: by mail-sor-f41.google.com with SMTP id def\n\tfor <a@example.com>;\n')
        self.assertIsNone(helper.received_inbound_tls(chain))

    def test_relay_must_have_written_the_next_field(self):
        chain = _chain(IMAP_FROM_OLD_SMTP_IN, OLD_SMTP_IN_PLAIN.replace(
            'by ip-10-64-17-201.ec2.internal', 'by ip-10-64-17-202.ec2.internal'))
        self.assertIsNone(helper.received_inbound_tls(chain))

    def test_imap_must_be_the_receiver(self):
        chain = _chain(IMAP_FROM_OLD_SMTP_IN.replace(
            'by ip-10-64-19-172.ec2.internal', 'by mx.example.org'), OLD_SMTP_IN_PLAIN)
        self.assertIsNone(helper.received_inbound_tls(chain))

    def test_local_injection_is_not_read(self):
        local = ('Received: (from user@localhost)\n'
                 '\tby ip-10-64-19-172.ec2.internal (8.18.2/8.18.2/Submit) id X\n')
        self.assertIsNone(helper.received_inbound_tls(_chain(local, OLD_SMTP_IN_PLAIN)))

    def test_tls_protocol_without_a_clause_claims_nothing(self):
        hop = OLD_SMTP_IN_TLS12.replace(
            '\t(version=TLSv1.2 cipher=ECDHE-ECDSA-CHACHA20-POLY1305 bits=256 verify=NO)\n', '')
        self.assertIsNone(helper.received_inbound_tls(_chain(IMAP_FROM_OLD_SMTP_IN, hop)))

    def test_a_field_cut_by_the_partial_window_is_not_read(self):
        # "with ESMTPS" cut to "with ESMTP" must not read as plaintext.
        hop = OLD_SMTP_IN_TLS12[:OLD_SMTP_IN_TLS12.index('S id 681GA1FB006277')]
        raw = _chain(IMAP_FROM_OLD_SMTP_IN, hop)
        with mock.patch.object(helper, 'ENVELOPE_RECEIVED_LIMIT', len(raw)):
            self.assertIsNone(helper.received_inbound_tls(raw))
        # Positive control: the same bytes, not at the window's edge, do read.
        self.assertEqual(helper.received_inbound_tls(raw)['badge'], 'plaintext')

    def test_empty_and_nil_sections(self):
        self.assertIsNone(helper.received_inbound_tls(None))
        self.assertIsNone(helper.received_inbound_tls(b''))
        self.assertIsNone(helper.received_inbound_tls(_chain(IMAP_FROM_OLD_SMTP_IN)))


class EnvelopeInboundTlsTest(unittest.TestCase):
    '''envelope_dict reads the stamp, and the Received chain without one.'''

    @staticmethod
    def _entry(header_fields, received=None):
        return {
            b'ENVELOPE': types.SimpleNamespace(
                date='2026-12-03 09:00:00', subject=b'A subject', from_=None, to=None,
                cc=None, bcc=None, message_id=b'<one@example.com>', in_reply_to=None),
            b'FLAGS': (),
            b'BODYSTRUCTURE': (b'text', b'plain', (b'charset', b'utf-8'),
                               None, None, b'7bit', 10, 1),
            _HEADER_KEY: header_fields,
            helper.ENVELOPE_RECEIVED_KEY: received,
        }

    def test_the_fetch_asks_for_the_stamp_and_the_chain(self):
        self.assertIn('X-CABAL-INBOUND-TLS', helper.ENVELOPE_HEADER_FIELDS_KEY)
        self.assertIn(helper.ENVELOPE_HEADER_FIELDS_KEY, helper.ENVELOPE_FETCH_KEYS)
        self.assertIn(helper.ENVELOPE_RECEIVED_FETCH, helper.ENVELOPE_FETCH_KEYS)
        self.assertTrue(helper.ENVELOPE_RECEIVED_FETCH.endswith(
            f'<0.{helper.ENVELOPE_RECEIVED_LIMIT}>'))

    def test_stamped_envelope_carries_the_badge(self):
        built = helper.envelope_dict(1, self._entry(
            b'X-Priority: 1\r\nX-Cabal-Inbound-TLS: none\r\n\r\n'))
        self.assertEqual(built['inbound_tls'], {"tls": False, "badge": "plaintext"})
        self.assertEqual(built['priority'], ['priority-1'])

    def test_the_stamp_wins_over_the_chain(self):
        built = helper.envelope_dict(2, self._entry(
            b'X-Cabal-Inbound-TLS: none\r\n\r\n',
            _chain(IMAP_FROM_OLD_SMTP_IN_2, PROD_SMTP_OUT_TO_OLD_SMTP_IN)))
        self.assertEqual(built['inbound_tls']['badge'], 'plaintext')

    def test_unstamped_envelope_falls_back_to_the_chain(self):
        built = helper.envelope_dict(3, self._entry(
            b'X-Priority: 1\r\n', _chain(IMAP_FROM_OLD_SMTP_IN, OLD_SMTP_IN_TLS12)))
        self.assertEqual(built['inbound_tls']['badge'], 'weak')

    def test_neither_gives_none(self):
        self.assertIsNone(helper.envelope_dict(4, self._entry(b'X-Priority: 1\r\n'))['inbound_tls'])
        self.assertIsNone(helper.envelope_dict(5, self._entry(None))['inbound_tls'])
        self.assertIsNone(helper.envelope_dict(6, self._entry(
            None, _chain(IMAP_FROM_SMTP_OUT, SMTP_OUT_LOOPBACK)))['inbound_tls'])

    def test_a_missing_chain_key_is_tolerated(self):
        entry = self._entry(b'')
        del entry[helper.ENVELOPE_RECEIVED_KEY]
        self.assertIsNone(helper.envelope_dict(7, entry)['inbound_tls'])


if __name__ == '__main__':
    unittest.main()
