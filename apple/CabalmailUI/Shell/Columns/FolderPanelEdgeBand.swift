#if os(iOS)
import SwiftUI
import UIKit
// The subclass submodule, which `import UIKit` doesn't bring in: it makes
// `state` settable and opens the touch overrides the hold check uses.
// SwiftLint reads a submodule beside its module as a duplicate.
// swiftlint:disable:next duplicate_imports
import UIKit.UIGestureRecognizerSubclass

/// The band along the list's leading edge where a swipe drags the folder
/// panel in (`FolderPanelEdgeSwipe`), which `SplitShell` lays over the list
/// column and over the list's panel below a laptop fold.
///
/// The band itself claims no touches. It marks where the swipe may start
/// and hands that place to a UIKit recognizer installed on the window, as
/// the column's resize grip does (`ColumnResizeHandle`): taps, vertical
/// scrolls and presses in the band reach the row underneath, which a
/// hit-testable strip could not allow (#1075), and a drag toward the
/// trailing edge drags the panel. Everywhere else the recognizer never sees
/// a touch.
struct FolderPanelEdgeBand: View {
    /// False while the panel is open, when the band offers nothing.
    let isEnabled: Bool
    let onEvent: @MainActor (FolderPanelEdgeSwipeEvent) -> Void

    var body: some View {
        FolderPanelEdgeTarget(isEnabled: isEnabled, onEvent: onEvent)
            .frame(width: FolderPanelEdgeSwipe.bandWidth)
            .frame(maxHeight: .infinity)
            // Nothing here is hit-testable: the recognizer lives on the
            // window and reads this view only for its geometry.
            .allowsHitTesting(false)
            // The Folders button is the path VoiceOver takes; the band is a
            // shortcut beside it.
            .accessibilityHidden(true)
    }
}

/// Geometry for the band, and host for the window-level recognizer. Inert
/// (`isUserInteractionEnabled = false`): it occupies the band so the
/// recognizer can test a touch against `bounds`, and tells the coordinator
/// which window to install on.
private struct FolderPanelEdgeTarget: UIViewRepresentable {
    let isEnabled: Bool
    let onEvent: @MainActor (FolderPanelEdgeSwipeEvent) -> Void

    func makeCoordinator() -> FolderPanelEdgeSwipeCoordinator { FolderPanelEdgeSwipeCoordinator() }

    func makeUIView(context: Context) -> FolderPanelEdgeBandView {
        let view = FolderPanelEdgeBandView()
        view.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        coordinator.band = view
        view.onMoveToWindow = { [weak coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    func updateUIView(_ uiView: FolderPanelEdgeBandView, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.onEvent = onEvent
    }
}

/// Inert view occupying the band.
final class FolderPanelEdgeBandView: UIView {
    var onMoveToWindow: ((UIWindow?) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onMoveToWindow?(window)
    }
}

/// The swipe's pan, which gives way to a press held still: once a finger
/// has rested in the band for `FolderPanelEdgeSwipe.holdLimit` without the
/// pan beginning, it fails, so the row's long press (its context menu, or
/// picking the message up to drop on a folder), which waits for it, goes
/// ahead as it would without the band.
///
/// Failing from a timer while a touch is down is how UIKit's own
/// recognizers time out (a double tap whose second tap never comes). It
/// only means anything during a touch sequence, which no unit test can
/// make: set with no touch in progress, the state stays `.possible` (CI,
/// 2026-12-04). So the hold is checked on a simulator or the device.
final class FolderPanelEdgePanRecognizer: UIPanGestureRecognizer {
    private var holdCheck: Task<Void, Never>?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        holdCheck?.cancel()
        holdCheck = Task { @MainActor [weak self] in
            try? await Task.sleep(for: FolderPanelEdgeSwipe.holdLimit)
            guard !Task.isCancelled else { return }
            self?.heldTooLong()
        }
    }

    override func reset() {
        super.reset()
        holdCheck?.cancel()
        holdCheck = nil
    }

    /// The hold check's verdict: a pan still undecided gives way.
    private func heldTooLong() {
        guard state == .possible else { return }
        state = .failed
    }
}

/// Reports a swipe from the band, from a recognizer installed on the window.
///
/// On the window, not on a view of its own, because a recognizer only sees
/// touches delivered to its view's subtree, and the swipe has to sit above
/// the rows without taking anything from them. The band is enforced in
/// `shouldReceive`, so outside it the recognizer never sees a touch.
final class FolderPanelEdgeSwipeCoordinator: NSObject, UIGestureRecognizerDelegate {
    /// False while the panel is open.
    var isEnabled = true
    var onEvent: (@MainActor (FolderPanelEdgeSwipeEvent) -> Void)?
    weak var band: FolderPanelEdgeBandView?

    private(set) var pan: FolderPanelEdgePanRecognizer?
    /// A swipe has begun and not yet ended, so a detach has to cancel it.
    private var swipeInFlight = false

    func attach(to window: UIWindow?) {
        if let pan {
            pan.view?.removeGestureRecognizer(pan)
        }
        pan = nil
        if swipeInFlight {
            // The band left its window mid-swipe (a fold, a turn, the column
            // rebuilt): the panel goes back. Reported on the next turn,
            // because this runs inside SwiftUI's update of the view that owns
            // the swipe's state.
            swipeInFlight = false
            let report = onEvent
            Task { @MainActor in report?(.cancelled) }
        }
        guard let window else { return }
        let pan = FolderPanelEdgePanRecognizer(target: self, action: #selector(handlePan))
        // A finger only: a pointer's click-drag and the pencil keep what they
        // do today, and trackpad scrolling stays with the rows' own
        // recognizer (`TrackpadSwipeRecognizer`).
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pan.allowedScrollTypesMask = []
        pan.maximumNumberOfTouches = 1
        // Touches reach the row as they always would; only a swipe that
        // actually begins cancels what it interrupted. With either delay on,
        // a tap in the band would reach its row late.
        pan.delaysTouchesBegan = false
        pan.delaysTouchesEnded = false
        pan.cancelsTouchesInView = true
        pan.delegate = self
        window.addGestureRecognizer(pan)
        self.pan = pan
    }

    /// Last-resort detach, for a teardown that never routed through
    /// `attach(to: nil)`: the window retains the recognizer while it holds
    /// this coordinator only weakly, and a recognizer left with a nil
    /// delegate stops refusing touches outside the band and begins on any
    /// drag in the window, cancelling the scroll or row swipe it interrupts.
    /// As `ColumnResizePanCoordinator` does, on the main actor, with the
    /// recognizer captured as a local. A swipe under way reports nothing
    /// from here; the scrim's tap still clears it (`SplitShell`).
    deinit {
        guard let installed = pan else { return }
        Task { @MainActor in
            installed.view?.removeGestureRecognizer(installed)
        }
    }

    /// Reports where the finger is, measured from the band's own leading
    /// edge, which is the list's (`FolderPanelEdgeSwipe.offset`); from the
    /// pan's translation only if the band is already gone.
    @objc
    private func handlePan(_ pan: UIPanGestureRecognizer) {
        let reach = band.map { pan.location(in: $0).x } ?? pan.translation(in: pan.view).x
        panChanged(pan.state, reach: reach, velocity: pan.velocity(in: pan.view).x)
    }

    /// A pan state as the band reports it: a swipe's course, with a cancelled
    /// or failed pan cancelling it. The end carries the finger's last place
    /// and speed, which a quick swipe may not have delivered as a change.
    /// Separate from the selector so tests can drive it without a touch.
    func panChanged(_ state: UIGestureRecognizer.State, reach: CGFloat, velocity: CGFloat) {
        switch state {
        case .began:
            swipeInFlight = true
            onEvent?(.began)
            onEvent?(.moved(reach: reach))
        case .changed where swipeInFlight:
            onEvent?(.moved(reach: reach))
        case .ended where swipeInFlight:
            swipeInFlight = false
            onEvent?(.ended(reach: reach, velocity: velocity))
        case .cancelled where swipeInFlight, .failed where swipeInFlight:
            swipeInFlight = false
            onEvent?(.cancelled)
        default:
            break
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === pan, let band, let window = band.window, window === gestureRecognizer.view else {
            return false
        }
        return FolderPanelEdgeSwipe.acceptsTouch(
            at: touch.location(in: band),
            band: band.bounds,
            panelIsClosed: isEnabled,
            touchIsOnList: Self.touch(on: touch.view, isUnder: band)
        )
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        // UIKit reports both as points; the rule reads them as the vectors
        // they are.
        let translation = pan.translation(in: pan.view)
        let velocity = pan.velocity(in: pan.view)
        return FolderPanelEdgeSwipe.begins(
            translation: CGSize(width: translation.x, height: translation.y),
            velocity: CGSize(width: velocity.x, height: velocity.y)
        )
    }

    /// A touch the band has accepted is the swipe's to claim first, so a
    /// drag from the edge opens the panel rather than revealing the row's
    /// swipe actions, and the split's own edge gesture waits too. It costs
    /// the other recognizers nothing elsewhere: outside the band they are
    /// never asked to wait, because the pan is never handed the touch. Not
    /// another band's pan: only one band holds the list at a time, and two
    /// pans each waiting for the other would never begin.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === pan && !(other is FolderPanelEdgePanRecognizer)
    }

    /// Whether the view a touch landed on is part of the list the band lies
    /// on: inside the navigation container of the band's own view
    /// controller. A sheet, popover or menu presented over the band is not,
    /// nor is a list column UIKit has hidden behind the laptop panel, whose
    /// band keeps its bounds.
    static func touch(on view: UIView?, isUnder band: UIView) -> Bool {
        guard let view, let container = container(of: band) else { return false }
        return view.isDescendant(of: container)
    }

    /// The view of the navigation container, or else the view controller,
    /// that hosts `view`; nil for a view in no controller.
    static func container(of view: UIView) -> UIView? {
        var responder: UIResponder? = view.next
        while let current = responder {
            if let controller = current as? UIViewController {
                return controller.navigationController?.view ?? controller.view
            }
            responder = current.next
        }
        return nil
    }
}
#endif
