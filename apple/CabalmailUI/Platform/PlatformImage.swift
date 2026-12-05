import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension Image {
    /// An image decoded from encoded image bytes (a Contacts photo, for
    /// one), or nil when the platform's image class cannot read them:
    /// `NSImage` on macOS, `UIImage` on iOS and visionOS. A view that shows
    /// such bytes calls this instead of writing the platform conditional
    /// itself (`docs/apple.md`, "Platform conditionals").
    init?(platformImageData data: Data) {
        #if os(macOS)
        guard let image = NSImage(data: data) else { return nil }
        self.init(nsImage: image)
        #else
        guard let image = UIImage(data: data) else { return nil }
        self.init(uiImage: image)
        #endif
    }
}
