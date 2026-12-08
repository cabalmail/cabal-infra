# Inbound transport encryption (TLS badge)

For every message that reached a mailbox from the internet, the envelope API reports how its last hop was encrypted (the TLS session the sending server used when it handed the message to smtp-in) and whether any earlier hop admitted to weaker encryption. The clients use that report only to warn. A red badge means a hop carried the message over plain SMTP. An amber badge means a hop used TLS older than 1.3, or (on the last hop) a key under 128 bits. Anything else shows no badge.

## What it measures, and what it doesn't

- **The last hop, which we recorded.** smtp-in writes its own `Received` field for the sender's server → smtp-in hop, so that hop's verdict is ours, good or bad.
- **Earlier hops, only what they admit.** The `Received` fields below smtp-in's were written on the sender's side, and anyone upstream could have written any of them. A claim of good encryption there proves nothing and is not read. A claim of weak or no encryption is against its writer's interest, so it is believed. See [Earlier hops](#earlier-hops).
- **Opportunistic TLS.** Cabalmail publishes neither MTA-STS nor DANE (see [tentative/dane-mta-sts-plan.md](./tentative/dane-mta-sts-plan.md)), so senders don't verify smtp-in's certificate. A TLS session rules out passive eavesdropping on that hop, not an active attacker in the middle. A plaintext arrival is the strong signal; a TLS one is weak reassurance, which is why the clean case carries no badge.
- **No post-quantum signal.** smtp-in negotiates the hybrid `X25519MLKEM768` group when a sender offers it, but sendmail does not report which group a session used. TLS 1.3 is therefore the best tier that can be told apart: every amber session was certainly classical, and an unbadged TLS 1.3 session may or may not have been post-quantum.
- **No badge is not a pass.** An earlier hop that said nothing, or claimed TLS 1.3, may have been anything. Mail between two Cabalmail addresses (smtp-out relays it straight to the imap tier), Sent copies, drafts, and mail copied in over IMAP show no badge.

## Where it comes from

Nothing is stored. The envelope fetch reads it from each message's own `Received` chain, so it works the same for mail delivered before the feature existed.

1. smtp-in's sendmail writes `(version=... cipher=... bits=... verify=...)` into its `Received` field whenever STARTTLS ran; that is stock sendmail behavior. smtp-in names itself `smtp-in.<control domain>` (`confDOMAIN_NAME` in `docker/templates/in-sendmail.mc`). Before that it used its ECS task hostname (`ip-a-b-c-d.ec2.internal`, or `.<region>.compute.internal`).
2. The envelope fetch (`ENVELOPE_FETCH_KEYS` in `lambda/api/_shared/helper.py`) includes a partial `BODY[HEADER.FIELDS (RECEIVED)]<0.8192>`. Our two fields run to about 600 bytes, and the sender's side seldom passes 5 KB even on Microsoft 365's long internal chains. Folders are opened with EXAMINE, so the fetch sets no `\Seen`.
3. `received_inbound_tls` picks the hop. imap's port 25 admits only the VPC, so on delivered mail the top two fields are always ours: the top one is imap's record of the relay hop (`by` a task host), and the next is the relay's own record (`by` the host the top one names as `from`). The relay counts as smtp-in when it is `smtp-in.*` or a task host. smtp-out has been `smtp-out.<control domain>` since the Chef templates, so Cabalmail-to-Cabalmail mail never matches. A field cut off by the 8 KB window is ignored.
4. The rest of the chain, below smtp-in's field, is read for admissions (see [Earlier hops](#earlier-hops)). It is read only when the top two fields matched, so a chain that did not arrive through smtp-in contributes nothing.
5. The hops become the envelope's `inbound_tls` field:

   | Last hop | `inbound_tls` |
   |---|---|
   | not smtp-in's, or unreadable | `null` |
   | plain SMTP (`with SMTP` / `ESMTP`, no TLS clause) | `{"tls": false, "badge": "plaintext", "earlier"}` |
   | TLS 1.3 or later, ≥ 128 bits | `{"tls": true, "version", "cipher", "bits", "badge": null, "earlier"}` |
   | any other TLS | same, with `"badge": "weak"` |

   | Earlier hops | `earlier` |
   |---|---|
   | none admits anything | `null` |
   | one admits plain SMTP | `{"tls": false, "badge": "plaintext"}` |
   | the weakest admits TLS below 1.3 | `{"tls": true, "version": "TLSv1.2", "badge": "weak"}` (or `"TLSv1.0"`, `"SSLv3"`, ...) |

   `verify=` is dropped: on the last hop it describes the sender's client certificate, which senders almost never present. The top-level fields describe the last hop alone, as they always have, so a client that predates `earlier` keeps showing exactly what it did.

## Earlier hops

`_earlier_admission` reads every field below smtp-in's, newest first, and reports the worst admission among them: plain SMTP over any TLS, and otherwise the oldest TLS version.

A hop counts only when its writer saw the connection come from a publicly routable address: the last IP address in the field's from-clause (sendmail, Postfix, Google and Microsoft put the connecting address after the HELO name; Exim puts it first and follows it only with `helo=`, which is the client's own word and is dropped). Loopback reinjection (content filters, list managers), hops inside a private network (RFC 1918, CGNAT, link-local, ULA), and fields with no from-clause at all (Gmail's `by <id> with SMTP id`, qmail's `invoked by uid`) admit nothing: they crossed no network anyone else shares, or record no connection.

A counted hop admits:

- **weak TLS** when it names a version below 1.3 in one of the shapes MTAs write: `version=TLSv1.2` (sendmail), `version=TLS1_2` (Microsoft, Google), `(using TLSv1.2 with cipher ...)` (Postfix), and `(TLS1.2)` or `(TLSv1.2:cipher:bits)` (Exim). Versions are reported in one form, `TLSv1.2`, `TLSv1.0` or `SSLv3`. A hop that names TLS 1.3 or later admits nothing, whatever its protocol says.
- **plain SMTP** when it names no version and its protocol is one RFC 3848 and RFC 6531 reserve for sessions without TLS: `SMTP`, `ESMTP`, `ESMTPA`, `LMTP`, `LMTPA`, and their `UTF8` forms. `ESMTPS` and `ESMTPSA` without a version admit nothing.

Everything else admits nothing, including `with Microsoft SMTP Server` without a version clause and `with HTTP`, which Roundcube, for one, writes whatever the scheme.

Two consequences worth knowing:

- **Internal hops on public addresses count.** Microsoft 365 routes mail between its own servers on public IPv6 addresses, and some of those hops write `version=TLS1_2`. That is a true admission, so such mail shows amber.
- **An MTA that ignores RFC 3848 can over-warn.** A server that writes `with ESMTP` for a TLS session, and names no version, reads as plain SMTP. The scale only warns, so the cost is a red chip, never a missing one.

## In the clients

Clients read `badge` and `earlier.badge` and nothing else to decide what to show; the other fields are for a details view. The Apple and Android readers put one chip in the sender-authentication row for the worse of the two: "TLS none" in the danger colour for `plaintext`, "TLS 1.2" (the session's version) in the warning colour for `weak`, and nothing otherwise. Between two weak hops the older protocol wins, and a tie goes to the last hop. The chip's hover, VoiceOver and TalkBack text say which hop it is about: "This message reached Cabalmail over ..." for the last hop, and "A server earlier on this message's route reported receiving it over ..." for an earlier one. An envelope a client cached before the server sent `earlier` carries none until it is fetched again.

Mail copied in over IMAP carries whatever chain it was given. Ordinary providers' chains don't match the task-hostname pattern, and because the scale only warns, a chain that did match could make the message look worse, never better.
