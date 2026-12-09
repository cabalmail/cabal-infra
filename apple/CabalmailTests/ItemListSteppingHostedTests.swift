import XCTest
import SwiftUI
import CabalmailKit
@testable import CabalmailUI

/// Previous and Next on a list of either medium's rows (`answersItemSteps`),
/// the Flagged view's and a search's sectioned results, hosted so SwiftUI
/// delivers the window's commands and the list's report. Before these lists
/// answered, the reader's Previous and Next sat live over them and did
/// nothing.
@MainActor
final class ItemListSteppingHostedTests: XCTestCase {

    @Observable
    @MainActor
    fileprivate final class Probe {
        var rows: [ItemRef]
        var open: ItemRef?
        var place: ListStepPolicy.Place<ItemRef>?
        var loads = 0

        init(rows: [ItemRef], open: ItemRef?) {
            self.rows = rows
            self.open = open
        }
    }

    private static func message(_ uid: UInt32) -> ItemRef { .mail(MessageRef(folder: "INBOX", uid: uid)) }
    private static func article(_ key: String) -> ItemRef { .feed(feedID: "f", sortKey: key) }

    private static let both = ListStepAvailability(canPrevious: true, canNext: true)

    private func makeWindow() -> WindowCommands {
        let navigator = SceneNavigator(coordinator: { nil }, hasClient: { false }, seed: .mail)
        navigator.layoutIsWide = true
        return WindowCommands(navigator: navigator)
    }

    private func host(_ probe: Probe, in window: WindowCommands) -> HostedViewHarness {
        HostedViewHarness { SteppingProbeList(probe: probe).environment(\.windowCommands, window) }
    }

    func testAStepOpensTheNeighbouringRowAcrossMediaAndTheReportFollows() async throws {
        let window = makeWindow()
        let probe = Probe(rows: [Self.message(9), Self.article("a"), Self.message(7)], open: Self.article("a"))
        let harness = host(probe, in: window)
        defer { harness.close() }

        let reported = try await harness.eventually { window.listStep(in: nil) == Self.both }
        XCTAssertTrue(reported, "the open row has a row on either side")

        window.send(.step(.next))
        let next = try await harness.eventually { probe.open == Self.message(7) }
        XCTAssertTrue(next, "from an article to the message below it")
        let atEnd = try await harness.eventually {
            window.listStep(in: nil) == ListStepAvailability(canPrevious: true, canNext: false)
        }
        XCTAssertTrue(atEnd, "the last row has no Next")

        window.send(.step(.previous))
        let previous = try await harness.eventually { probe.open == Self.article("a") }
        XCTAssertTrue(previous)

        probe.open = nil
        let closed = try await harness.eventually { window.listStep(in: nil) == ListStepAvailability.none }
        XCTAssertTrue(closed, "nothing open, nothing to step from")
    }

    /// A Flagged row whose flag is cleared leaves the rows while its reader
    /// stays: a step goes from where it sat.
    func testARowThatLeftTheRowsIsSteppedFromWhereItSat() async throws {
        let window = makeWindow()
        let probe = Probe(rows: [Self.message(9), Self.article("a"), Self.message(7)], open: Self.article("a"))
        let harness = host(probe, in: window)
        defer { harness.close() }
        let placed = try await harness.eventually { probe.place?.open == Self.article("a") }
        XCTAssertTrue(placed)

        probe.rows = [Self.message(9), Self.message(7)]
        try await harness.settle()
        XCTAssertEqual(window.listStep(in: nil), Self.both)

        window.send(.step(.next))
        let stepped = try await harness.eventually { probe.open == Self.message(7) }
        XCTAssertTrue(stepped)
    }

    /// A list put away behind the reader runs none of its rows' loads, so
    /// the step asks for the next page as the open row nears the end.
    func testTheNextPageIsAskedForAsTheOpenRowNearsTheEnd() async throws {
        let window = makeWindow()
        let rows = ["1", "2", "3", "4", "5"].map(Self.article)
        let probe = Probe(rows: rows, open: rows[0])
        let harness = host(probe, in: window)
        defer { harness.close() }
        let reported = try await harness.eventually {
            window.listStep(in: nil) == ListStepAvailability(canPrevious: false, canNext: true)
        }
        XCTAssertTrue(reported)
        XCTAssertEqual(probe.loads, 0, "the first row is far from the end")

        probe.open = rows[3]
        let asked = try await harness.eventually { probe.loads > 0 }
        XCTAssertTrue(asked, "three rows from the end")
    }
}

/// A list of the probe's rows answering Previous and Next as the Flagged
/// view's and the search results' do.
private struct SteppingProbeList: View {
    let probe: ItemListSteppingHostedTests.Probe

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(probe.rows, id: \.self) { ref in
                        Color.clear.frame(height: 20).id(ref)
                    }
                }
            }
            .answersItemSteps(
                rows: probe.rows,
                open: probe.open,
                place: Bindable(probe).place,
                proxy: proxy,
                select: { probe.open = $0 },
                loadMore: { probe.loads += 1 }
            )
        }
    }
}
