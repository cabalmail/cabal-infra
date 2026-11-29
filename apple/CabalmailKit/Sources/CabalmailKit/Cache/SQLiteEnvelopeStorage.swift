import Foundation

/// `EnvelopeCache`'s folders in `mail.sqlite` (`MailStore`, `MailSchema`).
///
/// Every write is one transaction, and touches the rows it changes rather
/// than the folder: merging a page into a folder of thousands writes that
/// page. The rules for a window record are `EnvelopeCache.WindowRecord`'s
/// own (`vouches`, `removing`), the same ones the JSON storage applies.
///
/// A folder an older build saved as a JSON file is brought in the first
/// time the folder is used (`PendingSnapshotFiles`): the file replaces
/// whatever rows the folder has, and is deleted. Until then the folder is
/// not answered from its rows.
final class SQLiteEnvelopeStorage: EnvelopeStorage {
    private let store: MailStore
    private let pending: PendingSnapshotFiles
    private(set) var isClosed = false

    /// `pending` is the snapshot files to import, none by default.
    init(store: MailStore, pending: PendingSnapshotFiles = PendingSnapshotFiles(directory: nil)) {
        self.store = store
        self.pending = pending
    }

    func close() {
        isClosed = true
    }

    // MARK: - Reading

    func snapshot(for folder: String) -> EnvelopeCache.Snapshot? {
        guard (try? bringIn(folder, replacing: false)) != nil else { return nil }
        return try? store.withDatabase { database -> EnvelopeCache.Snapshot? in
            guard let state = try EnvelopeRows.state(of: folder, in: database) else { return nil }
            var envelopes: [UInt32: Envelope] = [:]
            let decoder = JSONDecoder()
            for row in try database.rows("SELECT json FROM envelopes WHERE folder = ?", [.text(folder)]) {
                // A row this build cannot read is left out, like a message
                // never cached; the next merge of its page writes it again.
                guard let envelope = try? decoder.decode(Envelope.self, from: row.data(0)) else { continue }
                envelopes[envelope.uid] = envelope
            }
            // A record is only handed out over rows that came with it.
            let window = try? EnvelopeRows.window(of: folder, in: database)
            return EnvelopeCache.Snapshot(
                uidValidity: state.uidValidity,
                uidNext: state.uidNext,
                envelopes: envelopes,
                window: window.flatMap { $0.vouches(for: envelopes.keys) ? $0 : nil }
            )
        }
    }

    // MARK: - Writing

    func store(_ snapshot: EnvelopeCache.Snapshot, for folder: String) throws {
        guard !isClosed else { throw MailStoreError.closed }
        // The snapshot replaces the folder, so a file waiting for it has
        // nothing to add; it only must not come back afterwards.
        try store.withDatabase { _ in }
        pending.storeOpened()
        if !pending.discard(folder) { pending.giveUp(on: folder) }
        try write { database in
            try EnvelopeRows.replace(folder, with: snapshot, in: database)
        }
    }

    func merge(
        envelopes: [Envelope],
        uidValidity: UInt32,
        uidNext: UInt32,
        window: EnvelopeCache.WindowRecord?,
        into folder: String
    ) throws -> Bool {
        guard !isClosed else { throw MailStoreError.closed }
        try bringIn(folder, replacing: true)
        return try write { database -> Bool in
            let existing = try EnvelopeRows.state(of: folder, in: database)
            let uidValidityChanged = existing.map { $0.uidValidity != uidValidity } ?? false
            // A renumbered folder keeps nothing: its rows and its record go
            // in the transaction that writes the new UIDVALIDITY, so no
            // reader finds old UIDs under the new one.
            if uidValidityChanged { try EnvelopeRows.deleteRows(of: folder, in: database) }
            try EnvelopeRows.setState(uidValidity: uidValidity, uidNext: uidNext, of: folder, in: database)
            for envelope in envelopes {
                try EnvelopeRows.upsert(envelope, into: folder, in: database)
            }
            // The caller's record, or the saved one it says nothing about,
            // kept only while every row it names is in the folder.
            let saved = try EnvelopeRows.window(of: folder, in: database)
            guard let record = window ?? saved else { return uidValidityChanged }
            let present = try EnvelopeRows.uids(of: folder, in: database)
            let kept = record.vouches(for: present) ? record : nil
            if kept != saved { try EnvelopeRows.setWindow(kept, of: folder, in: database) }
            return uidValidityChanged
        }
    }

    func markAllSeen(folder: String) throws -> [Envelope] {
        try bringIn(folder, replacing: false)
        return try write { database -> [Envelope] in
            guard try EnvelopeRows.state(of: folder, in: database) != nil else { return [] }
            let unseen = try database.rows(
                "SELECT json FROM envelopes WHERE folder = ? AND seen = 0 ORDER BY uid", [.text(folder)]
            )
            let decoder = JSONDecoder()
            var changed: [Envelope] = []
            for row in unseen {
                guard let envelope = try? decoder.decode(Envelope.self, from: row.data(0)),
                      !envelope.flags.contains(.seen) else { continue }
                changed.append(envelope.withFlags(envelope.flags.union([.seen])))
            }
            guard !changed.isEmpty else { return [] }
            guard !self.isClosed else { throw MailStoreError.closed }
            // The rows are the same rows, with a flag changed, so the
            // window record is left as it is.
            for envelope in changed {
                try EnvelopeRows.upsert(envelope, into: folder, in: database)
            }
            return changed
        }
    }

    /// A UID with no row is left without one: there is no envelope to put
    /// in it. A ref made under another UIDVALIDITY than the folder's is
    /// passed over, since its UID may name a different message now; the
    /// check is made in the transaction that writes.
    func setFlag(_ flag: Flag, added: Bool, on refs: [MessageRef], in folder: String) throws -> [Envelope] {
        guard !refs.isEmpty else { return [] }
        try bringIn(folder, replacing: false)
        return try write { database -> [Envelope] in
            guard let state = try EnvelopeRows.state(of: folder, in: database) else { return [] }
            var changed: [Envelope] = []
            for ref in refs where !ref.conflicts(withUIDValidity: state.uidValidity) {
                guard let envelope = try EnvelopeRows.envelope(ref.uid, of: folder, in: database),
                      let flipped = envelope.settingFlag(flag, added: added) else { continue }
                changed.append(flipped)
            }
            guard !changed.isEmpty else { return [] }
            guard !self.isClosed else { throw MailStoreError.closed }
            // The same rows, with a flag changed, so the window record is
            // left as it is. The upsert writes the `seen` and `flagged`
            // columns and the envelope together.
            for envelope in changed {
                try EnvelopeRows.upsert(envelope, into: folder, in: database)
            }
            return changed
        }
    }

    func remove(uids: [UInt32], folder: String) throws -> Bool {
        guard !uids.isEmpty else { return false }
        try bringIn(folder, replacing: false)
        return try write { database -> Bool in
            guard try EnvelopeRows.state(of: folder, in: database) != nil else { return false }
            let present = try EnvelopeRows.uids(of: folder, in: database)
            let removed = Set(uids).intersection(present)
            guard !removed.isEmpty else { return false }
            guard !self.isClosed else { throw MailStoreError.closed }
            for uid in removed {
                try database.run(
                    "DELETE FROM envelopes WHERE folder = ? AND uid = ?", [.text(folder), .integer(Int64(uid))]
                )
            }
            // The rows left the folder, so the record's own count moves
            // with them and it goes on vouching for the rest.
            if let saved = try EnvelopeRows.window(of: folder, in: database) {
                try EnvelopeRows.setWindow(saved.removing(removed), of: folder, in: database)
            }
            return true
        }
    }

    func invalidate(folder: String) {
        // A file left waiting would bring the folder's list back.
        if !pending.discard(folder) {
            CabalmailLog.warn("MailStore", "a dropped folder's snapshot file could not be deleted")
        }
        do {
            try write { database in
                try EnvelopeRows.forget(folder, in: database)
            }
        } catch {
            CabalmailLog.warn("MailStore", "a folder's saved list could not be dropped: \(error)")
        }
    }

    /// Deletes the file and the snapshot files still waiting, which would
    /// otherwise bring their folders back. The next use starts a new file,
    /// so the storage stays usable.
    ///
    /// A file that cannot be deleted has its tables emptied and is then
    /// rebuilt and its log cut to nothing, so the rows do not stay in its
    /// free pages. That is still answered as a failure, for the cache to
    /// report: the file is on disk. So is a snapshot file left behind.
    func clearAll() throws -> Error? {
        var failure: Error?
        if let undeleted = try store.reset() {
            failure = undeleted
            do {
                try store.empty()
            } catch {
                CabalmailLog.warn("MailStore", "\(MailStore.fileName) could be neither deleted nor emptied: \(error)")
            }
        }
        let left = pending.removeAll()
        return failure ?? left
    }

    private func write<Output>(_ body: (SQLiteDatabase) throws -> Output) throws -> Output {
        try store.withDatabase { database in
            try database.transaction { try body(database) }
        }
    }

    // MARK: - Importing

    /// Brings the folder's snapshot file in, if one is waiting, before the
    /// folder is used.
    ///
    /// A file that can be read replaces the folder's rows, in one
    /// transaction, and is then deleted; one that does not decode clears
    /// them, as the JSON storage read such a file as no saved list. A
    /// transaction that fails throws and leaves the file for the next use:
    /// the failure is this call's, not a reason to lose every folder.
    ///
    /// A file that cannot be read throws as well, unless `replacing`: the
    /// caller is about to write what the server just sent and does not
    /// wait for it. The file is then passed over until the next launch,
    /// which tries it again, and the write lands on the rows as they are.
    /// It is not deleted and the rows are not cleared: a device still
    /// locked after a restart cannot read a file that is perfectly good,
    /// and a merge then must not cost the folder its saved list.
    private func bringIn(_ folder: String, replacing: Bool) throws {
        if !pending.isListed {
            // The files are looked for once the store has opened: until
            // then nothing here can be answered anyway, and a container
            // that cannot be read yet must not be taken for an empty one.
            try store.withDatabase { _ in }
            pending.storeOpened()
        }
        guard pending.isWaiting(for: folder) else { return }
        guard !isClosed else { throw MailStoreError.closed }
        switch pending.contents(for: folder) {
        case .none:
            return
        case .snapshot(let snapshot):
            try write { database in
                try EnvelopeRows.forget(folder, in: database)
                try EnvelopeRows.replace(folder, with: snapshot, in: database)
            }
            pending.finish(folder)
        case .undecodable:
            try write { database in
                try EnvelopeRows.forget(folder, in: database)
            }
            pending.finish(folder)
        case .unreadable(let error):
            guard replacing else { throw error }
            pending.giveUp(on: folder)
        }
    }
}
