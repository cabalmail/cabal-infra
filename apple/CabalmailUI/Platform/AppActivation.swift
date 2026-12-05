import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Bringing the app in front of other apps' windows: `NSApp.activate` on
/// the Mac, where SwiftUI's `openWindow` can leave a new window behind
/// another. The app has no such call on iOS or visionOS.
enum AppActivation {
    /// Activates the app on macOS, so a window it has just opened comes to
    /// the front; nothing elsewhere.
    @MainActor
    static func bringToFront() {
        #if os(macOS)
        NSApp.activate(ignoringOtherApps: true)
        #endif
    }
}
