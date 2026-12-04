import CoreGraphics
import XCTest
@testable import CabalmailUI

/// The floating folder panel's width (`FolderPanelWidth`), against the
/// geometry measured on the Studio's iPhone Duo simulator (iOS 27.1,
/// 2026-10-27): the inner display is 951 by 669 pt, its split view is laid
/// out 867 pt wide with the 84 pt side strip outside it, and the division
/// band runs from x 455.5 to 495.5, inactive flat and active in book pose,
/// so the crease's keep-out starts at 431.5. Laptop and open portrait are
/// 669 by 951, the split 669 wide. Also where the closed panel slides to
/// (`FolderPanelWidth.closedOffset`).
final class FolderPanelWidthTests: XCTestCase {
    private let duoSplit = CGRect(x: 0, y: 0, width: 867, height: 635)
    private let band = CGRect(x: 455.5, y: 0, width: 40, height: 669)
    private let tallSplit = CGRect(x: 0, y: 82, width: 669, height: 835)
    private let tallBand = CGRect(x: 0, y: 455.5, width: 669, height: 40)

    private func width(_ split: CGRect, _ division: CGRect?) -> CGFloat {
        FolderPanelWidth.width(split: split, division: division)
    }

    // MARK: - The Duo, wider than tall

    /// The panel takes the leading page and ends where the keep-out starts,
    /// flat and in book pose alike: the rule reads the division, active or
    /// not, so folding moves nothing.
    func testTheDuoPanelFillsTheLeadingPageToTheKeepOut() throws {
        XCTAssertEqual(width(duoSplit, band), 421.5)
        let keepOut = try XCTUnwrap(CreaseClearance.keepOut(.vertical(crease: band)))
        XCTAssertEqual(duoSplit.minX + FolderPanelWidth.margin + width(duoSplit, band), keepOut.lowerBound)
    }

    /// A posture change can lay the split out across the whole window for a
    /// pass; the panel's width doesn't move with it.
    func testAFullWidthReadingKeepsThePanelWhereItIs() {
        XCTAssertEqual(width(CGRect(x: 0, y: 0, width: 951, height: 635), band), 421.5)
    }

    /// With the side strip on the leading side the split starts after it:
    /// the panel starts later and still ends at the keep-out.
    func testAStripOnTheLeadingSideMovesThePanelNotItsEnd() {
        let split = CGRect(x: 84, y: 0, width: 867, height: 635)
        XCTAssertEqual(width(split, band), 337.5)
        XCTAssertEqual(split.minX + FolderPanelWidth.margin + width(split, band), 431.5)
    }

    /// The addresses inspector narrows the split from the trailing side,
    /// which leaves the leading page as it was.
    func testTheInspectorNarrowingTheSplitLeavesThePage() {
        XCTAssertEqual(width(CGRect(x: 0, y: 0, width: 567, height: 635), band), 421.5)
        XCTAssertEqual(width(CGRect(x: 84, y: 0, width: 567, height: 635), band), 337.5)
    }

    // MARK: - Everywhere else

    /// Laptop pose and the Duo open upright: the division runs side to side,
    /// so the panel keeps the standard width (in laptop pose it opens below
    /// the fold). A division dropped on a rotation is none at all.
    func testADivisionSideToSideKeepsTheStandardWidth() {
        XCTAssertEqual(width(tallSplit, tallBand), FolderPanelWidth.standard)
        XCTAssertEqual(width(tallSplit, nil), FolderPanelWidth.standard)
    }

    /// No division: every iPad window, in either orientation, in Split View
    /// or Stage Manager, with the addresses inspector open or not.
    func testIPadKeepsTheSidebarWidth() {
        let splits = [
            CGRect(x: 0, y: 0, width: 1194, height: 800),
            CGRect(x: 0, y: 0, width: 834, height: 1100),
            CGRect(x: 0, y: 0, width: 874, height: 800),
            CGRect(x: 0, y: 0, width: 534, height: 1100),
            CGRect(x: 0, y: 0, width: 683, height: 1024),
            CGRect(x: 0, y: 0, width: 600, height: 800),
        ]
        for split in splits {
            XCTAssertEqual(width(split, nil), 320, "\(split)")
        }
    }

    /// Turned from wide to tall, the division holds the wide window's band
    /// for a moment while the split is already the tall one, which the band
    /// doesn't span: the panel takes the standard width then, rather than
    /// staying wide in a tall window until the turned division settles.
    func testABandLeftFromTheWideWindowDoesNotWidenATallOne() {
        XCTAssertEqual(width(tallSplit, band), FolderPanelWidth.standard)
    }

    /// A band shorter than the split is not a division running through it;
    /// one read back a fraction short of the split's height still is.
    func testTheBandHasToSpanTheSplit() {
        let short = CGRect(x: 455.5, y: 0, width: 40, height: 600)
        let lowered = CGRect(x: 455.5, y: 40, width: 40, height: 629)
        XCTAssertEqual(width(duoSplit, short), FolderPanelWidth.standard)
        XCTAssertEqual(width(duoSplit, lowered), FolderPanelWidth.standard)
        XCTAssertEqual(width(CGRect(x: 0, y: 0, width: 867, height: 669.5), band), 421.5)
    }

    func testUnmeasuredThePanelKeepsTheStandardWidth() {
        XCTAssertEqual(width(.zero, band), FolderPanelWidth.standard)
    }

    /// A crease line the split doesn't reach is not its page.
    func testACreaseLineOutsideTheSplitIsNotItsPage() {
        XCTAssertEqual(width(CGRect(x: 0, y: 0, width: 440, height: 635), band), 320)
        XCTAssertEqual(width(CGRect(x: 500, y: 0, width: 451, height: 635), band), 320)
    }

    /// The floor wins over a page narrower than it: no measured layout has
    /// one, and narrower than the standard the names truncate again.
    func testAPageNarrowerThanTheStandardKeepsTheStandard() {
        XCTAssertEqual(width(duoSplit, CGRect(x: 300, y: 0, width: 40, height: 669)), 320)
        XCTAssertEqual(width(duoSplit, CGRect(x: 354, y: 0, width: 40, height: 669)), 320, "exactly the standard")
        XCTAssertEqual(width(duoSplit, CGRect(x: 364, y: 0, width: 40, height: 669)), 330)
    }

    /// Nothing assumes the Duo's 475.5.
    func testAnyCreaseKeepsTheSameDistance() {
        let split = CGRect(x: 0, y: 0, width: 1300, height: 900)
        XCTAssertEqual(width(split, CGRect(x: 600, y: 0, width: 40, height: 900)), 566)
    }

    // MARK: - Closed

    /// Closed, the panel's trailing edge ends `closedClearance` before the
    /// window's leading edge wherever the split starts, the side strip on
    /// the leading side included, at either width.
    func testTheClosedPanelLeavesTheWindowWhereverTheSplitStarts() {
        for minX in [CGFloat(0), 42, 84] {
            let split = CGRect(x: minX, y: 0, width: 867, height: 635)
            for panelWidth in [FolderPanelWidth.standard, width(split, band)] {
                let offset = FolderPanelWidth.closedOffset(split: split, width: panelWidth)
                let trailingEdge = split.minX + FolderPanelWidth.margin + panelWidth + offset
                XCTAssertEqual(trailingEdge, -FolderPanelWidth.closedClearance, accuracy: 0.001, "\(split)")
            }
        }
    }

    /// With the split at the window's edge, as in every iPad window and on
    /// the Duo with the strip on the trailing side, and before the split is
    /// measured, the slide is the one the panel always had.
    func testAtTheWindowsEdgeTheSlideIsUnchanged() {
        let iPad = CGRect(x: 0, y: 0, width: 1194, height: 800)
        XCTAssertEqual(FolderPanelWidth.closedOffset(split: iPad, width: 320), -380)
        XCTAssertEqual(FolderPanelWidth.closedOffset(split: .zero, width: 320), -380)
        XCTAssertEqual(FolderPanelWidth.closedOffset(split: duoSplit, width: 421.5), -481.5)
    }

    /// Across splits and creases: never under the standard, and wherever the
    /// page is wider, the panel ends exactly where the keep-out starts.
    func testWhereThePageSeatsThePanelItEndsAtTheKeepOut() throws {
        for minX in [CGFloat(0), 42, 84] {
            for splitWidth in stride(from: CGFloat(600), through: 1400, by: 50) {
                let split = CGRect(x: minX, y: 0, width: splitWidth, height: 800)
                XCTAssertEqual(width(split, nil), FolderPanelWidth.standard)
                XCTAssertEqual(
                    width(split, CGRect(x: 0, y: 400, width: splitWidth, height: 40)), FolderPanelWidth.standard
                )
                for bandX in stride(from: CGFloat(200), through: 1200, by: 13) {
                    let band = CGRect(x: bandX, y: 0, width: 40, height: 800)
                    let result = width(split, band)
                    XCTAssertGreaterThanOrEqual(result, FolderPanelWidth.standard)
                    guard result > FolderPanelWidth.standard else { continue }
                    let keepOut = try XCTUnwrap(CreaseClearance.keepOut(.vertical(crease: band)))
                    XCTAssertEqual(split.minX + FolderPanelWidth.margin + result, keepOut.lowerBound, accuracy: 0.001)
                }
            }
        }
    }
}
