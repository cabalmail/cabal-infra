- **One table of message rows for every mail list and reader, not yet in
  use.** `MailSessionStore` gains `rows` (`MailRows`): envelopes by message,
  kept only while a list, search or reader holds them, written by a fetch
  or by the saved lists' announcements through the same write shields a
  list's merge uses, and emptied at sign-out. Nothing reads or writes it
  yet, so no build behaves differently (SQLite mail store, PR 3.1).
