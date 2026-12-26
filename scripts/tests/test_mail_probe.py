#!/usr/bin/env python3
"""Unit tests for the pure helpers in .github/scripts/mail-probe.py.

    python3 -m unittest discover -s scripts/tests -p "test_*.py"

No network: the Cognito, API, SMTP, SES and SSM paths are exercised by the
mail-probe job itself against a live environment (docs/mail-probe.md); the
socket and the aws CLI are replaced where a test needs one.
"""

import errno
import importlib.util
import json
import os
import socket
import unittest
from email.parser import HeaderParser
from unittest import mock

_HERE = os.path.dirname(os.path.abspath(__file__))
_SCRIPT = os.path.join(_HERE, "..", "..", ".github", "scripts", "mail-probe.py")
_spec = importlib.util.spec_from_file_location("mail_probe", _SCRIPT)
probe = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(probe)


class TotpTests(unittest.TestCase):
    # RFC 6238 appendix B: the ASCII secret "12345678901234567890", SHA-1.
    SECRET = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

    def test_rfc6238_vectors(self):
        self.assertEqual(probe.totp_code(self.SECRET, now=59), "287082")
        self.assertEqual(probe.totp_code(self.SECRET, now=1111111109), "081804")
        self.assertEqual(probe.totp_code(self.SECRET, now=1234567890), "005924")

    def test_tolerates_spaces_lowercase_and_missing_padding(self):
        spaced = "gezd gnbv gy3t qojq gezd gnbv gy3t qojq"
        self.assertEqual(probe.totp_code(spaced, now=59), "287082")


class ParseMxTests(unittest.TestCase):
    def test_orders_by_preference_and_normalizes_hosts(self):
        out = "20 backup.example.net.\n10 SMTP-IN.example.net.\n"
        self.assertEqual(probe.parse_mx(out), ["smtp-in.example.net", "backup.example.net"])

    def test_ignores_noise(self):
        self.assertEqual(probe.parse_mx(";; connection timed out; no servers could be reached\n"), [])
        self.assertEqual(probe.parse_mx(""), [])


class ProbeUidsTests(unittest.TestCase):
    ENVELOPES = {
        7: {"subject": "[ci-probe] api 123.1"},
        8: {"subject": "[ci-probe] mx 123.1"},
        9: {"subject": "Re: [ci-probe] api 123.1"},
        10: {"subject": "Weekly digest"},
        11: {},
    }

    def test_exact_subjects(self):
        self.assertEqual(probe.probe_uids(self.ENVELOPES, {"[ci-probe] api 123.1"}),
                         {7: "[ci-probe] api 123.1"})

    def test_prefix_sweep_never_matches_replies_or_other_mail(self):
        self.assertEqual(set(probe.probe_uids(self.ENVELOPES)), {7, 8})


class ChooseAddressTests(unittest.TestCase):
    ITEMS = [
        {"address": "old@mail-admin.example.com", "suspended": True},
        {"address": "new@mail-admin.example.com", "pending": True},
        {"address": "ci-probe@mail-admin.example.com"},
        {"address": "second@mail-admin.example.com"},
    ]

    def test_first_active_by_default(self):
        self.assertEqual(probe.choose_address(self.ITEMS), "ci-probe@mail-admin.example.com")

    def test_wanted_must_be_active(self):
        self.assertEqual(probe.choose_address(self.ITEMS, "second@mail-admin.example.com"),
                         "second@mail-admin.example.com")
        with self.assertRaises(probe.ProbeError):
            probe.choose_address(self.ITEMS, "old@mail-admin.example.com")
        with self.assertRaises(probe.ProbeError):
            probe.choose_address(self.ITEMS, "nobody@mail-admin.example.com")

    def test_no_addresses(self):
        with self.assertRaises(probe.ProbeError):
            probe.choose_address([])


class DkimDomainTests(unittest.TestCase):
    def test_extracts_d_tag_across_folds(self):
        headers = HeaderParser().parsestr(
            "DKIM-Signature: v=1; a=rsa-sha256; c=relaxed/relaxed;\n"
            "\td=example.net; s=cabal; h=from:to:subject;\n"
            "\tbh=abc=; b=def=\n"
            "Subject: x\n\n")
        self.assertEqual(probe.dkim_domain(headers), "example.net")

    def test_missing_header_and_missing_tag(self):
        self.assertIsNone(probe.dkim_domain(HeaderParser().parsestr("Subject: x\n\n")))
        self.assertEqual(probe.dkim_domain(HeaderParser().parsestr(
            "DKIM-Signature: v=1; a=rsa-sha256\n\n")), "?")


class ExistingFoldersTests(unittest.TestCase):
    def test_reads_the_folders_list(self):
        payload = {"folders": ["INBOX", "Sent", "Trash", "Work/Receipts"],
                   "sub_folders": ["INBOX"]}
        self.assertEqual(probe.existing_folders(payload),
                         {"INBOX", "Sent", "Trash", "Work/Receipts"})

    def test_fresh_mailbox_and_odd_payloads(self):
        self.assertEqual(probe.existing_folders({"folders": ["INBOX"]}), {"INBOX"})
        self.assertEqual(probe.existing_folders({}), set())
        self.assertEqual(probe.existing_folders({"folders": None}), set())
        self.assertEqual(probe.existing_folders({"folders": ["INBOX", 7, None]}), {"INBOX"})


class SquashTests(unittest.TestCase):
    def test_collapses_and_truncates(self):
        self.assertEqual(probe.squash("a \n\t b"), "a b")
        self.assertEqual(probe.squash("x" * 200, limit=10), "xxxxxxx...")


class ArgsTests(unittest.TestCase):
    def test_legs_parsing(self):
        args = probe.parse_args(["--control-domain", "example.net", "--legs", "mx"])
        self.assertEqual(args.legs, ["mx"])
        args = probe.parse_args(["--control-domain", "example.net"])
        self.assertEqual(args.legs, ["api", "mx"])

    def test_rejects_unknown_leg(self):
        with self.assertRaises(SystemExit):
            probe.parse_args(["--control-domain", "example.net", "--legs", "imap"])

    def test_mx_route_defaults_to_auto_and_rejects_unknown(self):
        args = probe.parse_args(["--control-domain", "example.net"])
        self.assertEqual(args.mx_route, "auto")
        args = probe.parse_args(["--control-domain", "example.net", "--mx-route", "ses"])
        self.assertEqual(args.mx_route, "ses")
        with self.assertRaises(SystemExit):
            probe.parse_args(["--control-domain", "example.net", "--mx-route", "relay"])


class UnansweredTests(unittest.TestCase):
    """Only a connect that got no answer may fall back to SES."""

    def test_timeouts_and_unreachable_networks_are_unanswered(self):
        self.assertTrue(probe.unanswered(TimeoutError("timed out")))
        self.assertTrue(probe.unanswered(socket.timeout("timed out")))
        self.assertTrue(probe.unanswered(OSError(errno.ENETUNREACH, "Network is unreachable")))
        self.assertTrue(probe.unanswered(OSError(errno.EHOSTUNREACH, "No route to host")))

    def test_a_refusal_or_a_bad_name_is_the_environments_failure(self):
        self.assertFalse(probe.unanswered(ConnectionRefusedError(errno.ECONNREFUSED, "refused")))
        self.assertFalse(probe.unanswered(ConnectionResetError(errno.ECONNRESET, "reset")))
        self.assertFalse(probe.unanswered(socket.gaierror(socket.EAI_NONAME, "not known")))


class Port25BlockedTests(unittest.TestCase):
    def _with_connect(self, outcome):
        def fake(address, timeout=None):
            self.assertEqual(address, ("mx.example.net", 25))
            self.assertEqual(timeout, probe.CONNECT_TIMEOUT)
            if isinstance(outcome, Exception):
                raise outcome
            return outcome
        return mock.patch.object(probe.socket, "create_connection", fake)

    def test_reachable_closes_the_connection_and_reports_nothing(self):
        conn = mock.Mock()
        with self._with_connect(conn):
            self.assertIsNone(probe.port_25_blocked("mx.example.net"))
        conn.close.assert_called_once_with()

    def test_a_timeout_is_reported_not_raised(self):
        with self._with_connect(TimeoutError("timed out")):
            self.assertEqual(probe.port_25_blocked("mx.example.net"), "timed out")

    def test_a_refusal_fails_the_leg(self):
        with self._with_connect(ConnectionRefusedError(errno.ECONNREFUSED, "Connection refused")):
            with self.assertRaises(probe.ProbeError) as caught:
                probe.port_25_blocked("mx.example.net")
        self.assertIn("mx.example.net:25", str(caught.exception))


class SesTests(unittest.TestCase):
    ADDRESS = "ci-probe@mail-admin.example.com"

    def test_request_sends_from_and_to_the_probe_address_only(self):
        request = probe.ses_request(self.ADDRESS, "[ci-probe] mx 1.1")
        self.assertEqual(request["FromEmailAddress"], self.ADDRESS)
        self.assertEqual(request["Destination"], {"ToAddresses": [self.ADDRESS]})
        simple = request["Content"]["Simple"]
        self.assertEqual(simple["Subject"]["Data"], "[ci-probe] mx 1.1")
        self.assertEqual(simple["Headers"],
                         [{"Name": probe.PROBE_HEADER, "Value": "mail-probe"}])

    def test_send_calls_sesv2_in_the_environments_region(self):
        done = mock.Mock(stdout="0100abc-000000\n")
        with mock.patch.object(probe.subprocess, "run", return_value=done) as run:
            self.assertEqual(
                probe.send_via_ses("us-east-1", self.ADDRESS, "[ci-probe] mx 1.1"),
                "0100abc-000000")
        argv = run.call_args.args[0]
        self.assertEqual(argv[:5], ["aws", "sesv2", "send-email", "--region", "us-east-1"])
        sent = json.loads(argv[argv.index("--cli-input-json") + 1])
        self.assertEqual(sent, probe.ses_request(self.ADDRESS, "[ci-probe] mx 1.1"))

    def test_a_refused_send_is_a_probe_failure_with_the_reason(self):
        err = probe.subprocess.CalledProcessError(
            254, ["aws"], stderr="AccessDeniedException: not authorized to perform ses:SendEmail")
        with mock.patch.object(probe.subprocess, "run", side_effect=err):
            with self.assertRaises(probe.ProbeError) as caught:
                probe.send_via_ses("us-east-1", self.ADDRESS, "[ci-probe] mx 1.1")
        self.assertIn("ses:SendEmail", str(caught.exception))


if __name__ == "__main__":
    unittest.main()
