- **Ten platform gates out of the shared app layer, behind small
  `Platform/` adapters.** Follow-up FU-2 part A in
  `docs/1.x/platform-conditionals-followups.md`: the sender avatar decodes
  its Contacts photo through `Image(platformImageData:)`; the Move,
  contact-picker and message-source sheets take their Mac minimum size
  from `macSheetMinimumSize(width:height:)`; message, sidebar and address
  rows get visionOS's gaze highlight from `spatialHoverHighlight()`; the
  compose router brings a new Mac compose window forward through
  `AppActivation.bringToFront()`; and `ContactsPrivacySettings` moves
  unchanged into `Platform/SystemSettings.swift`. The ratchet's allowlist
  falls from 115 blocks in 49 files to 105 in 42. Nothing changes on
  screen.
