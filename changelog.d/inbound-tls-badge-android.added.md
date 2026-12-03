- Android: **Warning for mail sent unencrypted.** The reader's header chips
  gain a TLS chip when a message reached Cabalmail without encryption ("TLS
  none", in red) or over TLS older than 1.3 or with a key under 128 bits
  ("TLS 1.2" and the like, in amber). A message that arrived over TLS 1.3
  shows no chip. TalkBack reads what the chip means. It reads the
  envelope's `inbound_tls` field; see `docs/inbound-tls.md`.
