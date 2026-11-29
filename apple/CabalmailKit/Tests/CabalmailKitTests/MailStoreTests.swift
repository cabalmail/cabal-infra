import XCTest
@testable import CabalmailKit

/// The storage `EnvelopeCache` keeps in `mail.sqlite`: what it does that
/// the JSON files could not show. What the two storages have in common is
/// the four `EnvelopeCache` suites, which run over both
/// (`EnvelopeCacheJSONStorageTests.swift`); how the file is opened, kept
/// and dropped is `MailStoreOpenTests`.
final class MailStoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cabalmail-mail-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func envelope(_ uid: UInt32, flags: Set<Flag> = []) -> Envelope {
        Envelope(uid: uid, subject: "Message \(uid)", flags: flags)
    }

    private func record(total: UInt32, uids: [UInt32]) -> EnvelopeCache.WindowRecord {
        EnvelopeCache.WindowRecord(total: total, uidNext: 601, sort: .default, uids: uids)
    }

    /// One number from the store's file, on the store's own connection.
    private func count(_ sql: String, in store: MailStore) throws -> Int {
        try store.withDatabase { try $0.rows(sql).first?.int(0) ?? 0 }
    }

    // MARK: - The envelope storage

    func testAWriteToAClosedCacheThrowsAndChangesNothing() async throws {
        let store = try MailStore(directory: directory)
        let cache = EnvelopeCache(store: store)
        try await cache.merge(envelopes: [envelope(1), envelope(2)], uidValidity: 7, uidNext: 3, into: "INBOX")
        await cache.close()

        do {
            try await cache.merge(envelopes: [envelope(3)], uidValidity: 7, uidNext: 4, into: "INBOX")
            XCTFail("a closed cache took a merge")
        } catch MailStoreError.closed {}
        do {
            try await cache.remove(uids: [1], folder: "INBOX")
            XCTFail("a closed cache took a removal")
        } catch MailStoreError.closed {}
        do {
            try await cache.markAllSeen(folder: "INBOX")
            XCTFail("a closed cache marked its rows seen")
        } catch MailStoreError.closed {}

        XCTAssertEqual(try count("SELECT COUNT(*) FROM envelopes", in: store), 2)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM envelopes WHERE seen = 1", in: store), 0)
        XCTAssertEqual(try count("SELECT uid_next FROM folders", in: store), 3)
    }

    /// #1871's fixture, and a pair that differ only in case: each folder is
    /// its own rows, with no file name between the folder and its list.
    func testFoldersWhoseNamesOnceSharedAFileStayApart() async throws {
        let cache = EnvelopeCache(store: try MailStore(directory: directory))
        let folders = ["zzc/qq", "zzc_qq", "zzc.qq", "Foo", "foo"]
        for (offset, folder) in folders.enumerated() {
            try await cache.merge(
                envelopes: [envelope(1)], uidValidity: UInt32(100 + offset), uidNext: 2, into: folder
            )
        }

        for (offset, folder) in folders.enumerated() {
            let snapshot = await cache.snapshot(for: folder)
            XCTAssertEqual(snapshot?.uidValidity, UInt32(100 + offset), "\(folder) kept its own list")
        }
        try await cache.invalidate(folder: "zzc/qq")
        let dropped = await cache.snapshot(for: "zzc/qq")
        let sibling = await cache.snapshot(for: "zzc_qq")
        XCTAssertNil(dropped)
        XCTAssertNotNil(sibling, "dropping one folder leaves the other")
    }

    /// The reason for the storage: a page merged into a large folder writes
    /// that page, where the JSON file was rewritten whole.
    func testAMergeIntoALargeFolderWritesOnlyTheRowsItWasGiven() async throws {
        let store = try MailStore(directory: directory)
        let cache = EnvelopeCache(store: store)
        try await cache.merge(
            envelopes: (1...800).map { envelope(UInt32($0)) }, uidValidity: 7, uidNext: 801, into: "SoakBig"
        )
        let before = try count("SELECT total_changes()", in: store)

        try await cache.merge(envelopes: [envelope(801), envelope(802)], uidValidity: 7, uidNext: 803, into: "SoakBig")

        let written = try count("SELECT total_changes()", in: store) - before
        XCTAssertLessThan(written, 10, "two envelopes and the folder's row, not the folder")
        XCTAssertEqual(try count("SELECT COUNT(*) FROM envelopes", in: store), 802)
    }

    /// The folder's UIDVALIDITY is on its one row, so a change of it must
    /// take the rows and the window read under the old one in the same
    /// write, leaving no moment where old UIDs sit under the new number.
    func testANewUIDValidityDropsTheFoldersRowsAndWindowInOneWrite() async throws {
        let store = try MailStore(directory: directory)
        let cache = EnvelopeCache(store: store)
        try await cache.merge(
            envelopes: [envelope(1), envelope(2)], uidValidity: 7, uidNext: 3,
            window: record(total: 600, uids: [1, 2]), into: "INBOX"
        )
        try await cache.merge(envelopes: [envelope(9)], uidValidity: 7, uidNext: 10, into: "Archive")

        try await cache.merge(envelopes: [envelope(5)], uidValidity: 8, uidNext: 6, into: "INBOX")

        XCTAssertEqual(try count("SELECT COUNT(*) FROM envelopes WHERE folder = 'INBOX'", in: store), 1)
        XCTAssertEqual(try count("SELECT uid FROM envelopes WHERE folder = 'INBOX'", in: store), 5)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM windows WHERE folder = 'INBOX'", in: store), 0)
        XCTAssertEqual(try count("SELECT uid_validity FROM folders WHERE folder = 'INBOX'", in: store), 8)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM envelopes WHERE folder = 'Archive'", in: store), 1,
                       "another folder's rows are not its business")
    }

    /// A folder has one window row, under the order its record was read in.
    func testAFolderKeepsOneWindowRowUnderItsRecordsOrder() async throws {
        let store = try MailStore(directory: directory)
        let cache = EnvelopeCache(store: store)
        let bySubject = SortCriterion(field: .subject, direction: .ascending)
        try await cache.merge(
            envelopes: [envelope(1)], uidValidity: 7, uidNext: 2,
            window: record(total: 600, uids: [1]), into: "INBOX"
        )

        try await cache.merge(
            envelopes: [envelope(1)], uidValidity: 7, uidNext: 2,
            window: EnvelopeCache.WindowRecord(total: 600, uidNext: 601, sort: bySubject, uids: [1]), into: "INBOX"
        )

        let saved = await cache.snapshot(for: "INBOX")?.window
        XCTAssertEqual(try count("SELECT COUNT(*) FROM windows", in: store), 1)
        XCTAssertEqual(saved?.sort, bySubject, "the later record replaced the earlier one")
    }

    /// The columns beside the JSON follow the envelope, so a query on them
    /// answers what the JSON would.
    func testTheSeenColumnFollowsTheEnvelope() async throws {
        let store = try MailStore(directory: directory)
        let cache = EnvelopeCache(store: store)
        try await cache.merge(
            envelopes: [envelope(1), envelope(2, flags: [.seen]), envelope(3, flags: [.flagged])],
            uidValidity: 7, uidNext: 4, into: "INBOX"
        )
        XCTAssertEqual(try count("SELECT COUNT(*) FROM envelopes WHERE seen = 0", in: store), 2)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM envelopes WHERE flagged = 1", in: store), 1)

        try await cache.markAllSeen(folder: "INBOX")

        XCTAssertEqual(try count("SELECT COUNT(*) FROM envelopes WHERE seen = 0", in: store), 0)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM envelopes WHERE flagged = 1", in: store), 1)
    }

    #if DEBUG
    /// A write SQLite refuses part-way leaves the folder as it was: its
    /// state, its rows and its window are one transaction.
    func testAFailedMergeLeavesTheFolderAsItWas() async throws {
        let store = try MailStore(directory: directory)
        let cache = EnvelopeCache(store: store)
        try await cache.merge(
            envelopes: [envelope(1)], uidValidity: 7, uidNext: 2,
            window: record(total: 600, uids: [1]), into: "INBOX"
        )
        try store.withDatabase { $0.faults.arm(table: "envelopes") }

        do {
            try await cache.merge(
                envelopes: [envelope(5)], uidValidity: 8, uidNext: 6,
                window: record(total: 1, uids: [5]), into: "INBOX"
            )
            XCTFail("the armed write went through")
        } catch CabalmailError.storage {}

        let found = await cache.snapshot(for: "INBOX")
        let snapshot = try XCTUnwrap(found)
        XCTAssertEqual(snapshot.uidValidity, 7)
        XCTAssertEqual(snapshot.uidNext, 2)
        XCTAssertEqual(Set(snapshot.envelopes.keys), [1])
        XCTAssertEqual(snapshot.window, record(total: 600, uids: [1]))

        try await cache.merge(envelopes: [envelope(2)], uidValidity: 7, uidNext: 3, into: "INBOX")
        let after = await cache.snapshot(for: "INBOX").map { Set($0.envelopes.keys) }
        XCTAssertEqual(after, [1, 2], "the switch fires once, and the store goes on working")
    }
    #endif
}
