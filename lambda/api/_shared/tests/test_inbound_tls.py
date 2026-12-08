'''Unit tests for helper.received_inbound_tls and its place in
envelope_dict: a message's Received chain becomes the `inbound_tls` badge
model the clients render (docs/inbound-tls.md).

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

_HEADER_KEY = helper.ENVELOPE_HEADER_FIELDS_KEY.encode()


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
# smtp-in under its MX name (confDOMAIN_NAME), as mail arrives from now on.
IMAP_FROM_NEW_SMTP_IN = IMAP_FROM_OLD_SMTP_IN.replace(
    'from ip-10-64-17-201.ec2.internal (', 'from smtp-in.example.net (', 1)
NEW_SMTP_IN_PLAIN = OLD_SMTP_IN_PLAIN.replace(
    'by ip-10-64-17-201.ec2.internal', 'by smtp-in.example.net')


NEW_SMTP_IN_TLS13 = (
    'Received: from mta.example.org (mta.example.org [192.0.2.9])\n'
    '\tby smtp-in.example.net (8.18.2/8.18.2) with ESMTPS id 6B46s1eX035605\n'
    '\t(version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 bits=256 verify=NO)\n'
    '\tfor <a@b.example.com>; Fri, 4 Dec 2026 06:54:07 GMT\n')

# The sender's side of a chain, below smtp-in's field, in the shapes the
# common MTAs write. A hop counts only from a publicly routable address, so
# these use addresses from large providers' published mail ranges rather
# than the documentation ranges, which are not global; names are
# placeholders.
SENDMAIL_TLS12 = (
    'Received: from relay.example.org (relay.example.org [17.58.63.10])\n'
    '\tby mta.example.org (8.18.2/8.18.2) with ESMTPS id 6B46s0aa000001\n'
    '\t(version=TLSv1.2 cipher=ECDHE-ECDSA-AES256-GCM-SHA384 bits=256 verify=NO)\n'
    '\tfor <a@b.example.com>; Fri, 4 Dec 2026 06:54:06 GMT\n')
MICROSOFT_TLS12 = (
    'Received: from DM6PR00MB0001.namprd00.prod.example.com (2603:10b6:5:3e4::12) by\n'
    ' SA1PR00MB0002.namprd00.prod.example.com (2603:10b6:806:1::5) with\n'
    ' Microsoft SMTP Server (version=TLS1_2,\n'
    ' cipher=TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384) id 15.20.8207.18; Fri, 4 Dec\n'
    ' 2026 06:54:05 +0000\n')
MICROSOFT_TLS13 = MICROSOFT_TLS12.replace('TLS1_2', 'TLS1_3').replace(
    'TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384', 'TLS_AES_256_GCM_SHA384')
MICROSOFT_NO_VERSION = (
    'Received: from DM6PR00MB0003.namprd00.prod.example.com (2603:10b6:5:3e4::13) by\n'
    ' DM6PR00MB0001.namprd00.prod.example.com (2603:10b6:5:3e4::12) with\n'
    ' Microsoft SMTP Server id 15.20.8207.18; Fri, 4 Dec 2026 06:54:04 +0000\n')
GMAIL_INJECTION = (
    'Received: by 2002:a05:6a20:9b8f:b0:1a2:3b4c:5d6e with SMTP id abc123;\n'
    '        Fri, 4 Dec 2026 06:54:03 -0800 (PST)\n')
LOOPBACK_ESMTP = (
    'Received: from localhost (localhost [127.0.0.1])\n'
    '\tby mta.example.org (Postfix) with ESMTP id 4Q1abc\n'
    '\tfor <a@b.example.com>; Fri, 4 Dec 2026 06:54:02 +0000 (UTC)\n')
PRIVATE_ESMTP = LOOPBACK_ESMTP.replace(
    'from localhost (localhost [127.0.0.1])', 'from app01.internal (app01.internal [10.20.30.40])')
PUBLIC_ESMTP = LOOPBACK_ESMTP.replace(
    'from localhost (localhost [127.0.0.1])', 'from mail.example.org (mail.example.org [40.107.22.95])')
# A client's submission: a private HELO literal, then the address the
# server saw, which is the one that counts.
CLIENT_ESMTPA = (
    'Received: from [192.168.1.5] (cpe.example.net [17.1.2.3])\n'
    '\tby mta.example.org (Postfix) with ESMTPA id 4Q1abd\n'
    '\tfor <a@b.example.com>; Fri, 4 Dec 2026 06:54:01 +0000 (UTC)\n')
# Postfix writes its TLS clause, which itself says "with cipher", before "by".
POSTFIX_TLS12 = (
    'Received: from mail.example.org (mail.example.org [40.107.22.95])\n'
    '\t(using TLSv1.2 with cipher ECDHE-RSA-AES256-GCM-SHA384 (256/256 bits))\n'
    '\t(No client certificate requested)\n'
    '\tby mta.example.org (Postfix) with ESMTPS id 4Q1abe\n'
    '\tfor <a@b.example.com>; Fri, 4 Dec 2026 06:54:00 +0000 (UTC)\n')
POSTFIX_TLS13 = POSTFIX_TLS12.replace(
    'TLSv1.2 with cipher ECDHE-RSA-AES256-GCM-SHA384 (256/256 bits)',
    'TLSv1.3 with cipher TLS_AES_256_GCM_SHA384 (256/256 bits)\n'
    '\t key-exchange X25519 server-signature RSA-PSS (2048 bits) server-digest SHA256')
EXIM_TLS12 = (
    'Received: from host.example.org ([40.107.22.96]:41234 helo=host.example.org)\n'
    '\tby mx.example.org with esmtps (TLS1.2:ECDHE_RSA_AES_256_GCM_SHA384:256)\n'
    '\t(Exim 4.90_1) (envelope-from <x@example.org>) id 1abc-0001-AB\n'
    '\tfor a@b.example.com; Fri, 04 Dec 2026 06:53:59 +0000\n')
EXIM_TLS13 = (
    'Received: from host.example.org ([40.107.22.96]:41234 helo=host.example.org)\n'
    '\tby mx.example.org with esmtps (TLS1.3) tls TLS_AES_256_GCM_SHA384\n'
    '\t(Exim 4.97) (envelope-from <x@example.org>) id 1abc-0002-AB\n'
    '\tfor a@b.example.com; Fri, 04 Dec 2026 06:53:58 +0000\n')


def _with_clause(clause):
    '''An old-smtp-in chain whose MX hop carries the given TLS clause.'''
    return _chain(IMAP_FROM_OLD_SMTP_IN, OLD_SMTP_IN_TLS12.replace(
        '(version=TLSv1.2 cipher=ECDHE-ECDSA-CHACHA20-POLY1305 bits=256 verify=NO)', clause))


def _earlier(*hops):
    '''What a TLS 1.3 delivery into smtp-in says of the given earlier hops.'''
    return helper.received_inbound_tls(
        _chain(IMAP_FROM_NEW_SMTP_IN, NEW_SMTP_IN_TLS13, *hops))['earlier']


_WEAK_12 = {"tls": True, "version": "TLSv1.2", "badge": "weak"}
_PLAINTEXT = {"tls": False, "badge": "plaintext"}


class TlsTierTest(unittest.TestCase):
    '''How a TLS clause maps to a badge.'''

    def test_tls13_has_no_badge(self):
        self.assertEqual(
            helper.received_inbound_tls(_with_clause(
                '(version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 bits=256 verify=NO)')),
            {"tls": True, "version": "TLSv1.3", "cipher": "TLS_AES_256_GCM_SHA384",
             "bits": 256, "badge": None, "earlier": None})

    def test_below_tls13_is_weak(self):
        for version in ('TLSv1.2', 'TLSv1.1', 'TLSv1', 'SSLv3'):
            with self.subTest(version=version):
                built = helper.received_inbound_tls(_with_clause(
                    f'(version={version} cipher=ECDHE-RSA-AES256-GCM-SHA384 bits=256 verify=NO)'))
                self.assertEqual(built['badge'], 'weak')
                self.assertEqual(built['version'], version)

    def test_key_size_threshold(self):
        self.assertIsNone(helper.received_inbound_tls(_with_clause(
            '(version=TLSv1.3 cipher=TLS_AES_128_GCM_SHA256 bits=128 verify=NO)'))['badge'])
        self.assertEqual(helper.received_inbound_tls(_with_clause(
            '(version=TLSv1.3 cipher=SMALL bits=112 verify=NO)'))['badge'], 'weak')

    def test_a_later_tls_version_is_not_weak(self):
        self.assertIsNone(helper.received_inbound_tls(_with_clause(
            '(version=TLSv1.4 cipher=X bits=256 verify=NO)'))['badge'])

    def test_values_sendmail_would_not_write_claim_nothing(self):
        for clause in ('(version=QUIC cipher=X bits=256 verify=NO)',
                       '(version=TLSv1.3 cipher=a;b bits=256 verify=NO)',
                       '(version=TLSv1.3 cipher=X bits=99999 verify=NO)'):
            with self.subTest(clause=clause):
                self.assertIsNone(helper.received_inbound_tls(_with_clause(clause)))


class ReceivedChainTest(unittest.TestCase):
    '''received_inbound_tls on the chains mail was delivered with.'''

    def test_old_inbound_tls12_is_weak(self):
        self.assertEqual(
            helper.received_inbound_tls(_chain(IMAP_FROM_OLD_SMTP_IN, OLD_SMTP_IN_TLS12)),
            {"tls": True, "version": "TLSv1.2", "cipher": "ECDHE-ECDSA-CHACHA20-POLY1305",
             "bits": 256, "badge": "weak", "earlier": None})

    def test_old_inbound_plaintext(self):
        self.assertEqual(
            helper.received_inbound_tls(_chain(IMAP_FROM_OLD_SMTP_IN, OLD_SMTP_IN_PLAIN)),
            {"tls": False, "badge": "plaintext", "earlier": None})

    def test_prod_to_stage_tls13_has_no_badge(self):
        built = helper.received_inbound_tls(_chain(
            IMAP_FROM_OLD_SMTP_IN_2, PROD_SMTP_OUT_TO_OLD_SMTP_IN, PROD_SMTP_OUT_LOOPBACK))
        self.assertEqual(built['version'], 'TLSv1.3')
        self.assertIsNone(built['badge'])

    def test_mail_through_renamed_smtp_in(self):
        self.assertEqual(
            helper.received_inbound_tls(_chain(IMAP_FROM_NEW_SMTP_IN, NEW_SMTP_IN_PLAIN)),
            {"tls": False, "badge": "plaintext", "earlier": None})

    def test_utf8_and_lmtp_names_for_plain_smtp(self):
        for protocol in ('UTF8SMTP', 'UTF8SMTPA', 'LMTP'):
            with self.subTest(protocol=protocol):
                hop = OLD_SMTP_IN_PLAIN.replace('with ESMTP', f'with {protocol}')
                self.assertEqual(helper.received_inbound_tls(
                    _chain(IMAP_FROM_OLD_SMTP_IN, hop))['badge'], 'plaintext')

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


class EarlierHopTest(unittest.TestCase):
    '''What the sender's side of a chain admits to.'''

    def test_weak_tls_admissions_in_each_mtas_shape(self):
        for name, hop in (('sendmail', SENDMAIL_TLS12), ('microsoft', MICROSOFT_TLS12),
                          ('postfix', POSTFIX_TLS12), ('exim', EXIM_TLS12)):
            with self.subTest(mta=name):
                self.assertEqual(_earlier(hop), _WEAK_12)

    def test_the_last_hop_is_still_reported_alongside(self):
        built = helper.received_inbound_tls(
            _chain(IMAP_FROM_NEW_SMTP_IN, NEW_SMTP_IN_TLS13, SENDMAIL_TLS12))
        self.assertEqual(built['version'], 'TLSv1.3')
        self.assertIsNone(built['badge'])
        self.assertEqual(built['earlier'], _WEAK_12)

    def test_claims_of_tls13_admit_nothing(self):
        for name, hop in (('microsoft', MICROSOFT_TLS13), ('postfix', POSTFIX_TLS13),
                          ('exim', EXIM_TLS13)):
            with self.subTest(mta=name):
                self.assertIsNone(_earlier(hop))

    def test_plaintext_from_a_public_address(self):
        self.assertEqual(_earlier(PUBLIC_ESMTP), _PLAINTEXT)
        self.assertEqual(_earlier(PUBLIC_ESMTP.replace(
            '[40.107.22.95]', '[IPv6:2603:10b6:5:3e4::12]')), _PLAINTEXT)

    def test_a_client_submitting_without_tls(self):
        # The HELO literal is private and comes first; the address the
        # server saw comes last and decides.
        self.assertEqual(_earlier(CLIENT_ESMTPA), _PLAINTEXT)

    def test_hops_that_crossed_no_shared_network_admit_nothing(self):
        # Negative controls for the address rule: the same hop from a
        # public address is plaintext (test_plaintext_from_a_public_address).
        self.assertIsNone(_earlier(LOOPBACK_ESMTP))
        self.assertIsNone(_earlier(PRIVATE_ESMTP))
        self.assertIsNone(_earlier(LOOPBACK_ESMTP.replace(
            '[127.0.0.1]', '[IPv6:::1]')))
        self.assertIsNone(_earlier(SENDMAIL_TLS12.replace('[17.58.63.10]', '[10.1.2.3]')))

    def test_a_hop_without_a_connection_admits_nothing(self):
        self.assertIsNone(_earlier(GMAIL_INJECTION))
        self.assertIsNone(_earlier('Received: (qmail 4242 invoked by uid 0); 4 Dec 2026\n'))
        self.assertIsNone(_earlier(PUBLIC_ESMTP.replace(
            ' (mail.example.org [40.107.22.95])', '')))

    def test_exim_helo_is_the_clients_word(self):
        loopback = ('Received: from localhost ([127.0.0.1]:41234 helo=[17.1.2.3])\n'
                    '\tby mx.example.org with esmtp (Exim 4.97) id 1abc-0003-AB;\n'
                    '\tFri, 04 Dec 2026 06:53:57 +0000\n')
        self.assertIsNone(_earlier(loopback))
        # Positive control: the same hop from the public address admits it.
        self.assertEqual(_earlier(loopback.replace(
            'localhost ([127.0.0.1]:41234 helo=[17.1.2.3])',
            '[17.1.2.3] (port=41234 helo=localhost)')), _PLAINTEXT)

    def test_protocols_that_name_no_session_admit_nothing(self):
        self.assertIsNone(_earlier(MICROSOFT_NO_VERSION))
        self.assertIsNone(_earlier(PUBLIC_ESMTP.replace('with ESMTP', 'with HTTP')))
        self.assertIsNone(_earlier(PUBLIC_ESMTP.replace('with ESMTP', 'with ESMTPS')))
        self.assertIsNone(_earlier(PUBLIC_ESMTP.replace('with ESMTP', 'with ESMTPSA')))

    def test_postfixs_with_cipher_is_not_the_protocol(self):
        # Postfix's clause comes before "by" and says "with cipher". With
        # its version hidden, the protocol decides, and the protocol is the
        # "with" after "by", not the clause's.
        unversioned = POSTFIX_TLS12.replace('using TLSv1.2 with', 'using (hidden) with')
        self.assertIsNone(_earlier(unversioned))
        self.assertEqual(_earlier(unversioned.replace('with ESMTPS', 'with ESMTP')), _PLAINTEXT)

    def test_a_hostname_is_not_a_version(self):
        self.assertIsNone(_earlier(
            SENDMAIL_TLS12.replace('relay.example.org (relay.example.org', 'tls1.example.org (tls1.example.org')
            .replace('\t(version=TLSv1.2 cipher=ECDHE-ECDSA-AES256-GCM-SHA384 bits=256 verify=NO)\n', '')))

    def test_versions_are_written_one_way(self):
        for wire, written in (('TLS1_0', 'TLSv1.0'), ('TLS1_1', 'TLSv1.1'), ('TLS1_2', 'TLSv1.2')):
            with self.subTest(wire=wire):
                self.assertEqual(_earlier(MICROSOFT_TLS12.replace('TLS1_2', wire))['version'], written)
        for wire, written in (('TLSv1', 'TLSv1.0'), ('SSLv3', 'SSLv3')):
            with self.subTest(wire=wire):
                self.assertEqual(_earlier(SENDMAIL_TLS12.replace('TLSv1.2', wire))['version'], written)

    def test_the_worst_admission_wins(self):
        tls10 = MICROSOFT_TLS12.replace('TLS1_2', 'TLS1_0')
        self.assertEqual(_earlier(SENDMAIL_TLS12, tls10, POSTFIX_TLS13)['version'], 'TLSv1.0')
        self.assertEqual(_earlier(tls10, SENDMAIL_TLS12)['version'], 'TLSv1.0')
        self.assertEqual(_earlier(SENDMAIL_TLS12, PUBLIC_ESMTP, tls10), _PLAINTEXT)
        self.assertEqual(_earlier(SENDMAIL_TLS12.replace('TLSv1.2', 'SSLv3'), tls10)['version'], 'SSLv3')

    def test_a_good_claim_does_not_hide_a_bad_one(self):
        self.assertEqual(_earlier(MICROSOFT_TLS13, LOOPBACK_ESMTP, SENDMAIL_TLS12, GMAIL_INJECTION),
                         _WEAK_12)

    def test_a_plaintext_last_hop_carries_earlier_admissions(self):
        built = helper.received_inbound_tls(
            _chain(IMAP_FROM_NEW_SMTP_IN, NEW_SMTP_IN_PLAIN, SENDMAIL_TLS12))
        self.assertEqual(built['badge'], 'plaintext')
        self.assertEqual(built['earlier'], _WEAK_12)

    def test_an_earlier_field_cut_by_the_window_is_not_read(self):
        # "with ESMTPS" cut to "with ESMTP" must not read as plaintext.
        hop = PUBLIC_ESMTP.replace('with ESMTP', 'with ESMTPS')
        hop = hop[:hop.index('S id 4Q1abc')]
        raw = _chain(IMAP_FROM_NEW_SMTP_IN, NEW_SMTP_IN_TLS13, hop)
        with mock.patch.object(helper, 'ENVELOPE_RECEIVED_LIMIT', len(raw)):
            self.assertIsNone(helper.received_inbound_tls(raw)['earlier'])
        # Positive control: the same bytes, not at the window's edge, do read.
        self.assertEqual(helper.received_inbound_tls(raw)['earlier'], _PLAINTEXT)

    def test_internal_mail_reads_no_earlier_hops(self):
        self.assertIsNone(helper.received_inbound_tls(
            _chain(IMAP_FROM_SMTP_OUT, SMTP_OUT_LOOPBACK, PUBLIC_ESMTP)))


class EnvelopeInboundTlsTest(unittest.TestCase):
    '''envelope_dict reads inbound_tls from the partial Received section.'''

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

    def test_the_fetch_asks_for_the_chain(self):
        self.assertIn(helper.ENVELOPE_RECEIVED_FETCH, helper.ENVELOPE_FETCH_KEYS)
        self.assertTrue(helper.ENVELOPE_RECEIVED_FETCH.endswith(
            f'<0.{helper.ENVELOPE_RECEIVED_LIMIT}>'))

    def test_inbound_envelope_carries_the_badge(self):
        built = helper.envelope_dict(1, self._entry(
            b'X-Priority: 1\r\n', _chain(IMAP_FROM_OLD_SMTP_IN, OLD_SMTP_IN_TLS12)))
        self.assertEqual(built['inbound_tls']['badge'], 'weak')
        self.assertEqual(built['priority'], ['priority-1'])

    def test_inbound_envelope_carries_earlier_admissions(self):
        built = helper.envelope_dict(7, self._entry(
            b'', _chain(IMAP_FROM_NEW_SMTP_IN, NEW_SMTP_IN_TLS13, MICROSOFT_TLS12)))
        self.assertIsNone(built['inbound_tls']['badge'])
        self.assertEqual(built['inbound_tls']['earlier'], _WEAK_12)

    def test_a_sender_supplied_header_is_not_read(self):
        # Nothing writes X-Cabal-Inbound-TLS; a copy in the message is the
        # sender's, and the chain alone decides.
        built = helper.envelope_dict(2, self._entry(
            b'X-Cabal-Inbound-TLS: none\r\n',
            _chain(IMAP_FROM_OLD_SMTP_IN_2, PROD_SMTP_OUT_TO_OLD_SMTP_IN)))
        self.assertIsNone(built['inbound_tls']['badge'])
        self.assertNotIn('INBOUND-TLS', helper.ENVELOPE_HEADER_FIELDS_KEY)

    def test_internal_and_empty_envelopes_carry_none(self):
        self.assertIsNone(helper.envelope_dict(3, self._entry(b'X-Priority: 1\r\n'))['inbound_tls'])
        self.assertIsNone(helper.envelope_dict(4, self._entry(None))['inbound_tls'])
        self.assertIsNone(helper.envelope_dict(5, self._entry(
            None, _chain(IMAP_FROM_SMTP_OUT, SMTP_OUT_LOOPBACK)))['inbound_tls'])

    def test_a_missing_chain_key_is_tolerated(self):
        entry = self._entry(b'')
        del entry[helper.ENVELOPE_RECEIVED_KEY]
        self.assertIsNone(helper.envelope_dict(6, entry)['inbound_tls'])


if __name__ == '__main__':
    unittest.main()
