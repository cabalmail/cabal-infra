- Android: **TLS warning for earlier hops.** The reader's TLS chip now also
  appears when a server earlier on the message's route reported receiving
  it without encryption ("TLS none", in red) or over TLS older than 1.3
  ("TLS 1.2" and the like, in amber), even when it reached Cabalmail over
  TLS 1.3. The chip shows the worse of the two, and TalkBack says whether
  it is about the hop into Cabalmail or an earlier server's report. See
  `docs/inbound-tls.md`.
