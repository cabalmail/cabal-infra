- **Mac notification service extension no longer killed at startup.** The
  macOS extension's Info.plist now declares
  `NSExtension.Subsystems = [NSExtensionService_Subsystem]`. Without it
  usernoted killed the extension after 2 s ("sluggish startup") before
  `didReceive` ran; with it the session starts, measured on macOS 27.2
  against an otherwise identical build (#2658). Nothing changes for users
  yet: Macs still receive silent pushes and the running app enriches them.
