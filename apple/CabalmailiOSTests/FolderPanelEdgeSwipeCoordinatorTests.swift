#if os(iOS)
import UIKit
import XCTest
@testable import CabalmailUI

/// The UIKit half of the swipe from the list's leading edge that drags the
/// folder panel in (`FolderPanelEdgeBand`). The rules it applies
/// (`FolderPanelEdgeSwipe`) are covered on the Mac host; this is the
/// recognizer's life on the window, the events it reports, and the checks
/// that keep it to the list, as `ColumnResizePanCoordinatorTests` holds the
/// column's resize grip.
///
/// As there, exactly one recognizer on exactly one window matters most: the
/// window retains it while it holds the coordinator only weakly, and a
/// recognizer whose delegate is gone stops refusing touches outside the band
/// and begins on any drag in the window, cancelling the scrolls and row
/// swipes it interrupts.
@MainActor
final class FolderPanelEdgeSwipeCoordinatorTests: XCTestCase {

    private func makeWindow() -> UIWindow {
        UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    }

    private func edgePans(on window: UIWindow) -> [FolderPanelEdgePanRecognizer] {
        (window.gestureRecognizers ?? []).compactMap { $0 as? FolderPanelEdgePanRecognizer }
    }

    // MARK: - On the window

    func testAttachingInstallsOnePanForAFingerDelegatedToTheCoordinator() throws {
        let coordinator = FolderPanelEdgeSwipeCoordinator()
        let window = makeWindow()
        let system = (window.gestureRecognizers ?? []).count

        coordinator.attach(to: window)

        let pans = edgePans(on: window)
        XCTAssertEqual(pans.count, 1)
        XCTAssertEqual((window.gestureRecognizers ?? []).count, system + 1)
        let pan = try XCTUnwrap(pans.first)
        XCTAssertTrue(pan === coordinator.pan)
        XCTAssertTrue(pan.delegate === coordinator, "the delegate is what keeps the pan to the band")
        XCTAssertEqual(pan.allowedTouchTypes, [NSNumber(value: UITouch.TouchType.direct.rawValue)])
        XCTAssertEqual(pan.allowedScrollTypesMask, [])
        XCTAssertEqual(pan.maximumNumberOfTouches, 1)
        // A tap in the band reaches its row on time; only a swipe that
        // begins cancels what it interrupted.
        XCTAssertFalse(pan.delaysTouchesBegan)
        XCTAssertFalse(pan.delaysTouchesEnded)
        XCTAssertTrue(pan.cancelsTouchesInView)
    }

    func testAttachingToNilRemovesThePan() {
        let coordinator = FolderPanelEdgeSwipeCoordinator()
        let window = makeWindow()
        coordinator.attach(to: window)

        coordinator.attach(to: nil)

        XCTAssertTrue(edgePans(on: window).isEmpty)
        XCTAssertNil(coordinator.pan)
    }

    func testReattachingMovesThePanInsteadOfAddingASecond() {
        let coordinator = FolderPanelEdgeSwipeCoordinator()
        let first = makeWindow()
        let second = makeWindow()
        coordinator.attach(to: first)

        coordinator.attach(to: second)

        XCTAssertTrue(edgePans(on: first).isEmpty, "the old window must be left clean")
        XCTAssertEqual(edgePans(on: second).count, 1)
    }

    /// The coordinator can go before `attach(to: nil)` runs, so `deinit`
    /// detaches too, a turn later on the main actor.
    func testReleasingTheCoordinatorDetachesItsPan() async {
        let window = makeWindow()
        let system = (window.gestureRecognizers ?? []).count

        do {
            let coordinator = FolderPanelEdgeSwipeCoordinator()
            coordinator.attach(to: window)
            XCTAssertEqual(edgePans(on: window).count, 1, "precondition")
        }

        await Task.yield()

        XCTAssertTrue(edgePans(on: window).isEmpty, "a released coordinator must not strand a live pan")
        XCTAssertEqual((window.gestureRecognizers ?? []).count, system)
    }

    // MARK: - The swipe's course

    func testAPanReportsASwipeThatEndsOrIsCancelled() {
        let coordinator = FolderPanelEdgeSwipeCoordinator()
        var events: [FolderPanelEdgeSwipeEvent] = []
        coordinator.onEvent = { events.append($0) }

        coordinator.panChanged(.began, translation: 12, velocity: 300)
        coordinator.panChanged(.changed, translation: 90, velocity: 500)
        coordinator.panChanged(.ended, translation: 140, velocity: 700)
        XCTAssertEqual(events, [
            .began, .moved(translation: 12), .moved(translation: 90), .ended(translation: 140, velocity: 700)
        ])

        for failure in [UIGestureRecognizer.State.cancelled, .failed] {
            events = []
            coordinator.panChanged(.began, translation: 12, velocity: 0)
            coordinator.panChanged(failure, translation: 40, velocity: 0)
            XCTAssertEqual(events, [.began, .moved(translation: 12), .cancelled])
        }

        events = []
        coordinator.panChanged(.changed, translation: 10, velocity: 0)
        coordinator.panChanged(.ended, translation: 10, velocity: 0)
        coordinator.panChanged(.cancelled, translation: 10, velocity: 0)
        XCTAssertEqual(events, [], "nothing without a swipe under way")
    }

    /// The band leaving its window mid-swipe (a fold, a turn) sends the panel
    /// back, a turn later, outside SwiftUI's update.
    func testDetachingMidSwipeCancelsIt() async {
        let coordinator = FolderPanelEdgeSwipeCoordinator()
        var events: [FolderPanelEdgeSwipeEvent] = []
        coordinator.onEvent = { events.append($0) }
        coordinator.attach(to: makeWindow())
        coordinator.panChanged(.began, translation: 0, velocity: 0)

        coordinator.attach(to: nil)
        XCTAssertEqual(events, [.began, .moved(translation: 0)], "not inside the update")
        await Task.yield()
        XCTAssertEqual(events, [.began, .moved(translation: 0), .cancelled])
    }

    // MARK: - Giving way

    /// A finger held still in the band past `holdLimit` fails the pan, so
    /// the row's long press, which waits for it, goes ahead.
    func testAPressHeldStillFailsThePan() throws {
        let coordinator = FolderPanelEdgeSwipeCoordinator()
        coordinator.attach(to: makeWindow())
        let pan = try XCTUnwrap(coordinator.pan)
        XCTAssertEqual(pan.state, .possible, "precondition")

        pan.heldTooLong()

        XCTAssertEqual(pan.state, .failed)
    }

    /// The other recognizers on a touch the band accepted wait for the
    /// swipe, the row's swipe and the split's edge gesture among them; a
    /// second band's pan does not, or the two would wait on each other.
    func testOthersWaitForTheSwipeButNotForAnotherBand() throws {
        let coordinator = FolderPanelEdgeSwipeCoordinator()
        coordinator.attach(to: makeWindow())
        let pan = try XCTUnwrap(coordinator.pan)

        XCTAssertTrue(coordinator.gestureRecognizer(pan, shouldBeRequiredToFailBy: UIPanGestureRecognizer()))
        XCTAssertTrue(coordinator.gestureRecognizer(pan, shouldBeRequiredToFailBy: UILongPressGestureRecognizer()))
        XCTAssertFalse(coordinator.gestureRecognizer(
            pan, shouldBeRequiredToFailBy: FolderPanelEdgePanRecognizer(target: nil, action: nil)
        ))
        XCTAssertFalse(
            coordinator.gestureRecognizer(UIPanGestureRecognizer(), shouldBeRequiredToFailBy: pan),
            "only its own pan"
        )
    }

    // MARK: - On the list

    /// A touch counts when its view is in the band's own navigation
    /// container, where UIKit lays out the list's rows and its bar.
    func testATouchInTheListsNavigationContainerIsUnderTheBand() {
        let list = UIViewController()
        let navigation = UINavigationController(rootViewController: list)
        let band = UIView()
        list.view.addSubview(band)
        let inContainer = UIView()
        navigation.view.addSubview(inContainer)

        XCTAssertTrue(FolderPanelEdgeSwipeCoordinator.container(of: band) === navigation.view)
        XCTAssertTrue(FolderPanelEdgeSwipeCoordinator.touch(on: inContainer, isUnder: band))
    }

    /// A sheet or popover over the band is another controller's view, and a
    /// touch with no view is nobody's.
    func testATouchOnSomethingElseIsNotUnderTheBand() {
        let list = UIViewController()
        _ = UINavigationController(rootViewController: list)
        let band = UIView()
        list.view.addSubview(band)
        let sheet = UIViewController()
        let sheetRow = UIView()
        sheet.view.addSubview(sheetRow)

        XCTAssertFalse(FolderPanelEdgeSwipeCoordinator.touch(on: sheetRow, isUnder: band))
        XCTAssertFalse(FolderPanelEdgeSwipeCoordinator.touch(on: nil, isUnder: band))
    }

    /// Without a navigation container, the controller's own view; in no
    /// controller at all, nothing is under the band.
    func testTheContainerFallsBackToTheController() {
        let panel = UIViewController()
        let band = UIView()
        let row = UIView()
        panel.view.addSubview(band)
        panel.view.addSubview(row)
        XCTAssertTrue(FolderPanelEdgeSwipeCoordinator.container(of: band) === panel.view)
        XCTAssertTrue(FolderPanelEdgeSwipeCoordinator.touch(on: row, isUnder: band))

        let loose = UIView()
        let looseBand = UIView()
        loose.addSubview(looseBand)
        XCTAssertNil(FolderPanelEdgeSwipeCoordinator.container(of: looseBand))
        XCTAssertFalse(FolderPanelEdgeSwipeCoordinator.touch(on: loose, isUnder: looseBand))
    }
}
#endif
