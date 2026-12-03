- **Inbound TLS record on delivered mail.** The imap tier stamps each
  message that arrived from the internet with an `X-Cabal-Inbound-TLS`
  header giving the TLS version, cipher and key size the sending server
  used on its hop into smtp-in, or `none` for plain SMTP. A procmail header
  filter (`docker/shared/cabal-transport-stamp.py`) reads it from smtp-in's
  `Received` field and removes any copy the sender supplied. Envelopes carry
  it as `inbound_tls`, with a `badge` of `plaintext`, `weak` (below TLS 1.3
  or 128 bits) or none, for the clients to warn on. Mail delivered before the
  stamp existed gets the same field from the top of its `Received` chain,
  read through a 2 KB partial fetch. smtp-in now names itself
  `smtp-in.<control domain>` instead of its task hostname, which changes its
  SMTP greeting and the host in its `Received` field. See
  `docs/inbound-tls.md`.
