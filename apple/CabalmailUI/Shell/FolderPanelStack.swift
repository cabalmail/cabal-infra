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
/// The setting is on the root, which a stack takes it from while nothing is
/// pushed; the panel pushes nothing. A view pushed onto it would need
/// `barsStayHorizontal()` too.
///
/// A type of its own so the iOS-hosted suite hosts this same container
/// (`FolderPanelStackTests`). On the Duo leg's closed display the window's
/// bars are vertical but a floating stack takes no strip of its own, so
/// there the test shows only that the setting stays in this stack; the strip
/// it takes away is the inner display's.
struct FolderPanelStack<Root: View>: View {
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack {
            root()
                .barsStayHorizontal()
        }
    }
}
