#!/usr/bin/env python3
'''Stamps how a message reached smtp-in from the internet (imap tier).

Runs as a procmail header filter (`:0 fhw` in procmailrc) on every local
delivery: reads the header on stdin, writes it back with one
X-Cabal-Inbound-TLS field describing the TLS session the sending MTA used
on its hop into smtp-in, or with no such field when the message did not
arrive that way. The Lambda envelope fetch reads the field and the clients
badge plaintext and weak sessions (docs/inbound-tls.md).

Which hop. smtp-in and smtp-out are the only peers of imap's port 25,
which admits the VPC alone, so the top two Received fields of a delivery
are always our own: Received[0] is imap's record of the relay hop, and
Received[1] is the relaying tier's record of the hop before it. smtp-in
names itself smtp-in.<control domain> (confDOMAIN_NAME in in-sendmail.mc),
so the message came in from the internet exactly when Received[0] is
"from smtp-in.*" and Received[1] is "by" that same host. Anything else -
mail between two Cabalmail addresses (smtp-out relays it), mail injected
on the imap tier, a header we cannot read - gets no stamp, which the
clients show as no badge.

What the stamp says. Sendmail appends "(version=... cipher=... bits=...
verify=...)" to its Received field when STARTTLS ran, so:

    X-Cabal-Inbound-TLS: version=TLSv1.3; cipher=TLS_AES_256_GCM_SHA384; bits=256
    X-Cabal-Inbound-TLS: none            (plain SMTP, no STARTTLS)

`verify` is left out: on this hop it describes the sender's client
certificate, which senders almost never present. Sendmail cannot report
the key-exchange group, so the stamp cannot say whether a TLS 1.3 session
was post-quantum.

Any X-Cabal-Inbound-TLS field already in the header is removed first,
whether or not a new one is written, so a sender cannot supply its own.
Procmail runs this file's recipe from /etc/procmailrc and again from
~/.procmailrc unless guarded; the output is the same either way.

Failure contract: procmail's `w` flag reads the exit status, and a
non-zero exit makes procmail keep the header it had. Delivery never
depends on this script.
'''
import re
import sys

FIELD = b'X-Cabal-Inbound-TLS'
SMTP_IN_PREFIX = 'smtp-in.'

_FROM_HOST_RE = re.compile(r'^\s*from\s+(\S+)', re.IGNORECASE)
_BY_HOST_RE = re.compile(r'\bby\s+(\S+)', re.IGNORECASE)
_WITH_RE = re.compile(r'\bwith\s+(\S+)', re.IGNORECASE)
_TLS_RE = re.compile(
    r'\(version=(\S+)\s+cipher=(\S+)\s+bits=(\d+)\b', re.IGNORECASE)
# Values written into the stamp: sendmail macro expansions, but checked
# anyway so nothing from a header can break the field's syntax.
_TOKEN_RE = re.compile(r'^[A-Za-z0-9._+-]{1,64}$')


def split_header(data):
    '''Splits a header block into (prefix, fields, terminator).

    prefix is a leading mbox "From " line if procmail passed one (it must
    stay first); fields is a list of raw field byte strings, each with
    its continuation lines and line endings intact; terminator is the
    blank line (or nothing) that ended the block.
    '''
    lines = data.splitlines(keepends=True)
    prefix = b''
    if lines and lines[0].startswith(b'From '):
        prefix = lines.pop(0)
    fields = []
    terminator = b''
    for index, line in enumerate(lines):
        if line in (b'\n', b'\r\n'):
            terminator = b''.join(lines[index:])
            break
        if line[:1] in (b' ', b'\t') and fields:
            fields[-1] += line
        else:
            fields.append(line)
    return prefix, fields, terminator


def field_name(raw):
    '''The lowercased name of one raw field.'''
    return raw.split(b':', 1)[0].strip().lower()


def unfold(raw):
    '''One raw field's value as a single-line str.'''
    value = raw.split(b':', 1)[1] if b':' in raw else b''
    return ' '.join(value.decode('latin-1').split())


def inbound_stamp(received):
    '''The stamp value for a delivery, or None when there should be none.

    received is the list of unfolded Received values, most recent first.
    '''
    if len(received) < 2:
        return None
    relay_from = _FROM_HOST_RE.match(received[0])
    mx_by = _BY_HOST_RE.search(received[1])
    if not relay_from or not mx_by:
        return None
    relay_host = relay_from.group(1).lower()
    if not relay_host.startswith(SMTP_IN_PREFIX) or mx_by.group(1).lower() != relay_host:
        return None
    tls = _TLS_RE.search(received[1])
    if tls:
        version, cipher, bits = tls.groups()
        if not all(_TOKEN_RE.match(token) for token in (version, cipher, bits)):
            return None
        return f'version={version}; cipher={cipher}; bits={bits}'
    protocol = _WITH_RE.search(received[1])
    # ESMTPS / ESMTPSA without a readable TLS clause means TLS ran but we
    # cannot say how; claim nothing rather than "none".
    if protocol and protocol.group(1).upper() in ('SMTP', 'ESMTP', 'ESMTPA'):
        return 'none'
    return None


def stamp_header(data):
    '''Returns the header block with the stamp applied.'''
    prefix, fields, terminator = split_header(data)
    newline = b'\r\n' if fields and fields[0].endswith(b'\r\n') else b'\n'
    received = [unfold(raw) for raw in fields if field_name(raw) == b'received']
    kept = [raw for raw in fields if field_name(raw) != FIELD.lower()]
    value = inbound_stamp(received)
    if value is not None:
        kept.insert(0, FIELD + b': ' + value.encode('ascii') + newline)
    return prefix + b''.join(kept) + terminator


def main():
    '''Filters stdin to stdout.'''
    data = sys.stdin.buffer.read()
    sys.stdout.buffer.write(stamp_header(data))
    sys.stdout.buffer.flush()
    return 0


if __name__ == '__main__':
    sys.exit(main())
