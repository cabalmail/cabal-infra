import CoreGraphics

/// A swipe from the list's leading edge that drags the split's floating
/// folder panel in (`SplitShell.folderPanelOverlay`), as the system's own
/// edge swipe reveals a sidebar. The Folders button stays: the swipe is a
/// shortcut beside it, and VoiceOver, keyboard and pointer users open the
/// panel from the button.
///
/// The swipe starts in a narrow band inside the list's leading edge
/// (`bandWidth`), measured from the list rather than the window, so with the
/// side strip on the leading side (the split at x 84) the band is just past
/// the strip. A drag toward the trailing edge that starts in the band is the
/// swipe, ahead of the row it starts on: a row's leading swipe (read or
/// unread, flag or dispose, as Settings binds it) that starts in the band
/// opens the panel instead, and one that starts farther in is the row's, as
/// before. A tap, a vertical scroll and a press held still in the band stay
/// the row's (`holdLimit`).
///
/// Live only where the list is at the edge with the panel closed: a window
/// wider than tall, a window taller than wide while the list is over the
/// reader, and the list's panel below a laptop fold. In a tall window with
/// the list put away, the leading edge stays the system's, which brings the
/// list back; a second swipe then opens the panel.
///
/// The recognizer that applies this lives on the window
/// (`FolderPanelEdgeBand`), as the column's resize grip's does
/// (`ColumnResizeGesture`). Pure, so the rule is tested on the Mac host.
/// Laid out left to right; right-to-left has not been measured, as for the
/// panel's width (`FolderPanelWidth`).
enum FolderPanelEdgeSwipe {
    /// Width of the band inside the list's leading edge, about the system's
    /// own edge zone. Rows draw their content 16 pt in, so the band takes
    /// their inset and 4 pt of their content.
    static let bandWidth: CGFloat = 20

    /// How long a finger may rest in the band before the swipe gives way: a
    /// press held this long is the row's long press, its context menu or the
    /// message picked up to drop on a folder, not the start of a swipe.
    static let holdLimit: Duration = .milliseconds(300)

    /// How far ahead, in seconds of its speed, a released swipe is carried
    /// when deciding where the panel comes to rest (`opens`).
    static let projection: CGFloat = 0.2

    /// Whether a touch is the swipe's to consider at all: one in the band
    /// (`point` in the band view's own coordinates, whose `bounds` are the
    /// band), on the list itself rather than on anything presented over it,
    /// while the panel is closed. Every other touch is refused before the
    /// recognizer sees it, so elsewhere the list behaves as though there were
    /// no swipe.
    static func acceptsTouch(at point: CGPoint, band: CGRect, panelIsClosed: Bool, touchIsOnList: Bool) -> Bool {
        panelIsClosed && touchIsOnList && band.contains(point)
    }

    /// Whether an accepted touch's opening movement is the swipe: toward the
    /// trailing edge, more across than down. A drag toward the leading edge
    /// is the row's trailing swipe, a vertical one a scroll, and a tap has no
    /// movement; all three fail here and stay with the row. The velocity
    /// decides only when there is no translation yet.
    static func begins(translation: CGSize, velocity: CGSize) -> Bool {
        let movement = translation == .zero ? velocity : translation
        return movement.width > 0 && movement.width > abs(movement.height)
    }

    /// The panel's offset while the swipe drags it: its trailing edge under
    /// the finger, `reach` (the finger's distance past the list's leading
    /// edge) into the list, never past where it rests open (0) and never
    /// back past where it rests closed. The finger's place, not the pan's
    /// translation, which starts counting only once the pan has begun, past
    /// its slop, and from wherever in the band the finger came down: the
    /// panel trailed the finger by about 20 pt on it (Mini, iPad simulator).
    static func offset(reach: CGFloat, width: CGFloat, closed: CGFloat) -> CGFloat {
        min(0, max(closed, reach - FolderPanelWidth.margin - width))
    }

    /// Where the panel sits: at rest open (0) while open, at `closed`
    /// (`FolderPanelWidth.closedOffset`) while closed, and under the finger
    /// while a swipe drags it in (`dragged`, nil with none under way). Open
    /// wins over a swipe, which can't move a panel already open.
    static func panelOffset(isOpen: Bool, dragged: CGFloat?, width: CGFloat, closed: CGFloat) -> CGFloat {
        if isOpen { return 0 }
        guard let dragged else { return closed }
        return offset(reach: dragged, width: width, closed: closed)
    }

    /// How far open the dragged panel is, from 0 to 1, for the scrim.
    static func progress(reach: CGFloat, width: CGFloat) -> CGFloat {
        let travel = FolderPanelWidth.margin + width
        guard travel > 0 else { return 0 }
        return min(1, max(0, reach / travel))
    }

    /// How much of the scrim shows, from 0 to 1: all of it while the panel
    /// is open, and as much as a swipe has dragged the panel in. Nil, no
    /// scrim, while the panel is closed and no swipe is under way.
    static func scrimShare(isOpen: Bool, dragged: CGFloat?, width: CGFloat) -> CGFloat? {
        if isOpen { return 1 }
        return dragged.map { progress(reach: $0, width: width) }
    }

    /// Whether a released swipe opens the panel: where its trailing edge
    /// would come to rest, carried on by the swipe's speed, is past half the
    /// way open. A flick opens it from a short drag; a drag let go short of
    /// halfway, or pulled back, puts it away.
    static func opens(reach: CGFloat, velocity: CGFloat, width: CGFloat) -> Bool {
        reach + velocity * projection > (FolderPanelWidth.margin + width) / 2
    }
}

/// What the band reports to the split that owns the panel: a swipe's course.
enum FolderPanelEdgeSwipeEvent: Equatable, Sendable {
    case began
    /// The finger's distance past the list's leading edge.
    case moved(reach: CGFloat)
    /// Let go, with the swipe's speed along x, in points per second.
    case ended(reach: CGFloat, velocity: CGFloat)
    case cancelled
}

/// The swipe in progress, as `SplitShell` keeps it.
struct FolderPanelSwipeTracking: Equatable, Sendable {
    /// How far past the list's leading edge the finger has dragged the
    /// panel's trailing edge, never below 0; nil while no swipe is under way.
    private(set) var reach: CGFloat?

    /// Takes a band event. While a swipe goes on it follows the finger and
    /// answers nil; when it ends it answers whether the panel opens, true, or
    /// goes back, false, and a cancelled swipe goes back. The caller then
    /// clears the swipe in the animation that settles the panel, so the
    /// panel moves from where the finger left it. An event with no swipe
    /// under way, after a cancel, is ignored.
    mutating func settle(after event: FolderPanelEdgeSwipeEvent, panelWidth: CGFloat) -> Bool? {
        switch event {
        case .began:
            reach = 0
            return nil
        case .moved(let moved):
            if reach != nil { reach = max(0, moved) }
            return nil
        case .ended(let moved, let velocity):
            guard reach != nil else { return nil }
            reach = max(0, moved)
            return FolderPanelEdgeSwipe.opens(reach: moved, velocity: velocity, width: panelWidth)
        case .cancelled:
            return reach == nil ? nil : false
        }
    }

    /// The swipe is over and the panel settled.
    mutating func clear() {
        reach = nil
    }
}
