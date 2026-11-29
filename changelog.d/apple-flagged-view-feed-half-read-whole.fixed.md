- Apple: **The Flagged view no longer takes its oldest feed item away again
  once all of them are loaded.** With a page or more of flagged feed items
  (200) and every one read from the device's store, each further read from
  the top (a refresh, a change to the store, a mark on a row) hid the
  oldest row behind the loading row again, until that row came on screen
  and brought it back; with exactly 200 the list opened that way. A read
  that filled its page was taken to mean the store held more. A read now
  asks the store for one row more than it keeps, so it knows whether there
  is more (#2627).
