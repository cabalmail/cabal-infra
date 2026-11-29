import Foundation

/// `EnvelopeCache`'s folders in `mail.sqlite` (`MailStore`, `MailSchema`).
///
/// Every write is one transaction, and touches the rows it changes rather
/// than the folder: merging a page into a folder of thousands writes that
/// page. The rules for a window record are `EnvelopeCache.WindowRecord`'s
/// own (`vouches`, `removing`), the same ones the JSON storage applies.
final class SQLiteEnvelopeStorage: EnvelopeStorage {
    private typealias Value = SQLiteDatabase.Value
    private typealias WindowRecord = EnvelopeCache.WindowRecord

    private let store: MailStore
    private(set) var isClosed = false

    init(store: MailStore) {
        self.store = store
    }

    func close() {
        isClosed = true
    }

    // MARK: - Reading

    func snapshot(for folder: String) -> EnvelopeCache.Snapshot? {
        try? store.withDatabase { database -> EnvelopeCache.Snapshot? in
            guard let state = try Self.state(of: folder, in: database) else { return nil }
            var envelopes: [UInt32: Envelope] = [:]
            let decoder = JSONDecoder()
            for row in try database.rows("SELECT json FROM envelopes WHERE folder = ?", [.text(folder)]) {
                // A row this build cannot read is left out, like a message
                // never cached; the next merge of its page writes it again.
                guard let envelope = try? decoder.decode(Envelope.self, from: row.data(0)) else { continue }
                envelopes[envelope.uid] = envelope
            }
            // A record is only handed out over rows that came with it.
            let window = try? Self.window(of: folder, in: database)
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
        try write { database in
            try Self.deleteRows(of: folder, in: database)
            try Self.setState(uidValidity: snapshot.uidValidity, uidNext: snapshot.uidNext, of: folder, in: database)
            for envelope in snapshot.envelopes.values {
                try Self.upsert(envelope, into: folder, in: database)
            }
            try Self.setWindow(snapshot.window, of: folder, in: database)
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
        return try write { database -> Bool in
            let existing = try Self.state(of: folder, in: database)
            let uidValidityChanged = existing.map { $0.uidValidity != uidValidity } ?? false
            // A renumbered folder keeps nothing: its rows and its record go
            // in the transaction that writes the new UIDVALIDITY, so no
            // reader finds old UIDs under the new one.
            if uidValidityChanged { try Self.deleteRows(of: folder, in: database) }
            try Self.setState(uidValidity: uidValidity, uidNext: uidNext, of: folder, in: database)
            for envelope in envelopes {
                try Self.upsert(envelope, into: folder, in: database)
            }
            // The caller's record, or the saved one it says nothing about,
            // kept only while every row it names is in the folder.
            let saved = try Self.window(of: folder, in: database)
            guard let record = window ?? saved else { return uidValidityChanged }
            let present = try Self.uids(of: folder, in: database)
            let kept = record.vouches(for: present) ? record : nil
            if kept != saved { try Self.setWindow(kept, of: folder, in: database) }
            return uidValidityChanged
        }
    }

    func markAllSeen(folder: String) throws -> [Envelope] {
        try write { database -> [Envelope] in
            guard try Self.state(of: folder, in: database) != nil else { return [] }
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
                try Self.upsert(envelope, into: folder, in: database)
            }
            return changed
        }
    }

    func remove(uids: [UInt32], folder: String) throws -> Bool {
        guard !uids.isEmpty else { return false }
        return try write { database -> Bool in
            guard try Self.state(of: folder, in: database) != nil else { return false }
            let present = try Self.uids(of: folder, in: database)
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
            if let saved = try Self.window(of: folder, in: database) {
                try Self.setWindow(saved.removing(removed), of: folder, in: database)
            }
            return true
        }
    }

    func invalidate(folder: String) {
        do {
            try write { database in
                try Self.deleteRows(of: folder, in: database)
                try database.run("DELETE FROM folders WHERE folder = ?", [.text(folder)])
            }
        } catch {
            CabalmailLog.warn("MailStore", "a folder's saved list could not be dropped: \(error)")
        }
    }

    func clearAll() throws -> Error? {
        do {
            try write { database in
                try database.exec("DELETE FROM envelopes; DELETE FROM windows; DELETE FROM folders;")
            }
            return nil
        } catch {
            // The file is still usable; what could not be done is the
            // removal, which the cache reports once it has announced.
            return error
        }
    }

    private func write<Output>(_ body: (SQLiteDatabase) throws -> Output) throws -> Output {
        try store.withDatabase { database in
            try database.transaction { try body(database) }
        }
    }

    // MARK: - Rows

    private struct FolderState {
        let uidValidity: UInt32
        let uidNext: UInt32
    }

    private static func state(of folder: String, in database: SQLiteDatabase) throws -> FolderState? {
        try database.rows("SELECT uid_validity, uid_next FROM folders WHERE folder = ?", [.text(folder)])
            .first
            .map { FolderState(uidValidity: UInt32(clamping: $0.int(0)), uidNext: UInt32(clamping: $0.int(1))) }
    }

    private static func setState(
        uidValidity: UInt32, uidNext: UInt32, of folder: String, in database: SQLiteDatabase
    ) throws {
        try database.run(
            "INSERT OR REPLACE INTO folders (folder, uid_validity, uid_next) VALUES (?, ?, ?)",
            [.text(folder), .integer(Int64(uidValidity)), .integer(Int64(uidNext))]
        )
    }

    private static func uids(of folder: String, in database: SQLiteDatabase) throws -> Set<UInt32> {
        Set(
            try database.rows("SELECT uid FROM envelopes WHERE folder = ?", [.text(folder)])
                .map { UInt32(clamping: $0.int(0)) }
        )
    }

    /// The folder's envelopes and window record, not its `folders` row.
    private static func deleteRows(of folder: String, in database: SQLiteDatabase) throws {
        try database.run("DELETE FROM envelopes WHERE folder = ?", [.text(folder)])
        try database.run("DELETE FROM windows WHERE folder = ?", [.text(folder)])
    }

    private static func upsert(_ envelope: Envelope, into folder: String, in database: SQLiteDatabase) throws {
        let json = try JSONEncoder().encode(envelope)
        let binds: [Value] = [
            .text(folder),
            .integer(Int64(envelope.uid)),
            Value(envelope.messageId),
            real(envelope.date),
            real(envelope.internalDate),
            envelope.size.map { Value.integer(Int64($0)) } ?? .null,
            Value(envelope.subject),
            .text(envelope.from.map(\.formatted).joined(separator: ", ")),
            .text(envelope.to.map(\.formatted).joined(separator: ", ")),
            Value(envelope.flags.contains(.seen)),
            Value(envelope.flags.contains(.flagged)),
            .blob(json),
        ]
        try database.run(
            """
            INSERT OR REPLACE INTO envelopes (
                folder, uid, message_id, date, internal_date, size, subject, from_text, to_text,
                seen, flagged, json
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            binds
        )
    }

    private static func real(_ date: Date?) -> Value {
        date.map { Value.real($0.timeIntervalSince1970) } ?? .null
    }

    // MARK: - Window records

    /// The folder's record. One row per folder is kept, whatever its order.
    private static func window(of folder: String, in database: SQLiteDatabase) throws -> WindowRecord? {
        let rows = try database.rows(
            "SELECT sort, total, uid_next, uids FROM windows WHERE folder = ? LIMIT 1", [.text(folder)]
        )
        guard let row = rows.first else { return nil }
        let decoder = JSONDecoder()
        return WindowRecord(
            total: UInt32(clamping: row.int(1)),
            uidNext: UInt32(clamping: row.int(2)),
            sort: try decoder.decode(SortCriterion.self, from: Data(row.string(0).utf8)),
            uids: try decoder.decode([UInt32].self, from: Data(row.string(3).utf8))
        )
    }

    /// JSON as the text a `TEXT` column holds.
    private static func text(_ json: Data) throws -> String {
        guard let text = String(bytes: json, encoding: .utf8) else {
            throw CabalmailError.storage("a window record did not encode as UTF-8")
        }
        return text
    }

    /// Replaces the folder's record with `record`, or with none.
    private static func setWindow(_ record: WindowRecord?, of folder: String, in database: SQLiteDatabase) throws {
        try database.run("DELETE FROM windows WHERE folder = ?", [.text(folder)])
        guard let record else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let sort = try Self.text(encoder.encode(record.sort))
        let uids = try Self.text(encoder.encode(record.uids))
        try database.run(
            "INSERT INTO windows (folder, sort, total, uid_next, uids) VALUES (?, ?, ?, ?, ?)",
            [.text(folder), .text(sort), .integer(Int64(record.total)), .integer(Int64(record.uidNext)), .text(uids)]
        )
    }
}
