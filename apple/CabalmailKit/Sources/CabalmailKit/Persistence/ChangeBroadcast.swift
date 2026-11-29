import Foundation
import Synchronization

/// A store's change announcements: each observer's continuation, a yield to
/// every one, and their end when the store goes. Its own type, behind a
/// lock rather than in the store's actor, so a write announces without a
/// hop and a stream's termination handler forgets its observer at once.
///
/// Generic over what a store announces. `RssStore` is its first user; it
/// lives here, beside the SQLite foundation, for the mail store to share
/// (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 2.1).
final class ChangeBroadcast<Change: Sendable>: Sendable {
    private let continuations = Mutex<[UUID: AsyncStream<Change>.Continuation]>([:])

    deinit {
        // Finish outstanding streams so a consumer's `for await` loop ends
        // with the store (sign-out releases the per-session client) instead
        // of suspending forever and retaining its task's captures.
        for continuation in continuations.withLock({ Array($0.values) }) {
            continuation.finish()
        }
    }

    /// Every later announcement. Nothing is replayed to a late observer.
    func stream() -> AsyncStream<Change> {
        let (stream, continuation) = AsyncStream<Change>.makeStream()
        let id = UUID()
        continuations.withLock { $0[id] = continuation }
        continuation.onTermination = { @Sendable [weak self] _ in
            self?.continuations.withLock { $0[id] = nil }
        }
        return stream
    }

    var hasObservers: Bool { continuations.withLock { !$0.isEmpty } }

    func emit(_ change: Change) {
        for continuation in continuations.withLock({ Array($0.values) }) {
            continuation.yield(change)
        }
    }
}
