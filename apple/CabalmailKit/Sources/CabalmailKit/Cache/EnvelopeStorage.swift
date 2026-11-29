import Foundation

/// Where `EnvelopeCache` keeps its folders: the JSON file per folder the
/// app ships with today (`JSONEnvelopeStorage`), or `mail.sqlite`
/// (`SQLiteEnvelopeStorage`), which is built and tested but not yet what
/// production selects (`docs/1.x/post-wave-3/sqlite-mail-store.md`,
/// Phase 2).
///
/// The seam is at the cache's operations, not at "read a folder, write a
/// folder": a storage that can change three rows of a large folder should
/// not be handed the whole folder to write back. Each write answers with
/// what it changed, and the cache announces that on `changes()`, so both
/// storages produce the same events.
///
/// A storage is owned by one `EnvelopeCache` and only called from inside
/// that actor.
protocol EnvelopeStorage: AnyObject {
    /// Set by `close()`: nothing is written from then on, and a write that
    /// would have changed something throws `MailStoreError.closed`.
    var isClosed: Bool { get }
    func close()

    /// The folder as saved, or nil when it has no saved list or the list
    /// cannot be read.
    func snapshot(for folder: String) -> EnvelopeCache.Snapshot?

    /// Replaces the folder with `snapshot`, record included, as given.
    func store(_ snapshot: EnvelopeCache.Snapshot, for folder: String) throws

    /// Folds `envelopes` into the folder (`EnvelopeCache.merge`). Answers
    /// whether the folder had a saved list under another UIDVALIDITY, which
    /// this write dropped.
    func merge(
        envelopes: [Envelope],
        uidValidity: UInt32,
        uidNext: UInt32,
        window: EnvelopeCache.WindowRecord?,
        into folder: String
    ) throws -> Bool

    /// Marks every saved envelope of the folder seen and answers the ones
    /// it changed, as they now are.
    func markAllSeen(folder: String) throws -> [Envelope]

    /// Drops `uids` from the folder. Answers whether any of them was there.
    func remove(uids: [UInt32], folder: String) throws -> Bool

    /// Drops the folder's saved list. Best effort, as it always was.
    func invalidate(folder: String)

    /// Drops every folder and leaves the storage usable. Throws when it
    /// could not be left usable; answers the failure when what was saved
    /// could not be removed, for the cache to throw once it has announced
    /// the clear.
    func clearAll() throws -> Error?
}

/// One JSON file per folder, rewritten whole by every write: the storage
/// `EnvelopeCache` has always had, moved here unchanged.
final class JSONEnvelopeStorage: EnvelopeStorage {
    private let directory: URL
    private let fileManager: FileManager
    private(set) var isClosed = false

    init(directory: URL, fileManager: FileManager) throws {
        self.directory = directory
        self.fileManager = fileManager
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        Self.removeLegacySnapshots(in: directory, using: fileManager)
    }

    func close() {
        isClosed = true
    }

    func snapshot(for folder: String) -> EnvelopeCache.Snapshot? {
        let url = fileURL(for: folder)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(EnvelopeCache.Snapshot.self, from: data)
    }

    func store(_ snapshot: EnvelopeCache.Snapshot, for folder: String) throws {
        guard !isClosed else { throw MailStoreError.closed }
        let url = fileURL(for: folder)
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: url, options: .atomic)
    }

    func merge(
        envelopes: [Envelope],
        uidValidity: UInt32,
        uidNext: UInt32,
        window: EnvelopeCache.WindowRecord?,
        into folder: String
    ) throws -> Bool {
        let existing = snapshot(for: folder)
        var merged: [UInt32: Envelope]
        let uidValidityChanged: Bool
        if let existing, existing.uidValidity == uidValidity {
            merged = existing.envelopes
            uidValidityChanged = false
        } else {
            merged = [:]
            uidValidityChanged = existing != nil
        }
        for envelope in envelopes {
            merged[envelope.uid] = envelope
        }
        // The caller's record, or the saved one it says nothing about. A
        // renumbered folder keeps neither: the rows it named are gone with
        // the UIDs they were read at.
        let record = window ?? (uidValidityChanged ? nil : existing?.window)
        try store(
            EnvelopeCache.Snapshot(
                uidValidity: uidValidity,
                uidNext: uidNext,
                envelopes: merged,
                window: record.flatMap { $0.vouches(for: merged.keys) ? $0 : nil }
            ),
            for: folder
        )
        return uidValidityChanged
    }

    func markAllSeen(folder: String) throws -> [Envelope] {
        guard let existing = snapshot(for: folder) else { return [] }
        var envelopes = existing.envelopes
        var changed: [Envelope] = []
        for (uid, envelope) in envelopes where !envelope.flags.contains(.seen) {
            let seen = envelope.withFlags(envelope.flags.union([.seen]))
            envelopes[uid] = seen
            changed.append(seen)
        }
        guard !changed.isEmpty else { return [] }
        try store(
            EnvelopeCache.Snapshot(
                uidValidity: existing.uidValidity,
                uidNext: existing.uidNext,
                envelopes: envelopes,
                // The rows are the same rows, with a flag changed, so the
                // window record still vouches for them.
                window: existing.window
            ),
            for: folder
        )
        return changed
    }

    func remove(uids: [UInt32], folder: String) throws -> Bool {
        guard let existing = snapshot(for: folder) else { return false }
        var envelopes = existing.envelopes
        var removed: Set<UInt32> = []
        for uid in uids where envelopes.removeValue(forKey: uid) != nil {
            removed.insert(uid)
        }
        guard !removed.isEmpty else { return false }
        try store(
            EnvelopeCache.Snapshot(
                uidValidity: existing.uidValidity,
                uidNext: existing.uidNext,
                envelopes: envelopes,
                // The rows left the folder, so the record's own count moves
                // with them and it goes on vouching for the rest.
                window: existing.window?.removing(removed)
            ),
            for: folder
        )
        return true
    }

    func invalidate(folder: String) {
        try? fileManager.removeItem(at: fileURL(for: folder))
    }

    /// The directory is recreated empty so the storage stays usable.
    func clearAll() throws -> Error? {
        let failure = WipeReport.remove(directory, using: fileManager)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return failure
    }

    private static let fileSuffix = ".envelopes.json"

    private func fileURL(for folder: String) -> URL {
        // One path component per folder, and a different one for every
        // distinct folder: the old collapse of `/` and `.` into `_` gave
        // `a/b` and `a_b` the same file (#1871, `FolderCacheName`).
        directory.appendingPathComponent(
            FolderCacheName.component(for: folder) + Self.fileSuffix
        )
    }

    /// Drops snapshots written under the pre-#1871 names, once, at open.
    ///
    /// They cannot be renamed: the old name does not say which folder wrote
    /// it, which is the defect. A snapshot is rebuilt from the server on the
    /// next online visit, so dropping is the whole migration.
    private static func removeLegacySnapshots(in directory: URL, using fileManager: FileManager) {
        let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasSuffix(fileSuffix) {
            let base = String(name.dropLast(fileSuffix.count))
            guard !FolderCacheName.isCurrent(base: base) else { continue }
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
    }
}
