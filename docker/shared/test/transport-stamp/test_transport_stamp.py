'''Unit tests for cabal-transport-stamp.py, the procmail header filter that
records the TLS session of the internet hop into smtp-in.

Run from the repo root (CI: lint.yml python job):
    python3 -m unittest discover -s docker/shared/test/transport-stamp -p "test_*.py"

The Received fields below follow what stage delivered on 2026-12-03 (the
hostnames and addresses are placeholders).
'''
import importlib.util
import os
import subprocess
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, '..', '..', 'cabal-transport-stamp.py')

spec = importlib.util.spec_from_file_location('cabal_transport_stamp', SCRIPT)
stamp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stamp)

IMAP_HOP_FROM_SMTP_IN = (
    b'Received: from smtp-in.example.net (ip-10-64-17-201.ec2.internal [10.64.17.201])\n'
    b'\tby ip-10-64-19-172.ec2.internal (8.18.2/8.18.2) with ESMTPS id 681GA7EP014614\n'
    b'\t(version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 bits=256 verify=NO)\n'
    b'\tfor <a@b.example.com>; Tue, 1 Sep 2026 16:10:07 GMT\n')
MX_HOP_TLS12 = (
    b'Received: from probe.invalid (h.example.org [192.0.2.7] (may be forged))\n'
    b'\tby smtp-in.example.net (8.18.2/8.18.2) with ESMTPS id 681GA1FB006277\n'
    b'\t(version=TLSv1.2 cipher=ECDHE-ECDSA-CHACHA20-POLY1305 bits=256 verify=NO)\n'
    b'\tfor <a@b.example.com>; Tue, 1 Sep 2026 16:10:07 GMT\n')
MX_HOP_TLS13 = (
    b'Received: from mta.example.org (mta.example.org [192.0.2.8])\n'
    b'\tby smtp-in.example.net (8.18.2/8.18.2) with ESMTPS id 68T2bsxl004181\n'
    b'\t(version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 bits=256 verify=NO)\n'
    b'\tfor <a@b.example.com>; Tue, 29 Sep 2026 02:37:59 GMT\n')
MX_HOP_PLAIN = (
    b'Received: from mta.example.org (mta.example.org [192.0.2.9])\n'
    b'\tby smtp-in.example.net (8.18.2/8.18.2) with ESMTP id 68T2bsxl004182\n'
    b'\tfor <a@b.example.com>; Tue, 29 Sep 2026 02:37:59 GMT\n')
# Mail between two Cabalmail addresses: smtp-out relays it straight to
# imap, and the hop below is smtp-out's own loopback, plaintext by design.
IMAP_HOP_FROM_SMTP_OUT = (
    b'Received: from smtp-out.example.net (ip-10-64-1-79.ec2.internal [10.64.1.79])\n'
    b'\tby ip-10-64-45-62.ec2.internal (8.18.2/8.18.2) with ESMTPS id 67I6Yqts000707\n'
    b'\t(version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 bits=256 verify=NO)\n'
    b'\tfor <a@b.example.com>; Tue, 18 Aug 2026 06:34:52 GMT\n')
SMTP_OUT_LOOPBACK = (
    b'Received: from ip-10-64-1-79.ec2.internal (localhost [127.0.0.1])\n'
    b'\tby smtp-out.example.net (8.18.2/8.18.2) with ESMTP id 67I6YpMk003274\n'
    b'\tfor <a@b.example.com>; Tue, 18 Aug 2026 06:34:51 GMT\n')
REST = b'Subject: hi\nFrom: x@example.org\n\n'


def stamped(data):
    '''The X-Cabal-Inbound-TLS values in a filtered header block.'''
    _, fields, _ = stamp.split_header(stamp.stamp_header(data))
    return [stamp.unfold(raw) for raw in fields
            if stamp.field_name(raw) == b'x-cabal-inbound-tls']


class InboundStampTest(unittest.TestCase):
    def test_tls12_hop_is_recorded(self):
        self.assertEqual(
            stamped(IMAP_HOP_FROM_SMTP_IN + MX_HOP_TLS12 + REST),
            ['version=TLSv1.2; cipher=ECDHE-ECDSA-CHACHA20-POLY1305; bits=256'])

    def test_tls13_hop_is_recorded(self):
        self.assertEqual(
            stamped(IMAP_HOP_FROM_SMTP_IN + MX_HOP_TLS13 + REST),
            ['version=TLSv1.3; cipher=TLS_AES_256_GCM_SHA384; bits=256'])

    def test_plaintext_hop_is_none(self):
        self.assertEqual(stamped(IMAP_HOP_FROM_SMTP_IN + MX_HOP_PLAIN + REST), ['none'])

    def test_reads_the_mx_hop_not_the_internal_relay(self):
        # Negative control for the hop choice: the imap hop above is TLS 1.3,
        # so reading the wrong Received would hide the TLS 1.2 session.
        self.assertNotIn('TLSv1.3', stamped(IMAP_HOP_FROM_SMTP_IN + MX_HOP_TLS12 + REST)[0])

    def test_internal_mail_gets_no_stamp(self):
        # smtp-out's loopback hop is plaintext; reading it as the MX hop
        # would paint every Cabalmail-to-Cabalmail message red.
        self.assertEqual(stamped(IMAP_HOP_FROM_SMTP_OUT + SMTP_OUT_LOOPBACK + REST), [])

    def test_forged_stamp_is_removed_from_internal_mail(self):
        data = (IMAP_HOP_FROM_SMTP_OUT + SMTP_OUT_LOOPBACK
                + b'X-Cabal-Inbound-TLS: none\n' + REST)
        self.assertEqual(stamped(data), [])

    def test_forged_stamp_is_replaced_on_inbound_mail(self):
        data = (IMAP_HOP_FROM_SMTP_IN + MX_HOP_TLS13
                + b'x-cabal-inbound-tls: none\n' + REST)
        self.assertEqual(
            stamped(data), ['version=TLSv1.3; cipher=TLS_AES_256_GCM_SHA384; bits=256'])

    def test_forged_mx_hop_below_a_local_injection_is_ignored(self):
        # Mail injected on the imap tier itself: its top Received is not
        # from smtp-in, so the sender-written field below cannot be read.
        local = (b'Received: (from user@localhost)\n'
                 b'\tby ip-10-64-19-172.ec2.internal (8.18.2/8.18.2/Submit) id X\n')
        self.assertEqual(stamped(local + MX_HOP_PLAIN + REST), [])

    def test_relay_and_mx_hosts_must_match(self):
        other = MX_HOP_PLAIN.replace(b'by smtp-in.example.net', b'by smtp-in.example.org')
        self.assertEqual(stamped(IMAP_HOP_FROM_SMTP_IN + other + REST), [])

    def test_too_few_received_fields(self):
        self.assertEqual(stamped(IMAP_HOP_FROM_SMTP_IN + REST), [])
        self.assertEqual(stamped(REST), [])

    def test_tls_protocol_without_readable_clause_claims_nothing(self):
        unreadable = MX_HOP_TLS13.replace(b'\t(version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384'
                                          b' bits=256 verify=NO)\n', b'')
        self.assertEqual(stamped(IMAP_HOP_FROM_SMTP_IN + unreadable + REST), [])

    def test_unexpected_characters_are_not_copied(self):
        odd = MX_HOP_TLS13.replace(b'cipher=TLS_AES_256_GCM_SHA384', b'cipher=a;b=c')
        self.assertEqual(stamped(IMAP_HOP_FROM_SMTP_IN + odd + REST), [])


class HeaderShapeTest(unittest.TestCase):
    def test_from_line_stays_first_and_everything_else_survives(self):
        data = (b'From sender@example.org Thu Dec  3 10:00:00 2026\n'
                + IMAP_HOP_FROM_SMTP_IN + MX_HOP_TLS13 + REST)
        out = stamp.stamp_header(data)
        self.assertTrue(out.startswith(
            b'From sender@example.org Thu Dec  3 10:00:00 2026\nX-Cabal-Inbound-TLS: '))
        self.assertTrue(out.endswith(IMAP_HOP_FROM_SMTP_IN + MX_HOP_TLS13 + REST))

    def test_unstamped_header_is_byte_identical(self):
        data = IMAP_HOP_FROM_SMTP_OUT + SMTP_OUT_LOOPBACK + REST
        self.assertEqual(stamp.stamp_header(data), data)

    def test_idempotent(self):
        data = IMAP_HOP_FROM_SMTP_IN + MX_HOP_TLS12 + REST
        once = stamp.stamp_header(data)
        self.assertEqual(stamp.stamp_header(once), once)

    def test_crlf_header(self):
        data = (IMAP_HOP_FROM_SMTP_IN + MX_HOP_PLAIN + REST).replace(b'\n', b'\r\n')
        out = stamp.stamp_header(data)
        self.assertTrue(out.startswith(b'X-Cabal-Inbound-TLS: none\r\n'))
        self.assertTrue(out.endswith(b'\r\n\r\n'))

    def test_header_without_terminator(self):
        data = IMAP_HOP_FROM_SMTP_IN + MX_HOP_PLAIN + b'Subject: hi\n'
        self.assertEqual(stamp.stamp_header(data),
                         b'X-Cabal-Inbound-TLS: none\n' + data)

    def test_runs_as_a_filter(self):
        data = IMAP_HOP_FROM_SMTP_IN + MX_HOP_PLAIN + REST
        result = subprocess.run([sys.executable, SCRIPT], input=data,
                                capture_output=True, check=True)
        self.assertEqual(result.stdout, b'X-Cabal-Inbound-TLS: none\n' + data)


if __name__ == '__main__':
    unittest.main()
