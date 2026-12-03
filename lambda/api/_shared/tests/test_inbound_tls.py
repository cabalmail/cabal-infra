'''Unit tests for helper.parse_inbound_tls and its place in envelope_dict:
the X-Cabal-Inbound-TLS stamp the imap tier writes at delivery
(docker/shared/cabal-transport-stamp.py, docs/inbound-tls.md) becomes the
`inbound_tls` badge model the clients render.

No pytest harness in this repo; run under the stdlib:

    python3 lambda/api/_shared/tests/test_inbound_tls.py

helper.py's third-party imports (boto3, botocore, imap_session) are faked in
sys.modules before import, so the suite needs no AWS access and never dials
an IMAP server.'''
import os
import sys
import types
import unittest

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


class EnvelopeInboundTlsTest(unittest.TestCase):
    '''envelope_dict reads the stamp from the shared header fetch.'''

    @staticmethod
    def _entry(header_fields):
        return {
            b'ENVELOPE': types.SimpleNamespace(
                date='2026-12-03 09:00:00', subject=b'A subject', from_=None, to=None,
                cc=None, bcc=None, message_id=b'<one@example.com>', in_reply_to=None),
            b'FLAGS': (),
            b'BODYSTRUCTURE': (b'text', b'plain', (b'charset', b'utf-8'),
                               None, None, b'7bit', 10, 1),
            _HEADER_KEY: header_fields,
        }

    def test_the_fetch_asks_for_the_stamp(self):
        self.assertIn('X-CABAL-INBOUND-TLS', helper.ENVELOPE_HEADER_FIELDS_KEY)
        self.assertIn(helper.ENVELOPE_HEADER_FIELDS_KEY, helper.ENVELOPE_FETCH_KEYS)

    def test_stamped_envelope_carries_the_badge(self):
        built = helper.envelope_dict(1, self._entry(
            b'X-Priority: 1\r\nX-Cabal-Inbound-TLS: none\r\n\r\n'))
        self.assertEqual(built['inbound_tls'], {"tls": False, "badge": "plaintext"})
        self.assertEqual(built['priority'], ['priority-1'])

    def test_unstamped_and_nil_envelopes_carry_none(self):
        self.assertIsNone(helper.envelope_dict(2, self._entry(b'X-Priority: 1\r\n'))['inbound_tls'])
        self.assertIsNone(helper.envelope_dict(3, self._entry(None))['inbound_tls'])


if __name__ == '__main__':
    unittest.main()
