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

    /// - Parameters:
    ///   - split: the split view's frame in the window; `.zero` until it is
    ///     measured.
    ///   - division: the window's division region, active or not, in window
    ///     coordinates (`\.foldDivision`).
    static func width(split: CGRect, division: CGRect?) -> CGFloat {
        guard split.width > 0,
              case .vertical(let band) = FoldState(region: division),
              split.minX < band.midX, band.midX < split.maxX,
              let keepOut = CreaseClearance.keepOut(.vertical(crease: band)) else { return standard }
        return max(standard, keepOut.lowerBound - split.minX - margin)
    }
}
