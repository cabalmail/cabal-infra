import SwiftUI
import CabalmailKit

// The bar above the feed item list: the Unread / Flagged pills, the
// ordering menu, the search field for a single feed, and the status lines. A
// sibling extension so the primary FeedItemListView body stays under
// SwiftLint's `type_body_length` cap, like `+Footer`.
extension FeedItemListView {
    @ViewBuilder
    func filterBar(_ model: FeedItemListViewModel) -> some View {
        @Bindable var model = model
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                // The message list's pills, counting the scope's items as
                // mail's count the folder's. All is neither lit. Unread is
                // a toggle (`RssItemFilter.toggling`), and Flagged is one
                // until it is a menu (`filterPill`), like mail's.
                FilterPillStrip {
                    ForEach(RssItemFilter.pills) { filterPill($0, model: model) }
                }
                Spacer()
                // Every scope keeps its own order (`selectOrdering`): a feed, a
                // folder (its own merged list) and All Feeds.
                Menu {
                    // A `Picker` inside a `Menu` renders as a submenu on
                    // macOS, which put all four orderings one level down
                    // behind an "Order" row (#1508). Inline, they are the
                    // menu's own rows, the way the Sort menu reads. An
                    // inline picker still draws its title as a section
                    // header, repeating the word on the button just
                    // pressed, so the label is hidden (VoiceOver keeps it).
                    Picker("Order", selection: Binding(
                        get: { model.ordering },
                        set: { model.selectOrdering($0) }
                    )) {
                        Text("Newest first").tag(RssOrderingMode.newestFirst)
                        Text("Oldest first").tag(RssOrderingMode.oldestFirst)
                        Text("Newest day, oldest first within").tag(RssOrderingMode.newestDayOldestWithin)
                        Text("Oldest day, newest first within").tag(RssOrderingMode.oldestDayNewestWithin)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .accessibilityLabel("Order")
                }
                .accessibilityIdentifier("feed.order")
                .onChange(of: model.ordering) { _, _ in Task { await model.reload() } }
            }
            if model.canSearch {
                TextField("Search this feed", text: $model.searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("feed.search")
            }
            statusLines(model)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    /// The sync error, then the fetcher's health for a single feed in its
    /// own words, so an empty or stale list is explained where the user is
    /// looking.
    @ViewBuilder
    func statusLines(_ model: FeedItemListViewModel) -> some View {
        if let errorMessage = model.errorMessage {
            Label(errorMessage, systemImage: "exclamationmark.triangle")
                .appFont(.footnote)
                .foregroundStyle(ColorTokens.dangerFg)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let subscription = model.subscription, let headline = FeedHealth.headline(for: subscription.feed) {
            let stopped = FeedHealth.level(for: subscription.feed) == .stopped
            Label(headline, systemImage: stopped ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .appFont(.footnote)
                .foregroundStyle(stopped ? ColorTokens.dangerFg : ColorTokens.warningFg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("feed.health.headline")
        }
    }

    /// One pill of the bar. Flagged is a menu once Settings > Flags holds a
    /// flag of the user's own (`FlagFilterMenuPolicy`), as mail's is.
    @ViewBuilder
    private func filterPill(_ filter: RssItemFilter, model: FeedItemListViewModel) -> some View {
        let identifier = "feed.filter.\(filter.rawValue)"
        if filter == .favorite, let pill = model.flagFilterPill {
            FlagFilterPill(pill: pill, identifier: identifier) { model.chooseFlagFilter($0) }
        } else {
            FilterPill(
                label: filterLabel(filter),
                isOn: model.filter == filter,
                count: model.filterCounts?.count(for: filter),
                systemImage: filterGlyph(filter),
                identifier: identifier
            ) {
                model.selectFilter(model.filter.toggling(filter))
            }
        }
    }

    func filterLabel(_ filter: RssItemFilter) -> String {
        switch filter {
        case .all: return "All"
        case .unread: return "Unread"
        // Mail's word for the same mark (cross-media plan, decision 3),
        // which is the flag's name in Settings > Flags; the wire value
        // stays `favorite`.
        case .favorite: return feedFlagName
        }
    }

    /// The pill's glyph while unlit (`FilterPillGlyph`), mail's for the
    /// same filter.
    func filterGlyph(_ filter: RssItemFilter) -> String? {
        switch filter {
        case .all: return nil
        case .unread: return FilterPillGlyph.unread
        case .favorite: return FilterPillGlyph.flagged
        }
    }
}
