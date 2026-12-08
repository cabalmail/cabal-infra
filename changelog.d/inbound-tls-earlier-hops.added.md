- **Earlier hops' admissions on envelopes.** The `inbound_tls` envelope
  field gains `earlier`: the worst encryption any hop before smtp-in
  admitted to in its own `Received` field, plain SMTP or TLS below 1.3.
  Those fields were written on the sender's side, so only admissions are
  read, since a claim of good encryption there proves nothing. A hop counts
  only when it came from a publicly routable address, which leaves out
  loopback reinjection and hops inside a private network. The partial
  `Received` fetch grows from 2 KB to 8 KB to reach them. The top-level
  fields still describe the last hop alone, so older clients show what
  they did, and smtp-in's own hop now also reads as plain SMTP under the
  SMTPUTF8 and LMTP protocol names (`UTF8SMTP`, `LMTP` and the like). See
  `docs/inbound-tls.md`.
