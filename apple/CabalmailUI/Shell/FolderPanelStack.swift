import SwiftUI

/// The navigation stack the split's floating folder panel lives in
/// (`SplitShell.folderPanelOverlay`). The sidebar hangs a navigation title
/// (the Cabalmail mark stands in for it) and the panel's Settings gear in a
/// bar, so it needs a navigation container of its own, now that it is not in
/// the split's sidebar column.
///
/// Its bars stay horizontal (`barsStayHorizontal()`). The panel floats over
/// the window rather than being one of its columns, so where the window's
/// bars go vertical, iPhone Duo's inner display in a window wider than tall,
/// the system gave the panel a side strip of its own down its trailing edge:
/// the gear moved into it, the mark stayed in a bar at the top, and the
/// folder list lost the strip's 84 pt of the panel's 320 (seen on the device,
/// 2026-12-04). The split's own sidebar column, which the panel stands in
/// for, keeps a horizontal bar there, as Apple's split view does for every
/// column but the last.
///
/// A type of its own so the iOS-hosted suite hosts this same container
/// (`FolderPanelStackTests`), on the Duo leg's closed display, where the
/// window's bars are vertical.
struct FolderPanelStack<Root: View>: View {
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack {
            root()
                .barsStayHorizontal()
        }
    }
}
