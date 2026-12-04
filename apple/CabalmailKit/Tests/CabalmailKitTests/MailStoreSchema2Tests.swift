import XCTest
@testable import CabalmailKit

/// `mail.sqlite` at schema 2, which adds the body index's table
/// (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 2.3): the step up from
/// schema 1, what a schema 1 build does with the newer file, and the calls
/// the index needs from the store.
final class MailStoreSchema2Tests: XCTestCase {
    private var directory: URL!
    private var file: URL { MailStore.fileURL(in: directory) }

    /// The schema a build from before the body index knows.
    private let schema1 = SchemaMigrator(name: MailStore.fileName, steps: [.sql(MailSchema.version1)])

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cabalmail-mail-store-schema2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func envelope(_ uid: UInt32) -> Envelope {
        Envelope(uid: uid, subject: "Message \(uid)")
    }

    private func count(_ sql: String, in store: MailStore) throws -> Int {
        try store.withDatabase { try $0.rows(sql).first?.int(0) ?? 0 }
    }

    private func addBodyRow(to store: MailStore) throws {
        try store.withDatabase {
            try $0.exec("INSERT INTO bodies VALUES ('INBOX.0000000000000000', 1, 1, 10, 0)")
        }
    }

    // MARK: - Up and down

    func testASchema1FileGainsTheBodiesTableAndKeepsItsLists() async throws {
        let older = try MailStore(directory: directory, migrator: schema1)
        try await EnvelopeCache(store: older).merge(
            envelopes: [envelope(1), envelope(2)], uidValidity: 7, uidNext: 3, into: "INBOX"
        )
        XCTAssertEqual(try older.withDatabase { try $0.userVersion() }, 1)
        older.close()

        let store = try MailStore(directory: directory)
        let saved = await EnvelopeCache(store: store).snapshot(for: "INBOX")

        XCTAssertEqual(saved?.envelopes.keys.sorted(), [1, 2])
        XCTAssertEqual(saved?.uidValidity, 7)
        XCTAssertEqual(try store.withDatabase { try $0.userVersion() }, 2)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM bodies", in: store), 0)
        store.close()
    }

    /// The downgrade: a build that knows schema 1 finds a schema 2 file.
    /// It drops the file and starts again, so the saved lists are gone
    /// until they are fetched again. The bodies are files and are not
    /// touched by this.
    func testASchema1BuildDropsASchema2FileAndItsLists() async throws {
        let newer = try MailStore(directory: directory)
        try await EnvelopeCache(store: newer).merge(
            envelopes: [envelope(1)], uidValidity: 7, uidNext: 2, into: "INBOX"
        )
        try addBodyRow(to: newer)
        newer.close()

        let older = try MailStore(directory: directory, migrator: schema1)
        let saved = await EnvelopeCache(store: older).snapshot(for: "INBOX")

        XCTAssertNil(saved)
        XCTAssertEqual(try older.withDatabase { try $0.userVersion() }, 1)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM sqlite_master WHERE name = 'bodies'", in: older), 0)
        older.close()
    }

    // MARK: - The calls the index needs

    func testTheConnectionNumberMovesWhenTheFileIsStartedAgain() throws {
        let store = try MailStore(directory: directory)

        let first = try store.withConnection { _, number in number }
        let same = try store.withConnection { _, number in number }
        XCTAssertNil(try store.reset())
        let second = try store.withConnection { _, number in number }

        XCTAssertEqual(first, same)
        XCTAssertNotEqual(first, second)
        store.close()
    }

    func testWithDatabaseIfPresentNeverMakesTheFile() throws {
        let store = try MailStore(directory: directory)
        var ran = false

        try store.withDatabaseIfPresent { _ in ran = true }

        XCTAssertFalse(ran)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        store.close()
    }

    func testWithDatabaseIfPresentRunsOnAFileThatIsThere() throws {
        let earlier = try MailStore(directory: directory)
        try addBodyRow(to: earlier)
        earlier.close()
        let store = try MailStore(directory: directory)

        // Not opened yet, but on disk.
        try store.withDatabaseIfPresent { try $0.exec("DELETE FROM bodies") }
        XCTAssertEqual(try count("SELECT COUNT(*) FROM bodies", in: store), 0)

        // And open.
        try addBodyRow(to: store)
        try store.withDatabaseIfPresent { try $0.exec("DELETE FROM bodies") }
        XCTAssertEqual(try count("SELECT COUNT(*) FROM bodies", in: store), 0)
        store.close()
    }

    func testWithDatabaseIfPresentDoesNothingOnAClosedStore() throws {
        let store = try MailStore(directory: directory)
        try addBodyRow(to: store)
        store.close()
        var ran = false

        try store.withDatabaseIfPresent { _ in ran = true }

        XCTAssertFalse(ran)
    }

    func testEmptyTakesTheRowsOfEveryTable() async throws {
        let store = try MailStore(directory: directory)
        let record = EnvelopeCache.WindowRecord(total: 1, uidNext: 2, sort: .default, uids: [1])
        try await EnvelopeCache(store: store).merge(
            envelopes: [envelope(1)], uidValidity: 7, uidNext: 2, window: record, into: "INBOX"
        )
        try addBodyRow(to: store)
        for table in MailSchema.tables {
            XCTAssertEqual(try count("SELECT COUNT(*) FROM \(table)", in: store), 1, "precondition: \(table)")
        }

        try store.empty()

        for table in MailSchema.tables {
            XCTAssertEqual(try count("SELECT COUNT(*) FROM \(table)", in: store), 0, table)
        }
        store.close()
    }
}
