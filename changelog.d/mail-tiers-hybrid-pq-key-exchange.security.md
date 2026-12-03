- **Hybrid post-quantum key exchange on the mail tiers.** All three images
  now lead the system OpenSSL group list with `X25519MLKEM768`
  (`docker/shared/enable-hybrid-kex.sh`), so a peer that offers the hybrid
  group gets it and one that does not negotiates X25519 or P-256 as before.
  That covers inbound SMTP on smtp-in, which until now answered every
  handshake with P-256; outbound delivery from smtp-out, which now offers
  the hybrid group to the receiving server; Dovecot's IMAP and submission
  listeners; and the relay hop from smtp-in to imap. `in-sendmail.mc` and
  `imap-sendmail.mc` set `confDH_PARAMETERS` to `none`, which stops the
  AL2023 sendmail build pinning its server side to P-256. A TLS 1.2 sender
  that supports only finite-field DHE key exchange can no longer complete a
  handshake with smtp-in; TLS 1.2 with ECDHE and TLS 1.3 are unaffected.
