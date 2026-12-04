import Foundation

/// What `MessageBodyCache` knows about its files without looking at them:
/// each body's size and when it was last stored or read, in the `bodies`
/// table of the account's `mail.sqlite`
/// (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 2.3). The cache asks it
/// what to remove at its capacity, where it used to walk its whole
/// directory on every body saved.
///
/// The files are the truth and the table a description of them, which can
/// be wrong in both directions: `mail.sqlite` is deleted while the bodies
/// stay, a launch replaces the bodies directory with an older build's, a
/// body is saved while the table cannot be opened. So the cache hands
/// `reconcile(with:)` a listing of its directory once for each connection
/// the store opens, and a row whose file has gone is dropped where that is
/// noticed. Nothing here is needed to read or save a body: the cache
/// carries on when a call throws.
///
/// A cache made on a directory alone (`MessageBodyCache.init(directory:)`,
/// which is how tests make one) has no account's file to keep the table
/// in. It keeps the same table in memory, filled from the directory at its
/// first store, so there is one way of choosing what to remove.
///
/// `@unchecked Sendable`: `reconciledConnection` is only read and written
/// on the connection, which the store or `Memory` hands out under a lock.
final class BodyIndex: @unchecked Sendable {
    /// Where a body's file is: its folder's directory, the folder's
    /// UIDVALIDITY, and the UID.
    struct Key: Hashable, Sendable {
        let component: String
        let uidValidity: UInt32
        let uid: UInt32
    }

    /// A body file as the cache found it on disk.
    struct File: Sendable {
        let key: Key
        let size: UInt64
        /// The file's modification date, which a read moves: when the body
        /// was last used, as far as the disk knows.
        let used: Date
    }

    private let backing: Backing
    /// The connection the table was last brought in step on; nil before
    /// the first time.
    private var reconciledConnection: Int?

    /// An index in `store`'s `mail.sqlite`. Whoever made `store` closes it.
    init(store: MailStore) {
        backing = .store(store)
    }

    /// An index in memory, for a cache with no account's file.
    init() throws {
        backing = .memory(try Memory())
    }

    // MARK: - One body

    /// The body was just saved: `size` bytes, used at `date`.
    func stored(_ key: Key, size: Int, at date: Date) throws {
        try backing.write { database, _ in try Self.put(key, size: UInt64(size), used: date, in: database) }
    }

    /// The body was just read. A file with no row is given one.
    func read(_ key: Key, size: Int, at date: Date) throws {
        try backing.write { database, _ in
            try database.run(
                "UPDATE bodies SET last_access = ? WHERE component = ? AND uid_validity = ? AND uid = ?",
                [.real(date.timeIntervalSince1970)] + Self.binds(key)
            )
            if database.changes == 0 { try Self.put(key, size: UInt64(size), used: date, in: database) }
        }
    }

    /// The body's file is gone. Makes no `mail.sqlite` to say so.
    func forget(_ key: Key) throws {
        try backing.ifPresent { database in
            try database.run(
                "DELETE FROM bodies WHERE component = ? AND uid_validity = ? AND uid = ?", Self.binds(key)
            )
        }
    }

    /// Every body of the folder is gone.
    func forget(component: String) throws {
        try backing.ifPresent { try $0.run("DELETE FROM bodies WHERE component = ?", [.text(component)]) }
    }

    /// Every body is gone. After a wipe has deleted `mail.sqlite` this
    /// does nothing, and above all does not make the file again.
    func forgetAll() throws {
        try backing.ifPresent { try $0.exec("DELETE FROM bodies") }
    }

    // MARK: - The directory

    /// Whether the table has yet to be compared with the directory on the
    /// connection now in use. The listing is the cache's to make, and is
    /// only made when this says so.
    func needsReconciling() throws -> Bool {
        try backing.write { _, connection in connection != self.reconciledConnection }
    }

    /// Brings the table in step with `files`, everything in the cache's
    /// directory: a file with no row is given one, with its size and its
    /// date; a row whose file is not there is deleted; a row with the
    /// wrong size is corrected. A row that is right keeps its last access,
    /// which is at least as good as the file's date.
    func reconcile(with files: [File]) throws {
        try backing.write { database, connection in
            try database.transaction {
                var rows: [Key: UInt64] = [:]
                for row in try database.rows("SELECT component, uid_validity, uid, size FROM bodies") {
                    rows[Self.key(of: row)] = UInt64(row.int(3))
                }
                for file in files {
                    switch rows.removeValue(forKey: file.key) {
                    case nil:
                        try Self.put(file.key, size: file.size, used: file.used, in: database)
                    case let size? where size != file.size:
                        try database.run(
                            "UPDATE bodies SET size = ? WHERE component = ? AND uid_validity = ? AND uid = ?",
                            [.integer(Int64(file.size))] + Self.binds(file.key)
                        )
                    default:
                        break
                    }
                }
                for key in rows.keys {
                    try database.run(
                        "DELETE FROM bodies WHERE component = ? AND uid_validity = ? AND uid = ?", Self.binds(key)
                    )
                }
            }
            self.reconciledConnection = connection
        }
    }

    // MARK: - The capacity

    /// The bodies to remove so that what is left is within `capacity`
    /// bytes: the least recently used first, and no more of them than it
    /// takes. Their rows are deleted here; the files are the caller's to
    /// remove.
    func evict(downTo capacity: UInt64) throws -> [Key] {
        try backing.write { database, _ in
            try database.transaction { () -> [Key] in
                var total = try Self.total(in: database)
                var evicted: [Key] = []
                while total > capacity {
                    let oldest = try database.rows(
                        """
                        SELECT component, uid_validity, uid, size FROM bodies
                        ORDER BY last_access, component, uid_validity, uid LIMIT \(Self.batch)
                        """
                    )
                    if oldest.isEmpty { break }
                    for row in oldest where total > capacity {
                        let key = Self.key(of: row)
                        try database.run(
                            "DELETE FROM bodies WHERE component = ? AND uid_validity = ? AND uid = ?",
                            Self.binds(key)
                        )
                        total -= min(total, UInt64(row.int(3)))
                        evicted.append(key)
                    }
                }
                return evicted
            }
        }
    }

    /// How many of the oldest rows are read at a time while removing.
    private static let batch = 32

    private static func total(in database: SQLiteDatabase) throws -> UInt64 {
        let rows = try database.rows("SELECT COALESCE(SUM(size), 0) FROM bodies")
        return UInt64(max(0, rows.first?.int(0) ?? 0))
    }

    // MARK: - Rows

    private static func put(_ key: Key, size: UInt64, used: Date, in database: SQLiteDatabase) throws {
        try database.run(
            """
            INSERT INTO bodies (component, uid_validity, uid, size, last_access) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT (component, uid_validity, uid)
            DO UPDATE SET size = excluded.size, last_access = excluded.last_access
            """,
            binds(key) + [.integer(Int64(size)), .real(used.timeIntervalSince1970)]
        )
    }

    private static func binds(_ key: Key) -> [SQLiteDatabase.Value] {
        [.text(key.component), .integer(Int64(key.uidValidity)), .integer(Int64(key.uid))]
    }

    private static func key(of row: SQLiteDatabase.Row) -> Key {
        Key(component: row.string(0), uidValidity: UInt32(row.int(1)), uid: UInt32(row.int(2)))
    }
}

// MARK: - Where the table is

extension BodyIndex {
    /// The table's home: an account's `mail.sqlite`, or memory.
    private enum Backing {
        case store(MailStore)
        case memory(Memory)

        /// Runs `body` on the connection, with the connection's number.
        func write<Output>(_ body: (SQLiteDatabase, Int) throws -> Output) throws -> Output {
            switch self {
            case .store(let store): return try store.withConnection(body)
            case .memory(let memory): return try memory.withDatabase { try body($0, 1) }
            }
        }

        /// Runs `body` only where there is a file already
        /// (`MailStore.withDatabaseIfPresent`); in memory, always.
        func ifPresent(_ body: (SQLiteDatabase) throws -> Void) throws {
            switch self {
            case .store(let store): try store.withDatabaseIfPresent(body)
            case .memory(let memory): try memory.withDatabase(body)
            }
        }
    }

    /// A `bodies` table in memory, behind a lock as the store's is.
    private final class Memory: @unchecked Sendable {
        private let database: SQLiteDatabase
        private let lock = NSLock()

        init() throws {
            database = try SQLiteDatabase(path: ":memory:")
            try database.exec(MailSchema.version2)
        }

        func withDatabase<Output>(_ body: (SQLiteDatabase) throws -> Output) throws -> Output {
            try lock.withLock { try body(database) }
        }
    }
}
