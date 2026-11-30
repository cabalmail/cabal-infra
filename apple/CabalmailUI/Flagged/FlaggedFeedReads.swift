import Foundation

/// The Flagged view's reads of the feed store, one at a time and in the
/// order they were asked for.
///
/// A read from the top replaces the feed half and a read of the next page
/// adds to it, each with what it asked the store for. Run as they were
/// asked, two could be under way together and land out of order, a read
/// from the top over the page read after it; and a request for the next
/// page that found another read under way was dropped, with nothing to ask
/// again (#2626). Here every read waits its turn instead, and what it asks
/// the store for is decided when its turn comes, from what the reads before
/// it landed.
@MainActor
final class FlaggedFeedReads {
    /// The read asked for last, which the next one waits for.
    private var last: Task<Void, Never>?
    /// Whether a read of the next page waits or is under way.
    private var nextPageAsked = false

    /// Runs `read` once every read asked for before it has ended, and
    /// returns when it has run.
    ///
    /// One read of the next page waits or runs at a time: a second request
    /// made meanwhile is for the page the first is bringing, so it starts
    /// nothing and returns at once.
    func inTurn(nextPage: Bool = false, _ read: @escaping @MainActor () async -> Void) async {
        if nextPage {
            guard !nextPageAsked else { return }
            nextPageAsked = true
        }
        let earlier = last
        let turn = Task {
            await earlier?.value
            await read()
            if nextPage { self.nextPageAsked = false }
        }
        last = turn
        await turn.value
    }
}
