- Apple: **Warning for weak encryption earlier on a message's route.** The
  reader's TLS chip now also appears when a server earlier on the route
  reported receiving the message without encryption ("TLS none", in red) or
  over TLS older than 1.3 ("TLS 1.2" and the like, in amber), even when it
  reached Cabalmail over TLS 1.3. The chip shows the worse of the two, and
  its hover and VoiceOver text say whether it is about the hop into
  Cabalmail or an earlier server's report. See `docs/inbound-tls.md`.
