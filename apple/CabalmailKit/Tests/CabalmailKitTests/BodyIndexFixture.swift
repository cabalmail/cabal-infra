import XCTest
@testable import CabalmailKit

/// A clock a test moves by hand, so two uses of a body are ordered without
/// waiting. It starts at the real time, which is the date a file a test
/// has just written carries.
final class BodyTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date()

    func now() -> Date {
        lock.withLock { date }
    }

    func advance(by seconds: TimeInterval = 60) {
        lock.withLock { date = date.addingTimeInterval(seconds) }
    }
}

/// An account's directory as `MailStores` lays it out: `mail.sqlite`, and
/// a body cache in `bodies/` whose index is in that file.
final class BodyIndexFixture {
    static let capacity: UInt64 = 1000
    static let validity: UInt32 = 100

    let directory: URL
    let clock: BodyTestClock
    private(set) var store: MailStore
    private(set) var cache: MessageBodyCache

    var bodies: URL { directory.appendingPathComponent("bodies") }

    init(fileManager: FileManager = .default) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cabalmail-body-index-\(UUID().uuidString)")
        let clock = BodyTestClock()
        let opened = try Self.open(directory, clock: clock, fileManager: fileManager)
        self.directory = directory
        self.clock = clock
        store = opened.0
        cache = opened.1
    }

    func tearDown() {
        store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    /// The next launch: the store is closed, and a new store and a new
    /// cache are made on the same directory.
    func relaunch() async throws {
        await cache.close()
        store.close()
        let opened = try Self.open(directory, clock: clock, fileManager: .default)
        store = opened.0
        cache = opened.1
    }

    private static func open(
        _ directory: URL, clock: BodyTestClock, fileManager: FileManager
    ) throws -> (MailStore, MessageBodyCache) {
        let store = try MailStore(directory: directory, retryInterval: 0, fileManager: fileManager)
        let cache = try MessageBodyCache(
            directory: directory.appendingPathComponent("bodies"),
            capacityBytes: capacity,
            index: BodyIndex(store: store),
            now: { clock.now() }
        )
        return (store, cache)
    }

    // MARK: - Bodies

    func body(_ size: Int) -> Data {
        Data(repeating: 0x61, count: size)
    }

    /// Saves a body through the cache, a minute after whatever came before.
    ///
    /// In the app the cache's clock is the system's, so a file's date is
    /// when it was saved. Here the clock is the test's, so the file is
    /// dated by it afterwards, to keep the two the same. (A body removed
    /// by its own store has no file to date.)
    func save(_ uid: UInt32, size: Int, in folder: String = "INBOX") async throws {
        clock.advance()
        try await cache.store(folder: folder, uidValidity: Self.validity, uid: uid, bytes: body(size))
        try? FileManager.default.setAttributes(
            [.modificationDate: clock.now()], ofItemAtPath: fileURL(uid, in: folder).path
        )
    }

    /// Reads a body through the cache, a minute after whatever came before.
    @discardableResult
    func read(_ uid: UInt32, in folder: String = "INBOX") async -> Data? {
        clock.advance()
        return await cache.fetch(folder: folder, uidValidity: Self.validity, uid: uid)
    }

    func fileURL(_ uid: UInt32, in folder: String = "INBOX") -> URL {
        bodies
            .appendingPathComponent(FolderCacheName.component(for: folder))
            .appendingPathComponent(String(Self.validity))
            .appendingPathComponent("\(uid).eml")
    }

    /// Puts a body file in the directory behind the cache's back, dated
    /// `age` seconds before the clock's start.
    func plant(_ uid: UInt32, size: Int, age: TimeInterval, in folder: String = "INBOX") throws {
        let url = fileURL(uid, in: folder)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body(size).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path
        )
    }

    func fileExists(_ uid: UInt32, in folder: String = "INBOX") -> Bool {
        FileManager.default.fileExists(atPath: fileURL(uid, in: folder).path)
    }

    // MARK: - The table

    /// The index's rows as `uid: size`, read from the file itself.
    func rows() throws -> [Int: Int] {
        try store.withDatabase { database in
            var rows: [Int: Int] = [:]
            for row in try database.rows("SELECT uid, size FROM bodies") {
                rows[row.int(0)] = row.int(1)
            }
            return rows
        }
    }

    /// The UIDs in the index, least recently used first.
    func order() throws -> [Int] {
        try store.withDatabase { database in
            try database.rows("SELECT uid FROM bodies ORDER BY last_access, uid").map { $0.int(0) }
        }
    }

    var mailStoreIsOnDisk: Bool {
        FileManager.default.fileExists(atPath: MailStore.fileURL(in: directory).path)
    }
}
