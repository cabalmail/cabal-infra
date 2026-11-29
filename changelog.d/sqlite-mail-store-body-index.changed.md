- **Tests for what the message body cache removes at its capacity.**
  `MessageBodyCacheEvictionTests` hold the rules the cache has always
  followed and nothing tested: past the capacity the bodies least
  recently stored or read go first, a read protects a body, removal
  stops once the total is within the capacity, and the capacity counts
  every folder together. They come before the body index of
  `docs/1.x/post-wave-3/sqlite-mail-store.md` (PR 2.3), which has to
  keep them passing unchanged.
