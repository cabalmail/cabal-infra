# Inbound transport encryption (TLS badge)

Every message that reaches a mailbox from the internet records how its last hop was encrypted: the TLS session the sending server used when it handed the message to smtp-in. The clients use that record only to warn. A red badge means the message arrived over plain SMTP. An amber badge means it arrived over TLS older than 1.3, or with a key under 128 bits. Anything else shows no badge.

## What it measures, and what it doesn't

- **One hop.** Only the sender's server → smtp-in hop is recorded. Earlier hops (inside the sender's provider, or through relays) are unknown, and their `Received` claims are written by the sender, so they are not read.
- **Opportunistic TLS.** Cabalmail publishes neither MTA-STS nor DANE (see [tentative/dane-mta-sts-plan.md](./tentative/dane-mta-sts-plan.md)), so senders don't verify smtp-in's certificate. A TLS session rules out passive eavesdropping on that hop, not an active attacker in the middle. A plaintext arrival is the strong signal; a TLS one is weak reassurance, which is why the clean case carries no badge.
- **No post-quantum signal.** smtp-in negotiates the hybrid `X25519MLKEM768` group when a sender offers it, but sendmail does not report which group a session used. TLS 1.3 is therefore the best tier the stamp can tell apart: every amber session was certainly classical, and an unbadged TLS 1.3 session may or may not have been post-quantum.
- **No badge is not a pass.** Mail between two Cabalmail addresses (smtp-out relays it straight to the imap tier), Sent copies, drafts, and anything delivered before the stamp existed carry no record and show no badge.

## How it's recorded

1. smtp-in's sendmail writes `(version=... cipher=... bits=... verify=...)` into its `Received` field whenever STARTTLS ran; that is stock sendmail behavior. smtp-in names itself `smtp-in.<control domain>` (`confDOMAIN_NAME` in `docker/templates/in-sendmail.mc`), so that field reads `by smtp-in.<control domain>`.
2. On the imap tier, the first `procmailrc` recipe runs `docker/shared/cabal-transport-stamp.py` as a header filter on every delivery. imap's port 25 admits only the VPC, so the top two `Received` fields are always our own. When the top one is `from smtp-in.*` and the next is `by` that same host, the filter writes one header:

   ```
   X-Cabal-Inbound-TLS: version=TLSv1.3; cipher=TLS_AES_256_GCM_SHA384; bits=256
   X-Cabal-Inbound-TLS: none
   ```

   Otherwise it writes nothing. Either way it first removes any `X-Cabal-Inbound-TLS` the message already carried, so a sender cannot supply one. `verify=` is dropped: on this hop it describes the sender's client certificate, which senders almost never present. If the filter fails, procmail delivers the message with the header it had.
3. The envelope fetch (`ENVELOPE_HEADER_FIELDS_KEY` in `lambda/api/_shared/helper.py`) asks for the header, and `parse_inbound_tls` turns it into the envelope's `inbound_tls` field:

   | Stamp | `inbound_tls` |
   |---|---|
   | none present, or unrecognised | `null` |
   | `none` | `{"tls": false, "badge": "plaintext"}` |
   | TLS 1.3 or later, ≥ 128 bits | `{"tls": true, "version", "cipher", "bits", "badge": null}` |
   | anything else | same, with `"badge": "weak"` |

Clients read `badge` and nothing else to decide what to show; the other fields are for a details view. Because the scale only warns, a stamp that got into a message some other way (an IMAP APPEND, or mail delivered before the filter existed) can make that message look worse than an unstamped one, never better.
