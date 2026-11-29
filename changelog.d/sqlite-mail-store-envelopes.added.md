- **SQLite storage for the Apple clients' saved message lists, built but
  not yet in use.** `EnvelopeCache` now keeps its folders through a storage
  seam with two implementations: the JSON file per folder the apps ship
  with, unchanged, and a new one over `mail.sqlite` (`MailStore`, with
  `envelopes`, `folders` and `windows` tables), which writes the rows a
  change touches instead of the whole folder and is dropped and started
  again when it cannot be opened or was written by a newer schema. Nothing
  in the apps selects the new storage yet; the four `EnvelopeCache` test
  suites run against both. The feed store's change broadcaster moves to
  `Persistence/ChangeBroadcast.swift` as a generic type that
  `EnvelopeCache` now shares, and the unused `EnvelopeCache.replace` is
  deleted. PR 2.1 of
  `docs/1.x/post-wave-3/sqlite-mail-store.md`.
