import SwiftUI

/// Opens the system privacy pane where Contacts access is granted. Split
/// from the view so the platform fork stays in one place.
enum ContactsPrivacySettings {
    /// Main-actor because both arms call a main-actor API — `UIApplication`
    /// on iOS, `NSWorkspace` on macOS — and every caller is a view (#1842).
    @MainActor
    static func open() {
        #if os(macOS)
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")
        if let url {
            NSWorkspace.shared.open(url)
        }
        #else
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #endif
    }
}
