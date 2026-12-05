- **A stricter platform-conditional ratchet.**
  `scripts/check-platform-conditionals.py` now counts a platform `#elseif`
  arm the way it counts an `#if`, and counts a `canImport` of any module but
  `Network` and `SwiftUICore` rather than only UIKit, AppKit and EventKitUI
  (decision 6 of `docs/1.x/post-wave-3/platform-conditionals.md`). So a new
  `#elseif os(...)` arm in the shared app layer, or a `canImport(WebKit)`,
  now fails the check instead of passing review unseen. No file in the tree
  held either shape, so no allowlist row moves.
