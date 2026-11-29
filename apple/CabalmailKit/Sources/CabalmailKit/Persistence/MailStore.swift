import Foundation
import SQLite3

/// An account's `mail.sqlite`: the envelopes, the per-folder state and the
/// saved windows of its mail (`docs/1.x/post-wave-3/sqlite-mail-store.md`,
/// Phase 2). `EnvelopeCache` reads and writes it through
/// `SQLiteEnvelopeStorage`.
///
/// The file is a cache of server state and nothing else (the plan's design
/// rule 1): everything in it is fetched again online. So a file that is
/// damaged, cannot be migrated, or was written by a newer schema is deleted
/// and started again, never set aside as the feed store's file is. That one
/// also holds changes not yet sent.
///
/// Deleting it still costs something: until the next refresh the account
/// has no saved lists, and offline it has none at all. So the file goes
/// only when a failure says something about the file (`dropsFile`). A
/// device still locked after a restart, a full disk and a busy file say
/// nothing about it, and the store is then unavailable instead: its calls
/// throw, and a later one tries the open again.
///
/// It opens at its first use, not when it is made. A process can start
/// while the file cannot be read yet, and must find its saved lists once
/// it can; and nothing reads the disk while the account's stores are being
/// handed out.
///
/// One connection, behind a lock and with a synchronous API, rather than an
/// actor: the caches that use it are actors whose writes must not suspend,
/// so that closing one means no write of its is under way.
/// `@unchecked Sendable` for the connection and the state around it, which
/// are only ever touched while the lock is held.
final class MailStore: @unchecked Sendable {
    static let fileName = "mail.sqlite"
    static let schemaVersion = 2

    /// The schema, one step per version. A file from a newer build is
    /// dropped at the open.
    static let migrator = SchemaMigrator(
        name: fileName, steps: [.sql(MailSchema.version1), .sql(MailSchema.version2)]
    )

    /// How long after an open that failed the next one is tried. Calls in
    /// between fail at once with the same error.
    static let defaultRetryInterval: TimeInterval = 1

    /// The directory the file is in: the account's.
    let directory: URL
    private let migrator: SchemaMigrator
    private let retryInterval: TimeInterval
    private let busyTimeoutMilliseconds: Int32
    /// What deletes the file for `reset()`.
    private let fileManager: FileManager
    private let lock = NSLock()

    private enum State {
        case unopened
        case open(SQLiteDatabase)
        case closed
    }

    private var state = State.unopened
    /// How many connections this store has opened: one at its first use,
    /// and another after each `reset()`. The file behind a later one may be
    /// a new file, so whoever keeps something in step with the tables
    /// (`BodyIndex`) checks again when the number has moved.
    private var connectionNumber = 0
    /// The open that last failed: when, and with what.
    private var lastFailure: (at: Date, error: Error)?

    /// Where an account's file is.
    static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
    }

    /// Beside the file when a statement found it damaged after a good open:
    /// the next open drops the file. A connection in use is not swapped for
    /// a new file under the caches that hold it.
    static func damageMarkerURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName + ".damaged")
    }

    /// The store of the file in `directory`, which is created if need be.
    /// The file itself is not opened or created until the first
    /// `withDatabase`. `migrator`, `retryInterval`,
    /// `busyTimeoutMilliseconds` and `fileManager` are this build's unless
    /// a test passes others.
    init(
        directory: URL,
        migrator: SchemaMigrator = MailStore.migrator,
        retryInterval: TimeInterval = MailStore.defaultRetryInterval,
        busyTimeoutMilliseconds: Int32 = SQLiteDatabase.defaultBusyTimeoutMilliseconds,
        fileManager: FileManager = .default
    ) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
        self.migrator = migrator
        self.retryInterval = retryInterval
        self.busyTimeoutMilliseconds = busyTimeoutMilliseconds
        self.fileManager = fileManager
    }

    /// Runs `body` on the connection, with nothing else using it meanwhile,
    /// opening the file first if it is not open. Throws
    /// `MailStoreError.closed` once the store is closed, and the open's own
    /// error while the file cannot be opened.
    func withDatabase<Output>(_ body: (SQLiteDatabase) throws -> Output) throws -> Output {
        try withConnection { database, _ in try body(database) }
    }

    /// `withDatabase`, also handing `body` the number of the connection it
    /// runs on (`connectionNumber`).
    func withConnection<Output>(_ body: (SQLiteDatabase, Int) throws -> Output) throws -> Output {
        try lock.withLock {
            let database = try connection()
            do {
                return try body(database, connectionNumber)
            } catch {
                markIfDamaged(by: database)
                throw error
            }
        }
    }

    /// Runs `body` on the connection only where there is a file to run it
    /// on: the store is open, or its file is on disk. It never makes the
    /// file, and on a closed store it does nothing. For taking rows out,
    /// where no file means no rows, and where making one would leave a
    /// file behind a wipe that has just deleted it.
    func withDatabaseIfPresent(_ body: (SQLiteDatabase) throws -> Void) throws {
        try lock.withLock {
            switch state {
            case .closed:
                return
            case .unopened:
                guard FileManager.default.fileExists(atPath: Self.fileURL(in: directory).path) else { return }
            case .open:
                break
            }
            let database = try connection()
            do {
                try body(database)
            } catch {
                markIfDamaged(by: database)
                throw error
            }
        }
    }

    /// Empties every table and rebuilds the file, so the rows do not stay
    /// in its free pages or its log. For a file `reset()` could not delete.
    func empty() throws {
        try withDatabase { database in
            try database.transaction {
                try database.exec(MailSchema.tables.map { "DELETE FROM \($0);" }.joined(separator: " "))
            }
            // Neither runs inside a transaction.
            try database.exec("VACUUM")
            try database.exec("PRAGMA wal_checkpoint(TRUNCATE)")
        }
    }

    /// Closes the file for good, before its directory is removed. Returns
    /// once no statement is running. A closed store never opens again.
    func close() {
        lock.withLock {
            if case .open(let database) = state { database.close() }
            state = .closed
        }
    }

    /// For a cache being emptied in place, which must come back usable:
    /// lets go of the connection and deletes the file, so the next use
    /// starts a new one. Deleted and not only emptied, because rows deleted
    /// from a file can stay in its free pages and its log, and the mail may
    /// be another account's. Returns what kept the file from being deleted,
    /// if anything did: the caller then empties its tables instead.
    ///
    /// The directory is made again if it has gone. Nothing else makes it
    /// after `init`: a cache still held when its account's directory was
    /// removed must not put it back by reading.
    func reset() throws -> Error? {
        try lock.withLock {
            if case .closed = state { throw MailStoreError.closed }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if case .open(let database) = state { database.close() }
            state = .unopened
            lastFailure = nil
            do {
                try Self.drop(in: directory, using: fileManager)
                return nil
            } catch {
                return error
            }
        }
    }

    // MARK: - Opening

    private func connection() throws -> SQLiteDatabase {
        switch state {
        case .open(let database):
            return database
        case .closed:
            throw MailStoreError.closed
        case .unopened:
            if let lastFailure, Date().timeIntervalSince(lastFailure.at) < retryInterval {
                throw lastFailure.error
            }
            do {
                let database = try open()
                state = .open(database)
                connectionNumber += 1
                lastFailure = nil
                return database
            } catch {
                lastFailure = (Date(), error)
                throw error
            }
        }
    }

    /// Opens the file, dropping it first when it is marked damaged and once
    /// more when the open itself shows it cannot be used. A fresh file that
    /// fails too is not dropped again: the error is thrown.
    private func open() throws -> SQLiteDatabase {
        if FileManager.default.fileExists(atPath: Self.damageMarkerURL(in: directory).path) {
            guard Self.canRead(Self.fileURL(in: directory)) else {
                throw CabalmailError.storage("\(Self.fileName) is marked damaged and cannot be read to confirm it")
            }
            CabalmailLog.warn("MailStore", "dropping \(Self.fileName), which a statement found damaged")
            try Self.drop(in: directory)
        }
        switch attempt() {
        case .opened(let database):
            return database
        case .failed(let error, dropsFile: false):
            throw error
        case .failed(let error, dropsFile: true):
            CabalmailLog.warn("MailStore", "dropping \(Self.fileName), which could not be used: \(error)")
            try Self.drop(in: directory)
        }
        switch attempt() {
        case .opened(let database): return database
        case .failed(let error, _): throw error
        }
    }

    private enum Opening {
        case opened(SQLiteDatabase)
        case failed(Error, dropsFile: Bool)
    }

    private func attempt() -> Opening {
        let file = Self.fileURL(in: directory)
        let database: SQLiteDatabase
        do {
            // Opening does not read the file, so a failure here is about
            // the path, not about what is in it.
            database = try SQLiteDatabase(path: file.path, busyTimeoutMilliseconds: busyTimeoutMilliseconds)
        } catch {
            return .failed(error, dropsFile: false)
        }
        do {
            try database.exec("PRAGMA journal_mode = WAL")
            try database.exec("PRAGMA synchronous = NORMAL")
            let found = try database.userVersion()
            guard found >= 0, found <= migrator.version else {
                database.close()
                return .failed(
                    CabalmailError.storage(
                        "\(Self.fileName) schema \(found) is not one this build's \(migrator.version) can use"
                    ),
                    dropsFile: true
                )
            }
            try migrator.migrate(database, newerSchema: .refuse)
            return .opened(database)
        } catch {
            let code = database.takeFailureCode()
            database.close()
            return .failed(error, dropsFile: Self.dropsFile(code: code, file: file))
        }
    }

    /// SQLite's verdicts that are about the file: it is not a database or
    /// is malformed (`SQLITE_NOTADB`, `SQLITE_CORRUPT`), or its contents
    /// contradict a statement the schema needs (`SQLITE_ERROR`,
    /// `SQLITE_SCHEMA`, `SQLITE_CONSTRAINT`, `SQLITE_MISMATCH`). Everything
    /// else, busy, locked, full, I/O, permission, memory and whatever is
    /// not listed, says nothing about it.
    private static let codesAboutTheFile: Set<Int32> = [
        SQLITE_NOTADB, SQLITE_CORRUPT, SQLITE_ERROR, SQLITE_SCHEMA, SQLITE_CONSTRAINT, SQLITE_MISMATCH,
    ]

    /// Whether a failure with `code` means the file should be deleted. Only
    /// when its bytes can be read at all: a file that cannot be read is out
    /// of reach, whatever SQLite made of reading it.
    private static func dropsFile(code: Int32?, file: URL) -> Bool {
        guard let code, codesAboutTheFile.contains(code) else { return false }
        return canRead(file)
    }

    private static func canRead(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 16)) != nil
    }

    /// A statement that failed because the file is damaged marks it, for
    /// the next open to drop.
    private func markIfDamaged(by database: SQLiteDatabase) {
        guard let code = database.takeFailureCode(), code == SQLITE_CORRUPT || code == SQLITE_NOTADB else { return }
        let marker = Self.damageMarkerURL(in: directory)
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        CabalmailLog.warn("MailStore", "\(Self.fileName) is damaged (SQLite \(code)); the next open drops it")
        FileManager.default.createFile(atPath: marker.path, contents: nil)
    }

    /// Deletes the file, its write-ahead log and shared-memory files, and
    /// the damage marker. A side file left behind would be read as the next
    /// file's.
    static func drop(in directory: URL, using fileManager: FileManager = .default) throws {
        let file = fileURL(in: directory)
        for suffix in ["", "-wal", "-shm", ".damaged"] {
            if let failure = WipeReport.remove(URL(fileURLWithPath: file.path + suffix), using: fileManager) {
                throw failure
            }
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
///
/// `bodies` (schema 2) has a row for each message body file the account's
/// `MessageBodyCache` keeps: its size and when it was last stored or read,
/// which is what the cache removes by at its capacity (`BodyIndex`). A row
/// is keyed by where the file is, `component` being the folder's directory
/// name (`FolderCacheName`), not by the folder's path: the name cannot be
/// turned back into the path, and a file found with no row has to be given
/// one. The bodies themselves are not in this file.
enum MailSchema {
    /// Every table, for emptying the file (`MailStore.empty()`).
    static let tables = ["envelopes", "windows", "folders", "bodies"]

    static let version2 = """
        CREATE TABLE bodies (
            component TEXT NOT NULL,
            uid_validity INTEGER NOT NULL,
            uid INTEGER NOT NULL,
            size INTEGER NOT NULL,
            last_access REAL NOT NULL,
            PRIMARY KEY (component, uid_validity, uid)
        ) WITHOUT ROWID;
        CREATE INDEX bodies_by_access ON bodies (last_access);
        """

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
