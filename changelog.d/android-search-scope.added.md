- Android: **Search covers feeds as well as mail.** A control under the
  search field picks All, Mail or Feeds, and is there from the moment
  search opens. Mail is the results list as it was. Feeds is every matching
  article downloaded to the device, in every subscribed feed, newest first,
  matched on its title and text. All shows a section for each, with its
  count, its first five matches and a "Show all" row that moves the control
  to that medium. Search gains doors: a magnifier on the feed list, on a
  feed folder's list, on All Feeds and on the Flagged view, and "Search all
  feeds" in a single feed's More menu. It opens on Mail from Mail's lists,
  on Feeds from the feed lists, and on All from the Flagged view; a pick of
  the control lasts until search is left. Unread, the flag, Since and
  Before narrow both halves; while From, To, Subject, Has attachment or
  "Only in" is set the feeds are not searched, and the Feeds section says
  so and offers to clear them. Mail results still need a connection: without
  one the Mail section says so with Retry, the feed results stay, and the
  mail is searched again by itself when the connection returns. The field's
  hint is "Search", and submitting a search puts the keyboard away. Under
  the hood the kit gains a cross-feed query over the
  existing full-text index (no schema change; the feed database stays at
  version 2), tested on the in-memory store and on real SQLite against the
  exported schema, and the search view model takes narrow collaborators and
  has its first unit tests. Search results now follow a change made in a
  reader opened from them (a flag, a move), where before they kept the row
  as it was first listed. Android leg L7 of
  `docs/1.x/post-wave-3/android-parity.md`.
