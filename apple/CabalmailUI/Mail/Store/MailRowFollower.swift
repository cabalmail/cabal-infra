import Foundation
import CabalmailKit

/// Follows one client's saved-list announcements (`EnvelopeCache.changes()`)
/// into the row table, one `MailRows.apply` per announcement, on the main
/// actor (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 3.1).
///
/// It holds the client and the table weakly: the stream ends when the
/// client's cache is released, as the Spotlight indexer's does, and a
/// follower never keeps a signed-out client alive. Nothing is replayed, so
/// what was announced before `follow` is not heard; the table's rows come
/// from the fetches that showed them.
///
/// Nothing starts one yet: PR 3.2 does, where the session is wired, and
/// stops it at sign-out.
@MainActor
final class MailRowFollower {
    private var task: Task<Void, Never>?

    /// Whether the stream is open: an announcement made from now on is
    /// heard. False until `follow` has reached the cache.
    private(set) var isListening = false

    init() {}

    /// Follows `client`'s announcements into `rows`, in place of whatever
    /// was followed before.
    func follow(_ client: CabalmailClient, into rows: MailRows) {
        stop()
        task = Task { [weak self, weak rows, weak client] in
            guard let events = await client?.envelopeCache.changes() else { return }
            guard !Task.isCancelled else { return }
            self?.isListening = true
            for await event in events {
                guard let rows, let client else { break }
                rows.apply(event, from: client)
            }
            if !Task.isCancelled { self?.isListening = false }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        isListening = false
    }
}
