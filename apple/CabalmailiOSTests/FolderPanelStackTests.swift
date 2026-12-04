#if os(iOS)
import SwiftUI
import UIKit
import XCTest
@testable import CabalmailUI

/// The folder panel's navigation stack (`FolderPanelStack`) keeps its bars
/// horizontal where the window's go vertical, so its content keeps the
/// panel's whole width, and the setting stays in that stack.
///
/// On iPhone Duo's inner display, in a window wider than tall, a navigation
/// stack floating over the split took a side strip of its own, which cost
/// the folder list 84 pt of the panel's 320 (seen on the device,
/// 2026-12-04). CI can't open a Duo; its Duo leg's simulator sits on the
/// closed outer display, which puts the window's bars in a strip but gives a
/// floating stack none of its own: there a bare floating stack and the
/// panel's both kept all 200 pt of this test's column (CI, 2026-12-04). So
/// on CI this shows only that the panel's setting reaches nothing else: the
/// window keeps its strip, and the bare stack beside the panel keeps
/// whatever it had. Where a bare floating stack does take a strip, an opened
/// Duo simulator or the device, it also shows the panel's stack taking none.
///
/// The arrangement: a window-wide stack and, floating over it at the leading
/// edge, where the panel floats, the stack under test and a bare one beside
/// it. The window is hosted twice, first with a bare stack in the panel's
/// place, which shows what happens without the fix, then with the panel's
/// own. On every other runtime the bars are never vertical and every reading
/// is the same both times.
@MainActor
final class FolderPanelStackTests: XCTestCase {
    private static let floatingWidth: CGFloat = 200
    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    func testThePanelsContentKeepsTheWholeWidthWhereTheWindowsBarsAreVertical() async throws {
        let bare = try await measure(usingPanelStack: false)
        let fixed = try await measure(usingPanelStack: true)
        let readings = "without the panel's stack: \(bare); with it: \(fixed)"
        // In the log, so a run on any display records what its stacks did.
        print("FolderPanelStackTests: \(readings)")

        XCTAssertEqual(
            fixed.panel.width, Self.floatingWidth, accuracy: 0.5,
            "the panel's content keeps its whole width; \(readings)"
        )
        XCTAssertEqual(
            fixed.barsAreVertical, bare.barsAreVertical, "the panel's stack must not turn the window's bars"
        )
        XCTAssertEqual(
            fixed.window.width, bare.window.width, accuracy: 0.5,
            "the window's own stack is the same with the panel's stack beside it; \(readings)"
        )
        XCTAssertEqual(
            fixed.control.width, bare.control.width, accuracy: 0.5,
            "the bare stack beside the panel is the same either way: the setting must not reach it; \(readings)"
        )
        guard bare.barsAreVertical else { return }
        XCTAssertLessThan(
            fixed.window.width, fixed.windowWidth - 20,
            "the window's own stack keeps its strip: the panel's setting must stay in the panel's stack; \(readings)"
        )
    }

    // MARK: - Hosting

    private struct Reading {
        let window: CGRect
        let panel: CGRect
        let control: CGRect
        let windowWidth: CGFloat
        let barsAreVertical: Bool
    }

    private func measure(usingPanelStack: Bool) async throws -> Reading {
        let probe = ContentFrameProbe()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) }
            ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(
            rootView: Self.layout(probe: probe, usingPanelStack: usingPanelStack)
        )
        window.isHidden = false
        self.window = window
        for _ in 0..<300 where !probe.hasAll {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        // Let a strip that arrives after the first layout land.
        for _ in 0..<30 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        let windowContent = try XCTUnwrap(probe.frames[.window], "the window's content never reported")
        let panel = try XCTUnwrap(probe.frames[.panel], "the panel's content never reported")
        let control = try XCTUnwrap(probe.frames[.control], "the control's content never reported")
        let reading = Reading(
            window: windowContent,
            panel: panel,
            control: control,
            windowWidth: window.bounds.width,
            barsAreVertical: window.traitCollection.barsAreVerticalHere
        )
        window.isHidden = true
        self.window = nil
        return reading
    }

    /// A window-wide stack, with the stack under test and a bare one
    /// floating over its leading edge, 10 pt in as the panel floats, each
    /// with a title and an icon item, as the panel has.
    private static func layout(probe: ContentFrameProbe, usingPanelStack: Bool) -> some View {
        NavigationStack {
            Self.content(.window, probe: probe)
        }
        .overlay(alignment: .leading) {
            VStack(spacing: 24) {
                Group {
                    if usingPanelStack {
                        FolderPanelStack {
                            Self.content(.panel, probe: probe)
                        }
                    } else {
                        NavigationStack {
                            Self.content(.panel, probe: probe)
                        }
                    }
                }
                .frame(height: 180)
                NavigationStack {
                    Self.content(.control, probe: probe)
                }
                .frame(height: 180)
            }
            .frame(width: Self.floatingWidth)
            .padding(.leading, 10)
        }
    }

    private static func content(_ role: ContentFrameProbe.Role, probe: ContentFrameProbe) -> some View {
        Color.clear
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                probe.frames[role] = frame
            }
            .navigationTitle(role.rawValue)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role.rawValue, systemImage: "gearshape") {}
                }
            }
    }
}

@MainActor
private final class ContentFrameProbe {
    enum Role: String, CaseIterable {
        case window = "Window"
        case panel = "Panel"
        case control = "Control"
    }

    var frames: [Role: CGRect] = [:]

    var hasAll: Bool { Role.allCases.allSatisfy { frames[$0] != nil } }
}

private extension UITraitCollection {
    /// The window's own reading, through UIKit, of whether the system puts
    /// its bars in a side strip: unspecified on hosts and SDKs that never do
    /// (as `VerticalBarsTests` reads it).
    var barsAreVerticalHere: Bool {
        #if canImport(SwiftUICore, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            return verticalBarEdge != .unspecified
        }
        #endif
        return false
    }
}
#endif
