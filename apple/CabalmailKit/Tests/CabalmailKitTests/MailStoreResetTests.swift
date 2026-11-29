import XCTest
import CabalmailKitTestSupport
@testable import CabalmailKit

/// Emptying a cache in place when `mail.sqlite` cannot be deleted
/// (`MailStore.reset()`, `docs/1.x/post-wave-3/sqlite-mail-store.md`,
/// PR 2.2): the tables are emptied and the file rebuilt, so the mail is
/// not left in its free pages or its log, and the failure is still
/// reported, because the file is still on disk.
final class MailStoreResetTests: XCTestCase {
    private var directory: URL!
    private let marker = "free-page-marker-7c1f"

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mail-store-reset-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testAFileThatCannotBeDeletedIsEmptiedRebuiltAndReported() async throws {
        let cache = try EnvelopeCache(directory: directory, fileManager: UndeletingFileManager())
        let envelopes = (1...200).map { TestFixtures.makeEnvelope(uid: UInt32($0), subject: "\(marker) \($0)") }
        try await cache.merge(envelopes: envelopes, uidValidity: 1, uidNext: 201, into: "INBOX")
        XCTAssertTrue(try bytesOnDisk().contains(marker), "precondition: the subjects are in the file or its log")

        do {
            try await cache.clearAll()
            XCTFail("a file left on disk was not reported")
        } catch {
            XCTAssertTrue("\(error)".contains(UndeletingFileManager.refusal), "\(error)")
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: MailStore.fileURL(in: directory).path))
        let emptied = await cache.snapshot(for: "INBOX")
        XCTAssertNil(emptied)
        XCTAssertFalse(try bytesOnDisk().contains(marker), "the deleted rows are still in the file or its log")
        // And the cache carries on in the same file.
        try await cache.merge(
            envelopes: [TestFixtures.makeEnvelope(uid: 1)], uidValidity: 1, uidNext: 2, into: "INBOX"
        )
        let saved = await cache.snapshot(for: "INBOX")
        XCTAssertEqual(saved?.envelopes.keys.sorted(), [1])
        await cache.close()
    }

    /// The file and its log, read as text: the rows keep an envelope as
    /// JSON, so a subject is in there byte for byte.
    private func bytesOnDisk() throws -> String {
        let file = MailStore.fileURL(in: directory)
        var bytes = try Data(contentsOf: file)
        if let log = try? Data(contentsOf: URL(fileURLWithPath: file.path + "-wal")) {
            bytes.append(log)
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// A `FileManager` that refuses every removal.
private final class UndeletingFileManager: FileManager {
    static let refusal = "removal refused (mail-store-reset)"

    private struct Refusal: Error, CustomStringConvertible {
        let description: String
    }

    override func removeItem(at url: URL) throws {
        throw Refusal(description: Self.refusal)
    }
}
