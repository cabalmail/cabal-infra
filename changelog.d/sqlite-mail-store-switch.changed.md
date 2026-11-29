- **Saved message lists move into `mail.sqlite`.** `EnvelopeCache` now
  keeps its folders in `mail.sqlite` in the account's directory
  (`MailStore`), which writes the rows a change touches instead of
  rewriting a JSON file per folder. A folder an earlier build saved as
  JSON is imported the first time it is used, and its file deleted. The
  file opens at its first use; it is dropped and started again only when
  it is damaged or was written by a newer schema, and kept when it is
  merely out of reach (a device still locked, a busy or unreadable file).
  A wipe that empties the caches in place deletes the file. The JSON
  storage stays behind the same seam for tests. PR 2.2 of
  `docs/1.x/post-wave-3/sqlite-mail-store.md`.
