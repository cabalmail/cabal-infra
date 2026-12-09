import SwiftUI
import CabalmailKit

/// Previous and Next (`WindowCommand.step`) for a list whose rows are
/// either medium's, keyed by `ItemRef`: the Flagged view's, and a search's
/// sectioned results under All and under Feeds. As the folder and feed
/// lists' do (`MessageListStepping`, `FeedListStepping`), it opens the row
/// above or below the open one the way a tap does, scrolls to it, reports
/// which steps it can take for the reader's buttons to dim, and asks for
/// more rows as the open one nears the end of those loaded, since a list
/// put away behind the reader runs none of its rows' own loads.
///
/// Until these lists answered, the menu's Previous and Next sat live over
/// them and did nothing: the report they read was the one the folder or
/// feed list before them left (`ListStepReporter`).
///
/// The caller passes the rows the list draws, in its order, so every row
/// is shown. An open row that leaves them while its reader stays (a flag
/// cleared in the Flagged view) is stepped from where it sat
/// (`ListStepPolicy.Place`), which the caller keeps on its window's model,
/// so a list built again across a fold still has it.
private struct ItemListStepping: ViewModifier {
    /// The rows the list draws, in its order.
    let rows: [ItemRef]
    /// The row open in the reader.
    let open: ItemRef?
    /// Where the open row last sat among `rows`.
    @Binding var place: ListStepPolicy.Place<ItemRef>?
    let proxy: ScrollViewProxy
    /// Opens a row as a tap would.
    let select: (ItemRef) -> Void
    /// Asks for the rows after the loaded ones; nil for a list that has
    /// none to ask for.
    let loadMore: (() -> Void)?

    /// How near the end of the loaded rows the next page is asked for.
    private static let prefetchMargin = 3

    private var loaded: ListStepPolicy.Rows<ItemRef, ItemRef> {
        ListStepPolicy.Rows(rows: rows, id: { $0 }, isShown: { _ in true })
    }

    private var current: ListStepPolicy.Place<ItemRef>? {
        ListStepPolicy.place(of: open, in: loaded)
    }

    private var availability: ListStepAvailability {
        ListStepPolicy.availability(from: open, last: place, in: loaded)
    }

    func body(content: Content) -> some View {
        content
            .answersCommands([.step(.previous), .step(.next)]) { command in
                if case .step(let step) = command { take(step) }
            }
            .reportsListStep(availability)
            .onChange(of: current, initial: true) { _, new in
                if let new { place = new }
            }
            .onChange(of: open, initial: true) { _, _ in loadAhead() }
            // A refresh can cut the rows back to their first page, which
            // can drop an open row from further down: ask for more again.
            .onChange(of: rows.count) { _, _ in loadAhead() }
    }

    private func take(_ step: ListStep) {
        guard let index = ListStepPolicy.target(from: open, last: place, step, in: loaded) else { return }
        let target = rows[index]
        select(target)
        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(target, anchor: .center) }
    }

    /// Asks for more when the open row is near the end of the loaded rows,
    /// or sat beyond them before a refresh dropped it.
    private func loadAhead() {
        guard let loadMore, let open else { return }
        let lastIndex = place?.open == open ? place?.index : nil
        guard let index = loaded.index(of: open) ?? lastIndex,
              index >= rows.count - Self.prefetchMargin else { return }
        loadMore()
    }
}

extension View {
    /// Answers Previous and Next for a list of either medium's rows
    /// (`ItemListStepping`). Each row is scrolled to by its `ItemRef`, so
    /// the list's rows carry it as their `id`.
    func answersItemSteps(
        rows: [ItemRef],
        open: ItemRef?,
        place: Binding<ListStepPolicy.Place<ItemRef>?>,
        proxy: ScrollViewProxy,
        select: @escaping (ItemRef) -> Void,
        loadMore: (() -> Void)? = nil
    ) -> some View {
        modifier(ItemListStepping(
            rows: rows, open: open, place: place, proxy: proxy, select: select, loadMore: loadMore
        ))
    }
}
