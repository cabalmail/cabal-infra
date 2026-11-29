import Foundation

/// The statements `SQLiteEnvelopeStorage` is made of: one folder's rows in
/// `mail.sqlite`'s `folders`, `envelopes` and `windows` tables
/// (`MailSchema`). Each runs on the connection it is handed, inside
/// whatever transaction the caller opened.
enum EnvelopeRows {
    struct FolderState {
        let uidValidity: UInt32
        let uidNext: UInt32
    }

    static func state(of folder: String, in database: SQLiteDatabase) throws -> FolderState? {
        try database.rows("SELECT uid_validity, uid_next FROM folders WHERE folder = ?", [.text(folder)])
            .first
            .map { FolderState(uidValidity: UInt32(clamping: $0.int(0)), uidNext: UInt32(clamping: $0.int(1))) }
    }

    static func setState(
        uidValidity: UInt32, uidNext: UInt32, of folder: String, in database: SQLiteDatabase
    ) throws {
        try database.run(
            "INSERT OR REPLACE INTO folders (folder, uid_validity, uid_next) VALUES (?, ?, ?)",
            [.text(folder), .integer(Int64(uidValidity)), .integer(Int64(uidNext))]
        )
    }

    static func uids(of folder: String, in database: SQLiteDatabase) throws -> Set<UInt32> {
        Set(
            try database.rows("SELECT uid FROM envelopes WHERE folder = ?", [.text(folder)])
                .map { UInt32(clamping: $0.int(0)) }
        )
    }

    /// The folder's saved envelope for `uid`; nil when it has none, or has
    /// one this build cannot read.
    static func envelope(_ uid: UInt32, of folder: String, in database: SQLiteDatabase) throws -> Envelope? {
        try database.rows(
            "SELECT json FROM envelopes WHERE folder = ? AND uid = ?", [.text(folder), .integer(Int64(uid))]
        ).first.flatMap { try? JSONDecoder().decode(Envelope.self, from: $0.data(0)) }
    }

    /// The folder's envelopes and window record, not its `folders` row.
    static func deleteRows(of folder: String, in database: SQLiteDatabase) throws {
        try database.run("DELETE FROM envelopes WHERE folder = ?", [.text(folder)])
        try database.run("DELETE FROM windows WHERE folder = ?", [.text(folder)])
    }

    static func upsert(_ envelope: Envelope, into folder: String, in database: SQLiteDatabase) throws {
        let json = try JSONEncoder().encode(envelope)
        let binds: [SQLiteDatabase.Value] = [
            .text(folder),
            .integer(Int64(envelope.uid)),
            SQLiteDatabase.Value(envelope.messageId),
            real(envelope.date),
            real(envelope.internalDate),
            envelope.size.map { SQLiteDatabase.Value.integer(Int64($0)) } ?? .null,
            SQLiteDatabase.Value(envelope.subject),
            .text(envelope.from.map(\.formatted).joined(separator: ", ")),
            .text(envelope.to.map(\.formatted).joined(separator: ", ")),
            SQLiteDatabase.Value(envelope.flags.contains(.seen)),
            SQLiteDatabase.Value(envelope.flags.contains(.flagged)),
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

    static func real(_ date: Date?) -> SQLiteDatabase.Value {
        date.map { SQLiteDatabase.Value.real($0.timeIntervalSince1970) } ?? .null
    }

    // MARK: - Window records

    /// The folder's record. One row per folder is kept, whatever its order.
    static func window(of folder: String, in database: SQLiteDatabase) throws -> EnvelopeCache.WindowRecord? {
        let rows = try database.rows(
            "SELECT sort, total, uid_next, uids FROM windows WHERE folder = ? LIMIT 1", [.text(folder)]
        )
        guard let row = rows.first else { return nil }
        let decoder = JSONDecoder()
        return EnvelopeCache.WindowRecord(
            total: UInt32(clamping: row.int(1)),
            uidNext: UInt32(clamping: row.int(2)),
            sort: try decoder.decode(SortCriterion.self, from: Data(row.string(0).utf8)),
            uids: try decoder.decode([UInt32].self, from: Data(row.string(3).utf8))
        )
    }

    /// JSON as the text a `TEXT` column holds.
    static func text(_ json: Data) throws -> String {
        guard let text = String(bytes: json, encoding: .utf8) else {
            throw CabalmailError.storage("a window record did not encode as UTF-8")
        }
        return text
    }

    /// Replaces the folder's record with `record`, or with none.
    static func setWindow(
        _ record: EnvelopeCache.WindowRecord?, of folder: String, in database: SQLiteDatabase
    ) throws {
        try database.run("DELETE FROM windows WHERE folder = ?", [.text(folder)])
        guard let record else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let sort = try text(encoder.encode(record.sort))
        let uids = try text(encoder.encode(record.uids))
        try database.run(
            "INSERT INTO windows (folder, sort, total, uid_next, uids) VALUES (?, ?, ?, ?, ?)",
            [.text(folder), .text(sort), .integer(Int64(record.total)), .integer(Int64(record.uidNext)), .text(uids)]
        )
    }

    /// Replaces everything saved for the folder with `snapshot`, record
    /// included, as given.
    static func replace(_ folder: String, with snapshot: EnvelopeCache.Snapshot, in database: SQLiteDatabase) throws {
        try deleteRows(of: folder, in: database)
        try setState(uidValidity: snapshot.uidValidity, uidNext: snapshot.uidNext, of: folder, in: database)
        for envelope in snapshot.envelopes.values {
            try upsert(envelope, into: folder, in: database)
        }
        try setWindow(snapshot.window, of: folder, in: database)
    }

    /// Drops everything saved for the folder, its `folders` row included.
    static func forget(_ folder: String, in database: SQLiteDatabase) throws {
        try deleteRows(of: folder, in: database)
        try database.run("DELETE FROM folders WHERE folder = ?", [.text(folder)])
    }
}
