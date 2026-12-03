# Inbound transport encryption (TLS badge)

For every message that reached a mailbox from the internet, the envelope API reports how its last hop was encrypted: the TLS session the sending server used when it handed the message to smtp-in. The clients use that report only to warn. A red badge means the message arrived over plain SMTP. An amber badge means it arrived over TLS older than 1.3, or with a key under 128 bits. Anything else shows no badge.

## What it measures, and what it doesn't

- **One hop.** Only the sender's server → smtp-in hop is read. Earlier hops (inside the sender's provider, or through relays) are unknown, and their `Received` claims are written by the sender, so they are not read.
- **Opportunistic TLS.** Cabalmail publishes neither MTA-STS nor DANE (see [tentative/dane-mta-sts-plan.md](./tentative/dane-mta-sts-plan.md)), so senders don't verify smtp-in's certificate. A TLS session rules out passive eavesdropping on that hop, not an active attacker in the middle. A plaintext arrival is the strong signal; a TLS one is weak reassurance, which is why the clean case carries no badge.
- **No post-quantum signal.** smtp-in negotiates the hybrid `X25519MLKEM768` group when a sender offers it, but sendmail does not report which group a session used. TLS 1.3 is therefore the best tier that can be told apart: every amber session was certainly classical, and an unbadged TLS 1.3 session may or may not have been post-quantum.
- **No badge is not a pass.** Mail between two Cabalmail addresses (smtp-out relays it straight to the imap tier), Sent copies, drafts, and mail copied in over IMAP show no badge.

## Where it comes from

Nothing is stored. The envelope fetch reads it from each message's own `Received` chain, so it works the same for mail delivered before the feature existed.

1. smtp-in's sendmail writes `(version=... cipher=... bits=... verify=...)` into its `Received` field whenever STARTTLS ran; that is stock sendmail behavior. smtp-in names itself `smtp-in.<control domain>` (`confDOMAIN_NAME` in `docker/templates/in-sendmail.mc`). Before that it used its ECS task hostname (`ip-a-b-c-d.ec2.internal`, or `.<region>.compute.internal`).
2. The envelope fetch (`ENVELOPE_FETCH_KEYS` in `lambda/api/_shared/helper.py`) includes a partial `BODY[HEADER.FIELDS (RECEIVED)]<0.2048>`, enough for the top two fields. Folders are opened with EXAMINE, so the fetch sets no `\Seen`.
3. `received_inbound_tls` picks the hop. imap's port 25 admits only the VPC, so on delivered mail the top two fields are always ours: the top one is imap's record of the relay hop (`by` a task host), and the next is the relay's own record (`by` the host the top one names as `from`). The relay counts as smtp-in when it is `smtp-in.*` or a task host. smtp-out has been `smtp-out.<control domain>` since the Chef templates, so Cabalmail-to-Cabalmail mail never matches. A field cut off by the 2048-byte window is ignored.
4. The hop becomes the envelope's `inbound_tls` field:

   | Hop | `inbound_tls` |
   |---|---|
   | not smtp-in's, or unreadable | `null` |
   | plain SMTP (`with SMTP` / `ESMTP`, no TLS clause) | `{"tls": false, "badge": "plaintext"}` |
   | TLS 1.3 or later, ≥ 128 bits | `{"tls": true, "version", "cipher", "bits", "badge": null}` |
   | any other TLS | same, with `"badge": "weak"` |

   `verify=` is dropped: on this hop it describes the sender's client certificate, which senders almost never present.

Clients read `badge` and nothing else to decide what to show; the other fields are for a details view. The Apple and Android readers put a chip in the sender-authentication row: "TLS none" in the danger colour for `plaintext`, "TLS 1.2" (the session's version) in the warning colour for `weak`, and nothing otherwise. Its hover, VoiceOver and TalkBack text explain it. Mail copied in over IMAP carries whatever chain it was given. Ordinary providers' chains don't match the task-hostname pattern, and because the scale only warns, a chain that did match could make the message look worse, never better.
