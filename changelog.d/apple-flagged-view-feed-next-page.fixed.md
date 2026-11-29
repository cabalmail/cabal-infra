- Apple: **The Flagged view no longer stops short of its older feed items.**
  With more flagged feed items than one read of the device's store brings
  (200), the list could stop at the first of them with its loading row
  still showing. The request for the next ones was dropped when it arrived
  while the list was reading the store again (after a sync, a change to
  the store or a mark on a row), and nothing asked again until the loading
  row scrolled away and back. The view's reads of the feed store now take
  turns, in the order they were asked for: a request made during one is
  carried out when it ends, and a read from the top can no longer land
  over the page read after it (#2626).
