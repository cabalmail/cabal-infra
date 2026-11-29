import Foundation

/// Per-folder envelope mirror, keyed by the folder's current UIDVALIDITY.
///
/// On reconnect, the Phase 3 flow is:
/// 1. `STATUS` the folder to grab the current `UIDVALIDITY` + `UIDNEXT`.
/// 2. If `UIDVALIDITY` matches the stored value, `UID FETCH` from the
///    last-seen `UIDNEXT` forward to pull only new messages.
/// 3. If `UIDVALIDITY` differs, invalidate the whole cache — the server
///    renumbered the folder and existing UIDs are meaningless.
///
/// What it keeps the folders in is an `EnvelopeStorage`: `mail.sqlite`
/// through a `MailStore`, or the JSON file per folder that builds before
/// it wrote, which only tests select now. A folder still saved as such a
/// file is imported the first time it is used. The cache itself owns the
/// API and the change stream, so both storages are read, written and
/// announced the same way.
public actor EnvelopeCache {
    public struct Snapshot: Sendable, Codable {
        public let uidValidity: UInt32
        public let uidNext: UInt32
        public let envelopes: [UInt32: Envelope]
        /// Where these rows sat on the server when they were written, when
        /// that was known; nil for a snapshot nothing proved (see
        /// `WindowRecord`). Absent from snapshots written before it existed.
        public let window: WindowRecord?

        public init(
            uidValidity: UInt32,
            uidNext: UInt32,
            envelopes: [UInt32: Envelope],
            window: WindowRecord? = nil
        ) {
            self.uidValidity = uidValidity
            self.uidNext = uidNext
            self.envelopes = envelopes
            self.window = window
        }
    }

    /// The folder STATUS a snapshot's rows were proven to line up with, so a
    /// list hydrated from disk knows where they sat and the first refresh can
    /// prove a row gone without reading the whole folder (#1836). Without one
    /// a hydrated window is anchored to nothing: rows removed while the
    /// folder was closed stay on disk in any folder one page can't hold, an
    /// offline launch shows them and a Spotlight hit opens them.
    ///
    /// `uids` is what pairs the record with the snapshot it sits in: it names
    /// the rows the anchor was proven over, and it vouches for those rows
    /// only. The snapshot is wider than any one window -- it accumulates
    /// every row ever cached for the folder, while the loaded window moves
    /// independently -- so the record has to survive sitting beside rows it
    /// says nothing about, and a reader may prove gone only the rows it
    /// names (`WindowAlignment.vouchedUIDs`). `sort` is the order those
    /// positions were read in, since they mean nothing under another one.
    public struct WindowRecord: Sendable, Codable, Equatable {
        /// The folder's not-deleted count and UIDNEXT when the rows were
        /// proven to match it (`WindowAnchor`).
        public let total: UInt32
        public let uidNext: UInt32
        public let sort: SortCriterion
        /// The UIDs the anchor was proven over, top-anchored at position 0.
        public let uids: [UInt32]

        public init(total: UInt32, uidNext: UInt32, sort: SortCriterion, uids: [UInt32]) {
            self.total = total
            self.uidNext = uidNext
            self.sort = sort
            self.uids = uids
        }

        /// Whether every row this record names is still among `uids` -- the
        /// rows a snapshot holds now. A record naming a row that has left
        /// the snapshot says nothing about the rest: the write that dropped
        /// it moved the positions the others were proven at. Rows on disk
        /// the record doesn't name are no business of its own (#1836): the
        /// snapshot is routinely wider than the window that proved part of
        /// it, and demanding equality deleted the record on every such
        /// write, which left the next launch anchored to nothing.
        ///
        /// A record naming no rows vouches for nothing, and would otherwise
        /// be a subset of every snapshot there is.
        public func vouches(for others: some Sequence<UInt32>) -> Bool {
            !uids.isEmpty && Set(uids).isSubset(of: Set(others))
        }

        /// This record with `removed` taken out: the rows it still names,
        /// and a total lowered by each row that has left the folder, so what
        /// it says about the survivors stays true. Nil once it names no rows.
        ///
        /// Dropping a row from a covered prefix leaves the rest a prefix
        /// under any sort, and a row removed from below one doesn't move it,
        /// so the record survives a removal it didn't ask for -- archiving
        /// one row used to discard the record covering every other row on
        /// disk (#1836).
        func removing(_ removed: Set<UInt32>) -> WindowRecord? {
            let kept = uids.filter { !removed.contains($0) }
            guard !kept.isEmpty else { return nil }
            return WindowRecord(
                total: UInt32(max(0, Int(total) - removed.count)),
                uidNext: uidNext,
                sort: sort,
                uids: kept
            )
        }
    }

    /// One mutation of the on-disk mirror, as observed through `changes()`.
    /// Every write path funnels through this cache, which makes the stream a
    /// single chokepoint for anything that must mirror the mailbox — the
    /// Spotlight indexer is the first consumer. Events carry deltas (what
    /// changed), not whole snapshots, so a routine page merge doesn't force
    /// consumers to reprocess thousands of untouched envelopes.
    public enum ChangeEvent: Sendable {
        case upserted(envelopes: [Envelope], folder: String)
        case removed(uids: [UInt32], folder: String)
        /// The folder's snapshot was dropped wholesale — an explicit
        /// `invalidate` or a UIDVALIDITY change (old UIDs are meaningless).
        case invalidated(folder: String)
        case cleared
    }

    private let storage: any EnvelopeStorage
    /// Announces each write on `changes()`.
    private let changeBroadcast = ChangeBroadcast<ChangeEvent>()

    /// The store this cache made for itself, which it therefore closes.
    private let ownStore: MailStore?

    /// A cache with a `mail.sqlite` of its own in `directory`, which also
    /// imports the snapshot files an older build left there. The apps'
    /// caches share their account's store instead (`init(store:importingFrom:)`,
    /// `MailStores`). `fileManager` is what deletes those files, and
    /// `mail.sqlite` when the cache is emptied.
    public init(directory: URL, fileManager: FileManager = .default) throws {
        let store = try MailStore(directory: directory, fileManager: fileManager)
        ownStore = store
        storage = SQLiteEnvelopeStorage(
            store: store, pending: PendingSnapshotFiles(directory: directory, fileManager: fileManager)
        )
    }

    /// A cache over the `envelopes`, `folders` and `windows` tables of
    /// `store`'s `mail.sqlite`, importing the snapshot files in `legacy`,
    /// if any, as their folders are first used. Whoever made `store`
    /// closes it.
    init(store: MailStore, importingFrom legacy: URL? = nil) {
        ownStore = nil
        storage = SQLiteEnvelopeStorage(store: store, pending: PendingSnapshotFiles(directory: legacy))
    }

    /// A cache over one JSON file per folder in `jsonDirectory`, as builds
    /// before `mail.sqlite` kept them. For tests: the files it writes are
    /// what the import reads.
    init(jsonDirectory: URL, fileManager: FileManager = .default) throws {
        ownStore = nil
        storage = try JSONEnvelopeStorage(directory: jsonDirectory, fileManager: fileManager)
    }

    /// Async stream of every subsequent cache mutation. Multiple observers
    /// are supported; each stream ends when the cache is deallocated, which
    /// releases the broadcast that finishes them.
    public func changes() -> AsyncStream<ChangeEvent> {
        changeBroadcast.stream()
    }

    /// Test hook: whether any change-stream observer is registered. Events
    /// are not replayed to late subscribers, so tests that bind a consumer
    /// in a background task wait on this before mutating.
    var hasChangeObservers: Bool { changeBroadcast.hasObservers }

    private func emit(_ event: ChangeEvent) {
        changeBroadcast.emit(event)
    }

    public func snapshot(for folder: String) -> Snapshot? {
        storage.snapshot(for: folder)
    }

    public func store(_ snapshot: Snapshot, for folder: String) throws {
        try storage.store(snapshot, for: folder)
        // A whole-snapshot write has no delta to report; treat every entry
        // as upserted. `merge` and `remove` emit the precise delta instead.
        emit(.upserted(envelopes: Array(snapshot.envelopes.values), folder: folder))
    }

    /// Ends this cache's writing for good. The account's sign-out, or
    /// another account's sign-in, removes the directory next, and whoever
    /// still holds this cache must not put a snapshot back where the next
    /// session's cache opens. Returning from here means no write is under
    /// way either: the cache is an actor and its writes do not suspend.
    func close() {
        storage.close()
        ownStore?.close()
    }

    public func invalidate(folder: String) throws {
        storage.invalidate(folder: folder)
        emit(.invalidated(folder: folder))
    }

    /// Drops every folder snapshot. Called on sign-out so the next account
    /// to sign in on this device can't read the previous user's envelopes
    /// from disk. The storage is left empty and usable. Throws when the
    /// snapshots could not be removed, after doing the rest, so the wipe
    /// can report that they are still on disk.
    public func clearAll() throws {
        // A closed cache's directory belongs to whoever closed it.
        guard !storage.isClosed else { return }
        let failure = try storage.clearAll()
        emit(.cleared)
        if let failure { throw failure }
    }

    /// Folds `envelopes` into the folder's snapshot. `window` records where
    /// its rows sat on the server, and is kept only when every row it names
    /// is still on disk afterwards -- a record naming a row the merge didn't
    /// leave there says nothing about the others.
    ///
    /// A merge that passes none leaves the saved record where it is: most
    /// writers hold no window at all -- the Spotlight sweep merges a top page
    /// into every subscribed folder whether its list is open or not -- and
    /// the record vouches for the rows it names and says nothing about the
    /// rest, so rows merged beside them don't falsify it. Clearing it here
    /// left any folder written by something other than its own list anchored
    /// to nothing on the next launch, which is the path that proves nothing
    /// gone (#1836). A record that no longer vouches goes either way, so a
    /// stored record is always one some caller vouched for over the snapshot
    /// holding it.
    public func merge(
        envelopes: [Envelope],
        uidValidity: UInt32,
        uidNext: UInt32,
        window: WindowRecord? = nil,
        into folder: String
    ) throws {
        let uidValidityChanged = try storage.merge(
            envelopes: envelopes, uidValidity: uidValidity, uidNext: uidNext, window: window, into: folder
        )
        if uidValidityChanged { emit(.invalidated(folder: folder)) }
        if !envelopes.isEmpty { emit(.upserted(envelopes: envelopes, folder: folder)) }
    }

    /// Marks every envelope in the folder's snapshot seen, as Mark All as
    /// Read just did on the server, so the folder keeps its saved list
    /// rather than losing it until it is next opened online (#1850). Reports
    /// only the envelopes it changed. No-op when the folder has no snapshot.
    public func markAllSeen(folder: String) throws {
        let changed = try storage.markAllSeen(folder: folder)
        guard !changed.isEmpty else { return }
        emit(.upserted(envelopes: changed, folder: folder))
    }

    /// Adds or removes `flag` on the envelopes `refs` name in the folder's
    /// snapshot, as the server just did: a flag change made from search,
    /// the Flagged view, a reader or a reply is then in the folder's saved
    /// list whether or not a list has those rows loaded
    /// (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 2.4). Reports only
    /// the envelopes it changed.
    ///
    /// A message with no saved envelope gets none, and a folder with no
    /// snapshot stays without one. A ref made under another UIDVALIDITY
    /// than the snapshot's is passed over: its UID may name a different
    /// message now.
    public func setFlag(_ flag: Flag, added: Bool, on refs: [MessageRef], in folder: String) throws {
        let changed = try storage.setFlag(flag, added: added, on: refs.filter { $0.folder == folder }, in: folder)
        guard !changed.isEmpty else { return }
        emit(.upserted(envelopes: changed, folder: folder))
    }

    /// Drops the given UIDs from the folder's on-disk snapshot. Called by
    /// the view model after a successful `UID MOVE` so the cached mirror
    /// doesn't keep pointing at a message the server no longer has in this
    /// mailbox — the chief cause of "archived messages reappear after
    /// relaunch" before this hook existed.
    ///
    /// No-op when the folder has no snapshot yet or the UIDs aren't in it.
    public func remove(uids: [UInt32], folder: String) throws {
        guard !uids.isEmpty, try storage.remove(uids: uids, folder: folder) else { return }
        emit(.removed(uids: uids, folder: folder))
    }
}
