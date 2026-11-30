import XCTest
import SwiftUI
import AppKit
import CabalmailKit
@testable import CabalmailUI

/// `FlagFilterPill`, the Flagged pill as a menu, is the plain `FilterPill`
/// beside it plus the face's own chevron, and nothing more. The bar's pills
/// stack when the row stops fitting (`FilterPillStrip`), so a menu that also
/// drew the system's chevron or a bezel would stack them sooner and move
/// the list.
@MainActor
final class FlagFilterPillTests: XCTestCase {
    private func menuPill(_ label: String, isOn: Bool, count: Int?, reserved: Int? = nil) -> FlagFilterPill {
        FlagFilterPill(
            pill: FlagFilterPillModel(
                label: label, name: label, isOn: isOn, count: count, reservedCount: reserved,
                rows: FlagFilterMenuPolicy.rows(
                    palette: [FlagPaletteEntry(slot: "cabal-flag-03", label: "Later", color: "blue")], current: nil
                )
            ),
            identifier: "probe"
        ) { _ in }
    }

    private func size<V: View>(of view: V, width: CGFloat = 1_000) -> CGSize {
        NSHostingController(rootView: view).sizeThatFits(in: NSSize(width: width, height: 10_000))
    }

    func testTheMenuPillIsItsFaceAndNoMore() {
        for (label, isOn, count) in [("Flagged", false, 128), ("Flagged", true, 128), ("Later", true, 7)] {
            let face = size(of: FilterPillFace(
                label: label, isOn: isOn, count: count, systemImage: FilterPillGlyph.flagged, opensMenu: true
            ))
            let menu = size(of: menuPill(label, isOn: isOn, count: count))

            XCTAssertEqual(
                menu.width, face.width, accuracy: 0.5, "\(label) \(isOn): a system chevron or a bezel adds width"
            )
            XCTAssertEqual(menu.height, face.height, accuracy: 0.5, "\(label) \(isOn)")
        }
    }

    /// The chevron is what tells the menu pill from the toggle beside it;
    /// it takes some room, and the pill keeps the toggle's height.
    func testTheMenuPillIsTheTogglePlusItsChevron() {
        for isOn in [false, true] {
            let plain = size(of: FilterPill(
                label: "Flagged", isOn: isOn, count: 128, systemImage: FilterPillGlyph.flagged, identifier: "probe"
            ) {})
            let menu = size(of: menuPill("Flagged", isOn: isOn, count: 128))

            XCTAssertGreaterThan(menu.width, plain.width + 4, "lit \(isOn): no chevron drawn")
            XCTAssertEqual(menu.height, plain.height, accuracy: 0.5, "lit \(isOn)")
        }
    }

    /// Two things hold the line, the face's fixed size and the menu's, and
    /// either alone is enough: this fails only with both gone.
    func testTheMenuPillKeepsItsLabelOnOneLineWhenSqueezed() {
        let pill = menuPill("Waiting on reply", isOn: true, count: 128)

        XCTAssertEqual(size(of: pill, width: 8).height, size(of: pill).height, accuracy: 0.5)
    }

    /// While a pick's number is on its way the face keeps the room for one,
    /// so the pill is as wide before the answer as after it.
    func testAPendingNumberTakesTheRoomOfTheNumber() {
        let counted = size(of: FilterPillFace(label: "Later", isOn: true, count: 128))
        let waiting = size(of: FilterPillFace(label: "Later", isOn: true, count: nil, reservedCount: 128))
        let bare = size(of: FilterPillFace(label: "Later", isOn: true, count: nil))

        XCTAssertEqual(waiting.width, counted.width, accuracy: 0.5)
        XCTAssertGreaterThan(counted.width, bare.width + 5, "the number does take room")
    }
}
