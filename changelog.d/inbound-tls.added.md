- **Inbound TLS on envelopes.** Envelopes carry an `inbound_tls` field
  describing the TLS session the sending server used on its hop into
  smtp-in, with a `badge` of `plaintext`, `weak` (below TLS 1.3 or 128
  bits) or none, for the clients to warn on. The Lambda reads it from the
  top of each message's `Received` chain through a 2 KB partial fetch, so
  mail delivered before this release is covered too; mail between Cabalmail
  addresses carries none. smtp-in now names itself `smtp-in.<control
  domain>` instead of its task hostname, which changes its SMTP greeting
  and the host in its `Received` field. See `docs/inbound-tls.md`.
