'''Who sent a message, as Cabalmail itself saw it.

/send records each message it is about to hand to the relay: that this
signed-in user sent this exact content. The mcp Lambda checks a delivered copy
against that record before it shows the message to an agent that only takes
verified mail (docs/agent-access.md, "Verified messages").

Headers cannot answer the question. Mail between two Cabalmail users goes from
smtp-out straight to imap, so it carries no SPF, DKIM or DMARC verdict, and an
address may be shared by several users, so even a proven From does not say who
wrote.

A record holds only hashes and times, lives in cabal-rate-limits for
RECORD_SECONDS, and is keyed by user and Message-Id together. A Message-Id is
chosen by the client, so this way nobody can overwrite another user's record
by reusing theirs.

The digest covers what a reader acts on, parsed rather than raw, because a
relay may re-encode a body or refold a header without changing what it says:
From, To, Cc, Reply-To, Subject, the threading headers, and every part's type,
name and decoded content. Date is left out (a relay adds one when it is
missing); the record's own time says when it was sent.
'''
import email
import hashlib
import json
import re
import time
from email.policy import default as default_policy
from email.utils import getaddresses

RECORD_TABLE = 'cabal-rate-limits'
RECORD_SECONDS = 30 * 86400
# How long after it was recorded a message may arrive. Delivery takes seconds;
# the rest is for a relay queue held up by an IMAP outage. A copy that shows up
# later is somebody else's replay.
DELIVERY_SECONDS = 2 * 86400
CLOCK_SKEW_SECONDS = 300

_SINGLE_HEADERS = ('From', 'To', 'Cc', 'Reply-To', 'Subject', 'Message-ID',
                   'In-Reply-To', 'References')
_ADDRESS_HEADERS = ('From', 'To', 'Cc', 'Reply-To')
_SPACE_RE = re.compile(r'\s+')
_MBOX_FROM_RE = re.compile(rb'^>+(?=From )', re.MULTILINE)


def message_id_of(message):
    '''The message's Message-Id, or None.'''
    return _SPACE_RE.sub('', str(message.get('Message-ID') or '')) or None


def _addresses(message, name):
    '''(display name, address) pairs of a header, folding aside.'''
    pairs = getaddresses([str(value) for value in message.get_all(name, [])])
    return [[_SPACE_RE.sub(' ', shown).strip(), addr.casefold()] for shown, addr in pairs]


def _content(part):
    '''A part's decoded bytes, line endings and trailing blank lines aside.'''
    payload = part.get_payload(decode=True) or b''
    if part.get_content_maintype() != 'text':
        return payload
    payload = payload.replace(b'\r\n', b'\n').rstrip()
    # An mbox-style delivery step escapes a line that starts with "From ".
    return _MBOX_FROM_RE.sub(b'', payload)


def digest(raw):
    '''The digest of a raw message, or None for one that is not well formed
    enough to vouch for. A stranger's message can be malformed in ways that
    make the parser raise, and that must only hold back that one message.'''
    try:
        return _digest(raw)
    except Exception as err:  # pylint: disable=broad-exception-caught
        print(f'[sent-record] unreadable message: {type(err).__name__}')
        return None


def _digest(raw):
    '''As digest. None when a header that decides the message's meaning
    appears twice, so that two readers could see two different messages.'''
    message = email.message_from_bytes(raw, policy=default_policy)
    if any(len(message.get_all(name, [])) > 1 for name in _SINGLE_HEADERS):
        return None
    if not message_id_of(message):
        return None
    parts = [[part.get_content_type(), str(part.get_content_charset() or ''),
              str(part.get_filename() or ''), hashlib.sha256(_content(part)).hexdigest()]
             for part in message.walk() if not part.is_multipart()]
    canonical = {
        'addresses': {name: _addresses(message, name) for name in _ADDRESS_HEADERS},
        'subject': _SPACE_RE.sub(' ', str(message.get('Subject') or '')).strip(),
        'threading': [_SPACE_RE.sub(' ', str(message.get(name) or '')).strip()
                      for name in ('In-Reply-To', 'References')],
        'parts': parts,
    }
    return hashlib.sha256(json.dumps(canonical, sort_keys=True).encode()).hexdigest()


def record_key(user, message_id):
    '''The row for one user's message.'''
    return 'sentby#' + hashlib.sha256(f'{user}\n{message_id}'.encode()).hexdigest()


def record_sent(table, user, msg):
    '''Records that `user` is sending `msg`. Best effort, and it must not stop
    the send: without a record the message still goes, and is only held back
    from agents that take nothing else.'''
    try:
        raw = msg.as_bytes()
        value = digest(raw)
        if value is None:
            return
        now = int(time.time())
        table.put_item(Item={
            'pk': record_key(user, message_id_of(msg)), 'digest': value,
            'sent_at': now, 'expires_at': now + RECORD_SECONDS})
    except Exception as err:  # pylint: disable=broad-exception-caught
        print(f'[sent-record] WARN not recorded: {type(err).__name__}: {err}')


def sent_by(table, users, raw, arrived_at):
    '''Which of `users` sent this delivered message, or None. `arrived_at` is
    the mail store's own arrival time, in epoch seconds. A table error is
    raised: "could not check" must not read as "not genuine".'''
    value = digest(raw)
    if value is None:
        return None
    message_id = message_id_of(email.message_from_bytes(raw, policy=default_policy))
    for user in users:
        row = table.get_item(Key={'pk': record_key(user, message_id)},
                             ConsistentRead=True).get('Item')
        if not row or row.get('digest') != value:
            continue
        sent_at = int(row.get('sent_at') or 0)
        if sent_at - CLOCK_SKEW_SECONDS <= arrived_at <= sent_at + DELIVERY_SECONDS:
            return user
    return None
