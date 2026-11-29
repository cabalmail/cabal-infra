- **SQLite storage for the Apple clients' saved message lists.**
  `EnvelopeCache` keeps its folders in `mail.sqlite` in the account's
  directory (`MailStore`, with `envelopes`, `folders` and `windows`
  tables), which writes the rows a change touches instead of rewriting a
  JSON file per folder. A folder an earlier build saved as JSON is
  imported the first time it is used, and the file deleted. The file opens
  at its first use; it is dropped and started again only when it is
  damaged or was written by a newer schema, and kept when it is merely
  out of reach (a device still locked, a busy or unreadable file). The
  JSON storage stays behind the same seam for tests, and the four
  `EnvelopeCache` suites run against both. The feed store's change
  broadcaster moves to `Persistence/ChangeBroadcast.swift` as a generic
  type that `EnvelopeCache` shares, and the unused `EnvelopeCache.replace`
  is deleted. PRs 2.1 and 2.2 of
  `docs/1.x/post-wave-3/sqlite-mail-store.md`.
