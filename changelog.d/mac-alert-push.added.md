- Apple: **Mail notifications on a Mac with Cabalmail quit.** On macOS 27
  and later the Mac app now registers as able to enrich an alert push
  (`alert_capable` on `/push_register`), and `push_dispatch` sends such a
  Mac the alert form instead of a silent push, so the notification
  service extension shows sender, subject and snippet whether the app is
  running or not. The running app no longer posts its own notification
  for an alert push. Older builds and earlier macOS keep the silent push
  and the app-posted notification.
