import CoreGraphics
import XCTest
@testable import CabalmailUI

/// The swipe from the list's leading edge that drags the folder panel in
/// (`FolderPanelEdgeSwipe`), and the drag as `SplitShell` keeps it
/// (`FolderPanelSwipeTracking`). The recognizer that applies the rules is
/// UIKit's and lives in the iOS-hosted suite
/// (`FolderPanelEdgeSwipeCoordinatorTests`); these are the rules.
///
/// Widths are the Duo's leading page (421.5 pt, `FolderPanelWidthTests`) and
/// the standard 320 pt, each with the panel's 10 pt margin.
final class FolderPanelEdgeSwipeTests: XCTestCase {
    private let band = CGRect(x: 0, y: 0, width: FolderPanelEdgeSwipe.bandWidth, height: 600)
    private let duoWidth: CGFloat = 421.5
    private let standardWidth: CGFloat = 320

    // MARK: - Which touches the swipe considers

    func testATouchInTheBandOnTheListIsConsidered() {
        XCTAssertTrue(accepts(CGPoint(x: 0, y: 300)))
        XCTAssertTrue(accepts(CGPoint(x: 19.5, y: 10)))
    }

    /// The band ends 20 pt in; a row's own leading swipe starts past it.
    func testATouchPastTheBandIsTheRows() {
        XCTAssertFalse(accepts(CGPoint(x: 20, y: 300)))
        XCTAssertFalse(accepts(CGPoint(x: 80, y: 300)))
        XCTAssertFalse(accepts(CGPoint(x: -1, y: 300)), "left of the list, as over a side strip")
    }

    func testNothingIsConsideredWhileThePanelIsOpen() {
        XCTAssertFalse(accepts(CGPoint(x: 5, y: 300), panelIsClosed: false))
    }

    /// A sheet, popover or menu over the band is not the list.
    func testATouchOnSomethingOverTheListIsNotConsidered() {
        XCTAssertFalse(accepts(CGPoint(x: 5, y: 300), touchIsOnList: false))
    }

    // MARK: - Which movements are the swipe

    func testADragTowardTheTrailingEdgeIsTheSwipe() {
        XCTAssertTrue(begins(CGSize(width: 12, height: 0)))
        XCTAssertTrue(begins(CGSize(width: 12, height: -8)), "more across than up")
    }

    /// Toward the leading edge is the row's trailing swipe, and a mostly
    /// vertical drag is a scroll: both stay the row's.
    func testOtherMovementsStayTheRows() {
        XCTAssertFalse(begins(CGSize(width: -12, height: 0)))
        XCTAssertFalse(begins(CGSize(width: 6, height: 12)))
        XCTAssertFalse(begins(CGSize(width: 10, height: 10)), "as much down as across")
        XCTAssertFalse(begins(CGSize(width: 0, height: -12)))
    }

    /// With no translation yet, the velocity decides; a tap has neither.
    func testWithoutATranslationTheVelocityDecides() {
        XCTAssertTrue(FolderPanelEdgeSwipe.begins(translation: .zero, velocity: CGSize(width: 400, height: 50)))
        XCTAssertFalse(FolderPanelEdgeSwipe.begins(translation: .zero, velocity: CGSize(width: 50, height: 400)))
        XCTAssertFalse(FolderPanelEdgeSwipe.begins(translation: .zero, velocity: .zero))
    }

    /// A press held still gives way before a long press would begin
    /// (`UILongPressGestureRecognizer`'s default 0.5 s), so the row's context
    /// menu and its drag still come.
    func testTheSwipeGivesWayBeforeALongPress() {
        XCTAssertLessThan(FolderPanelEdgeSwipe.holdLimit, .milliseconds(500))
        XCTAssertGreaterThan(FolderPanelEdgeSwipe.holdLimit, .zero)
    }

    // MARK: - The panel under the finger

    /// The panel's trailing edge stays under the finger: `reach` is the
    /// finger's distance past the list's leading edge, not the pan's
    /// translation, which lagged it by about 20 pt (Mini, iPad simulator).
    func testThePanelFollowsTheFinger() {
        let closed = FolderPanelWidth.closedOffset(split: CGRect(x: 0, y: 0, width: 867, height: 635), width: duoWidth)
        XCTAssertEqual(offset(0, duoWidth, closed), -431.5)
        XCTAssertEqual(offset(100, duoWidth, closed), -331.5)
        XCTAssertEqual(offset(431.5, duoWidth, closed), 0)
        XCTAssertEqual(FolderPanelWidth.margin + duoWidth + offset(208, duoWidth, closed), 208, "edge under the finger")
    }

    func testThePanelStopsWhereItRestsOpen() {
        XCTAssertEqual(offset(900, standardWidth, -400), 0)
    }

    func testThePanelNeverGoesBackPastWhereItRestsClosed() {
        XCTAssertEqual(offset(-500, standardWidth, -380), -380)
    }

    /// With the side strip on the leading side, the closed panel sits past
    /// the strip; a swipe's start brings it to the list's edge, the strip's.
    func testAStripOnTheLeadingSideStartsThePanelAtTheList() {
        let split = CGRect(x: 84, y: 0, width: 867, height: 635)
        let width = FolderPanelWidth.width(split: split, division: CGRect(x: 455.5, y: 0, width: 40, height: 669))
        let closed = FolderPanelWidth.closedOffset(split: split, width: width)
        XCTAssertLessThan(closed, -(FolderPanelWidth.margin + width))
        XCTAssertEqual(offset(0, width, closed), -(FolderPanelWidth.margin + width))
    }

    /// Closed, the panel sits where `closedOffset` puts it until a swipe
    /// drags it; open, at rest, whatever a swipe still settling says.
    func testThePanelSitsByStateAndSwipe() {
        XCTAssertEqual(panelOffset(isOpen: false, dragged: nil), -400)
        XCTAssertEqual(panelOffset(isOpen: false, dragged: 0), -330)
        XCTAssertEqual(panelOffset(isOpen: false, dragged: 130), -200)
        XCTAssertEqual(panelOffset(isOpen: true, dragged: nil), 0)
        XCTAssertEqual(panelOffset(isOpen: true, dragged: 40), 0)
    }

    /// No scrim while closed with no swipe; then as much as the swipe has
    /// dragged the panel in, and all of it open.
    func testTheScrimShowsByStateAndSwipe() {
        XCTAssertNil(FolderPanelEdgeSwipe.scrimShare(isOpen: false, dragged: nil, width: standardWidth))
        XCTAssertEqual(FolderPanelEdgeSwipe.scrimShare(isOpen: false, dragged: 0, width: standardWidth), 0)
        XCTAssertEqual(FolderPanelEdgeSwipe.scrimShare(isOpen: false, dragged: 165, width: standardWidth), 0.5)
        XCTAssertEqual(FolderPanelEdgeSwipe.scrimShare(isOpen: true, dragged: nil, width: standardWidth), 1)
        XCTAssertEqual(FolderPanelEdgeSwipe.scrimShare(isOpen: true, dragged: 20, width: standardWidth), 1)
    }

    func testTheScrimFollowsTheDrag() {
        XCTAssertEqual(FolderPanelEdgeSwipe.progress(reach: 0, width: standardWidth), 0)
        XCTAssertEqual(FolderPanelEdgeSwipe.progress(reach: 165, width: standardWidth), 0.5)
        XCTAssertEqual(FolderPanelEdgeSwipe.progress(reach: 330, width: standardWidth), 1)
        XCTAssertEqual(FolderPanelEdgeSwipe.progress(reach: 600, width: standardWidth), 1)
        XCTAssertEqual(FolderPanelEdgeSwipe.progress(reach: -40, width: standardWidth), 0)
        XCTAssertEqual(FolderPanelEdgeSwipe.progress(reach: 40, width: -FolderPanelWidth.margin), 0)
    }

    // MARK: - Letting go

    /// Past halfway, the panel opens; short of it, slowly, it goes back.
    func testADragPastHalfwayOpens() {
        XCTAssertTrue(FolderPanelEdgeSwipe.opens(reach: 230, velocity: 0, width: duoWidth))
        XCTAssertFalse(FolderPanelEdgeSwipe.opens(reach: 200, velocity: 0, width: duoWidth))
    }

    func testAFlickOpensFromAShortDrag() {
        XCTAssertTrue(FolderPanelEdgeSwipe.opens(reach: 60, velocity: 1200, width: duoWidth))
        XCTAssertFalse(FolderPanelEdgeSwipe.opens(reach: 60, velocity: 200, width: duoWidth))
    }

    func testADragPulledBackGoesBack() {
        XCTAssertFalse(FolderPanelEdgeSwipe.opens(reach: 300, velocity: -800, width: duoWidth))
    }

    // MARK: - The swipe as the shell keeps it

    func testASwipeFollowedToItsEndOpensThePanel() {
        var swipe = FolderPanelSwipeTracking()
        XCTAssertNil(swipe.reach)
        XCTAssertNil(swipe.settle(after: .began, panelWidth: standardWidth))
        XCTAssertEqual(swipe.reach, 0)
        XCTAssertNil(swipe.settle(after: .moved(reach: 120), panelWidth: standardWidth))
        XCTAssertEqual(swipe.reach, 120)
        XCTAssertEqual(swipe.settle(after: .ended(reach: 200, velocity: 0), panelWidth: standardWidth), true)
        XCTAssertEqual(swipe.reach, 200, "the panel settles from where the finger left it")
        swipe.clear()
        XCTAssertNil(swipe.reach)
    }

    func testASwipeLetGoShortGoesBack() {
        var swipe = FolderPanelSwipeTracking()
        _ = swipe.settle(after: .began, panelWidth: standardWidth)
        XCTAssertEqual(swipe.settle(after: .ended(reach: 80, velocity: 0), panelWidth: standardWidth), false)
    }

    /// Dragged back past where it started, the panel stays at its start.
    func testAFingerBackPastTheStartHoldsThePanelThere() {
        var swipe = FolderPanelSwipeTracking()
        _ = swipe.settle(after: .began, panelWidth: standardWidth)
        _ = swipe.settle(after: .moved(reach: -30), panelWidth: standardWidth)
        XCTAssertEqual(swipe.reach, 0)
    }

    func testACancelledSwipeGoesBack() {
        var swipe = FolderPanelSwipeTracking()
        _ = swipe.settle(after: .began, panelWidth: standardWidth)
        _ = swipe.settle(after: .moved(reach: 250), panelWidth: standardWidth)
        XCTAssertEqual(swipe.settle(after: .cancelled, panelWidth: standardWidth), false)
    }

    /// An event with no swipe under way, as after a cancel, moves nothing
    /// and settles nothing.
    func testEventsWithNoSwipeUnderWayAreIgnored() {
        var swipe = FolderPanelSwipeTracking()
        XCTAssertNil(swipe.settle(after: .moved(reach: 50), panelWidth: standardWidth))
        XCTAssertNil(swipe.reach)
        XCTAssertNil(swipe.settle(after: .ended(reach: 400, velocity: 900), panelWidth: standardWidth))
        XCTAssertNil(swipe.reach)
        XCTAssertNil(swipe.settle(after: .cancelled, panelWidth: standardWidth))
    }

    // MARK: - Helpers

    private func accepts(_ point: CGPoint, panelIsClosed: Bool = true, touchIsOnList: Bool = true) -> Bool {
        FolderPanelEdgeSwipe.acceptsTouch(
            at: point, band: band, panelIsClosed: panelIsClosed, touchIsOnList: touchIsOnList
        )
    }

    private func begins(_ translation: CGSize) -> Bool {
        FolderPanelEdgeSwipe.begins(translation: translation, velocity: .zero)
    }

    /// The standard panel, closed at -400.
    private func panelOffset(isOpen: Bool, dragged: CGFloat?) -> CGFloat {
        FolderPanelEdgeSwipe.panelOffset(isOpen: isOpen, dragged: dragged, width: standardWidth, closed: -400)
    }

    private func offset(_ reach: CGFloat, _ width: CGFloat, _ closed: CGFloat) -> CGFloat {
        FolderPanelEdgeSwipe.offset(reach: reach, width: width, closed: closed)
    }
}
