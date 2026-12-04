import CoreGraphics

/// How wide the split's floating folder panel is
/// (`SplitShell.folderPanelOverlay`).
///
/// Where a division runs top to bottom through the split, the panel takes
/// the leading page: from its margin at the split's leading edge out to the
/// start of the crease's 44 pt keep-out (`CreaseClearance.keepOut`), and
/// never narrower than `standard`. That is iPhone Duo's inner display in a
/// window wider than tall, where the 867 pt split and the crease line at
/// 475.5 give 421.5 pt, from x 10 to 431.5 (337.5 pt from x 94 with the side
/// strip on the leading side). The panel ends where the keep-out starts, so
/// in book pose nothing in it comes within 44 pt of the crease without a
/// clearance of its own.
///
/// It reads the division whether or not it is active (`\.foldDivision`),
/// never the fold, so the panel is as wide lying flat as in book pose, and
/// folding or unfolding leaves an open panel where it is.
///
/// "Top to bottom through the split" means the band spans the split's
/// height as well as its line falling between the split's edges. After the
/// Duo turns from wide to tall, `\.foldDivision` holds the wide window's
/// band until the turned division settles (`FoldSettler`, 50 ms at least)
/// while the split is already the tall one, which outgrows that band; the
/// panel keeps `standard` there rather than staying wide for that moment.
/// Turned back, it widens once the new division settles, as the list
/// column follows the crease once it settles.
///
/// Everywhere else the panel keeps `standard`, the width of the split view's
/// own sidebar column it stands in for: every iPad window, the Duo open
/// upright and in laptop pose (their division runs side to side), a split
/// not yet measured, and a split the crease line misses.
///
/// Laid out left to right; right-to-left has not been measured, as for the
/// list column (`ListColumnPolicy`).
enum FolderPanelWidth {
    /// The width with no division running top to bottom, and the floor with
    /// one.
    static let standard: CGFloat = 320
    /// The gap between the split's edges and the panel: before it, and above
    /// and below it. The panel pads by this, so the edge the rule reckons
    /// from is the one drawn.
    static let margin: CGFloat = 10
    /// How far past the window's leading edge the closed panel's trailing
    /// edge goes, so its shadow (18 pt, 4 pt to the trailing side) is off
    /// screen too.
    static let closedClearance: CGFloat = 50
    /// Frames read back within a point of each other, so a band the same
    /// height as the split may measure a fraction short of it.
    private static let measureTolerance: CGFloat = 1

    /// - Parameters:
    ///   - split: the split view's frame in the window; `.zero` until it is
    ///     measured.
    ///   - division: the window's division region, active or not, in window
    ///     coordinates (`\.foldDivision`).
    static func width(split: CGRect, division: CGRect?) -> CGFloat {
        guard split.width > 0,
              case .vertical(let band) = FoldState(region: division),
              runsTopToBottom(band, through: split),
              let keepOut = CreaseClearance.keepOut(.vertical(crease: band)) else { return standard }
        return max(standard, keepOut.lowerBound - split.minX - margin)
    }

    /// The closed panel's offset along x: far enough toward the leading edge
    /// that the panel's trailing edge ends `closedClearance` before the
    /// window's, wherever the split starts. The panel hangs from the split,
    /// so with the side strip on the leading side (the split at x 84) a
    /// slide of only the panel's own width and margins left its last 34 pt
    /// inside the window, at x 0 to 34, where the strip is.
    ///
    /// - Parameters:
    ///   - split: the split view's frame in the window; `.zero` until it is
    ///     measured, which gives the slide the split at the window's edge
    ///     needs.
    ///   - width: the panel's width (`width(split:division:)`).
    static func closedOffset(split: CGRect, width: CGFloat) -> CGFloat {
        -(max(split.minX, 0) + margin + width + closedClearance)
    }

    private static func runsTopToBottom(_ band: CGRect, through split: CGRect) -> Bool {
        split.minX < band.midX && band.midX < split.maxX
            && band.minY <= split.minY + measureTolerance
            && band.maxY >= split.maxY - measureTolerance
    }
}
