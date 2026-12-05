import SwiftUI

extension View {
    /// A row's gaze highlight on visionOS: the whole row is the hover shape,
    /// highlighted the way Apple Mail's rows are. Eye tracking lights the row
    /// before the user commits with a pinch, and a default list row gives no
    /// such feedback. Nothing on macOS and iOS, whose rows keep their
    /// pointer behaviour.
    func spatialHoverHighlight() -> some View {
        #if os(visionOS)
        contentShape(Rectangle())
            .hoverEffect(.highlight)
        #else
        self
        #endif
    }
}
