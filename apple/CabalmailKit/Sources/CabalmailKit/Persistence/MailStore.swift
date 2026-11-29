import Foundation

/// An account's `mail.sqlite`: the envelopes, the per-folder state and the
/// saved windows of its mail (`docs/1.x/post-wave-3/sqlite-mail-store.md`,
/// Phase 2). `EnvelopeCache` reads and writes it through
/// `SQLiteEnvelopeStorage`.
///
/// The file is a cache of server state and nothing else (the plan's design
/// rule 1): everything in it is fetched again online. So a file that cannot
/// be opened, cannot be migrated, or was written by a newer schema is
/// deleted and started again (`openRecovering`), never set aside as the
/// feed store's file is. That one also holds changes not yet sent.
///
/// Not selected in production yet: the app still keeps its saved lists in
/// JSON files, and nothing creates this file outside the tests.
///
/// One connection, behind a lock and with a synchronous API, rather than an
/// actor: the caches that use it are actors whose writes must not suspend,
/// so that closing one means no write of its is under way.
/// `@unchecked Sendable` for the connection, which is not thread-safe by
/// itself and is only ever touched while the lock is held.
final class MailStore: @unchecked Sendable {
    static let fileName = "mail.sqlite"
    static let schemaVersion = 1

    /// The schema, one step per version. A file from a newer build is
    /// refused, and `openRecovering` then drops it.
    static let migrator = SchemaMigrator(name: fileName, steps: [.sql(MailSchema.version1)])

    /// The directory the file is in: the account's.
    let directory: URL
    private let lock = NSLock()
    private var database: SQLiteDatabase?

    /// Where an account's file is.
    static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
    }

    /// Opens the file in `directory`, creating both if need be, and brings
    /// it to this build's schema. Throws when it cannot, leaving the file
    /// as it found it. `migrator` is this build's unless a test passes one.
    init(directory: URL, migrator: SchemaMigrator = MailStore.migrator) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
        let database = try SQLiteDatabase(path: Self.fileURL(in: directory).path)
        try database.exec("PRAGMA journal_mode = WAL")
        try database.exec("PRAGMA synchronous = NORMAL")
        try migrator.migrate(database, newerSchema: .refuse)
        self.database = database
    }

    /// Opens the store, and when the file cannot be opened or migrated -
    /// damaged, or written by a newer schema - deletes it and opens a new,
    /// empty one, once. The drop is logged, so a soak can see that it
    /// happened. Throws when the new file fails too, or the old one cannot
    /// be removed: it does not try again.
    static func openRecovering(directory: URL, migrator: SchemaMigrator = MailStore.migrator) throws -> MailStore {
        do {
            return try MailStore(directory: directory, migrator: migrator)
        } catch {
            CabalmailLog.warn("MailStore", "dropping \(fileName), which could not be opened: \(error)")
            try drop(in: directory)
        }
        return try MailStore(directory: directory, migrator: migrator)
    }

    /// Deletes the file and its write-ahead log and shared-memory files.
    /// One of those left behind would be read as the next file's.
    static func drop(in directory: URL) throws {
        let file = fileURL(in: directory)
        for suffix in ["", "-wal", "-shm"] {
            if let failure = WipeReport.remove(URL(fileURLWithPath: file.path + suffix), using: .default) {
                throw failure
            }
        }
    }

    /// Runs `body` on the connection, with nothing else using it meanwhile.
    /// Throws `MailStoreError.closed` once the store is closed.
    func withDatabase<Output>(_ body: (SQLiteDatabase) throws -> Output) throws -> Output {
        try lock.withLock {
            guard let database else { throw MailStoreError.closed }
            return try body(database)
        }
    }

    /// Closes the file for good, before its directory is removed. Returns
    /// once no statement is running.
    func close() {
        lock.withLock {
            database?.close()
            database = nil
        }
    }
}

/// `mail.sqlite`'s tables.
///
/// `folders` has a row for every folder with a saved list, which may be an
/// empty one, and holds what a list is read against: the folder's
/// UIDVALIDITY and UIDNEXT. Counts are not here; they stay in the folder
/// list's own file (`FolderStateCache`). UIDVALIDITY is on the folder and
/// not on each envelope, where copies could disagree: a write that finds it
/// changed deletes the folder's envelopes and window in its own transaction.
///
/// `envelopes` keeps each envelope as the JSON the snapshot files hold
/// (`json`), beside a few columns copied out of it for sorting and search.
/// A schema that shadowed every field would need a step each time the
/// envelope grows. Only `seen` is read so far, by Mark All as Read.
///
/// `windows` is where a folder's rows sat on the server
/// (`EnvelopeCache.WindowRecord`), keyed by folder and sort order. A folder
/// has at most one row for now, under the order its record was read in,
/// because a snapshot carries one record.
///
/// `folder` is the folder's exact path, compared byte for byte, so `a/b`
/// and `a_b`, and `Foo` and `foo`, are different folders with no file name
/// in between (#1871).
enum MailSchema {
    static let version1 = """
        CREATE TABLE folders (
            folder TEXT NOT NULL PRIMARY KEY,
            uid_validity INTEGER NOT NULL,
            uid_next INTEGER NOT NULL
        ) WITHOUT ROWID;
        CREATE TABLE envelopes (
            folder TEXT NOT NULL,
            uid INTEGER NOT NULL,
            message_id TEXT,
            date REAL,
            internal_date REAL,
            size INTEGER,
            subject TEXT,
            from_text TEXT,
            to_text TEXT,
            seen INTEGER NOT NULL,
            flagged INTEGER NOT NULL,
            json BLOB NOT NULL,
            PRIMARY KEY (folder, uid)
        ) WITHOUT ROWID;
        CREATE TABLE windows (
            folder TEXT NOT NULL,
            sort TEXT NOT NULL,
            total INTEGER NOT NULL,
            uid_next INTEGER NOT NULL,
            uids TEXT NOT NULL,
            PRIMARY KEY (folder, sort)
        ) WITHOUT ROWID;
        """
}
