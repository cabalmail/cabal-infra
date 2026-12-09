import SwiftUI

extension View {
    /// The smallest a sheet's content may be on the Mac, applied to the
    /// sheet's root view. macOS sizes a sheet to its content's ideal size,
    /// and a `List` reports a near-zero ideal height, so a sheet built on
    /// one collapses to a sliver without a minimum. iOS and visionOS size
    /// sheets themselves, so this is nothing there.
    func macSheetMinimumSize(width: CGFloat, height: CGFloat) -> some View {
        #if os(macOS)
        frame(minWidth: width, minHeight: height)
        #else
        self
        #endif
    }
}
