- **Hybrid post-quantum key exchange on inbound SMTP.** The smtp-in relay
  now negotiates `X25519MLKEM768` with a sending server that offers it, and
  X25519 or P-256 with one that does not; until now it answered every
  handshake with P-256. Two changes do it: the image leads the system
  OpenSSL group list with the hybrid group, and `in-sendmail.mc` sets
  `confDH_PARAMETERS` to `none`, which stops the AL2023 sendmail build
  pinning its server side to P-256. A TLS 1.2 sender that supports only
  finite-field DHE key exchange can no longer complete a handshake; TLS 1.2
  with ECDHE and TLS 1.3 are unaffected.
