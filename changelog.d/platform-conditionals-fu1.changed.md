- **Thirteen dead platform gates out of the shared app layer.** The
  platform `#if`s whose content already compiled on every Apple platform,
  or that only guarded a redundant import, are deleted (follow-up FU-1 in
  `docs/1.x/platform-conditionals-followups.md`): the view-source sheet
  copies through `copyToPasteboard`, the App Intents session hooks and
  the Mac reader's toolbar halves and empty-pane stand-ins compile
  everywhere, and the reader's menus draw the display toggles' own
  buttons instead of a second copy of each. `FeedWebStorage` loses its two
  `canImport(WebKit)` guards. The ratchet's allowlist falls from 128
  blocks in 53 files to 115 in 49. Nothing changes on screen.
