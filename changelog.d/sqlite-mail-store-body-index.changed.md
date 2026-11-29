- **The message body cache keeps an index in `mail.sqlite`.** Schema 2
  adds a `bodies` table with each body file's size and last use
  (`BodyIndex`), and `MessageBodyCache` asks it what to remove at its
  capacity. It used to walk its whole directory at every body saved; it
  now lists the directory once for each connection the store opens, to
  bring the table in step with the files. The bodies stay files, a read
  still moves the file's date, and a body is saved and read whether or
  not the index can be reached. Emptying the cache never makes
  `mail.sqlite` again after a wipe has deleted it. A build that knows
  only schema 1 drops the newer file and fetches its lists again; the
  bodies are kept. `MessageBodyCacheEvictionTests`, written first
  against the directory-walking code, hold what the cache removes:
  least recently used first, a read protects a body, and no more than
  it takes (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 2.3).
