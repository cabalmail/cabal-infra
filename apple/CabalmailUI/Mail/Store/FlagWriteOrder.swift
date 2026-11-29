import Foundation
import CabalmailKit

/// Which of the writes to one flag of one message the saved lists stand
/// on: the one begun last among those the server has taken.
///
/// Two writes to a flag can be out at once (flag, then unflag before the
/// first has answered), and their answers can come back in either order.
/// Each confirmed write is saved to the offline envelope cache
/// (`CabalmailClient.recordFlagChange`), so without this an older write
/// answering last would leave the folder's saved list at its value while
/// every list shows the newer one's. Two things keep that from happening:
///
/// - `claim` gives a confirmed write only the messages on which no write
///   begun after it has already been taken. A write still out says nothing
///   here, and neither does one the server refused, which never claims: if
///   the newer write is refused, the older one's value is the server's.
/// - `inTurn` runs the saves one after another in the order they were
///   asked for, which is the order of the claims: the service claims and
///   asks for its save in one step, with no suspension between. Two saves
///   left to reach the cache on their own could arrive in either order.
///
/// `MessageShields.flagWriteCommitted(on:flag:after:)` cannot answer the
/// first. It says that some write was taken while this one was out, which
/// is true of the newer write as much as of the older, and is all the
/// counts need (#1974).
///
/// Part of `MailMutationService`.
@MainActor
final class FlagWriteOrder {
    private struct Key: Hashable {
        let ref: MessageRef
        let flag: Flag
    }

    /// When the newest write the server has taken was begun, per message
    /// and flag.
    private var newestTaken: [Key: ContinuousClock.Instant] = [:]
    /// The last save asked for, which the next one waits for.
    private var lastSave: Task<Void, Never>?

    /// How long after a write began it is remembered: the shields' own
    /// measure of longer than any request can be in flight (the API gateway
    /// gives up after 29 s), so every write begun before it has answered by
    /// then. A write that did outlive it would be saved when it answered,
    /// newer write or not: the last answer would win, as it did before this.
    static var window: Duration { MessageShields.confirmedRemovalWindow }

    /// The server took a write of `flag`, begun at `begunAt`, on `refs`.
    /// Answers the ones for which no write begun later has been taken,
    /// which are the ones to save, and remembers this write for them. Two
    /// writes begun at the same instant both claim, and the later answer
    /// stands.
    func claim(
        _ refs: [MessageRef],
        flag: Flag,
        begunAt: ContinuousClock.Instant,
        now: ContinuousClock.Instant = .now
    ) -> [MessageRef] {
        newestTaken = newestTaken.filter { now - $0.value < Self.window }
        return refs.filter { ref in
            let key = Key(ref: ref, flag: flag)
            if let newest = newestTaken[key], newest > begunAt { return false }
            newestTaken[key] = begunAt
            return true
        }
    }

    /// Queues `save` behind every save asked for before it: it runs once
    /// they have finished. The task ends when `save` has.
    func inTurn(_ save: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        let earlier = lastSave
        let turn = Task {
            await earlier?.value
            await save()
        }
        lastSave = turn
        return turn
    }
}
